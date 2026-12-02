from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from app.models import PriceOfferStatus
from app.schemas.post import MAX_PRICE


class PriceOfferCreate(BaseModel):
    """가격 제안 생성 요청."""

    model_config = ConfigDict(extra="forbid")

    offered_price: int = Field(ge=0, le=MAX_PRICE, strict=True, description="제안 가격(원)")


class PriceOfferRespond(BaseModel):
    """가격 제안 응답(판매자 ACCEPT/DECLINE, 구매자 CANCEL)."""

    model_config = ConfigDict(extra="forbid")

    action: Literal["ACCEPT", "DECLINE", "CANCEL"]


class PriceOfferResponse(BaseModel):
    """가격 제안 한 건."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    conversation_id: int
    post_id: int | None
    proposer_id: int
    offered_price: int
    status: PriceOfferStatus
    created_at: datetime
    responded_at: datetime | None = None


class ConversationOfferState(BaseModel):
    """대화방 상단 가격 제안 카드 상태."""

    offer: PriceOfferResponse | None = None
    can_propose: bool = False
    original_price: int | None = None
