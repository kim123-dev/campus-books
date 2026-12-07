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


def test_realtime_enforces_per_user_and_global_connection_limits(monkeypatch) -> None:
    monkeypatch.setattr(realtime_service, "MAX_CONNECTIONS_PER_USER", 2)
    monkeypatch.setattr(realtime_service, "MAX_TOTAL_CONNECTIONS", 3)

    async def run() -> None:
        async with realtime_service.subscribe(101):
            async with realtime_service.subscribe(101):
                assert realtime_service.subscriber_count(101) == 2
                assert realtime_service.total_subscriber_count() == 2
                try:
                    async with realtime_service.subscribe(101):
                        raise AssertionError("사용자당 상한을 넘었는데 허용됨")
                except realtime_service.SSELimitError as exc:
                    assert exc.status_code == 429

                # 다른 사용자는 전체 상한(3)까지 1개 더 열 수 있다.
                async with realtime_service.subscribe(102):
                    assert realtime_service.total_subscriber_count() == 3
                    try:
                        async with realtime_service.subscribe(103):
                            raise AssertionError("전체 상한을 넘었는데 허용됨")
                    except realtime_service.SSELimitError as exc:
                        assert exc.status_code == 503

        assert realtime_service.subscriber_count(101) == 0
        assert realtime_service.total_subscriber_count() == 0

    asyncio.run(run())


def test_events_stream_closes_db_session_before_streaming_and_honors_max_lifetime(
    client: TestClient, auth_headers: dict[str, str], monkeypatch
) -> None:
    from app.core.database import get_db
    from app.main import app
    from app.routers import events as events_router

    original_override = app.dependency_overrides[get_db]
    lifecycle: list[str] = []

    def tracking_get_db():
        provided = original_override()
        db = next(provided) if hasattr(provided, "__next__") else provided
        lifecycle.append("opened")
        try:
            yield db
        finally:
            lifecycle.append("closed")
            if hasattr(provided, "__next__"):
                try:
                    next(provided)
                except StopIteration:
                    pass

    monkeypatch.setitem(app.dependency_overrides, get_db, tracking_get_db)
    # 짧은 수명으로 스트림이 자동 종료되며 연결이 정리되는지 함께 확인한다.
    monkeypatch.setattr(events_router, "MAX_CONNECTION_SECONDS", 0.05)
    monkeypatch.setattr(events_router, "HEARTBEAT_SECONDS", 0.02)

    with client.stream("GET", "/events/stream", headers=auth_headers) as response:
        assert response.status_code == 200
        # 스트림 본문을 읽기 시작할 때 이미 인증용 DB 세션이 반납(closed)되어 있어야 한다.
        assert lifecycle == ["opened", "closed"]
        body = "".join(response.iter_text())
        assert "event: connected" in body

    assert realtime_service.total_subscriber_count() == 0
