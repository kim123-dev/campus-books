"""사용자별 실시간 이벤트(SSE) 인메모리 브로커.

FastAPI 동기 라우터(스레드풀)에서 메시지를 저장한 직후 비동기 SSE 스트림으로 안전하게 이벤트를
전달할 수 있도록 asyncio.AbstractEventLoop.call_soon_threadsafe를 사용한다.
단일 인스턴스(Railway replicas=1) 환경에서 추가 인프라·환경변수 없이 실시간 쪽지·알림을 제공한다.
"""

from __future__ import annotations

import asyncio
import threading
from collections import defaultdict
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

MAX_QUEUE_SIZE = 32
# 단일 인스턴스(Railway 1GB RAM) 보호용 SSE 연결 상한.
# Uvicorn --limit-concurrency(300)의 절반 이하로 묶어 일반 API 자리를 침범하지 않게 한다.
MAX_CONNECTIONS_PER_USER = 5
MAX_TOTAL_CONNECTIONS = 150

_lock = threading.Lock()
_subscribers: dict[int, set[tuple[asyncio.AbstractEventLoop, asyncio.Queue[dict[str, Any]]]]] = defaultdict(set)
_total_connections = 0


class SSELimitError(Exception):
    """SSE 동시 연결 상한 초과 시 발생. status_code로 사용자별(429)·전체(503)를 구분한다."""

    def __init__(self, detail: str, status_code: int) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code


def _enqueue(queue: asyncio.Queue[dict[str, Any]], event: dict[str, Any]) -> None:
    """큐가 가득 찬 느린 클라이언트는 가장 오래된 이벤트를 버리고 최신 이벤트를 넣는다."""
    if queue.full():
        try:
            queue.get_nowait()
        except asyncio.QueueEmpty:
            pass
    try:
        queue.put_nowait(event)
    except asyncio.QueueFull:
        pass


def check_capacity(user_id: int) -> None:
    """새 SSE 연결을 열기 전 전체·사용자별 상한을 미리 검사해 200 응답 전에 거절한다."""
    with _lock:
        if _total_connections >= MAX_TOTAL_CONNECTIONS:
            raise SSELimitError("실시간 연결이 혼잡합니다. 잠시 후 다시 시도해 주세요.", 503)
        if len(_subscribers.get(user_id, ())) >= MAX_CONNECTIONS_PER_USER:
            raise SSELimitError("동시 실시간 연결 수가 너무 많습니다. 다른 탭을 닫고 다시 시도해 주세요.", 429)


@asynccontextmanager
async def subscribe(user_id: int) -> AsyncIterator[asyncio.Queue[dict[str, Any]]]:
    """특정 사용자의 실시간 이벤트 큐를 구독한다. 연결이 끊기면 자동으로 정리한다."""
    global _total_connections
    loop = asyncio.get_running_loop()
    queue: asyncio.Queue[dict[str, Any]] = asyncio.Queue(maxsize=MAX_QUEUE_SIZE)
    entry = (loop, queue)
    with _lock:
        if _total_connections >= MAX_TOTAL_CONNECTIONS:
            raise SSELimitError("실시간 연결이 혼잡합니다. 잠시 후 다시 시도해 주세요.", 503)
        if len(_subscribers.get(user_id, ())) >= MAX_CONNECTIONS_PER_USER:
            raise SSELimitError("동시 실시간 연결 수가 너무 많습니다. 다른 탭을 닫고 다시 시도해 주세요.", 429)
        _subscribers[user_id].add(entry)
        _total_connections += 1
    try:
        yield queue
    finally:
        with _lock:
            subs = _subscribers.get(user_id)
            if subs is not None and entry in subs:
                subs.discard(entry)
                _total_connections = max(0, _total_connections - 1)
                if not subs:
                    _subscribers.pop(user_id, None)


def publish(user_id: int, event_type: str, payload: dict[str, Any] | None = None) -> None:
    """대상 사용자의 모든 열린 SSE 연결에 이벤트를 발행한다. 구독자가 없어도 안전하게 무시한다."""
    with _lock:
        targets = list(_subscribers.get(user_id, ()))
    if not targets:
        return
    event: dict[str, Any] = {"type": event_type, **(payload or {})}
    for loop, queue in targets:
        if loop.is_closed():
            continue
        try:
            loop.call_soon_threadsafe(_enqueue, queue, event)
        except RuntimeError:
            pass


def subscriber_count(user_id: int) -> int:
    """테스트용: 특정 사용자의 현재 활성 SSE 구독 수."""
    with _lock:
        return len(_subscribers.get(user_id, ()))


def total_subscriber_count() -> int:
    """테스트용: 전체 활성 SSE 구독 수."""
    with _lock:
        return _total_connections
