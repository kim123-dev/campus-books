"""2단계: SSE·바이너리 제외 선택적 GZip 응답 압축 미들웨어 테스트."""

from fastapi.testclient import TestClient


def test_gzip_compresses_large_static_and_json_responses(
    client: TestClient, auth_headers: dict, create_post
) -> None:
    # 1) 큰 정적 CSS 파일은 GZip 압축되어 내려온다.
    css_res = client.get("/static/css/style.css", headers={"Accept-Encoding": "gzip"})
    assert css_res.status_code == 200
    assert css_res.headers.get("content-encoding") == "gzip"
    assert "Campus Books" in css_res.text

    # 2) 500바이트 이상의 API JSON 응답도 GZip 압축된다.
    for i in range(4):
        create_post(auth_headers, title=f"압축테스트교재{i}", description="충분한 길이의 설명 " * 10)
    api_res = client.get("/posts", headers={"Accept-Encoding": "gzip"})
    assert api_res.status_code == 200
    assert api_res.headers.get("content-encoding") == "gzip"
    assert api_res.json()["total"] == 4


def test_gzip_skips_small_responses_and_sse_paths(client: TestClient) -> None:
    # 1) 500바이트 미만인 /health 응답은 압축하지 않는다.
    small_res = client.get("/health", headers={"Accept-Encoding": "gzip"})
    assert small_res.status_code == 200
    assert small_res.headers.get("content-encoding") is None

    # 2) /events/* 경로는 GZip 미들웨어를 우회한다.
    sse_unauth = client.get("/events/stream", headers={"Accept-Encoding": "gzip"})
    assert sse_unauth.headers.get("content-encoding") is None
