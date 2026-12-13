"""카카오·구글 통합 OAuth 2.0 로그인 테스트."""

from urllib.parse import parse_qs, urlparse

import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.services import email_ban_service, oauth_service


@pytest.fixture
def oauth_enabled(monkeypatch):
    monkeypatch.setenv("GOOGLE_CLIENT_ID", "google-test-id")
    monkeypatch.setenv("GOOGLE_CLIENT_SECRET", "google-test-secret")
    monkeypatch.setenv("KAKAO_CLIENT_ID", "kakao-test-id")
    monkeypatch.setenv("KAKAO_CLIENT_SECRET", "kakao-test-secret")
    get_settings.cache_clear()
    yield
    get_settings.cache_clear()


def test_providers_empty_when_unconfigured(client: TestClient) -> None:
    res = client.get("/auth/oauth/providers")
    assert res.status_code == 200
    assert res.json() == {"providers": []}
    assert client.get("/auth/oauth/google/start", follow_redirects=False).status_code == 404
    assert client.get("/auth/oauth/kakao/start", follow_redirects=False).status_code == 404


def test_providers_and_start_redirect_when_configured(client: TestClient, oauth_enabled) -> None:
    res = client.get("/auth/oauth/providers")
    assert res.status_code == 200
    assert res.json() == {"providers": ["kakao", "google"]}

    g_start = client.get(
        "/auth/oauth/google/start?next=/static/me.html",
        headers={"Host": "campus-books.example", "X-Forwarded-Proto": "https"},
        follow_redirects=False,
    )
    assert g_start.status_code == 302
    g_loc = urlparse(g_start.headers["location"])
    assert g_loc.netloc == "accounts.google.com"
    g_qs = parse_qs(g_loc.query)
    assert g_qs["redirect_uri"] == ["https://campus-books.example/auth/oauth/google/callback"]
    assert oauth_service.verify_state(g_qs["state"][0], "google") == "/static/me.html"

    k_start = client.get(
        "/auth/oauth/kakao/start?next=https://evil.example",
        headers={"Host": "campus-books.example", "X-Forwarded-Proto": "https"},
        follow_redirects=False,
    )
    assert k_start.status_code == 302
    k_loc = urlparse(k_start.headers["location"])
    assert k_loc.netloc == "kauth.kakao.com"
    k_qs = parse_qs(k_loc.query)
    assert k_qs["redirect_uri"] == ["https://campus-books.example/auth/oauth/kakao/callback"]
    # 오픈 리다이렉트는 기본 홈으로 교정된다.
    assert oauth_service.verify_state(k_qs["state"][0], "kakao") == "/static/index.html"


