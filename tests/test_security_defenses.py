"""비용 악용·도배 방어(회원가입·글쓰기 속도 제한) 및 HTTP 보안 응답 헤더 테스트."""

from fastapi.testclient import TestClient

from app.services import signup_rate_limit
from tests.conftest import SECURITY_QUESTION, TEST_PASSWORD


def test_signup_rate_limit_blocks_after_cap(client: TestClient) -> None:
    for i in range(signup_rate_limit.MAX_SIGNUPS_PER_IP):
        res = client.post(
            "/auth/signup",
            json={
                "email": f"bot{i}@campus.ac.kr",
                "password": TEST_PASSWORD,
                "nickname": f"봇유저{i}",
                "security_question": SECURITY_QUESTION,
            },
        )
        assert res.status_code == 201

    blocked = client.post(
        "/auth/signup",
        json={
            "email": "bot_over@campus.ac.kr",
            "password": TEST_PASSWORD,
            "nickname": "봇초과",
            "security_question": SECURITY_QUESTION,
        },
    )
    assert blocked.status_code == 429
    assert int(blocked.headers["retry-after"]) >= 1


def test_post_create_rate_limit_blocks_after_10_in_10m(
    client: TestClient, auth_headers: dict, create_post, post_payload
) -> None:
    for i in range(10):
        create_post(auth_headers, title=f"도배테스트{i}")

    blocked = client.post("/posts", json={**post_payload, "title": "도배초과"}, headers=auth_headers)
    assert blocked.status_code == 429
    assert int(blocked.headers["retry-after"]) >= 1


def test_security_headers_present_on_html_and_api(client: TestClient) -> None:
    for path in ("/health", "/static/index.html"):
        res = client.get(path)
        assert res.status_code == 200
        assert res.headers["x-content-type-options"] == "nosniff"
        assert res.headers["x-frame-options"] == "DENY"
        assert res.headers["referrer-policy"] == "strict-origin-when-cross-origin"
        assert "default-src 'self'" in res.headers["content-security-policy"]
        assert "frame-ancestors 'none'" in res.headers["content-security-policy"]
