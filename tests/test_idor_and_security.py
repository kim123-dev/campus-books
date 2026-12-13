"""P1-A 보안 통합 테스트: OAuth PKCE 교환·재사용 차단, 정지 계정 OAuth 차단, 웹 CSRF 쿠키, HSTS, IDOR, 500 비노출."""

from __future__ import annotations

import secrets
from datetime import UTC, datetime, timedelta
from urllib.parse import parse_qs, urlparse

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import User
from app.services import oauth_service


@pytest.fixture
def oauth_enabled(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("GOOGLE_CLIENT_ID", "google-test-id")
    monkeypatch.setenv("GOOGLE_CLIENT_SECRET", "google-test-secret")
    get_settings.cache_clear()
    yield
    get_settings.cache_clear()


def test_oauth_app_pkce_code_exchange_one_time_and_verifier_check(
    client: TestClient, oauth_enabled, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def fake_google(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-pkce-1",
            email="pkce@gmail.com",
            email_verified=True,
            nickname="피케이유저",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_google)

    verifier = secrets.token_urlsafe(48)
    challenge = oauth_service.compute_s256_challenge(verifier)

    start = client.get(
        f"/auth/oauth/google/start?client=app&code_challenge={challenge}&code_challenge_method=S256",
        follow_redirects=False,
    )
    assert start.status_code == 302
    state = parse_qs(urlparse(start.headers["location"]).query)["state"][0]

    cb = client.get(f"/auth/oauth/google/callback?code=provider-code&state={state}", follow_redirects=False)
    assert cb.status_code == 302
    loc = urlparse(cb.headers["location"])
    assert loc.scheme == "campusbooks"
    assert loc.netloc == "oauth-callback"
    # 토큰이 딥링크에 직접 노출되지 않고 쿼리(?code=)로 1회용 코드만 전달돼야 한다.
    assert not loc.fragment
    exchange_code = parse_qs(loc.query)["code"][0]

    # 정상 PKCE verifier로 교환하면 토큰 쌍 발급
    ex = client.post(
        "/auth/oauth/exchange",
        json={"code": exchange_code, "code_verifier": verifier, "device_name": "Android"},
    )
    assert ex.status_code == 200
    pair = ex.json()
    assert pair["access_token"] and pair["refresh_token"]

    # 동일 코드 재사용은 401로 차단된다.
    reused = client.post(
        "/auth/oauth/exchange",
        json={"code": exchange_code, "code_verifier": verifier, "device_name": "Android"},
    )
    assert reused.status_code == 401

    # 잘못된 verifier는 코드를 소모시키며 401을 반환한다.
    cb2 = client.get(f"/auth/oauth/google/callback?code=provider-code&state={state}", follow_redirects=False)
    code2 = parse_qs(urlparse(cb2.headers["location"]).query)["code"][0]
    bad_ver = client.post(
        "/auth/oauth/exchange",
        json={"code": code2, "code_verifier": "x" * 64, "device_name": "Android"},
    )
    assert bad_ver.status_code == 401
    # 실패 후에는 올바른 verifier로 다시 시도해도 이미 소모되어 401이다.
    retry_after_bad = client.post(
        "/auth/oauth/exchange",
        json={"code": code2, "code_verifier": verifier, "device_name": "Android"},
    )
    assert retry_after_bad.status_code == 401


def test_oauth_web_state_cookie_mismatch_blocks_login_csrf(
    client: TestClient, oauth_enabled, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def fake_google(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-csrf-1",
            email="csrf@gmail.com",
            email_verified=True,
            nickname="공격자",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_google)
    # 피해자 브라우저가 /start를 호출해 자신의 nonce 쿠키를 받은 상태
    start = client.get("/auth/oauth/google/start", follow_redirects=False)
    assert start.status_code == 302
    assert "oauth_state_nonce" in start.cookies

    # 공격자가 자기 state를 피해자 브라우저 콜백에 끼워 넣으면 nonce 불일치로 차단된다.
    attacker_state = oauth_service.create_state("google", "/static/index.html", nonce="attacker-nonce")
    cb = client.get(
        f"/auth/oauth/google/callback?code=ok&state={attacker_state}",
        follow_redirects=False,
    )
    assert cb.status_code == 302
    assert "oauth_error=1" in cb.headers["location"]

    # 피해자 브라우저에 state 쿠키 자체가 없는 상태의 로그인 CSRF도 차단된다.
    client.cookies.clear()
    cb_no_cookie = client.get(
        f"/auth/oauth/google/callback?code=ok&state={attacker_state}",
        follow_redirects=False,
    )
    assert cb_no_cookie.status_code == 302
    assert "oauth_error=1" in cb_no_cookie.headers["location"]


def test_oauth_blocks_suspended_user(
    client: TestClient, oauth_enabled, db_session: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def fake_google(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-susp-1",
            email="susp@gmail.com",
            email_verified=True,
            nickname="정지유저",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_google)
    nonce = "test-susp-nonce"
    state = oauth_service.create_state("google", "/static/index.html", nonce=nonce)
    client.cookies.set("oauth_state_nonce", nonce)
    first = client.get(f"/auth/oauth/google/callback?code=ok&state={state}", follow_redirects=False)
    assert "oauth_token=" in first.headers["location"]

    # 계정을 정지 상태로 변경
    user = db_session.query(User).filter(User.email == "susp@gmail.com").one()
    user.suspended_until = datetime.now(UTC) + timedelta(days=7)
    db_session.commit()

    client.cookies.set("oauth_state_nonce", nonce)
    second = client.get(f"/auth/oauth/google/callback?code=ok&state={state}", follow_redirects=False)
    assert second.status_code == 302
    assert "oauth_error=suspended" in second.headers["location"]


def test_hsts_header_only_in_production_without_subdomains(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    # 개발 환경에서는 HSTS 미설정
    dev_res = client.get("/health")
    assert "strict-transport-security" not in dev_res.headers

    # 운영 환경에서는 max-age만 설정(includeSubDomains·preload 금지)
    monkeypatch.setenv("ENVIRONMENT", "production")
    monkeypatch.setenv("DATABASE_URL", "postgresql+psycopg://u:p@localhost:5432/campus")
    monkeypatch.setenv("EMAIL_HASH_KEY", "distinct-email-hash-key-with-32-bytes-minimum!!")
    get_settings.cache_clear()
    try:
        prod_res = client.get("/health")
        hsts = prod_res.headers.get("strict-transport-security", "")
        assert hsts == "max-age=31536000"
        assert "includesubdomains" not in hsts.lower()
        assert "preload" not in hsts.lower()
    finally:
        get_settings.cache_clear()


def test_idor_cross_user_access_blocked_across_core_resources(
    client: TestClient, auth_headers: dict[str, str], make_auth_headers, create_post
) -> None:
    seller_headers = auth_headers
    buyer_headers = make_auth_headers("buyer-idor@campus.ac.kr", "구매자IDOR")
    outsider_headers = make_auth_headers("outsider-idor@campus.ac.kr", "제3자IDOR")

    post = create_post(seller_headers, title="운영체제 원서", price=20000)
    post_id = post["id"]

    # 1) 제3자의 글 수정·삭제 차단(403)
    assert client.patch(f"/posts/{post_id}", json={"price": 1000}, headers=outsider_headers).status_code == 403
    assert client.delete(f"/posts/{post_id}", headers=outsider_headers).status_code == 403

    # 2) 대화방 생성 후 제3자의 대화방 조회·메시지 전송·가격 제안 응답 차단(403)
    conv = client.post(f"/posts/{post_id}/conversations", headers=buyer_headers).json()
    conv_id = conv["id"]
    assert client.get(f"/conversations/{conv_id}/messages", headers=outsider_headers).status_code == 403
    assert (
        client.post(f"/conversations/{conv_id}/messages", json={"content": "침입"}, headers=outsider_headers).status_code
        == 403
    )

    offer = client.post(f"/conversations/{conv_id}/offers", json={"offered_price": 15000}, headers=buyer_headers)
    assert offer.status_code == 201
    offer_id = offer.json()["id"]
    assert (
        client.post(
            f"/conversations/{conv_id}/offers/{offer_id}/respond",
            json={"action": "ACCEPT"},
            headers=outsider_headers,
        ).status_code
        == 403
    )
    # 구매자 본인이 판매자 전용 ACCEPT를 시도해도 403
    assert (
        client.post(
            f"/conversations/{conv_id}/offers/{offer_id}/respond",
            json={"action": "ACCEPT"},
            headers=buyer_headers,
        ).status_code
        == 403
    )

    # 3) 일반 사용자의 관리자 API 접근 차단(403)
    assert client.get("/admin/reports", headers=outsider_headers).status_code == 403
    assert client.get("/admin/users", headers=outsider_headers).status_code == 403
