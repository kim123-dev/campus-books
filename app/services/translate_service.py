"""실시간 번역 + DB 캐시 + 속도 제한 서비스.

- DEEPL_API_KEY가 설정되어 있으면 DeepL API(Free `:fx` / Pro 자동 분기)를 최우선으로 사용한다.
- 키가 없으면 별도 키가 필요 없는 Google 번역 무료 엔드포인트로 자동 폴백해 즉시 동작한다.
- DB 캐시(translation_cache)에 이미 있는 문장은 외부 호출과 속도 제한 횟수를 모두 아낀다.
"""

from __future__ import annotations

import hashlib
import logging
import threading
import time
from dataclasses import dataclass

import httpx
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import ServiceUnavailableError, TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter
from app.models.translation_cache import TranslationCache
from app.services import usage_counter_service

logger = logging.getLogger(__name__)

DEEPL_FREE_URL = "https://api-free.deepl.com/v2/translate"
DEEPL_PRO_URL = "https://api.deepl.com/v2/translate"
GOOGLE_FREE_URL = "https://translate.googleapis.com/translate_a/single"
GOOGLE_CHROME_URL = "https://clients5.google.com/translate_a/t"
MYMEMORY_FREE_URL = "https://api.mymemory.translated.net/get"
_BROWSER_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    ),
}
TRANSLATE_TIMEOUT_SECONDS = 8.0
# 동기 엔드포인트(DB 세션 혼재)가 워커 스레드를 오래 점유하지 않도록 요청당 총 실행 deadline을 강제한다.
TOTAL_TRANSLATE_DEADLINE_SECONDS = 12.0
IN_FLIGHT_WAIT_SECONDS = 6.0
DEFAULT_CACHE_MAX_ROWS = 20_000
CACHE_PRUNE_BATCH = 500
CACHE_PRUNE_INTERVAL = 100

SUPPORTED_LANGUAGES: tuple[str, ...] = ("ko", "en", "zh-CN")
# Campus Books 언어 코드 → DeepL / Google target_lang 매핑
DEEPL_TARGET_LANG: dict[str, str] = {
    "ko": "KO",
    "en": "EN-US",
    "zh-CN": "ZH-HANS",
}
GOOGLE_TARGET_LANG: dict[str, str] = {
    "ko": "ko",
    "en": "en",
    "zh-CN": "zh-CN",
}

# 캐시 미스(실제 외부 호출) 기준 속도 제한: 로그인 사용자는 넉넉하게, 비로그인 IP는 보수적으로 제한한다.
MINUTE_LIMIT = 20
MINUTE_WINDOW = 60
HOUR_LIMIT = 120
HOUR_WINDOW = 3600
ANON_MINUTE_LIMIT = 6
ANON_HOUR_LIMIT = 30

_minute_limiter = SlidingWindowLimiter()
_hour_limiter = SlidingWindowLimiter()

# 동시 캐시 미스(Cache Stampede) 방지용 in-flight 키 추적
_in_flight_lock = threading.Lock()
_in_flight: dict[tuple[str, str], threading.Event] = {}
_insert_counter = 0


@dataclass(frozen=True)
class TranslationResult:
    text: str
    detected_source_lang: str | None
    cached: bool


def has_deepl_key() -> bool:
    """DEEPL_API_KEY가 설정되어 있는지."""
    return bool((get_settings().DEEPL_API_KEY or "").strip())


def is_enabled() -> bool:
    """실시간 번역 기능 활성화 여부. DeepL 키가 없어도 무료 폴백으로 항상 동작한다."""
    return True


def _deepl_endpoint(api_key: str) -> str:
    return DEEPL_FREE_URL if api_key.endswith(":fx") else DEEPL_PRO_URL


def _hash_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def reset_rate_limits() -> None:
    """테스트에서 번역 속도 제한 기록을 초기화한다."""
    _minute_limiter.reset()
    _hour_limiter.reset()


