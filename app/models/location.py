from datetime import datetime

from sqlalchemy import DateTime, Float, ForeignKey, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class UserLocation(Base):
    """사용자의 내 동네 설정·GPS 인증 정보(사용자당 최대 1행). users 테이블을 바꾸지 않으려고 새 테이블로 둔다."""

    __tablename__ = "user_locations"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), unique=True, index=True)
    # 표시용 동네 이름(예: "서울 관악구 신림동", "부산 금정구 장전동")
    region_name: Mapped[str] = mapped_column(String(80))
    lat: Mapped[float] = mapped_column(Float)
    lng: Mapped[float] = mapped_column(Float)
    # GPS로 현재 위치를 확인해 저장했을 때만 시각을 기록한다(수동 검색 저장은 None).
    verified_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now()
    )


class PostLocation(Base):
    """판매글의 거래 희망 동네·좌표(글당 최대 1행). posts 테이블을 바꾸지 않으려고 새 테이블로 둔다."""

    __tablename__ = "post_locations"

    id: Mapped[int] = mapped_column(primary_key=True)
    post_id: Mapped[int] = mapped_column(ForeignKey("posts.id", ondelete="CASCADE"), unique=True, index=True)
    region_name: Mapped[str] = mapped_column(String(80))
    # 반경 필터의 사각 바운딩 박스 조회 속도를 위해 위도·경도에 인덱스를 둔다.
    lat: Mapped[float] = mapped_column(Float, index=True)
    lng: Mapped[float] = mapped_column(Float, index=True)
