"""카카오·구글 통합 OAuth 2.0 로그인 서비스.

- 환경 변수가 설정된 제공자만 활성화한다(GOOGLE_CLIENT_ID+SECRET / KAKAO_CLIENT_ID).
- state는 SECRET_KEY로 서명한 단기 JWT(10분)를 사용해 서버 메모리 없이 CSRF를 막는다.
- 기존 users 테이블 구조는 변경하지 않고 oauth_accounts 새 테이블로 연결한다.
"""

from __future__ import annotations

import re
import secrets
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from urllib.parse import urlencode

import httpx
import jwt
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.core.config import Settings, get_settings
from app.core.exceptions import BannedEmailError
from app.core.security import ALGORITHM, create_access_token, hash_password
from app.models import OAuthAccount, User, UserRole
from app.services import email_ban_service

STATE_EXPIRE_MINUTES = 10
OAUTH_PROVIDERS = ("kakao", "google")
_NICKNAME_CLEAN = re.compile(r"\s+")


@dataclass(frozen=True)
class OAuthProfile:
    provider: str
    provider_user_id: str
    email: str | None
    email_verified: bool
    nickname: str | None


def enabled_providers(settings: Settings | None = None) -> list[str]:
    """환경 변수가 설정된 OAuth 제공자 목록(표시 순서: kakao, google)."""
    cfg = settings or get_settings()
    result: list[str] = []
    if cfg.KAKAO_CLIENT_ID:
        result.append("kakao")
    if cfg.GOOGLE_CLIENT_ID and cfg.GOOGLE_CLIENT_SECRET:
        result.append("google")
    return result


def is_provider_enabled(provider: str, settings: Settings | None = None) -> bool:
    return provider in enabled_providers(settings)


def safe_next_path(raw: str | None) -> str:
    """로그인 뒤 돌아갈 경로를 우리 사이트의 /static/ 경로로 제한한다(오픈 리다이렉트 방지)."""
    if not raw or not raw.startswith("/static/") or "\\" in raw or raw.startswith("//"):
        return "/static/index.html"
    if raw.startswith(("/static/login.html", "/static/signup.html", "/static/reset-password.html")):
        return "/static/index.html"
    return raw


def create_state(provider: str, next_path: str, *, client: str = "web") -> str:
    settings = get_settings()
    payload = {
        "type": "oauth_state",
        "provider": provider,
        "next": safe_next_path(next_path),
        "client": "app" if client == "app" else "web",
        "nonce": secrets.token_urlsafe(12),
        "exp": datetime.now(UTC) + timedelta(minutes=STATE_EXPIRE_MINUTES),
    }
    return jwt.encode(payload, settings.SECRET_KEY, algorithm=ALGORITHM)


def verify_state_detail(state: str, expected_provider: str) -> tuple[str, str] | None:
    """서명된 state를 검증하고 (안전한 next 경로, client)를 돌려준다. 유효하지 않으면 None."""
    settings = get_settings()
    try:
        payload = jwt.decode(state, settings.SECRET_KEY, algorithms=[ALGORITHM])
    except jwt.PyJWTError:
        return None
    if payload.get("type") != "oauth_state" or payload.get("provider") != expected_provider:
        return None
    client = "app" if payload.get("client") == "app" else "web"
    return safe_next_path(payload.get("next")), client


def verify_state(state: str, expected_provider: str) -> str | None:
    """서명된 state를 검증하고 안전한 next 경로를 돌려준다. 유효하지 않으면 None."""
    detail = verify_state_detail(state, expected_provider)
    return detail[0] if detail is not None else None


def build_authorize_url(provider: str, redirect_uri: str, state: str, settings: Settings | None = None) -> str:
    cfg = settings or get_settings()
    if provider == "google":
        params = {
            "client_id": cfg.GOOGLE_CLIENT_ID,
            "redirect_uri": redirect_uri,
            "response_type": "code",
            "scope": "openid email profile",
            "state": state,
            "prompt": "select_account",
        }
        return f"https://accounts.google.com/o/oauth2/v2/auth?{urlencode(params)}"
    if provider == "kakao":
        params = {
            "client_id": cfg.KAKAO_CLIENT_ID,
            "redirect_uri": redirect_uri,
            "response_type": "code",
            "state": state,
        }
        return f"https://kauth.kakao.com/oauth/authorize?{urlencode(params)}"
    raise ValueError(f"Unsupported provider: {provider}")


