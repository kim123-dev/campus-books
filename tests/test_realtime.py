"""실시간 쪽지·알림 SSE(GET /events/stream 및 realtime_service) 테스트."""

import asyncio

from fastapi.testclient import TestClient

from app.services import realtime_service


def test_events_stream_requires_auth(client: TestClient) -> None:
    assert client.get("/events/stream").status_code == 401


def test_realtime_broker_delivers_and_cleans_up() -> None:
    async def run() -> None:
        assert realtime_service.subscriber_count(42) == 0
        async with realtime_service.subscribe(42) as queue:
            assert realtime_service.subscriber_count(42) == 1
            realtime_service.publish(42, "message", {"conversation_id": 7, "message_id": 99})
            # 다른 사용자에게는 전달되지 않는다.
            realtime_service.publish(999, "alert", {"post_id": 1})
            event = await asyncio.wait_for(queue.get(), timeout=1.0)
            assert event == {"type": "message", "conversation_id": 7, "message_id": 99}
            assert queue.empty()
        assert realtime_service.subscriber_count(42) == 0

    asyncio.run(run())


def test_sending_message_publishes_realtime_event(
    client: TestClient,
    auth_headers: dict[str, str],
    make_auth_headers,
    create_post,
    monkeypatch,
) -> None:
    published: list[tuple[int, str, dict | None]] = []
    monkeypatch.setattr(
        realtime_service,
        "publish",
        lambda uid, etype, payload=None: published.append((uid, etype, payload)),
    )

    seller_id = client.get("/users/me", headers=auth_headers).json()["id"]
    post = create_post(auth_headers, title="컴퓨터 네트워크")

    buyer_headers = make_auth_headers("buyer-sse@campus.ac.kr", "구매자SSE")
    conv = client.post(f"/posts/{post['id']}/conversations", headers=buyer_headers).json()

    msg = client.post(
        f"/conversations/{conv['id']}/messages",
        json={"content": "안녕하세요, 구매 희망합니다!"},
        headers=buyer_headers,
    )
    assert msg.status_code == 201
    assert any(
        uid == seller_id and etype == "message" and (payload or {}).get("conversation_id") == conv["id"]
        for uid, etype, payload in published
    )


def test_book_alert_match_publishes_realtime_event(
    client: TestClient,
    auth_headers: dict[str, str],
    make_auth_headers,
    create_post,
    monkeypatch,
) -> None:
    published: list[tuple[int, str, dict | None]] = []
    monkeypatch.setattr(
        realtime_service,
        "publish",
        lambda uid, etype, payload=None: published.append((uid, etype, payload)),
    )

    watcher_headers = make_auth_headers("watcher-sse@campus.ac.kr", "알림대기자")
    watcher_id = client.get("/users/me", headers=watcher_headers).json()["id"]
    assert client.post("/users/me/alerts", json={"keyword": "알고리즘"}, headers=watcher_headers).status_code == 201

    post = create_post(auth_headers, title="쉽게 배우는 알고리즘", book_title="쉽게 배우는 알고리즘")
    assert any(
        uid == watcher_id and etype == "alert" and (payload or {}).get("post_id") == post["id"]
        for uid, etype, payload in published
    )
