"""모바일 앱 OAuth PKCE 1회용 교환 코드(oauth_exchange_codes).

커스텀 URL 스킴(campusbooks://)으로 access/refresh 토큰을 직접 전달하지 않고,
60초 유효 1회용 코드의 SHA-256 해시와 PKCE S256 code_challenge를 저장해
POST /auth/oauth/exchange로 안전하게 교환한다. 기존 테이블을 건드리지 않는 신규 테이블이다.
"""

from datetime import datetime

from sqlalchemy import DateTime, ForeignKey, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class OAuthExchangeCode(Base):
    """PKCE 기반 OAuth 1회용 코드. 원문은 저장하지 않고 SHA-256 해시만 보관한다."""

    __tablename__ = "oauth_exchange_codes"

    code_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True, nullable=False)
    code_challenge: Mapped[str] = mapped_column(String(128), nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True, nullable=False)
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
