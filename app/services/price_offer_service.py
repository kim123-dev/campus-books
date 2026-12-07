"""1:1 대화방 가격 제안(네고 카드) 비즈니스 로직."""

from __future__ import annotations

from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.core.exceptions import (
    ConversationNotFoundError,
    InvalidOfferPriceError,
    NotConversationParticipantError,
    OfferActionForbiddenError,
    OfferAlreadyPendingError,
    OfferAlreadyResolvedError,
    OfferBuyerOnlyError,
    OfferNotAvailableError,
    PriceOfferNotFoundError,
)
from app.models import Conversation, Post, PostStatus, PriceOffer, PriceOfferStatus, User
from app.schemas.price_offer import ConversationOfferState, PriceOfferResponse
from app.services import conversation_service, realtime_service


def get_offer_state(db: Session, conversation_id: int, user: User) -> ConversationOfferState:
    """대화방의 최신 가격 제안과 현재 사용자가 새 제안을 보낼 수 있는지 돌려준다."""
    conversation = _get_participating_conversation(db, conversation_id, user)
    latest = _latest_offer(db, conversation.id)
    post = db.get(Post, conversation.post_id) if conversation.post_id is not None else None
    is_buyer = conversation.buyer_id == user.id
    has_pending = latest is not None and latest.status == PriceOfferStatus.PENDING
    can_propose = (
        is_buyer
        and not has_pending
        and post is not None
        and post.status == PostStatus.ON_SALE
        and post.price > 0
    )
    return ConversationOfferState(
        offer=PriceOfferResponse.model_validate(latest) if latest is not None else None,
        can_propose=can_propose,
        original_price=post.price if post is not None else None,
    )


def create_offer(db: Session, conversation_id: int, user: User, offered_price: int) -> PriceOfferResponse:
    """구매자가 판매 중인 유료 교재에 새 가격을 제안한다."""
    conversation = conversation_service.check_can_send(db, conversation_id, user)
    if conversation.buyer_id != user.id:
        raise OfferBuyerOnlyError()

    post = db.get(Post, conversation.post_id) if conversation.post_id is not None else None
    if post is None or post.status != PostStatus.ON_SALE or post.price <= 0:
        raise OfferNotAvailableError()
    if offered_price >= post.price:
        raise InvalidOfferPriceError()

    latest = _latest_offer(db, conversation.id)
    if latest is not None and latest.status == PriceOfferStatus.PENDING:
        raise OfferAlreadyPendingError()

    offer = PriceOffer(
        conversation_id=conversation.id,
        post_id=post.id,
        proposer_id=user.id,
        offered_price=offered_price,
        status=PriceOfferStatus.PENDING,
    )
    db.add(offer)
    price_label = "무료 나눔(0원)" if offered_price == 0 else f"{offered_price:,}원"
    message = conversation_service.append_message(
        db, conversation, user, f"[가격 제안] {price_label}으로 거래를 제안했어요."
    )
    db.commit()
    db.refresh(offer)
    realtime_service.publish(
        conversation.seller_id,
        "message",
        {"conversation_id": conversation.id, "message_id": message.id, "offer_id": offer.id},
    )
    return PriceOfferResponse.model_validate(offer)


def respond_offer(
    db: Session, conversation_id: int, offer_id: int, user: User, action: str
) -> PriceOfferResponse:
    """가격 제안에 수락(판매자), 거절(판매자), 취소(구매자)로 응답한다."""
    conversation = conversation_service.check_can_send(db, conversation_id, user)
    offer = db.get(PriceOffer, offer_id)
    if offer is None or offer.conversation_id != conversation.id:
        raise PriceOfferNotFoundError()
    if offer.status != PriceOfferStatus.PENDING:
        raise OfferAlreadyResolvedError()

    price_label = "무료 나눔(0원)" if offer.offered_price == 0 else f"{offer.offered_price:,}원"
    if action == "CANCEL":
        if offer.proposer_id != user.id:
            raise OfferActionForbiddenError()
        target_status = PriceOfferStatus.CANCELED
        note = f"[가격 제안 취소] {price_label} 제안을 취소했어요."
    else:
        if conversation.seller_id != user.id:
            raise OfferActionForbiddenError()
        if action == "ACCEPT":
            target_status = PriceOfferStatus.ACCEPTED
            note = f"[가격 제안 수락] {price_label}으로 거래 제안을 수락했어요."
        else:
            target_status = PriceOfferStatus.DECLINED
            note = f"[가격 제안 거절] {price_label} 제안을 거절했어요."

    # 동시 수락·거절·취소 경합을 막기 위해 PENDING 상태일 때만 원자적으로 갱신한다.
    updated = db.execute(
        update(PriceOffer)
        .where(PriceOffer.id == offer.id, PriceOffer.status == PriceOfferStatus.PENDING)
        .values(status=target_status, responded_at=func.now())
    )
    if (updated.rowcount or 0) != 1:
        db.rollback()
        raise OfferAlreadyResolvedError()

    message = conversation_service.append_message(db, conversation, user, note)
    db.commit()
    db.refresh(offer)

    partner_id = conversation.seller_id if conversation.buyer_id == user.id else conversation.buyer_id
    realtime_service.publish(
        partner_id,
        "message",
        {"conversation_id": conversation.id, "message_id": message.id, "offer_id": offer.id},
    )
    return PriceOfferResponse.model_validate(offer)


def _get_participating_conversation(db: Session, conversation_id: int, user: User) -> Conversation:
    conversation = db.get(Conversation, conversation_id)
    if conversation is None:
        raise ConversationNotFoundError()
    if user.id not in (conversation.buyer_id, conversation.seller_id):
        raise NotConversationParticipantError()
    return conversation


def _latest_offer(db: Session, conversation_id: int) -> PriceOffer | None:
    return db.scalar(
        select(PriceOffer)
        .where(PriceOffer.conversation_id == conversation_id)
        .order_by(PriceOffer.id.desc())
        .limit(1)
    )