def _check_rate_limit(limiter_key: str) -> None:
    is_anon = limiter_key.startswith("ip:")
    minute_limit = min(MINUTE_LIMIT, ANON_MINUTE_LIMIT) if is_anon else MINUTE_LIMIT
    hour_limit = min(HOUR_LIMIT, ANON_HOUR_LIMIT) if is_anon else HOUR_LIMIT
    retry = _minute_limiter.check_and_record(
        limiter_key, max_requests=minute_limit, window_seconds=MINUTE_WINDOW
    )
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="번역 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
        )
    retry = _hour_limiter.check_and_record(
        limiter_key, max_requests=hour_limit, window_seconds=HOUR_WINDOW
    )
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="시간당 번역 요청 한도를 초과했습니다. 잠시 후 다시 시도해 주세요.",
        )


def _prune_cache_if_needed(db: Session) -> None:
    """translation_cache 테이블이 무한정 커지지 않도록 주기적으로 오래된 행을 정리한다."""
    global _insert_counter
    _insert_counter += 1
    if _insert_counter % CACHE_PRUNE_INTERVAL != 0:
        return
    max_rows = usage_counter_service.read_positive_int_env("TRANSLATION_CACHE_MAX_ROWS", DEFAULT_CACHE_MAX_ROWS)
    total = db.scalar(select(func.count()).select_from(TranslationCache)) or 0
    if total <= max_rows:
        return
    excess = max(total - max_rows, CACHE_PRUNE_BATCH)
    oldest_ids = db.scalars(
        select(TranslationCache.id).order_by(TranslationCache.id.asc()).limit(excess)
    ).all()
    if oldest_ids:
        db.execute(delete(TranslationCache).where(TranslationCache.id.in_(oldest_ids)))


def _call_deepl(texts: list[str], target_lang: str) -> list[tuple[str, str | None]]:
    api_key = (get_settings().DEEPL_API_KEY or "").strip()
    if not api_key:
        raise ServiceUnavailableError("실시간 번역 기능이 현재 비활성화되어 있습니다.")

    deepl_target = DEEPL_TARGET_LANG[target_lang]
    try:
        res = httpx.post(
            _deepl_endpoint(api_key),
            headers={"Authorization": f"DeepL-Auth-Key {api_key}"},
            json={"text": texts, "target_lang": deepl_target},
            timeout=TRANSLATE_TIMEOUT_SECONDS,
        )
    except httpx.HTTPError as exc:
        logger.warning("DeepL API 네트워크 오류: %s", exc)
        raise ServiceUnavailableError("번역 서버에 연결하지 못했습니다. 잠시 후 다시 시도해 주세요.") from exc

    if res.status_code == 456:
        logger.warning("DeepL 무료/월간 쿼터 초과(456)")
        raise ServiceUnavailableError("월간 번역 한도에 도달했습니다. 잠시 후 다시 시도해 주세요.")
    if res.status_code == 429:
        raise TooManyRequestsError(
            retry_after=10,
            message="번역 서버 요청이 일시적으로 많습니다. 잠시 후 다시 시도해 주세요.",
        )
    if res.status_code != 200:
        logger.warning("DeepL API 오류 응답: status=%s", res.status_code)
        raise ServiceUnavailableError("번역에 실패했습니다. 잠시 후 다시 시도해 주세요.")

    try:
        payload = res.json()
        items = payload["translations"]
        if len(items) != len(texts):
            raise ValueError("translation count mismatch")
        return [
            (str(item.get("text") or ""), (str(item["detected_source_language"]).upper() if item.get("detected_source_language") else None))
            for item in items
        ]
    except (ValueError, KeyError, TypeError) as exc:
        logger.warning("DeepL API 응답 파싱 실패: %s", exc)
        raise ServiceUnavailableError("번역 응답을 처리하지 못했습니다.") from exc


