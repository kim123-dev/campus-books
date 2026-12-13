from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request, Response, status
from sqlalchemy.orm import Session

from app.core.client_ip import client_ip
from app.core.database import get_db
from app.core.deps import CurrentUser
from app.models.location import UserLocation
from app.schemas.location import (
    LocationSearchItem,
    LocationSearchResponse,
    ReverseGeocodeResponse,
    UserLocationResponse,
    UserLocationUpdate,
)
from app.services import location_service

router = APIRouter(tags=["locations"])


def _to_user_location_response(row: UserLocation) -> UserLocationResponse:
    return UserLocationResponse(
        region_name=row.region_name,
        lat=row.lat,
        lng=row.lng,
        verified=row.verified_at is not None,
        verified_at=row.verified_at,
        updated_at=row.updated_at,
    )


@router.get(
    "/locations/reverse",
    response_model=ReverseGeocodeResponse,
    summary="좌표(위도·경도)를 동네 이름으로 변환",
    responses={429: {"description": "요청 과다"}, 503: {"description": "외부 위치 API 일시 오류"}},
)
def reverse_geocode(
    request: Request,
    lat: Annotated[float, Query(ge=-90.0, le=90.0, description="위도")],
    lng: Annotated[float, Query(ge=-180.0, le=180.0, description="경도")],
) -> ReverseGeocodeResponse:
    region_name = location_service.reverse_geocode(lat, lng, limiter_key=f"ip:{client_ip(request)}")
    return ReverseGeocodeResponse(region_name=region_name, lat=round(lat, 6), lng=round(lng, 6))


@router.get(
    "/locations/search",
    response_model=LocationSearchResponse,
    summary="동네 이름으로 위치 후보 검색 (GPS 미사용 시)",
    responses={429: {"description": "요청 과다"}, 503: {"description": "외부 위치 API 일시 오류"}},
)
def search_locations(
    request: Request,
    q: Annotated[str, Query(min_length=1, max_length=60, description="동네 이름 (예: 신림동, 강남구)")],
) -> LocationSearchResponse:
    rows = location_service.search_regions(q, limiter_key=f"ip:{client_ip(request)}")
    return LocationSearchResponse(items=[LocationSearchItem(**row) for row in rows])


@router.get(
    "/users/me/location",
    response_model=UserLocationResponse | None,
    summary="내 동네 조회 (미설정 시 null)",
    responses={401: {"description": "로그인 필요"}},
)
def read_my_location(
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> UserLocationResponse | None:
    row = location_service.get_user_location(db, current_user.id)
    return _to_user_location_response(row) if row is not None else None


@router.put(
    "/users/me/location",
    response_model=UserLocationResponse,
    summary="내 동네 설정 또는 GPS 동네 인증",
    responses={401: {"description": "로그인 필요"}},
)
def update_my_location(
    data: UserLocationUpdate,
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> UserLocationResponse:
    row = location_service.upsert_user_location(db, current_user, data)
    return _to_user_location_response(row)


@router.delete(
    "/users/me/location",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
    summary="내 동네 설정 해제",
    responses={401: {"description": "로그인 필요"}},
)
def clear_my_location(
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> None:
    location_service.delete_user_location(db, current_user)