def test_google_callback_creates_user_and_reuses_on_return(
    client: TestClient, oauth_enabled, monkeypatch
) -> None:
    async def fake_exchange(provider: str, code: str, redirect_uri: str, settings=None):
        assert provider == "google" and code == "good-code"
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-1001",
            email="student@gmail.com",
            email_verified=True,
            nickname="구글학생",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_exchange)
    nonce = "test-google-nonce-1"
    state = oauth_service.create_state("google", "/static/post.html?id=5", nonce=nonce)
    client.cookies.set("oauth_state_nonce", nonce)
    res = client.get(f"/auth/oauth/google/callback?code=good-code&state={state}", follow_redirects=False)
    assert res.status_code == 302
    loc = urlparse(res.headers["location"])
    assert loc.path == "/static/login.html"
    frag = parse_qs(loc.fragment)
    token = frag["oauth_token"][0]
    assert frag["next"] == ["/static/post.html?id=5"]

    me = client.get("/users/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200
    first_id = me.json()["id"]
    assert me.json()["nickname"] == "구글학생"

    # 재로그인 시 같은 계정을 재사용한다.
    nonce2 = "test-google-nonce-2"
    state2 = oauth_service.create_state("google", "/static/index.html", nonce=nonce2)
    client.cookies.set("oauth_state_nonce", nonce2)
    res2 = client.get(f"/auth/oauth/google/callback?code=good-code&state={state2}", follow_redirects=False)
    token2 = parse_qs(urlparse(res2.headers["location"]).fragment)["oauth_token"][0]
    assert client.get("/users/me", headers={"Authorization": f"Bearer {token2}"}).json()["id"] == first_id


def test_kakao_callback_without_email_uses_internal_fallback(
    client: TestClient, oauth_enabled, monkeypatch
) -> None:
    async def fake_exchange(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="kakao",
            provider_user_id="987654321",
            email=None,
            email_verified=False,
            nickname="카카오유저",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_exchange)
    nonce = "test-kakao-nonce-1"
    state = oauth_service.create_state("kakao", "/static/index.html", nonce=nonce)
    client.cookies.set("oauth_state_nonce", nonce)
    res = client.get(f"/auth/oauth/kakao/callback?code=k-code&state={state}", follow_redirects=False)
    assert res.status_code == 302
    token = parse_qs(urlparse(res.headers["location"]).fragment)["oauth_token"][0]
    me = client.get("/users/me", headers={"Authorization": f"Bearer {token}"}).json()
    assert me["nickname"] == "카카오유저"
    assert me["email"] == "kakao_987654321@oauth.campus-books.local"


def test_oauth_callback_rejects_tampered_state_and_banned_email(
    client: TestClient, oauth_enabled, db_session, monkeypatch
) -> None:
    bad = client.get("/auth/oauth/google/callback?code=x&state=tampered", follow_redirects=False)
    assert bad.status_code == 302
    assert "oauth_error=1" in bad.headers["location"]

    from app.models import BannedEmail

    db_session.add(BannedEmail(email_hash=email_ban_service.hash_email("banned@gmail.com"), reason="test"))
    db_session.commit()

    async def fake_banned(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-banned",
            email="banned@gmail.com",
            email_verified=True,
            nickname="차단유저",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_banned)
    nonce = "test-banned-nonce"
    state = oauth_service.create_state("google", "/static/index.html", nonce=nonce)
    client.cookies.set("oauth_state_nonce", nonce)
    res = client.get(f"/auth/oauth/google/callback?code=x&state={state}", follow_redirects=False)
    assert res.status_code == 302
    assert "oauth_error=banned" in res.headers["location"]


def test_admin_linked_to_google_blocks_password_login(
    client: TestClient, oauth_enabled, db_session, monkeypatch
) -> None:
    from app.models import User, UserRole
    from app.core.security import hash_password

    admin = User(email="admin@gmail.com", password_hash=hash_password("AdminPass123!"), nickname="관리자님", role=UserRole.ADMIN)
    db_session.add(admin)
    db_session.commit()

    # Google OAuth 연결 전에는 비밀번호 로그인 가능
    assert client.post("/auth/login", data={"username": "admin@gmail.com", "password": "AdminPass123!"}).status_code == 200

    # Google OAuth로 로그인하면 기존 관리자 계정에 연결된다.
    async def fake_google(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-admin-1",
            email="admin@gmail.com",
            email_verified=True,
            nickname="관리자님",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_google)
    nonce = "test-admin-nonce"
    state = oauth_service.create_state("google", "/static/admin-dashboard.html", nonce=nonce)
    client.cookies.set("oauth_state_nonce", nonce)
    res = client.get(f"/auth/oauth/google/callback?code=ok&state={state}", follow_redirects=False)
    assert res.status_code == 302
    token = parse_qs(urlparse(res.headers["location"]).fragment)["oauth_token"][0]
    assert client.get("/users/me", headers={"Authorization": f"Bearer {token}"}).json()["role"] == "ADMIN"

    # Google OAuth가 연결된 이후에는 비밀번호 로그인이 차단(401)된다.
    assert client.post("/auth/login", data={"username": "admin@gmail.com", "password": "AdminPass123!"}).status_code == 401


def test_oauth_app_client_redirects_with_token_pair(client: TestClient, oauth_enabled, monkeypatch) -> None:
    async def fake_google(provider: str, code: str, redirect_uri: str, settings=None):
        return oauth_service.OAuthProfile(
            provider="google",
            provider_user_id="g-app-77",
            email="appuser@gmail.com",
            email_verified=True,
            nickname="앱유저",
        )

    monkeypatch.setattr(oauth_service, "exchange_code_for_profile", fake_google)
    start = client.get(
        "/auth/oauth/google/start?client=app",
        headers={"Host": "campus-books.example", "X-Forwarded-Proto": "https"},
        follow_redirects=False,
    )
    assert start.status_code == 302
    state = parse_qs(urlparse(start.headers["location"]).query)["state"][0]
    assert oauth_service.verify_state_detail(state, "google") == ("/static/index.html", "app")

    cb = client.get(f"/auth/oauth/google/callback?code=app-ok&state={state}", follow_redirects=False)
    assert cb.status_code == 302
    loc = urlparse(cb.headers["location"])
    assert loc.scheme == "campusbooks"
    assert loc.netloc == "oauth-callback"
    frag = parse_qs(loc.fragment)
    access = frag["access_token"][0]
    refresh = frag["refresh_token"][0]
    assert client.get("/users/me", headers={"Authorization": f"Bearer {access}"}).json()["nickname"] == "앱유저"
    refreshed = client.post("/auth/refresh", json={"refresh_token": refresh})
    assert refreshed.status_code == 200