def _call_google_free(
    texts: list[str], target_lang: str, *, deadline: float | None = None
) -> list[tuple[str, str | None]]:
    """DEEPL_API_KEY가 없을 때 사용하는 키 불필요 무료 번역 폴백. 요청 전체 deadline을 공유한다."""
    tl = GOOGLE_TARGET_LANG[target_lang]
    end_at = deadline if deadline is not None else (time.monotonic() + TOTAL_TRANSLATE_DEADLINE_SECONDS)
    results: list[tuple[str, str | None]] = []
    for text in texts:
        remaining = end_at - time.monotonic()
        if remaining <= 0.2:
            logger.warning("무료 번역 전체 deadline 초과")
            raise ServiceUnavailableError("번역 응답 시간이 초과되었습니다. 잠시 후 다시 시도해 주세요.")
        try:
            res = httpx.get(
                GOOGLE_FREE_URL,
                params={"client": "gtx", "sl": "auto", "tl": tl, "dt": "t", "q": text},
                headers=_BROWSER_HEADERS,
                follow_redirects=True,
                timeout=min(TRANSLATE_TIMEOUT_SECONDS, remaining),
            )
        except httpx.HTTPError as exc:
            logger.warning("무료 번역 엔드포인트 네트워크 오류: %s", exc)
            raise ServiceUnavailableError("번역 서버에 연결하지 못했습니다. 잠시 후 다시 시도해 주세요.") from exc

        if res.status_code == 429:
            raise TooManyRequestsError(
                retry_after=10,
                message="번역 서버 요청이 일시적으로 많습니다. 잠시 후 다시 시도해 주세요.",
            )
        if res.status_code != 200:
            logger.warning("무료 번역 엔드포인트 오류 응답: status=%s", res.status_code)
            raise ServiceUnavailableError("번역에 실패했습니다. 잠시 후 다시 시도해 주세요.")

        try:
            payload = res.json()
            segments = payload[0] or []
            translated = "".join(str(seg[0]) for seg in segments if isinstance(seg, list) and seg and seg[0])
            detected_raw = payload[2] if len(payload) > 2 and isinstance(payload[2], str) else None
            detected = detected_raw.upper() if detected_raw else None
            results.append((translated or text, detected))
        except (ValueError, IndexError, TypeError) as exc:
            logger.warning("무료 번역 응답 파싱 실패: %s", exc)
            raise ServiceUnavailableError("번역 응답을 처리하지 못했습니다.") from exc
    return results


def _guess_source_lang(text: str, target_lang: str) -> str:
    """MyMemory API용 간단한 원문 언어 추정(한글·한자·영문 비율 기반)."""
    has_hangul = any("\uac00" <= ch <= "\ud7a3" or "\u3131" <= ch <= "\u318e" for ch in text)
    if has_hangul:
        return "ko"
    has_cjk = any("\u4e00" <= ch <= "\u9fff" for ch in text)
    if has_cjk:
        return "zh-CN"
    return "en" if target_lang != "en" else "ko"


def _call_mymemory_free(
    texts: list[str], target_lang: str, *, deadline: float | None = None
) -> list[tuple[str, str | None]]:
    """DeepL·Google 무료 번역이 모두 막혔을 때 사용하는 2차 무료 폴백(MyMemory)."""
    tl = GOOGLE_TARGET_LANG[target_lang]
    end_at = deadline if deadline is not None else (time.monotonic() + TOTAL_TRANSLATE_DEADLINE_SECONDS)
    results: list[tuple[str, str | None]] = []
    for text in texts:
        sl = _guess_source_lang(text, target_lang)
        if sl.lower() == tl.lower():
            results.append((text, sl.upper()))
            continue
        remaining = end_at - time.monotonic()
        if remaining <= 0.2:
            raise ServiceUnavailableError("번역 응답 시간이 초과되었습니다. 잠시 후 다시 시도해 주세요.")
        try:
            res = httpx.get(
                MYMEMORY_FREE_URL,
                params={"q": text, "langpair": f"{sl}|{tl}"},
                timeout=min(TRANSLATE_TIMEOUT_SECONDS, remaining),
            )
        except httpx.HTTPError as exc:
            logger.warning("MyMemory 번역 네트워크 오류: %s", exc)
            raise ServiceUnavailableError("번역 서버에 연결하지 못했습니다. 잠시 후 다시 시도해 주세요.") from exc
        if res.status_code != 200:
            logger.warning("MyMemory 번역 오류 응답: status=%s", res.status_code)
            raise ServiceUnavailableError("번역에 실패했습니다. 잠시 후 다시 시도해 주세요.")
        try:
            payload = res.json()
            translated = str((payload.get("responseData") or {}).get("translatedText") or "").strip()
            results.append((translated or text, sl.upper()))
        except (ValueError, TypeError, AttributeError) as exc:
            logger.warning("MyMemory 번역 응답 파싱 실패: %s", exc)
            raise ServiceUnavailableError("번역 응답을 처리하지 못했습니다.") from exc
    return results


