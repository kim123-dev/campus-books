"""실시간 번역 결과 캐시(translation_cache).

같은 게시글 제목·설명이나 자주 쓰이는 채팅 문장을 반복 번역하지 않도록
(원문 SHA-256 해시, 대상 언어) 조합으로 영구 저장해 DeepL API 호출과 지연을 줄인다.
기존 테이블(posts, messages)은 건드리지 않는 무파괴 확장 테이블이다.
"""

from datetime import datetime

from sqlalchemy import DateTime, String, Text, UniqueConstraint, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class TranslationCache(Base):
    """번역 캐시 한 건. 같은 원문+대상 언어는 한 번만 DeepL을 호출한다."""

    __tablename__ = "translation_cache"
    __table_args__ = (UniqueConstraint("source_hash", "target_lang", name="uq_translation_cache_hash_lang"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    # SHA-256 hex(64자). 긴 본문에도 인덱스를 작고 일정하게 유지한다.
    source_hash: Mapped[str] = mapped_column(String(64), index=True)
    # 화면 언어 코드("ko", "en", "zh-CN")
    target_lang: Mapped[str] = mapped_column(String(16))
    # DeepL이 판별한 원문 언어 코드("KO", "EN", "ZH" 등). 같은 언어 판별에 쓴다.
    detected_source_lang: Mapped[str | None] = mapped_column(String(16), nullable=True)
    translated_text: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
