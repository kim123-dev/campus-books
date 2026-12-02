from datetime import datetime

from sqlalchemy import DateTime, ForeignKey, Index, Integer, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class CampusEmailVerification(Base):
    """대학 이메일(.ac.kr / .edu) 6자리 인증 코드 기록.

    - 코드 원문·이메일 원문은 저장하지 않고 HMAC-SHA256 해시와 도메인(예: snu.ac.kr)만 저장한다.
    - 새 테이블이므로 기존 users 테이블 ALTER 없이 create_all로 자동 생성된다.
    """

    __tablename__ = "campus_email_verifications"
    __table_args__ = (
        Index("ix_campus_email_verifications_user_created", "user_id", "created_at"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    email_hash: Mapped[str] = mapped_column(String(64), index=True)
    domain: Mapped[str] = mapped_column(String(120))
    code_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), index=True)


class UserCampusVerification(Base):
    """대학 이메일 인증 완료 기록(사용자당 최대 1행, 같은 대학 이메일은 1계정만 인증 가능)."""

    __tablename__ = "user_campus_verifications"

    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    email_hash: Mapped[str] = mapped_column(String(64), unique=True)
    domain: Mapped[str] = mapped_column(String(120))
    verified_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
