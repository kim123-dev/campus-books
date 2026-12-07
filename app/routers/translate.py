"""실시간 번역 API (/translate/status, /translate)."""

from typing import Annotated

from fastapi import APIRouter, Depends, Request
from sqlalchemy.orm import Session

from app.core.client_ip import client_ip
from app.core.database import get_db
from app.core.deps import OptionalCurrentUser
from app.schemas.translate import (
    TranslatedItem,
    TranslateRequest,
    TranslateResponse,
    TranslateStatusResponse,
)
from app.services import translate_service

router = APIRouter(prefix="/translate", tags=["translate"])


@router.get(
    "/status",
    response_model=TranslateStatusResponse,
    summary="실시간 번역 기능 활성화 여부 조회",
)
def get_translate_status() -> TranslateStatusResponse:
    return TranslateStatusResponse(
        enabled=translate_service.is_enabled(),
        languages=list(translate_service.SUPPORTED_LANGUAGES),
    )


@router.post(
    "",
    response_model=TranslateResponse,
    summary="게시글·채팅 문장 실시간 배치 번역 (DB 캐시 + DeepL API)",
    responses={
        429: {"description": "단시간 번역 요청 과다"},
        503: {"description": "번역 비활성 또는 외부 API 장애"},
    },
)
def translate_texts(
    data: TranslateRequest,
    request: Request,
    current_user: OptionalCurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> TranslateResponse:
    # 로그인 사용자는 user_id 기준, 비로그인(홈·상세 자동 번역)은 IP 기준으로 속도 제한을 건다.
    limiter_key = f"user:{current_user.id}" if current_user is not None else f"ip:{client_ip(request)}"
    results = translate_service.translate_texts(
        db, data.texts, data.target_lang, limiter_key=limiter_key
    )
    return TranslateResponse(
        target_lang=data.target_lang,
        translations=[
            TranslatedItem(
                text=r.text,
                detected_source_lang=r.detected_source_lang,
                cached=r.cached,
            )
            for r in results
        ],
    )
