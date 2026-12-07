from typing import Annotated

from fastapi import APIRouter, Depends, status
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.deps import ActiveUser, CurrentUser
from app.schemas.price_offer import (
    ConversationOfferState,
    PriceOfferCreate,
    PriceOfferRespond,
    PriceOfferResponse,
)
from app.services import action_rate_limit, price_offer_service

router = APIRouter(prefix="/conversations", tags=["price-offers"])


@router.get(
    "/{conversation_id}/offer",
    response_model=ConversationOfferState,
    summary="대화방의 최신 가격 제안 상태 조회",
    responses={401: {"description": "로그인 필요"}, 403: {"description": "대화 참여자 아님"}, 404: {"description": "대화방 없음"}},
)
def read_conversation_offer(
    conversation_id: int,
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> ConversationOfferState:
    return price_offer_service.get_offer_state(db, conversation_id, current_user)


@router.post(
    "/{conversation_id}/offers",
    response_model=PriceOfferResponse,
    status_code=status.HTTP_201_CREATED,
    summary="가격 제안하기 (구매자, 판매 중인 유료 글)",
    responses={
        400: {"description": "판매자 본인, 판매 완료·무료 글, 현재가 이상 제안, 차단 관계"},
        401: {"description": "로그인 필요"},
        403: {"description": "대화 참여자 아님 또는 이용 정지 중"},
        404: {"description": "대화방 없음"},
        409: {"description": "이미 대기 중인 제안 있음"},
    },
)
def create_price_offer(
    conversation_id: int,
    data: PriceOfferCreate,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> PriceOfferResponse:
    action_rate_limit.check_price_offer_create(current_user.id)
    return price_offer_service.create_offer(db, conversation_id, current_user, data.offered_price)


@router.post(
    "/{conversation_id}/offers/{offer_id}/respond",
    response_model=PriceOfferResponse,
    summary="가격 제안 응답 (판매자 ACCEPT/DECLINE, 구매자 CANCEL)",
    responses={
        401: {"description": "로그인 필요"},
        403: {"description": "응답 권한 없음 또는 이용 정지 중"},
        404: {"description": "대화방 또는 제안 없음"},
        409: {"description": "이미 처리된 제안"},
    },
)
def respond_price_offer(
    conversation_id: int,
    offer_id: int,
    data: PriceOfferRespond,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> PriceOfferResponse:
    return price_offer_service.respond_offer(db, conversation_id, offer_id, current_user, data.action)
