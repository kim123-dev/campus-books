"""외부 API 비용·스레드 보호(P0-C) 테스트: 원자적 사용량 카운터, 번역·이메일·ISBN 한도 및 캐시."""

from __future__ import annotations

import time
from concurrent.futures import ThreadPoolExecutor

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.core.exceptions import BookNotFoundError, ServiceUnavailableError, TooManyRequestsError
from app.services import (
    campus_verification_service,
    email_service,
    isbn_service,
    password_reset_service,
    translate_service,
    usage_counter_service,
)


def test_usage_counter_atomic_limit_and_rollback(db_session: Session) -> None:
    key = "test:day:2026-12-07"
    assert usage_counter_service.consume_quota(db_session, key, delta=60, limit=100) is True
    assert usage_counter_service.consume_quota(db_session, key, delta=40, limit=100) is True
    # 100에 도달했으므로 1이라도 추가되면 거절된다.
    assert usage_counter_service.consume_quota(db_session, key, delta=1, limit=100) is False

    # 다중 카운터 중 하나라도 초과하면 앞선 카운터도 함께 롤백돼야 한다.
    day_k = "multi:day:2026-12-07"
    mon_k = "multi:month:2026-12"
    assert usage_counter_service.consume_quotas(db_session, [(day_k, 10, 50), (mon_k, 10, 15)]) is True
    assert usage_counter_service.consume_quotas(db_session, [(day_k, 10, 50), (mon_k, 10, 15)]) is False
    # 실패한 호출이 day_k를 소모하지 않았으므로 남은 40을 전부 쓸 수 있다.
    assert usage_counter_service.consume_quota(db_session, day_k, delta=40, limit=50) is True


def test_usage_counter_concurrent_threads_never_exceed_limit(tmp_path) -> None:
    from sqlalchemy import create_engine
    from sqlalchemy.orm import sessionmaker

    from app.core.database import Base

    engine = create_engine(f"sqlite:///{tmp_path / 'counter.db'}", connect_args={"check_same_thread": False, "timeout": 30})
    LocalSession = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    Base.metadata.create_all(bind=engine)
    try:
        key = "concurrent:day:2026-12-07"
        limit = 5

        def worker() -> bool:
            s = LocalSession()
            try:
                ok = usage_counter_service.consume_quota(s, key, delta=1, limit=limit)
                s.commit()
                return ok
            finally:
                s.close()

        with ThreadPoolExecutor(max_workers=8) as pool:
            results = list(pool.map(lambda _: worker(), range(12)))
        assert sum(results) == limit
    finally:
        engine.dispose()


