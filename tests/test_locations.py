"""당근 스타일 위치 서비스(내 동네 GPS 인증·동네 검색·반경 필터·거리순 정렬) 테스트."""

from fastapi.testclient import TestClient

from app.services import location_service


def test_reverse_and_search_locations(client: TestClient, monkeypatch) -> None:
    location_service.reset_rate_limits()
    monkeypatch.setattr(location_service, "_reverse_via_kakao", lambda lat, lng, key: None)
    monkeypatch.setattr(location_service, "_reverse_via_nominatim", lambda lat, lng: "관악구 신림동")
    monkeypatch.setattr(
        location_service,
        "_search_via_nominatim",
        lambda q: [{"region_name": "관악구 신림동", "lat": 37.4842, "lng": 126.9296}],
    )

    rev = client.get("/locations/reverse", params={"lat": 37.4842, "lng": 126.9296})
    assert rev.status_code == 200
    assert rev.json()["region_name"] == "관악구 신림동"

    # 범위 밖 좌표는 422
    assert client.get("/locations/reverse", params={"lat": 95.0, "lng": 127.0}).status_code == 422

    searched = client.get("/locations/search", params={"q": "신림동"})
    assert searched.status_code == 200
    assert searched.json()["items"] == [{"region_name": "관악구 신림동", "lat": 37.4842, "lng": 126.9296}]


def test_my_location_crud_and_gps_verification(client: TestClient, auth_headers) -> None:
    assert client.get("/users/me/location").status_code == 401
    assert client.get("/users/me/location", headers=auth_headers).json() is None

    # 1) 동네 검색으로 수동 저장 -> verified=False
    saved = client.put(
        "/users/me/location",
        json={"region_name": "관악구 신림동", "lat": 37.4842, "lng": 126.9296, "verified": False},
        headers=auth_headers,
    )
    assert saved.status_code == 200
    body = saved.json()
    assert body["region_name"] == "관악구 신림동"
    assert body["verified"] is False
    assert body["verified_at"] is None

    # 2) GPS 동네 인증 -> verified=True, verified_at 기록
    verified = client.put(
        "/users/me/location",
        json={"region_name": "관악구 봉천동", "lat": 37.4812, "lng": 126.9527, "verified": True},
        headers=auth_headers,
    )
    assert verified.status_code == 200
    v_body = verified.json()
    assert v_body["region_name"] == "관악구 봉천동"
    assert v_body["verified"] is True
    assert v_body["verified_at"] is not None

    # 3) 해제
    assert client.delete("/users/me/location", headers=auth_headers).status_code == 204
    assert client.get("/users/me/location", headers=auth_headers).json() is None


def test_post_location_radius_filter_and_distance_sort(client: TestClient, auth_headers) -> None:
    # 기준점: 서울대입구역(37.4812, 126.9527)
    base_lat, base_lng = 37.4812, 126.9527

    def _create(title: str, location: dict | None = None) -> dict:
        payload = {
            "title": title,
            "book_title": "자료구조",
            "condition": "GOOD",
            "price": 15000,
        }
        if location is not None:
            payload["location"] = location
        res = client.post("/posts", json=payload, headers=auth_headers)
        assert res.status_code == 201, res.text
        return res.json()

    # 0.8km 거리 (관악구 봉천동 인근)
    near = _create("가까운 교재", {"region_name": "관악구 봉천동", "lat": 37.4865, "lng": 126.9580})
    # 약 3.6km 거리 (동작구 사당동 인근)
    mid = _create("중간 교재", {"region_name": "동작구 사당동", "lat": 37.4765, "lng": 126.9816})
    # 약 12km 거리 (강남구 삼성동 인근)
    far = _create("먼 교재", {"region_name": "강남구 삼성동", "lat": 37.5088, "lng": 127.0631})
    # 위치 없는 글
    no_loc = _create("위치 없는 교재", None)

    assert near["location"]["region_name"] == "관악구 봉천동"
    assert no_loc["location"] is None

    # 1) 반경 2km 필터 -> 가까운 교재만 포함
    r2 = client.get("/posts", params={"lat": base_lat, "lng": base_lng, "radius_km": 2})
    assert r2.status_code == 200
    assert [item["id"] for item in r2.json()["items"]] == [near["id"]]
    assert r2.json()["items"][0]["distance_km"] < 2.0

    # 2) 반경 5km 필터 + 가까운 순 정렬 -> 가까운 교재, 중간 교재 순
    r5 = client.get(
        "/posts",
        params={"lat": base_lat, "lng": base_lng, "radius_km": 5, "sort": "distance"},
    )
    assert [item["id"] for item in r5.json()["items"]] == [near["id"], mid["id"]]

    # 3) 반경 없이 가까운 순 정렬 -> 가까운 → 중간 → 먼 → 위치 없는 글 순
    all_dist = client.get(
        "/posts",
        params={"lat": base_lat, "lng": base_lng, "sort": "distance"},
    )
    assert [item["id"] for item in all_dist.json()["items"]] == [
        near["id"],
        mid["id"],
        far["id"],
        no_loc["id"],
    ]
    assert all_dist.json()["items"][-1]["distance_km"] is None

    # 4) 글 수정으로 위치 해제(null)
    patched = client.patch(f"/posts/{near['id']}", json={"location": None}, headers=auth_headers)
    assert patched.status_code == 200
    assert patched.json()["location"] is None


def test_geolocation_permissions_policy_allows_self(client: TestClient) -> None:
    res = client.get("/health")
    assert "geolocation=(self)" in res.headers.get("permissions-policy", "")
