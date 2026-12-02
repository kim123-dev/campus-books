"""교재 상태 체크 태그(post_tags) 및 거래 방식·희망 장소(post_trade_options) API 테스트."""

from fastapi.testclient import TestClient


def test_post_tags_create_read_update_and_dedup(
    client: TestClient, auth_headers: dict, create_post
) -> None:
    created = create_post(
        auth_headers,
        title="태그 테스트 교재",
        tags=["NO_WRITING", "WITH_SOLUTIONS", "NO_WRITING"],
    )
    assert created["tags"] == ["NO_WRITING", "WITH_SOLUTIONS"]

    detail = client.get(f"/posts/{created['id']}").json()
    assert detail["tags"] == ["NO_WRITING", "WITH_SOLUTIONS"]

    updated = client.patch(
        f"/posts/{created['id']}",
        json={"tags": ["PENCIL_NOTES", "BOUND_SPLIT"]},
        headers=auth_headers,
    )
    assert updated.status_code == 200
    assert updated.json()["tags"] == ["PENCIL_NOTES", "BOUND_SPLIT"]

    # 빈 배열로 태그 해제
    cleared = client.patch(f"/posts/{created['id']}", json={"tags": []}, headers=auth_headers)
    assert cleared.status_code == 200 and cleared.json()["tags"] == []

    # 허용되지 않은 태그는 422
    bad = client.patch(f"/posts/{created['id']}", json={"tags": ["UNKNOWN_TAG"]}, headers=auth_headers)
    assert bad.status_code == 422
