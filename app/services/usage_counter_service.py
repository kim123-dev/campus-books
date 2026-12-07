"""PostgreSQL·SQLite 양쪽에서 동일하게 동작하는 원자적 DB 사용량 카운터 서비스.

단순 SELECT 후 UPDATE는 동시 요청에서 한도를 초과할 수 있으므로,
행 생성(IntegrityError 무시) 뒤 조건부 UPDATE(`count + delta <= limit`)의 rowcount로 원자적으로 판정한다.
모든 한도는 코드 기본값을 두고, 환경변수가 설정된 경우에만 선택적으로 덮어쓴다.
"""

from __future__ import annotations

import os
from datetime import datetime, timezone

from sqlalchemy import update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models.api_usage_counter import ApiUsageCounter

DEFAULT_TRANSLATE_DAILY_CHAR_LIMIT = 50_000
DEFAULT_TRANSLATE_MONTHLY_CHAR_LIMIT = 450_000
DEFAULT_EMAIL_DAILY_SEND_LIMIT = 250


def read_positive_int_env(name: str, default: int) -> int:
    """선택적 환경변수를 양의 정수로 읽는다. 없거나 잘못된 값이면 안전한 기본값을 쓴다."""
    raw = (os.getenv(name) or "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
        return value if value > 0 else default
    except ValueError:
        return default


def translate_daily_char_limit() -> int:
    return read_positive_int_env("TRANSLATE_DAILY_CHAR_LIMIT", DEFAULT_TRANSLATE_DAILY_CHAR_LIMIT)


def translate_monthly_char_limit() -> int:
    return read_positive_int_env("TRANSLATE_MONTHLY_CHAR_LIMIT", DEFAULT_TRANSLATE_MONTHLY_CHAR_LIMIT)


def email_daily_send_limit() -> int:
    return read_positive_int_env("EMAIL_DAILY_SEND_LIMIT", DEFAULT_EMAIL_DAILY_SEND_LIMIT)


def utc_day_key(prefix: str, now: datetime | None = None) -> str:
    dt = now or datetime.now(timezone.utc)
    return f"{prefix}:day:{dt.strftime('%Y-%m-%d')}"


def utc_month_key(prefix: str, now: datetime | None = None) -> str:
    dt = now or datetime.now(timezone.utc)
    return f"{prefix}:month:{dt.strftime('%Y-%m')}"


def _ensure_row(db: Session, counter_key: str) -> None:
    """카운터 행이 없으면 0으로 생성한다. 동시 생성 충돌은 savepoint로 안전하게 무시한다."""
    if db.get(ApiUsageCounter, counter_key) is not None:
        return
    try:
        with db.begin_nested():
            db.add(ApiUsageCounter(counter_key=counter_key, count=0))
            db.flush()
    except IntegrityError:
        pass


def consume_quota(db: Session, counter_key: str, *, delta: int, limit: int) -> bool:
    """단일 카운터에서 delta만큼 원자적으로 차감한다. 한도 초과 시 False를 돌려준다."""
    if delta <= 0:
        return True
    _ensure_row(db, counter_key)
    result = db.execute(
        update(ApiUsageCounter)
        .where(
            ApiUsageCounter.counter_key == counter_key,
            ApiUsageCounter.count + delta <= limit,
        )
        .values(count=ApiUsageCounter.count + delta)
    )
    return (result.rowcount or 0) == 1


def consume_quotas(db: Session, checks: list[tuple[str, int, int]]) -> bool:
    """여러 카운터(예: 일일 + 월간)를 한 번에 검증·차감한다. 하나라도 초과하면 모두 되돌린다."""
    for counter_key, _, _ in checks:
        _ensure_row(db, counter_key)

    sp = db.begin_nested()
    try:
        for counter_key, delta, limit in checks:
            if delta <= 0:
                continue
            result = db.execute(
                update(ApiUsageCounter)
                .where(
                    ApiUsageCounter.counter_key == counter_key,
                    ApiUsageCounter.count + delta <= limit,
                )
                .values(count=ApiUsageCounter.count + delta)
            )
            if (result.rowcount or 0) != 1:
                sp.rollback()
                return False
        sp.commit()
        return True
    except Exception:
        sp.rollback()
        raise
