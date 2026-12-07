"""ISBN 도서 조회 결과 캐시(isbn_cache).

카카오·Google Books·Open Library 외부 API 호출 횟수와 워커 스레드 점유를 줄이기 위해
조회 결과(미조회 404 포함)를 TTL과 함께 영구 저장한다.
기존 테이블을 건드리지 않는 무파괴 신규 테이블이다.
"""

from datetime import datetime

from sqlalchemy import Boolean, DateTime, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class IsbnCache(Base):
    """정규화된 ISBN-10/13별 조회 결과 캐시."""

    __tablename__ = "isbn_cache"

    isbn: Mapped[str] = mapped_column(String(13), primary_key=True)
    found: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    title: Mapped[str | None] = mapped_column(String(200), nullable=True)
    authors: Mapped[str | None] = mapped_column(String(200), nullable=True)
    publisher: Mapped[str | None] = mapped_column(String(100), nullable=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
    )
