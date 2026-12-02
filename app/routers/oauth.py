"""카카오·구글 OAuth 2.0 로그인 라우터."""

from __future__ import annotations

import logging
from typing import Annotated
from urllib.parse import quote

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.responses import RedirectResponse
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.exceptions import BannedEmailError
from app.services import oauth_service

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/auth/oauth", tags=["oauth"])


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
def oauth_start(provider: str, request: Request, next: str | None = None) -> RedirectResponse:
    if not oauth_service.is_provider_enabled(provider):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="지원하지 않는 로그인 방식입니다.")
    state = oauth_service.create_state(provider, next or "/static/index.html")
    url = oauth_service.build_authorize_url(provider, _callback_url(request, provider), state)
    return RedirectResponse(url, status_code=status.HTTP_302_FOUND)


@router.get("/{provider}/callback", include_in_schema=False)
async def oauth_callback(
    provider: str,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    code: str | None = None,
    state: str | None = None,
    error: str | None = None,
) -> RedirectResponse:
    if not oauth_service.is_provider_enabled(provider):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="지원하지 않는 로그인 방식입니다.")

    next_path = oauth_service.verify_state(state or "", provider)
    if error or not code or next_path is None:
        return RedirectResponse(
            f"/static/login.html?oauth_error=1&next={quote(next_path or '/static/index.html', safe='')}",
            status_code=status.HTTP_302_FOUND,
        )

    try:
        profile = await oauth_service.exchange_code_for_profile(provider, code, _callback_url(request, provider))
        _, token = oauth_service.resolve_or_create_user(db, profile)
    except BannedEmailError:
        return RedirectResponse("/static/login.html?oauth_error=banned", status_code=status.HTTP_302_FOUND)
    except Exception:
        logger.warning("OAuth(%s) 로그인 처리 실패", provider, exc_info=True)
        return RedirectResponse(
            f"/static/login.html?oauth_error=1&next={quote(next_path, safe='')}",
            status_code=status.HTTP_302_FOUND,
        )

    # JWT는 서버 로그·Referer에 남지 않도록 쿼리가 아닌 URL 프래그먼트(#)로 전달한다.
    return RedirectResponse(
        f"/static/login.html#oauth_token={quote(token, safe='')}&next={quote(next_path, safe='')}",
        status_code=status.HTTP_302_FOUND,
    )