def _call_google_chrome_batch(
    texts: list[str], target_lang: str, *, deadline: float | None = None
) -> list[tuple[str, str | None]]:
    """Chrome 내장 번역 엔드포인트 배치 호출(1회 POST로 여러 문장 번역)."""
    tl = GOOGLE_TARGET_LANG[target_lang]
    end_at = deadline if deadline is not None else (time.monotonic() + TOTAL_TRANSLATE_DEADLINE_SECONDS)
    remaining = end_at - time.monotonic()
    if remaining <= 0.2:
        raise ServiceUnavailableError("번역 응답 시간이 초과되었습니다. 잠시 후 다시 시도해 주세요.")
    try:
        res = httpx.post(
            GOOGLE_CHROME_URL,
            params={"client": "dict-chrome-ex", "sl": "auto", "tl": tl},
            data={"q": texts},
            headers=_BROWSER_HEADERS,
            follow_redirects=True,
            timeout=min(TRANSLATE_TIMEOUT_SECONDS, remaining),
        )
    except httpx.HTTPError as exc:
        logger.warning("Google Chrome 번역 네트워크 오류: %s", exc)
        raise ServiceUnavailableError("번역 서버에 연결하지 못했습니다. 잠시 후 다시 시도해 주세요.") from exc

    if res.status_code != 200:
        logger.warning("Google Chrome 번역 오류 응답: status=%s", res.status_code)
        raise ServiceUnavailableError("번역에 실패했습니다. 잠시 후 다시 시도해 주세요.")

    try:
        payload = res.json()
        if not isinstance(payload, list) or len(payload) != len(texts):
            raise ValueError("chrome batch translation count mismatch")
        results: list[tuple[str, str | None]] = []
        for idx, item in enumerate(payload):
            if isinstance(item, list) and item:
                translated = str(item[0] or texts[idx])
                detected = str(item[1]).upper() if len(item) > 1 and isinstance(item[1], str) else None
                results.append((translated, detected))
            elif isinstance(item, str):
                results.append((item or texts[idx], None))
            else:
                results.append((texts[idx], None))
        return results
    except (ValueError, TypeError, IndexError) as exc:
        logger.warning("Google Chrome 번역 응답 파싱 실패: %s", exc)
        raise ServiceUnavailableError("번역 응답을 처리하지 못했습니다.") from exc


def _translate_via_providers(
    texts: list[str], target_lang: str, *, deadline: float
) -> list[tuple[str, str | None]]:
    """DeepL(키가 있으면 우선) → Google 무료 → Chrome 배치 → MyMemory 순으로 자동 폴백한다."""
    last_err: Exception | None = None
    if has_deepl_key():
        try:
            return _call_deepl(texts, target_lang)
        except (ServiceUnavailableError, TooManyRequestsError) as exc:
            logger.warning("DeepL 번역 실패, 무료 폴백으로 전환합니다: %s", exc)
            last_err = exc
    for name, fn in (
        ("Google 무료", _call_google_free),
        ("Google Chrome 배치", _call_google_chrome_batch),
        ("MyMemory", _call_mymemory_free),
    ):
        try:
            return fn(texts, target_lang, deadline=deadline)
        except (ServiceUnavailableError, TooManyRequestsError) as exc:
            logger.warning("%s 번역 실패, 다음 폴백으로 전환합니다: %s", name, exc)
            last_err = exc
    if last_err is not None:
        raise last_err
    raise ServiceUnavailableError("번역에 실패했습니다. 잠시 후 다시 시도해 주세요.")