async def exchange_code_for_profile(
    provider: str, code: str, redirect_uri: str, settings: Settings | None = None
) -> OAuthProfile:
    """인가 코드를 토큰으로 교환하고 제공자 사용자 정보를 받아온다."""
    cfg = settings or get_settings()
    async with httpx.AsyncClient(timeout=10.0) as client:
        if provider == "google":
            token_resp = await client.post(
                "https://oauth2.googleapis.com/token",
                data={
                    "code": code,
                    "client_id": cfg.GOOGLE_CLIENT_ID,
                    "client_secret": cfg.GOOGLE_CLIENT_SECRET,
                    "redirect_uri": redirect_uri,
                    "grant_type": "authorization_code",
                },
            )
            token_resp.raise_for_status()
            access_token = token_resp.json()["access_token"]
            info_resp = await client.get(
                "https://openidconnect.googleapis.com/v1/userinfo",
                headers={"Authorization": f"Bearer {access_token}"},
            )
            info_resp.raise_for_status()
            info = info_resp.json()
            return OAuthProfile(
                provider="google",
                provider_user_id=str(info["sub"]),
                email=(info.get("email") or "").strip().lower() or None,
                email_verified=bool(info.get("email_verified")),
                nickname=(info.get("name") or "").strip() or None,
            )

        if provider == "kakao":
            token_data: dict[str, str] = {
                "grant_type": "authorization_code",
                "client_id": cfg.KAKAO_CLIENT_ID or "",
                "redirect_uri": redirect_uri,
                "code": code,
            }
            if cfg.KAKAO_CLIENT_SECRET:
                token_data["client_secret"] = cfg.KAKAO_CLIENT_SECRET
            token_resp = await client.post("https://kauth.kakao.com/oauth/token", data=token_data)
            token_resp.raise_for_status()
            access_token = token_resp.json()["access_token"]
            info_resp = await client.get(
                "https://kapi.kakao.com/v2/user/me",
                headers={"Authorization": f"Bearer {access_token}"},
            )
            info_resp.raise_for_status()
            info = info_resp.json()
            account = info.get("kakao_account") or {}
            profile = account.get("profile") or {}
            email = (account.get("email") or "").strip().lower() or None
            email_verified = bool(email and account.get("is_email_valid") and account.get("is_email_verified"))
            return OAuthProfile(
                provider="kakao",
                provider_user_id=str(info["id"]),
                email=email,
                email_verified=email_verified,
                nickname=(profile.get("nickname") or "").strip() or None,
            )
    raise ValueError(f"Unsupported provider: {provider}")


def _pick_unique_nickname(db: Session, raw: str | None) -> str:
    base = _NICKNAME_CLEAN.sub(" ", (raw or "").strip())[:16]
    if len(base) < 2:
        base = "캠퍼스유저"
    candidate = base
    for _ in range(10):
        exists = db.scalar(select(User.id).where(func.lower(User.nickname) == candidate.lower()))
        if exists is None:
            return candidate
        suffix = secrets.token_hex(2)
        candidate = f"{base[:15]}_{suffix}"
    return f"user_{secrets.token_hex(4)}"


def resolve_or_create_user(db: Session, profile: OAuthProfile) -> tuple[User, str]:
    """OAuth 프로필로 기존 회원을 찾거나 새로 가입시키고 액세스 토큰을 발급한다."""
    link = db.scalar(
        select(OAuthAccount).where(
            OAuthAccount.provider == profile.provider,
            OAuthAccount.provider_user_id == profile.provider_user_id,
        )
    )
    if link is not None:
        user = db.get(User, link.user_id)
        if user is not None:
            return user, create_access_token(user.id, user.password_hash)

    # 인증된 이메일이 있으면 재가입 차단 여부를 확인하고, 같은 이메일의 기존 계정이 있으면 연결한다.
    if profile.email and profile.email_verified:
        if email_ban_service.is_banned(db, profile.email):
            raise BannedEmailError()
        existing = db.scalar(select(User).where(func.lower(User.email) == profile.email.lower()))
        if existing is not None:
            # 관리자 계정은 보안상 Google OAuth만 자동 연결을 허용한다(카카오로 관리자 계정 연결 금지).
            if existing.role == UserRole.ADMIN and profile.provider != "google":
                raise BannedEmailError()
            db.add(
                OAuthAccount(
                    user_id=existing.id,
                    provider=profile.provider,
                    provider_user_id=profile.provider_user_id,
                )
            )
            db.commit()
            return existing, create_access_token(existing.id, existing.password_hash)

    # 새 회원 생성. 이메일이 없거나 이미 미인증 충돌이면 제공자 고유 내부 이메일을 사용한다.
    email = profile.email
    if not email or db.scalar(select(User.id).where(func.lower(User.email) == email.lower())) is not None:
        email = f"{profile.provider}_{profile.provider_user_id}@oauth.campus-books.local"
    if email_ban_service.is_banned(db, email):
        raise BannedEmailError()

    user = User(
        email=email,
        password_hash=hash_password(secrets.token_urlsafe(32)),
        nickname=_pick_unique_nickname(db, profile.nickname),
    )
    db.add(user)
    db.flush()
    db.add(
        OAuthAccount(
            user_id=user.id,
            provider=profile.provider,
            provider_user_id=profile.provider_user_id,
        )
    )
    db.commit()
    db.refresh(user)
    return user, create_access_token(user.id, user.password_hash)


def has_oauth_account(db: Session, user_id: int) -> bool:
    """사용자에게 연결된 OAuth 계정이 하나 이상 있는지 확인한다."""
    return db.scalar(select(OAuthAccount.id).where(OAuthAccount.user_id == user_id).limit(1)) is not None


def delete_for_user(db: Session, user_id: int) -> None:
    """탈퇴 시 OAuth 연결 행을 지운다(커밋 전)."""
    db.execute(delete(OAuthAccount).where(OAuthAccount.user_id == user_id))
