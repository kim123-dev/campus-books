"""대학 이메일(.ac.kr / .edu) 6자리 인증 및 재학생 인증 배지 통합 테스트."""

from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import Settings, get_settings
from app.models import CampusEmailVerification
from app.services import email_service

SEND_URL = "/users/me/campus-verification/send"
VERIFY_URL = "/users/me/campus-verification/verify"


@pytest.fixture
def enable_campus_email(monkeypatch: pytest.MonkeyPatch):
    sent: list[tuple[str, str]] = []
    monkeypatch.setenv("BREVO_API_KEY", "xkeysib-campus-test")
    monkeypatch.setenv("MAIL_FROM", "noreply@campusbooks.test")
    get_settings.cache_clear()

    def fake_send(to_email: str, code: str, expires_minutes: int = 10, settings: Settings | None = None) -> None:
        sent.append((to_email, code))

    monkeypatch.setattr(email_service, "send_campus_verification_code", fake_send)
    yield sent
    get_settings.cache_clear()


def test_campus_verification_happy_path_and_badges(
    client: TestClient,
    auth_headers: dict[str, str],
    create_post,
    enable_campus_email,
) -> None:
    me_before = client.get("/users/me", headers=auth_headers).json()
    assert me_before["campus_verified"] is False
    assert me_before["campus_domain"] is None
    assert me_before["campus_verification_enabled"] is True

    post = create_post(auth_headers, title="데이터베이스 시스템")
    assert client.get(f"/posts/{post['id']}").json()["seller_campus_verified"] is False
    assert client.get(f"/users/{me_before['id']}/profile").json()["campus_verified"] is False

    # 일반 이메일(gmail)은 400 거절
    assert client.post(SEND_URL, json={"campus_email": "student@gmail.com"}, headers=auth_headers).status_code == 400

    # .ac.kr 이메일 발송 성공
    send_res = client.post(SEND_URL, json={"campus_email": "Kim@Ulsan.AC.KR"}, headers=auth_headers)
    assert send_res.status_code == 200
    assert len(enable_campus_email) == 1
    to_email, code = enable_campus_email[0]
    assert to_email == "kim@ulsan.ac.kr"
    assert len(code) == 6 and code.isdigit()

    # 코드 확인 → 인증 완료
    verify_res = client.post(VERIFY_URL, json={"code": code}, headers=auth_headers)
    assert verify_res.status_code == 200
    assert verify_res.json()["verified"] is True
    assert verify_res.json()["domain"] == "ulsan.ac.kr"

    # 내 정보·글 상세·공개 프로필 모두 재학생 인증 배지 활성화
    me_after = client.get("/users/me", headers=auth_headers).json()
    assert me_after["campus_verified"] is True
    assert me_after["campus_domain"] == "ulsan.ac.kr"
    assert client.get(f"/posts/{post['id']}").json()["seller_campus_verified"] is True
    assert client.get(f"/users/{me_before['id']}/profile").json()["campus_verified"] is True

    # 이미 인증한 계정은 재요청 불가(409)
    assert client.post(SEND_URL, json={"campus_email": "other@snu.ac.kr"}, headers=auth_headers).status_code == 409


def test_duplicate_campus_email_and_cooldown_and_wrong_code(
    client: TestClient,
    db_session: Session,
    auth_headers: dict[str, str],
    make_auth_headers,
    enable_campus_email,
) -> None:
    # 1) 발송 후 60초 쿨다운 확인
    assert client.post(SEND_URL, json={"campus_email": "dup@snu.ac.kr"}, headers=auth_headers).status_code == 200
    too_soon = client.post(SEND_URL, json={"campus_email": "dup@snu.ac.kr"}, headers=auth_headers)
    assert too_soon.status_code == 429

    # 2) 틀린 코드 1회 후 맞는 코드로 인증 성공
    _, real_code = enable_campus_email[0]
    wrong = "000000" if real_code != "000000" else "999999"
    bad = client.post(VERIFY_URL, json={"code": wrong}, headers=auth_headers)
    assert bad.status_code == 400
    assert "남은 시도 4번" in bad.json()["detail"]

    assert client.post(VERIFY_URL, json={"code": real_code}, headers=auth_headers).status_code == 200

    # 3) 다른 계정이 같은 대학 이메일로 인증 시도 → 409
    other_headers = make_auth_headers("other2@campus.ac.kr", "다른학생2")
    dup_res = client.post(SEND_URL, json={"campus_email": "dup@snu.ac.kr"}, headers=other_headers)
    assert dup_res.status_code == 409

    # 4) 만료된 코드는 400
    assert client.post(SEND_URL, json={"campus_email": "fresh@mit.edu"}, headers=other_headers).status_code == 200
    _, fresh_code = enable_campus_email[-1]
    row = db_session.scalar(select(CampusEmailVerification).order_by(CampusEmailVerification.id.desc()))
    row.expires_at = datetime.now(UTC) - timedelta(seconds=1)
    db_session.commit()
    assert client.post(VERIFY_URL, json={"code": fresh_code}, headers=other_headers).status_code == 400
