"""비슷한 교재 시세(평균·최저·최고가) 조회 API 테스트."""

from fastapi.testclient import TestClient


def test_price_stats_computes_avg_min_max_and_sold(
    client: TestClient, auth_headers: dict, create_post
) -> None:
    p1 = create_post(auth_headers, title="자료구조1", book_title="C언어로 쉽게 풀어쓴 자료구조", price=10000)
    p2 = create_post(auth_headers, title="자료구조2", book_title="C언어로 쉽게 풀어쓴 자료구조 3판", price=16000)
    p3 = create_post(auth_headers, title="자료구조3", book_title="C언어로 쉽게 풀어쓴 자료구조", price=19000)
    # 무료 나눔(0원)은 유료 시세 평균에서 제외된다.
    create_post(auth_headers, title="자료구조 나눔", book_title="C언어로 쉽게 풀어쓴 자료구조", price=0)
    # 다른 교재는 포함되지 않는다.
    create_post(auth_headers, title="운영체제", book_title="공룡책 운영체제", price=30000)

    # p2를 판매 완료로 전환
    res_sold = client.patch(f"/posts/{p2['id']}/status", json={"status": "SOLD"}, headers=auth_headers)
    assert res_sold.status_code == 200

    res = client.get("/posts/price-stats", params={"book_title": "자료구조"})
    assert res.status_code == 200
    assert res.json() == {
        "count": 3,
        "avg_price": 15000,
        "min_price": 10000,
        "max_price": 19000,
        "sold_count": 1,
        "sold_avg_price": 16000,
    }

    # 자기 자신 제외(exclude_post_id)
    res_ex = client.get(
        "/posts/price-stats",
        params={"book_title": "자료구조", "exclude_post_id": p1["id"]},
    )
    assert res_ex.status_code == 200
    assert res_ex.json() == {
        "count": 2,
        "avg_price": 17500,
        "min_price": 16000,
        "max_price": 19000,
        "sold_count": 1,
        "sold_avg_price": 16000,
    }


def test_price_stats_empty_and_validation(client: TestClient) -> None:
    res = client.get("/posts/price-stats", params={"book_title": "없는교재XYZ"})
    assert res.status_code == 200
    assert res.json() == {
        "count": 0,
        "avg_price": None,
        "min_price": None,
        "max_price": None,
        "sold_count": 0,
        "sold_avg_price": None,
    }

    # 1글자는 422
    short = client.get("/posts/price-stats", params={"book_title": "가"})
    assert short.status_code == 422
