"""당근 스타일 위치 서비스: 역지오코딩(좌표→동네), 동네 검색, 거리 계산, 사용자·글 위치 저장.

- KAKAO_CLIENT_ID(REST API 키)가 있으면 카카오 로컬 API를 우선 사용해 한국 동·구 이름을 정확히 얻고,
  없거나 실패하면 무료 OpenStreetMap Nominatim으로 자동 폴백한다(별도 환경 변수 불필요).
"""

from __future__ import annotations

import logging
import math
from datetime import UTC, datetime

import httpx
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import ServiceUnavailableError, TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter
from app.models.location import PostLocation, UserLocation
from app.models.user import User
from app.schemas.location import LocationInput, UserLocationUpdate

logger = logging.getLogger(__name__)

EARTH_RADIUS_KM = 6371.0
MAX_RADIUS_KM = 50.0
GEO_TIMEOUT_SECONDS = 5.0
GEO_MINUTE_LIMIT = 30
_geo_limiter = SlidingWindowLimiter()

# Nominatim 이용 정책에 따라 식별 가능한 User-Agent를 보낸다.
_NOMINATIM_HEADERS = {
    "User-Agent": "CampusBooks/1.0 (https://campus-books-pokb.onrender.com)",
    "Accept-Language": "ko,en;q=0.8",
}


def reset_rate_limits() -> None:
    """테스트용: 위치 API 속도 제한을 초기화한다."""
    _geo_limiter.reset()


