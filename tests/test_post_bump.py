"""판매글 끌올(POST /posts/{post_id}/bump) 통합 테스트."""

from datetime import UTC, datetime, timedelta

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Post, PostBump


def _age_post(db_session: Session, post_id: int, hours: int) -> None:
    row = db_session.get(Post, post_id)
    row.created_at = datetime.now(UTC) - timedelta(hours=hours)
    db_session.commit()


def test_bump_requires_72h_cooldown_and_moves_post_to_top(
    client: TestClient,
    db_session: Session,
    auth_headers: dict[str, str],
    create_post,
) -> None:
    older = create_post(auth_headers, title="오래된 전공책", price=10000)
    newer = create_post(auth_headers, title="방금 올린 전공책", price=15000)
    assert older["bumped_at"] is None
    assert older["bump_count"] == 0

    # 작성 직후에는 72시간 쿨다운으로 끌올 불가(400)
    too_soon = client.post(f"/posts/{older['id']}/bump", headers=auth_headers)
    assert too_soon.status_code == 400
    assert "3일" in too_soon.json()["detail"]

    # 오래된 글의 작성 시각을 73시간 전, 최신 글은 1시간 전으로 설정
    _age_post(db_session, older["id"], 73)
    _age_post(db_session, newer["id"], 1)

    # 끌올 전에는 newer가 먼저
    before_ids = [item["id"] for item in client.get("/posts").json()["items"]]
    assert before_ids.index(newer["id"]) < before_ids.index(older["id"])

    # 끌올 성공 → bumped_at 갱신, bump_count=1
    bumped = client.post(f"/posts/{older['id']}/bump", headers=auth_headers)
    assert bumped.status_code == 200
    data = bumped.json()
    assert data["bumped_at"] is not None
    assert data["bump_count"] == 1

    # 끌올 후에는 older가 목록 최상단
    after_items = client.get("/posts").json()["items"]
    assert after_items[0]["id"] == older["id"]
    assert after_items[0]["bumped_at"] is not None
    assert after_items[0]["bump_count"] == 1

    # 직후 재끌올은 400
    assert client.post(f"/posts/{older['id']}/bump", headers=auth_headers).status_code == 400

    # 73시간 경과 후 두 번째 끌올 성공 → bump_count=2
    bump_row = db_session.get(PostBump, older["id"])
    bump_row.bumped_at = datetime.now(UTC) - timedelta(hours=73)
    db_session.commit()

    second = client.post(f"/posts/{older['id']}/bump", headers=auth_headers)
    assert second.status_code == 200
    assert second.json()["bump_count"] == 2


def test_bump_permissions_and_status_rules(
    client: TestClient,
    db_session: Session,
    auth_headers: dict[str, str],
    make_auth_headers,
    create_post,
) -> None:
    post = create_post(auth_headers, title="선형대수학")
    _age_post(db_session, post["id"], 80)

    # 비로그인 401, 타인 403, 없는 글 404
    assert client.post(f"/posts/{post['id']}/bump").status_code == 401
    other_headers = make_auth_headers("other@campus.ac.kr", "다른학생")
    assert client.post(f"/posts/{post['id']}/bump", headers=other_headers).status_code == 403
    assert client.post("/posts/999999/bump", headers=auth_headers).status_code == 404

    # 예약 중·판매 완료 글은 400
    assert client.patch(f"/posts/{post['id']}/status", json={"status": "RESERVED"}, headers=auth_headers).status_code == 200
    assert client.post(f"/posts/{post['id']}/bump", headers=auth_headers).status_code == 400

    assert client.patch(f"/posts/{post['id']}/status", json={"status": "SOLD"}, headers=auth_headers).status_code == 200
    assert client.post(f"/posts/{post['id']}/bump", headers=auth_headers).status_code == 400


def test_deleting_bumped_post_removes_bump_row(
    client: TestClient,
    db_session: Session,
    auth_headers: dict[str, str],
    create_post,
) -> None:
    post = create_post(auth_headers, title="삭제할 교재")
    _age_post(db_session, post["id"], 80)
    assert client.post(f"/posts/{post['id']}/bump", headers=auth_headers).status_code == 200
    assert db_session.scalar(select(PostBump).where(PostBump.post_id == post["id"])) is not None

    assert client.delete(f"/posts/{post['id']}", headers=auth_headers).status_code == 204
    db_session.expire_all()
    assert db_session.scalar(select(PostBump).where(PostBump.post_id == post["id"])) is None
