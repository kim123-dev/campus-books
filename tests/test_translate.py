"""실시간 번역(/translate/status, POST /translate) 및 프론트 연동 테스트."""

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.main import STATIC_DIR
from app.services import translate_service


@pytest.fixture(autouse=True)
def _reset_translate_limits() -> None:
    translate_service.reset_rate_limits()
    get_settings.cache_clear()
    yield
    translate_service.reset_rate_limits()
    get_settings.cache_clear()


def test_translate_uses_google_free_fallback_when_no_deepl_key(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("DEEPL_API_KEY", raising=False)
    get_settings.cache_clear()
    calls: list[dict] = []

    def fake_get(url: str, *, params: dict, timeout: float, **kwargs):
        calls.append({"url": url, "params": params})
        assert url == translate_service.GOOGLE_FREE_URL
        assert params["tl"] == "en"
        return httpx.Response(200, json=[[[f"[FREE]{params['q']}", params["q"]]], None, "ko"])

    monkeypatch.setattr(httpx, "get", fake_get)

    status_res = client.get("/translate/status")
    assert status_res.status_code == 200
    assert status_res.json() == {"enabled": True, "languages": ["ko", "en", "zh-CN"]}

    res = client.post("/translate", json={"texts": ["자료구조 팝니다"], "target_lang": "en"})
    assert res.status_code == 200
    assert res.json() == {
        "target_lang": "en",
        "translations": [{"text": "[FREE]자료구조 팝니다", "detected_source_lang": "KO", "cached": False}],
    }
    assert len(calls) == 1

    # 같은 문장은 DB 캐시에서 바로 반환되어 외부 호출 없음
    res2 = client.post("/translate", json={"texts": ["자료구조 팝니다"], "target_lang": "en"})
    assert res2.status_code == 200
    assert res2.json()["translations"][0]["cached"] is True
    assert len(calls) == 1


def test_translate_deepl_free_endpoint_and_db_cache(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("DEEPL_API_KEY", "test-key-1234:fx")
    get_settings.cache_clear()
    calls: list[dict] = []

    def fake_post(url: str, *, headers: dict, json: dict, timeout: float):
        calls.append({"url": url, "headers": headers, "json": json})
        assert url == translate_service.DEEPL_FREE_URL
        assert headers == {"Authorization": "DeepL-Auth-Key test-key-1234:fx"}
        return httpx.Response(
            200,
            json={
                "translations": [
                    {"detected_source_language": "KO", "text": f"[EN]{text}"}
                    for text in json["text"]
                ]
            },
        )

    monkeypatch.setattr(httpx, "post", fake_post)

    assert client.get("/translate/status").json()["enabled"] is True

    # 첫 요청: DeepL 호출 (cached=False)
    first = client.post(
        "/translate",
        json={"texts": ["자료구조 팝니다", "필기 거의 없어요"], "target_lang": "en"},
    )
    assert first.status_code == 200
    body1 = first.json()
    assert body1 == {
        "target_lang": "en",
        "translations": [
            {"text": "[EN]자료구조 팝니다", "detected_source_lang": "KO", "cached": False},
            {"text": "[EN]필기 거의 없어요", "detected_source_lang": "KO", "cached": False},
        ],
    }
    assert len(calls) == 1
    assert calls[0]["json"]["target_lang"] == "EN-US"

    # 두 번째 요청(같은 문장): DB 캐시 적중 → DeepL 재호출 없음(cached=True)
    second = client.post(
        "/translate",
        json={"texts": ["자료구조 팝니다", "새 문장"], "target_lang": "en"},
    )
    assert second.status_code == 200
    body2 = second.json()
    assert body2["translations"][0] == {"text": "[EN]자료구조 팝니다", "detected_source_lang": "KO", "cached": True}
    assert body2["translations"][1] == {"text": "[EN]새 문장", "detected_source_lang": "KO", "cached": False}
    assert len(calls) == 2
    # 캐시에 없던 "새 문장" 1건만 DeepL로 보냈는지 확인
    assert calls[1]["json"]["text"] == ["새 문장"]


def test_translate_deepl_pro_endpoint_and_zh_hans(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("DEEPL_API_KEY", "pro-key-without-fx")
    get_settings.cache_clear()

    def fake_post(url: str, *, headers: dict, json: dict, timeout: float):
        assert url == translate_service.DEEPL_PRO_URL
        assert json["target_lang"] == "ZH-HANS"
        return httpx.Response(
            200,
            json={"translations": [{"detected_source_language": "KO", "text": "出售数据结构教材"}]},
        )

    monkeypatch.setattr(httpx, "post", fake_post)
    res = client.post("/translate", json={"texts": ["자료구조 교재 팝니다"], "target_lang": "zh-CN"})
    assert res.status_code == 200
    assert res.json()["translations"][0]["text"] == "出售数据结构教材"


def test_translate_validation_and_rate_limit(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("DEEPL_API_KEY", "test-key:fx")
    get_settings.cache_clear()

    # 지원하지 않는 언어·빈 배열·글자 수 초과 → 422
    assert client.post("/translate", json={"texts": [], "target_lang": "en"}).status_code == 422
    assert client.post("/translate", json={"texts": ["hi"], "target_lang": "ja"}).status_code == 422
    assert client.post("/translate", json={"texts": ["a" * 2001], "target_lang": "en"}).status_code == 422

    # 속도 제한(캐시 미스 기준): 분당 한도 초과 시 429 + Retry-After
    monkeypatch.setattr(translate_service, "MINUTE_LIMIT", 2)
    monkeypatch.setattr(
        httpx,
        "post",
        lambda *a, **kw: httpx.Response(
            200, json={"translations": [{"detected_source_language": "KO", "text": "ok"}]}
        ),
    )
    assert client.post("/translate", json={"texts": ["문장1"], "target_lang": "en"}).status_code == 200
    assert client.post("/translate", json={"texts": ["문장2"], "target_lang": "en"}).status_code == 200
    blocked = client.post("/translate", json={"texts": ["문장3"], "target_lang": "en"})
    assert blocked.status_code == 429
    assert int(blocked.headers["Retry-After"]) >= 1

    # 이미 캐시된 문장은 속도 제한에 걸리지 않고 바로 응답
    cached_hit = client.post("/translate", json={"texts": ["문장1"], "target_lang": "en"})
    assert cached_hit.status_code == 200
    assert cached_hit.json()["translations"][0]["cached"] is True


def test_frontend_wires_auto_translation() -> None:
    index_js = (STATIC_DIR / "js" / "pages" / "index.js").read_text(encoding="utf-8")
    post_js = (STATIC_DIR / "js" / "pages" / "post.js").read_text(encoding="utf-8")
    chat_js = (STATIC_DIR / "js" / "pages" / "chat.js").read_text(encoding="utf-8")
    chat_html = (STATIC_DIR / "chat.html").read_text(encoding="utf-8")
    assert "autoTranslateElements(" in index_js
    assert "renderPostTranslateButton(" in post_js and "isAutoTranslateLang()" in post_js
    assert "setupChatTranslation()" in chat_js and "CHAT_AUTO_TRANSLATE_KEY" in chat_js
    assert 'id="chat-translate-toggle"' in chat_html


def test_translate_falls_back_when_deepl_and_google_fail(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("DEEPL_API_KEY", "bad-key:fx")
    get_settings.cache_clear()
    visited: list[str] = []

    def fake_post(url: str, **kwargs):
        visited.append(url)
        return httpx.Response(403, text="Forbidden")

    def fake_get(url: str, *, params: dict, timeout: float, **kwargs):
        visited.append(url)
        if url == translate_service.GOOGLE_FREE_URL:
            return httpx.Response(503, text="Blocked")
        assert url == translate_service.MYMEMORY_FREE_URL
        assert params["langpair"] == "ko|en"
        return httpx.Response(200, json={"responseData": {"translatedText": "Intro to Data Structures"}})

    monkeypatch.setattr(httpx, "post", fake_post)
    monkeypatch.setattr(httpx, "get", fake_get)

    res = client.post("/translate", json={"texts": ["자료구조 입문"], "target_lang": "en"})
    assert res.status_code == 200
    assert res.json()["translations"][0]["text"] == "Intro to Data Structures"
    assert visited == [
        translate_service.DEEPL_FREE_URL,
        translate_service.GOOGLE_FREE_URL,
        translate_service.GOOGLE_CHROME_URL,
        translate_service.MYMEMORY_FREE_URL,
    ]
