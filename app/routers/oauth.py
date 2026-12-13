"""카카오·구글 OAuth 2.0 로그인 라우터."""

from __future__ import annotations

import hmac
import logging
import secrets
from typing import Annotated
from urllib.parse import quote

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy.orm import Session

from app.core.client_ip import client_ip
from app.core.config import get_settings
from app.core.database import get_db
from app.core.exceptions import BannedEmailError, SuspendedUserError, TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter
from app.schemas.user import TokenPairResponse
from app.services import oauth_service, token_service

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/auth/oauth", tags=["oauth"])
APP_CALLBACK_URI = "campusbooks://oauth-callback"
STATE_COOKIE_NAME = "oauth_state_nonce"
OAUTH_IP_MINUTE_LIMIT = 30
_oauth_ip_limiter = SlidingWindowLimiter()


def reset_rate_limits() -> None:
    """테스트용: OAuth 엔드포인트 속도 제한을 초기화한다."""
    _oauth_ip_limiter.reset()


def _check_oauth_rate_limit(request: Request) -> None:
    retry = _oauth_ip_limiter.check_and_record(
        client_ip(request), max_requests=OAUTH_IP_MINUTE_LIMIT, window_seconds=60
    )
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="소셜 로그인 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
        )


class OAuthCodeExchangeRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=16, max_length=256)
    code_verifier: str = Field(min_length=43, max_length=128)
    device_name: str | None = Field(default="Android", max_length=100)


def _request_origin(request: Request) -> str:
    proto = request.headers.get("x-forwarded-proto", request.url.scheme).split(",")[0].strip()
    host = request.headers.get("x-forwarded-host", request.headers.get("host", request.url.netloc)).split(",")[0].strip()
    return f"{proto}://{host}" if host else ""


def _callback_url(request: Request, provider: str) -> str:
    return f"{_request_origin(request)}/auth/oauth/{provider}/callback"


@router.get("/providers", summary="활성화된 소셜 로그인 제공자 목록")
def list_oauth_providers() -> dict[str, list[str]]:
    return {"providers": oauth_service.enabled_providers()}


@router.get("/{provider}/start", include_in_schema=False)
def oauth_start(
    provider: str,
    request: Request,
    next: str | None = None,
    client: str = "web",
    code_challenge: str | None = None,
    code_challenge_method: str | None = None,
) -> RedirectResponse:
    _check_oauth_rate_limit(request)
    if not oauth_service.is_provider_enabled(provider):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="지원하지 않는 로그인 방식입니다.")

    validated_cc: str | None = None
    if code_challenge is not None:
        if code_challenge_method != "S256" or not oauth_service.is_valid_pkce_value(code_challenge):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="유효하지 않은 PKCE 파라미터입니다.")
        validated_cc = code_challenge

    nonce = secrets.token_urlsafe(16)
    state = oauth_service.create_state(
        provider,
        next or "/static/index.html",
        client=client,
        code_challenge=validated_cc,
        nonce=nonce,
    )
    url = oauth_service.build_authorize_url(provider, _callback_url(request, provider), state)
    response = RedirectResponse(url, status_code=status.HTTP_302_FOUND)
    if client != "app":
        # 웹 OAuth 로그인 CSRF 방지: state 내부 nonce를 HttpOnly SameSite=Lax 쿠키에 바인딩한다.
        response.set_cookie(
            key=STATE_COOKIE_NAME,
            value=nonce,
            max_age=oauth_service.STATE_EXPIRE_MINUTES * 60,
            httponly=True,
            secure=get_settings().is_production,
            samesite="lax",
            path="/auth/oauth",
        )
    return response


