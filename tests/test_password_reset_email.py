"""이메일 6자리 인증 코드(Brevo HTTP API) 기반 비밀번호 재설정 통합 테스트."""

from datetime import UTC, datetime, timedelta

import httpx
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import Settings, get_settings
from app.core.exceptions import EmailDeliveryError, EmailResetDisabledError
from app.models import AdminAction, PasswordResetEmailCode, PasswordResetNotice, SecurityQuestion, User, UserRole
from app.services import email_service
from tests.conftest import SECURITY_QUESTION

EMAIL = "student@campus.ac.kr"
PASSWORD = "password123"
NEW_PASSWORD = "newpassword456"
METHODS_URL = "/auth/password-reset/methods"
SEND_URL = "/auth/password-reset/email/send"
VERIFY_URL = "/auth/password-reset/email/verify"
RESET_URL = "/auth/password-reset"


def signup(client: TestClient, email: str = EMAIL, nickname: str = "책벌레") -> dict:
    body = {"email": email, "password": PASSWORD, "nickname": nickname, "security_question": SECURITY_QUESTION}
    response = client.post("/auth/signup", json=body)
    assert response.status_code == 201, response.text
    return response.json()


def login(client: TestClient, email: str = EMAIL, password: str = PASSWORD):
    return client.post("/auth/login", data={"username": email, "password": password})


@pytest.fixture
def enable_brevo(monkeypatch: pytest.MonkeyPatch):
    """테스트 동안 Brevo 설정을 활성화하고 발송된 (to_email, code) 목록을 수집한다."""
    sent: list[tuple[str, str]] = []
    monkeypatch.setenv("BREVO_API_KEY", "xkeysib-test-key")
    monkeypatch.setenv("MAIL_FROM", "noreply@campusbooks.test")
    monkeypatch.setenv("MAIL_FROM_NAME", "Campus Books")
    get_settings.cache_clear()

    def fake_send(to_email: str, code: str, expires_minutes: int = 10, settings: Settings | None = None) -> None:
        sent.append((to_email, code))

    monkeypatch.setattr(email_service, "send_password_reset_code", fake_send)
    yield sent
    get_settings.cache_clear()


# ---------- 활성화 여부 ----------