def translate_texts(
    db: Session,
    texts: list[str],
    target_lang: str,
    *,
    limiter_key: str,
) -> list[TranslationResult]:
    """여러 문장을 대상 언어로 번역한다. DB 캐시 적중 항목은 외부 호출 없이 바로 돌려준다."""

    # 빈 문자열은 외부 호출 없이 그대로 반환한다.
    non_empty_hashes: dict[str, str] = {}
    for text in texts:
        if text:
            non_empty_hashes.setdefault(_hash_text(text), text)

    cached_by_hash: dict[str, TranslationCache] = {}
    if non_empty_hashes:
        rows = db.scalars(
            select(TranslationCache).where(
                TranslationCache.source_hash.in_(list(non_empty_hashes.keys())),
                TranslationCache.target_lang == target_lang,
            )
        ).all()
        cached_by_hash = {row.source_hash: row for row in rows}

    missing_hashes = [h for h in non_empty_hashes if h not in cached_by_hash]
    fresh_by_hash: dict[str, tuple[str, str | None]] = {}

    if missing_hashes:
        # 동시 요청(Cache Stampede)이 같은 문장을 중복 번역하지 않도록 진행 중인 키는 잠시 대기 후 재조회한다.
        wait_events: list[threading.Event] = []
        owned_keys: list[tuple[str, str]] = []
        with _in_flight_lock:
            for h in missing_hashes:
                key = (h, target_lang)
                ev = _in_flight.get(key)
                if ev is not None:
                    wait_events.append(ev)
                else:
                    _in_flight[key] = threading.Event()
                    owned_keys.append(key)

        try:
            if wait_events:
                wait_deadline = time.monotonic() + IN_FLIGHT_WAIT_SECONDS
                for ev in wait_events:
                    rem = wait_deadline - time.monotonic()
                    if rem > 0:
                        ev.wait(timeout=rem)
                re_rows = db.scalars(
                    select(TranslationCache).where(
                        TranslationCache.source_hash.in_(missing_hashes),
                        TranslationCache.target_lang == target_lang,
                    )
                ).all()
                for row in re_rows:
                    cached_by_hash[row.source_hash] = row
                missing_hashes = [h for h in missing_hashes if h not in cached_by_hash]

            if missing_hashes:
                # 실제 외부 API를 부를 때만 속도 제한과 일·월 전역 글자 수 상한을 원자적으로 차감한다.
                _check_rate_limit(limiter_key)
                missing_texts = [non_empty_hashes[h] for h in missing_hashes]
                char_count = sum(len(t) for t in missing_texts)
                allowed = usage_counter_service.consume_quotas(
                    db,
                    [
                        (
                            usage_counter_service.utc_day_key("translate"),
                            char_count,
                            usage_counter_service.translate_daily_char_limit(),
                        ),
                        (
                            usage_counter_service.utc_month_key("translate"),
                            char_count,
                            usage_counter_service.translate_monthly_char_limit(),
                        ),
                    ],
                )
                if not allowed:
                    db.rollback()
                    raise ServiceUnavailableError(
                        "오늘 번역 사용 한도를 초과했습니다. 내일 다시 시도해 주세요."
                    )
                db.commit()

                deadline = time.monotonic() + TOTAL_TRANSLATE_DEADLINE_SECONDS
                translated_pairs = _translate_via_providers(missing_texts, target_lang, deadline=deadline)

                for h, (translated, detected) in zip(missing_hashes, translated_pairs, strict=True):
                    fresh_by_hash[h] = (translated, detected)
                    # 동시 요청으로 같은 (hash, target_lang)이 먼저 저장됐어도 에러 없이 통과하도록 savepoint를 쓴다.
                    try:
                        with db.begin_nested():
                            db.add(
                                TranslationCache(
                                    source_hash=h,
                                    target_lang=target_lang,
                                    detected_source_lang=detected,
                                    translated_text=translated,
                                )
                            )
                            db.flush()
                    except IntegrityError:
                        pass
                _prune_cache_if_needed(db)
                db.commit()
        finally:
            with _in_flight_lock:
                for key in owned_keys:
                    ev = _in_flight.pop(key, None)
                    if ev is not None:
                        ev.set()

    results: list[TranslationResult] = []
    for text in texts:
        if not text:
            results.append(TranslationResult(text="", detected_source_lang=None, cached=True))
            continue
        h = _hash_text(text)
        if h in cached_by_hash:
            row = cached_by_hash[h]
            results.append(
                TranslationResult(
                    text=row.translated_text,
                    detected_source_lang=row.detected_source_lang,
                    cached=True,
                )
            )
        else:
            translated, detected = fresh_by_hash[h]
            results.append(
                TranslationResult(
                    text=translated,
                    detected_source_lang=detected,
                    cached=False,
                )
            )
    return results