def _check_geo_rate_limit(limiter_key: str) -> None:
    retry = _geo_limiter.check_and_record(limiter_key, max_requests=GEO_MINUTE_LIMIT, window_seconds=60)
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="위치 조회 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
        )


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """두 위경도 좌표 사이의 직선 거리(km)를 Haversine 공식으로 계산한다."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2.0) ** 2
    return 2.0 * EARTH_RADIUS_KM * math.asin(min(1.0, math.sqrt(a)))


def bounding_box(lat: float, lng: float, radius_km: float) -> tuple[float, float, float, float]:
    """반경 radius_km를 감싸는 사각 위경도 범위(min_lat, max_lat, min_lng, max_lng)를 계산한다."""
    lat_delta = radius_km / 111.0
    cos_lat = max(math.cos(math.radians(lat)), 0.01)
    lng_delta = radius_km / (111.320 * cos_lat)
    return (
        max(-90.0, lat - lat_delta),
        min(90.0, lat + lat_delta),
        max(-180.0, lng - lng_delta),
        min(180.0, lng + lng_delta),
    )


def _format_kakao_region(doc: dict) -> str:
    """카카오 행정동/법정동 문서에서 보기 좋은 '구 동'(또는 '시 동') 이름을 만든다."""
    r1 = str(doc.get("region_1depth_name") or "").strip()
    r2 = str(doc.get("region_2depth_name") or "").strip()
    r3 = str(doc.get("region_3depth_name") or "").strip()
    # 예: "서울특별시 관악구 신림동" -> "관악구 신림동", 광역시/도 하위 시·군이면 "수원시 영통구" 등
    parts = [p for p in (r2, r3) if p]
    if parts:
        return " ".join(parts)[:80]
    if r1:
        return r1[:80]
    return ""


def _format_nominatim_address(address: dict, display_name: str = "") -> str:
    """OpenStreetMap Nominatim 주소 객체에서 한국식 동네 이름을 추출한다."""
    city = str(
        address.get("city")
        or address.get("county")
        or address.get("state")
        or ""
    ).strip()
    district = str(
        address.get("borough")
        or address.get("city_district")
        or address.get("suburb")
        or address.get("town")
        or ""
    ).strip()
    dong = str(
        address.get("quarter")
        or address.get("neighbourhood")
        or address.get("village")
        or ""
    ).strip()
    parts: list[str] = []
    for p in (district or city, dong):
        if p and p not in parts:
            parts.append(p)
    if parts:
        return " ".join(parts)[:80]
    if display_name:
        first = [seg.strip() for seg in display_name.split(",") if seg.strip()][:2]
        if first:
            return " ".join(first)[:80]
    return ""


def _reverse_via_kakao(lat: float, lng: float, kakao_key: str) -> str | None:
    try:
        resp = httpx.get(
            "https://dapi.kakao.com/v2/local/geo/coord2regioncode.json",
            params={"x": f"{lng:.6f}", "y": f"{lat:.6f}"},
            headers={"Authorization": f"KakaoAK {kakao_key}"},
            timeout=GEO_TIMEOUT_SECONDS,
        )
        if resp.status_code != 200:
            return None
        docs = resp.json().get("documents") or []
        # 행정동(H)을 우선 사용하고, 없으면 법정동(B)을 쓴다.
        ordered = sorted(docs, key=lambda d: 0 if d.get("region_type") == "H" else 1)
        for doc in ordered:
            name = _format_kakao_region(doc)
            if name:
                return name
    except Exception:
        logger.debug("Kakao reverse geocode fallback triggered", exc_info=True)
    return None


def _reverse_via_nominatim(lat: float, lng: float) -> str | None:
    try:
        resp = httpx.get(
            "https://nominatim.openstreetmap.org/reverse",
            params={"lat": f"{lat:.6f}", "lon": f"{lng:.6f}", "format": "jsonv2", "zoom": 14, "addressdetails": 1},
            headers=_NOMINATIM_HEADERS,
            timeout=GEO_TIMEOUT_SECONDS,
        )
        if resp.status_code != 200:
            return None
        data = resp.json()
        name = _format_nominatim_address(data.get("address") or {}, str(data.get("display_name") or ""))
        return name or None
    except Exception:
        logger.debug("Nominatim reverse geocode failed", exc_info=True)
    return None


def reverse_geocode(lat: float, lng: float, *, limiter_key: str) -> str:
    """위도·경도를 동네 이름으로 변환한다. 외부 API가 모두 실패하면 503."""
    _check_geo_rate_limit(limiter_key)
    kakao_key = (get_settings().KAKAO_CLIENT_ID or "").strip()
    if kakao_key:
        name = _reverse_via_kakao(lat, lng, kakao_key)
        if name:
            return name
    name = _reverse_via_nominatim(lat, lng)
    if name:
        return name
    raise ServiceUnavailableError("현재 위치의 동네 이름을 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.")


def _search_via_kakao(q: str, kakao_key: str) -> list[dict] | None:
    try:
        resp = httpx.get(
            "https://dapi.kakao.com/v2/local/search/address.json",
            params={"query": q, "size": 8},
            headers={"Authorization": f"KakaoAK {kakao_key}"},
            timeout=GEO_TIMEOUT_SECONDS,
        )
        if resp.status_code != 200:
            return None
        docs = resp.json().get("documents") or []
        results: list[dict] = []
        seen: set[str] = set()
        for doc in docs:
            addr = doc.get("address") or {}
            name = _format_kakao_region(addr) or str(doc.get("address_name") or "").strip()[:80]
            try:
                lat = float(doc["y"])
                lng = float(doc["x"])
            except (KeyError, TypeError, ValueError):
                continue
            if name and name not in seen:
                seen.add(name)
                results.append({"region_name": name, "lat": round(lat, 6), "lng": round(lng, 6)})
        return results
    except Exception:
        logger.debug("Kakao address search fallback triggered", exc_info=True)
    return None


def _search_via_nominatim(q: str) -> list[dict] | None:
    try:
        resp = httpx.get(
            "https://nominatim.openstreetmap.org/search",
            params={"q": q, "format": "jsonv2", "addressdetails": 1, "countrycodes": "kr", "limit": 8},
            headers=_NOMINATIM_HEADERS,
            timeout=GEO_TIMEOUT_SECONDS,
        )
        if resp.status_code != 200:
            return None
        items = resp.json() or []
        results: list[dict] = []
        seen: set[str] = set()
        for item in items:
            name = _format_nominatim_address(item.get("address") or {}, str(item.get("display_name") or ""))
            try:
                lat = float(item["lat"])
                lng = float(item["lon"])
            except (KeyError, TypeError, ValueError):
                continue
            if name and name not in seen:
                seen.add(name)
                results.append({"region_name": name, "lat": round(lat, 6), "lng": round(lng, 6)})
        return results
    except Exception:
        logger.debug("Nominatim address search failed", exc_info=True)
    return None


def search_regions(q: str, *, limiter_key: str) -> list[dict]:
    """동네 이름으로 후보 목록(최대 8건)을 검색한다."""
    _check_geo_rate_limit(limiter_key)
    cleaned = " ".join(q.strip().split())
    if not cleaned:
        return []
    kakao_key = (get_settings().KAKAO_CLIENT_ID or "").strip()
    if kakao_key:
        kakao_results = _search_via_kakao(cleaned, kakao_key)
        if kakao_results:
            return kakao_results
    nom_results = _search_via_nominatim(cleaned)
    if nom_results is not None:
        return nom_results
    raise ServiceUnavailableError("동네 검색에 실패했습니다. 잠시 후 다시 시도해 주세요.")


def get_user_location(db: Session, user_id: int) -> UserLocation | None:
    """사용자의 내 동네 설정을 조회한다(없으면 None)."""
    return db.scalar(select(UserLocation).where(UserLocation.user_id == user_id))


def upsert_user_location(db: Session, user: User, data: UserLocationUpdate) -> UserLocation:
    """사용자의 내 동네를 저장하거나 갱신한다. GPS 인증 시 verified_at에 현재 시각을 기록한다."""
    now = datetime.now(UTC)
    row = get_user_location(db, user.id)
    verified_at = now if data.verified else None
    if row is None:
        row = UserLocation(
            user_id=user.id,
            region_name=data.region_name,
            lat=round(data.lat, 6),
            lng=round(data.lng, 6),
            verified_at=verified_at,
            updated_at=now,
        )
        db.add(row)
    else:
        row.region_name = data.region_name
        row.lat = round(data.lat, 6)
        row.lng = round(data.lng, 6)
        row.verified_at = verified_at
        row.updated_at = now
    db.commit()
    db.refresh(row)
    return row


def delete_user_location(db: Session, user: User) -> None:
    """사용자의 내 동네 설정을 해제한다."""
    db.execute(delete(UserLocation).where(UserLocation.user_id == user.id))
    db.commit()


def set_post_location(db: Session, post_id: int, data: LocationInput | None) -> None:
    """게시글의 거래 희망 동네를 저장·갱신하거나, None이면 제거한다(커밋은 호출자가 맡는다)."""
    row = db.scalar(select(PostLocation).where(PostLocation.post_id == post_id))
    if data is None:
        if row is not None:
            db.delete(row)
        return
    if row is None:
        db.add(
            PostLocation(
                post_id=post_id,
                region_name=data.region_name,
                lat=round(data.lat, 6),
                lng=round(data.lng, 6),
            )
        )
    else:
        row.region_name = data.region_name
        row.lat = round(data.lat, 6)
        row.lng = round(data.lng, 6)