@router.get("/{provider}/callback", include_in_schema=False)
async def oauth_callback(
    provider: str,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    code: str | None = None,
    state: str | None = None,
    error: str | None = None,
) -> RedirectResponse:
    _check_oauth_rate_limit(request)
    if not oauth_service.is_provider_enabled(provider):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="지원하지 않는 로그인 방식입니다.")

    verified = oauth_service.verify_state_full(state or "", provider)
    next_path = verified.next_path if verified is not None else None
    client_kind = verified.client if verified is not None else "web"

    def _error_redirect(code_str: str) -> RedirectResponse:
        if client_kind == "app":
            if verified is not None and verified.code_challenge:
                resp = RedirectResponse(
                    f"{APP_CALLBACK_URI}?oauth_error={quote(code_str, safe='')}",
                    status_code=status.HTTP_302_FOUND,
                )
            else:
                resp = RedirectResponse(
                    f"{APP_CALLBACK_URI}#oauth_error={quote(code_str, safe='')}",
                    status_code=status.HTTP_302_FOUND,
                )
            return resp
        if code_str in ("banned", "suspended"):
            resp = RedirectResponse(f"/static/login.html?oauth_error={code_str}", status_code=status.HTTP_302_FOUND)
        else:
            resp = RedirectResponse(
                f"/static/login.html?oauth_error={quote(code_str, safe='')}&next={quote(next_path or '/static/index.html', safe='')}",
                status_code=status.HTTP_302_FOUND,
            )
        resp.delete_cookie(STATE_COOKIE_NAME, path="/auth/oauth")
        return resp

    if error or not code or verified is None:
        return _error_redirect("1")

    # 웹 OAuth는 /start에서 발급한 HttpOnly nonce 쿠키가 반드시 존재하고 state 내부 nonce와 일치해야 한다(로그인 CSRF 차단).
    if client_kind == "web":
        cookie_nonce = request.cookies.get(STATE_COOKIE_NAME)
        if not cookie_nonce or not verified.nonce or not hmac.compare_digest(cookie_nonce, verified.nonce):
            return _error_redirect("1")

    try:
        profile = await oauth_service.exchange_code_for_profile(provider, code, _callback_url(request, provider))
        user, token = oauth_service.resolve_or_create_user(db, profile)
    except BannedEmailError:
        return _error_redirect("banned")
    except SuspendedUserError:
        return _error_redirect("suspended")
    except Exception:
        logger.warning("OAuth(%s) 로그인 처리 실패", provider, exc_info=True)
        return _error_redirect("1")

    if client_kind == "app":
        # PKCE 요청이면 토큰 대신 60초 유효 1회용 코드를 쿼리(?code=)로 전달한다.
        if verified.code_challenge:
            exchange_code = oauth_service.create_exchange_code(db, user.id, verified.code_challenge)
            return RedirectResponse(
                f"{APP_CALLBACK_URI}?code={quote(exchange_code, safe='')}",
                status_code=status.HTTP_302_FOUND,
            )
        # 구버전 앱 호환용 폴백(추후 앱 강제 업데이트 후 제거 가능).
        pair = token_service.issue_for_user(db, user, device_name="Android")
        return RedirectResponse(
            f"{APP_CALLBACK_URI}#access_token={quote(pair.access_token, safe='')}&refresh_token={quote(pair.refresh_token, safe='')}",
            status_code=status.HTTP_302_FOUND,
        )

    # JWT는 서버 로그·Referer에 남지 않도록 쿼리가 아닌 URL 프래그먼트(#)로 전달한다.
    resp = RedirectResponse(
        f"/static/login.html#oauth_token={quote(token, safe='')}&next={quote(next_path or '/static/index.html', safe='')}",
        status_code=status.HTTP_302_FOUND,
    )
    resp.delete_cookie(STATE_COOKIE_NAME, path="/auth/oauth")
    return resp


@router.post(
    "/exchange",
    response_model=TokenPairResponse,
    summary="모바일 앱 OAuth PKCE 1회용 코드를 액세스·리프레시 토큰으로 교환",
    responses={
        401: {"description": "만료·재사용·PKCE 불일치"},
        403: {"description": "이용 정지 계정"},
        429: {"description": "요청 과다"},
    },
)
def exchange_oauth_code(
    data: OAuthCodeExchangeRequest,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> TokenPairResponse:
    _check_oauth_rate_limit(request)
    user = oauth_service.consume_exchange_code(db, data.code, data.code_verifier)
    return token_service.issue_for_user(db, user, device_name=data.device_name or "Android")