def test_translate_daily_quota_exceeded_returns_503_with_message(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TRANSLATE_DAILY_CHAR_LIMIT", "10")
    monkeypatch.setattr(translate_service, "has_deepl_key", lambda: False)
    monkeypatch.setattr(
        translate_service,
        "_call_google_free",
        lambda texts, lang, deadline=None: [(f"EN:{t}", "KO") for t in texts],
    )

    res1 = client.post("/translate", json={"texts": ["123456"], "target_lang": "en"})
    assert res1.status_code == 200

    res2 = client.post("/translate", json={"texts": ["abcdef"], "target_lang": "en"})
    assert res2.status_code == 503
    assert "한도" in res2.json()["detail"]


def test_translate_anon_ip_has_stricter_minute_limit(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(translate_service, "ANON_MINUTE_LIMIT", 2)
    monkeypatch.setattr(translate_service, "has_deepl_key", lambda: False)
    monkeypatch.setattr(
        translate_service,
        "_call_google_free",
        lambda texts, lang, deadline=None: [(f"EN:{t}", "KO") for t in texts],
    )

    assert client.post("/translate", json={"texts": ["첫번째"], "target_lang": "en"}).status_code == 200
    assert client.post("/translate", json={"texts": ["두번째"], "target_lang": "en"}).status_code == 200
    assert client.post("/translate", json={"texts": ["세번째"], "target_lang": "en"}).status_code == 429


def test_translate_google_free_respects_total_deadline(monkeypatch: pytest.MonkeyPatch) -> None:
    with pytest.raises(ServiceUnavailableError):
        translate_service._call_google_free(["안녕"], "en", deadline=time.monotonic() - 1.0)


def test_isbn_cache_positive_and_negative_and_rate_limit(
    db_session: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    calls = {"kakao": 0}

    def fake_kakao(isbn: str, deadline=None):
        calls["kakao"] += 1
        if isbn == "9788966262281":
            return isbn_service.IsbnBook(isbn=isbn, title="자료구조", authors="홍길동", publisher="캠퍼스")
        return None

    monkeypatch.setattr(isbn_service, "_query_kakao_books", fake_kakao)
    monkeypatch.setattr(isbn_service, "_query_google_books", lambda isbn, deadline=None: None)
    monkeypatch.setattr(isbn_service, "_query_open_library", lambda isbn, deadline=None: None)

    # 1) 첫 조회는 외부 호출 후 DB 캐시에 저장되고, 두 번째 조회는 캐시 적중으로 외부 호출 0회
    b1 = isbn_service.lookup_isbn("9788966262281", db=db_session, limiter_key="user:1")
    b2 = isbn_service.lookup_isbn("9788966262281", db=db_session, limiter_key="user:1")
    assert b1.title == "자료구조" and b2.title == "자료구조"
    assert calls["kakao"] == 1

    # 2) 미조회(404)도 negative cache에 저장되어 반복 호출을 막는다.
    with pytest.raises(BookNotFoundError):
        isbn_service.lookup_isbn("9780000000002", db=db_session, limiter_key="user:1")
    with pytest.raises(BookNotFoundError):
        isbn_service.lookup_isbn("9780000000002", db=db_session, limiter_key="user:1")
    assert calls["kakao"] == 2

    # 3) 캐시 미스가 속도 제한을 넘으면 429
    monkeypatch.setattr(isbn_service, "ISBN_MINUTE_LIMIT", 2)
    with pytest.raises(TooManyRequestsError):
        isbn_service.lookup_isbn("9780000000003", db=db_session, limiter_key="user:1")


def test_email_global_daily_cap_blocks_password_reset_and_campus_send(
    client: TestClient, auth_headers: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("EMAIL_DAILY_SEND_LIMIT", "1")
    monkeypatch.setattr(email_service, "is_email_configured", lambda settings=None: True)
    sent: list[str] = []
    monkeypatch.setattr(
        email_service,
        "send_campus_verification_code",
        lambda to_email, code, expires_minutes=10, settings=None: sent.append(to_email),
    )
    monkeypatch.setattr(
        email_service,
        "send_password_reset_code",
        lambda to_email, code, expires_minutes=10, settings=None: sent.append(to_email),
    )

    # 첫 발송(캠퍼스 인증)은 1/1로 성공
    res1 = client.post(
        "/users/me/campus-verification/send",
        json={"campus_email": "student@snu.ac.kr"},
        headers=auth_headers,
    )
    assert res1.status_code == 200
    assert len(sent) == 1

    # 두 번째 발송(비밀번호 재설정)은 일일 상한(1) 초과로 503 + 안내 문구
    res2 = client.post(
        "/auth/password-reset/email/send",
        json={"email": "seller@campus.ac.kr"},
    )
    assert res2.status_code == 503
    assert "한도" in res2.json()["detail"]
    assert len(sent) == 1


def test_password_reset_email_per_address_hourly_limit(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(email_service, "is_email_configured", lambda settings=None: True)
    monkeypatch.setattr(password_reset_service, "EMAIL_SEND_ADDR_HOUR_LIMIT", 2)
    monkeypatch.setattr(password_reset_service, "EMAIL_CODE_COOLDOWN", password_reset_service.timedelta(seconds=0))

    # 없는 이메일도 동일하게 수신 주소별 한도가 적용된다(가입 여부 비노출).
    assert client.post("/auth/password-reset/email/send", json={"email": "nobody@campus.ac.kr"}).status_code == 200
    assert client.post("/auth/password-reset/email/send", json={"email": "nobody@campus.ac.kr"}).status_code == 200
    res3 = client.post("/auth/password-reset/email/send", json={"email": "nobody@campus.ac.kr"})
    assert res3.status_code == 429
