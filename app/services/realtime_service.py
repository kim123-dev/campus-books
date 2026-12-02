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

_lock = threading.Lock()
_subscribers: dict[int, set[tuple[asyncio.AbstractEventLoop, asyncio.Queue[dict[str, Any]]]]] = defaultdict(set)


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


@asynccontextmanager
async def subscribe(user_id: int) -> AsyncIterator[asyncio.Queue[dict[str, Any]]]:
    """특정 사용자의 실시간 이벤트 큐를 구독한다. 연결이 끊기면 자동으로 정리한다."""
    loop = asyncio.get_running_loop()
    queue: asyncio.Queue[dict[str, Any]] = asyncio.Queue(maxsize=MAX_QUEUE_SIZE)
    entry = (loop, queue)
    with _lock:
        _subscribers[user_id].add(entry)
    try:
        yield queue
    finally:
        with _lock:
            subs = _subscribers.get(user_id)
            if subs is not None:
                subs.discard(entry)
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
