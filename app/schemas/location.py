from datetime import datetime
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _clean_region(value: Any) -> Any:
    """동네 이름 앞뒤 공백과 연속 공백을 정리한다."""
    if isinstance(value, str):
        return " ".join(value.strip().split())
    return value


class LocationInput(BaseModel):
    """게시글 거래 희망 동네 입력."""

    model_config = ConfigDict(extra="forbid")

    region_name: str = Field(min_length=1, max_length=80, description="동네 이름 (예: 서울 관악구 신림동)")
    lat: float = Field(ge=-90.0, le=90.0, description="위도")
    lng: float = Field(ge=-180.0, le=180.0, description="경도")

    @field_validator("region_name", mode="before")
    @classmethod
    def clean_region_name(cls, value: Any) -> Any:
        return _clean_region(value)


class LocationResponse(BaseModel):
    """게시글 응답에 포함되는 거래 희망 동네 정보."""

    model_config = ConfigDict(from_attributes=True)

    region_name: str
    lat: float
    lng: float


class UserLocationUpdate(BaseModel):
    """내 동네 설정·GPS 인증 요청."""

    model_config = ConfigDict(extra="forbid")

    region_name: str = Field(min_length=1, max_length=80, description="동네 이름")
    lat: float = Field(ge=-90.0, le=90.0, description="위도")
    lng: float = Field(ge=-180.0, le=180.0, description="경도")
    # 브라우저/앱 GPS로 현재 위치를 받아 인증한 경우 true. 수동 동네 검색이면 false.
    verified: bool = Field(default=False, description="GPS 동네 인증 여부")

    @field_validator("region_name", mode="before")
    @classmethod
    def clean_region_name(cls, value: Any) -> Any:
        return _clean_region(value)


class UserLocationResponse(BaseModel):
    """내 동네 조회·저장 응답."""

    model_config = ConfigDict(from_attributes=True)

    region_name: str
    lat: float
    lng: float
    verified: bool
    verified_at: datetime | None = None
    updated_at: datetime | None = None


class ReverseGeocodeResponse(BaseModel):
    """좌표 → 동네 이름 변환 응답."""

    region_name: str
    lat: float
    lng: float


class LocationSearchItem(BaseModel):
    """동네 검색 결과 한 건."""

    region_name: str
    lat: float
    lng: float


class LocationSearchResponse(BaseModel):
    """동네 검색 결과 목록."""

    items: list[LocationSearchItem]