def test_methods_reports_email_disabled_by_default(client: TestClient, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("BREVO_API_KEY", raising=False)
    monkeypatch.delenv("MAIL_FROM", raising=False)
    get_settings.cache_clear()

    res = client.get(METHODS_URL)
    assert res.status_code == 200
    assert res.json() == {"email_code": False}

    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 400
    assert client.post(VERIFY_URL, json={"email": EMAIL, "code": "123456"}).status_code == 400
    get_settings.cache_clear()


def test_methods_reports_email_enabled_when_configured(client: TestClient, enable_brevo) -> None:
    res = client.get(METHODS_URL)
    assert res.status_code == 200
    assert res.json() == {"email_code": True}


# ---------- 정상 흐름 ----------


def test_full_email_code_password_reset_flow(client: TestClient, db_session: Session, enable_brevo) -> None:
    signup(client)
    old_token = login(client).json()["access_token"]

    send_res = client.post(SEND_URL, json={"email": "Student@Campus.AC.KR"})
    assert send_res.status_code == 200
    body = send_res.json()
    assert body["expires_in"] == 600
    assert body["cooldown_seconds"] == 60
    assert len(enable_brevo) == 1
    sent_email, code = enable_brevo[0]
    assert sent_email == EMAIL
    assert len(code) == 6 and code.isdigit()

    verify_res = client.post(VERIFY_URL, json={"email": EMAIL, "code": code})
    assert verify_res.status_code == 200
    reset_token = verify_res.json()["reset_token"]

    # 이미 사용한 코드는 다시 쓸 수 없다.
    assert client.post(VERIFY_URL, json={"email": EMAIL, "code": code}).status_code == 400

    # 새 비밀번호로 변경
    reset_res = client.post(RESET_URL, json={"reset_token": reset_token, "new_password": NEW_PASSWORD})
    assert reset_res.status_code == 204

    # 기존 토큰 무효화, 새 비밀번호 로그인 성공
    assert client.get("/users/me", headers={"Authorization": f"Bearer {old_token}"}).status_code == 401
    assert login(client, password=PASSWORD).status_code == 401
    assert login(client, password=NEW_PASSWORD).status_code == 200

    # 재설정 토큰 재사용 불가
    assert client.post(RESET_URL, json={"reset_token": reset_token, "new_password": "anotherpassword9"}).status_code == 400

    # 관리 기록(channel=email)과 다음 로그인 안내가 남는다.
    action = db_session.scalar(select(AdminAction).order_by(AdminAction.id.desc()))
    assert action is not None and action.detail == {"channel": "email"}
    notice = db_session.scalar(select(PasswordResetNotice).order_by(PasswordResetNotice.id.desc()))
    assert notice is not None


def test_email_reset_works_even_without_security_question(client: TestClient, db_session: Session, enable_brevo) -> None:
    """간편 로그인 등으로 본인 확인 질문이 없는 일반 계정에서도 이메일 코드로 비밀번호를 재설정할 수 있다."""
    user_data = signup(client)
    db_session.query(SecurityQuestion).filter(SecurityQuestion.user_id == user_data["id"]).delete()
    db_session.commit()

    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 200
    _, code = enable_brevo[0]
    token = client.post(VERIFY_URL, json={"email": EMAIL, "code": code}).json()["reset_token"]
    assert client.post(RESET_URL, json={"reset_token": token, "new_password": NEW_PASSWORD}).status_code == 204
    assert login(client, password=NEW_PASSWORD).status_code == 200


# ---------- 보안·오류·속도 제한 ----------


def test_nonexistent_and_admin_emails_do_not_send_or_leak(client: TestClient, db_session: Session, enable_brevo) -> None:
    # 없는 이메일도 200 동일 응답, 실제 발송 없음
    res_missing = client.post(SEND_URL, json={"email": "nobody@campus.ac.kr"})
    assert res_missing.status_code == 200
    assert enable_brevo == []

    # 관리자 계정도 200 동일 응답, 실제 발송 없음
    signup(client)
    user = db_session.scalar(select(User).where(User.email == EMAIL))
    user.role = UserRole.ADMIN
    db_session.commit()

    res_admin = client.post(SEND_URL, json={"email": EMAIL})
    assert res_admin.status_code == 200
    assert enable_brevo == []


def test_wrong_code_attempts_and_invalidation(client: TestClient, enable_brevo) -> None:
    signup(client)
    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 200
    _, real_code = enable_brevo[0]
    wrong_code = "000000" if real_code != "000000" else "999999"

    for remaining in (4, 3, 2, 1):
        res = client.post(VERIFY_URL, json={"email": EMAIL, "code": wrong_code})
        assert res.status_code == 400
        assert f"남은 시도 {remaining}번" in res.json()["detail"]

    # 5번째 실패로 코드 무효화
    fifth = client.post(VERIFY_URL, json={"email": EMAIL, "code": wrong_code})
    assert fifth.status_code == 400
    assert "5번 틀려" in fifth.json()["detail"]

    # 이후 맞는 코드를 넣어도 이미 무효화되어 실패
    assert client.post(VERIFY_URL, json={"email": EMAIL, "code": real_code}).status_code == 400


def test_expired_code_is_rejected(client: TestClient, db_session: Session, enable_brevo) -> None:
    signup(client)
    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 200
    _, code = enable_brevo[0]

    row = db_session.scalar(select(PasswordResetEmailCode).order_by(PasswordResetEmailCode.id.desc()))
    row.expires_at = datetime.now(UTC) - timedelta(seconds=1)
    db_session.commit()

    assert client.post(VERIFY_URL, json={"email": EMAIL, "code": code}).status_code == 400


def test_send_cooldown_and_daily_limit(client: TestClient, db_session: Session, enable_brevo) -> None:
    signup(client)
    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 200

    # 60초 쿨다운 내 재요청 → 429 + Retry-After
    too_soon = client.post(SEND_URL, json={"email": EMAIL})
    assert too_soon.status_code == 429
    assert int(too_soon.headers["Retry-After"]) >= 1

    # 5회 발송 기록을 2분 이상 전으로 밀어 쿨다운을 통과시킨 뒤 6번째 요청 → 24시간 한도 429
    rows = db_session.scalars(select(PasswordResetEmailCode)).all()
    for i in range(4):
        db_session.add(
            PasswordResetEmailCode(
                email_hash=rows[0].email_hash,
                code_hash="dummy",
                expires_at=datetime.now(UTC) + timedelta(minutes=10),
                created_at=datetime.now(UTC) - timedelta(minutes=10 + i),
            )
        )
    rows[0].created_at = datetime.now(UTC) - timedelta(minutes=5)
    db_session.commit()

    daily_limit = client.post(SEND_URL, json={"email": EMAIL})
    assert daily_limit.status_code == 429
    assert "한도" in daily_limit.json()["detail"]


def test_brevo_delivery_failure_returns_503_without_consuming_cooldown(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, enable_brevo
) -> None:
    signup(client)

    def fail_send(*args, **kwargs) -> None:
        raise EmailDeliveryError()

    monkeypatch.setattr(email_service, "send_password_reset_code", fail_send)
    res = client.post(SEND_URL, json={"email": EMAIL})
    assert res.status_code == 503

    # 실패 시 커밋하지 않으므로 쿨다운에 걸리지 않고 바로 재시도 가능
    monkeypatch.setattr(email_service, "send_password_reset_code", lambda to, code, **kw: enable_brevo.append((to, code)))
    assert client.post(SEND_URL, json={"email": EMAIL}).status_code == 200


# ---------- Brevo HTTP 클라이언트 단위 테스트 ----------


def test_email_service_brevo_http_call(monkeypatch: pytest.MonkeyPatch) -> None:
    captured: dict = {}

    def fake_post(url: str, *, headers: dict, json: dict, timeout: float):
        captured["url"] = url
        captured["headers"] = headers
        captured["json"] = json
        captured["timeout"] = timeout
        return httpx.Response(201, json={"messageId": "<msg@brevo>"})

    monkeypatch.setattr(httpx, "post", fake_post)
    cfg = Settings(SECRET_KEY="test-secret", BREVO_API_KEY="api-key-123", MAIL_FROM="from@example.com")
    email_service.send_password_reset_code("to@example.com", "654321", expires_minutes=10, settings=cfg)

    assert captured["url"] == email_service.BREVO_SEND_URL
    assert captured["headers"]["api-key"] == "api-key-123"
    assert captured["json"]["sender"]["email"] == "from@example.com"
    assert captured["json"]["to"] == [{"email": "to@example.com"}]
    assert "654321" in captured["json"]["textContent"]


def test_email_service_raises_on_unconfigured_or_error(monkeypatch: pytest.MonkeyPatch) -> None:
    unconfigured = Settings(SECRET_KEY="test-secret", BREVO_API_KEY="", MAIL_FROM="")
    with pytest.raises(EmailResetDisabledError):
        email_service.send_password_reset_code("to@example.com", "123456", settings=unconfigured)

    cfg = Settings(SECRET_KEY="test-secret", BREVO_API_KEY="key", MAIL_FROM="from@example.com")
    monkeypatch.setattr(httpx, "post", lambda *a, **kw: httpx.Response(500, text="error"))
    with pytest.raises(EmailDeliveryError):
        email_service.send_password_reset_code("to@example.com", "123456", settings=cfg)
