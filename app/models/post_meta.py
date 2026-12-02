from enum import StrEnum

from sqlalchemy import ForeignKey, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class BookTag(StrEnum):
    """교재 상태 세부 태그. 글쓰기에서 여러 개를 선택해 필기·분철·답지 여부를 미리 알린다."""

    NO_WRITING = "NO_WRITING"
    PENCIL_NOTES = "PENCIL_NOTES"
    HIGHLIGHTED = "HIGHLIGHTED"
    BOUND_SPLIT = "BOUND_SPLIT"
    WITH_SOLUTIONS = "WITH_SOLUTIONS"


class PostTag(Base):
    """글의 교재 상태 태그(글당 여러 행). posts 테이블은 바꾸지 않는다."""

    __tablename__ = "post_tags"
    __table_args__ = (UniqueConstraint("post_id", "tag", name="uq_post_tags_post_tag"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    post_id: Mapped[int] = mapped_column(ForeignKey("posts.id", ondelete="CASCADE"), index=True)
    tag: Mapped[str] = mapped_column(String(32))
