"""실시간 쪽지·알림 Server-Sent Events(SSE) 스트림 라우터.

URL 쿼리에 JWT를 넣으면 서버 로그에 남을 수 있으므로, 프론트가 fetch 스트림으로
Authorization: Bearer 헤더를 붙여 연결한다.
"""

from __future__ import annotations

import asyncio
import json
from collections.abc import AsyncIterator

from fastapi import APIRouter, Request
from fastapi.responses import StreamingResponse

from app.core.deps import CurrentUser
from app.services import realtime_service

router = APIRouter(prefix="/events", tags=["events"])

HEARTBEAT_SECONDS = 25.0


@router.get(
    "/stream",
    summary="실시간 쪽지·알림 SSE 스트림 (Authorization: Bearer 헤더 인증)",
    responses={401: {"description": "로그인 필요"}},
)
async def stream_events(current_user: CurrentUser, request: Request) -> StreamingResponse:
    user_id = current_user.id

    async def event_generator() -> AsyncIterator[str]:
        # WebKit/Safari·프록시가 작은 첫 청크를 버퍼링하지 않도록 2KB 주석 패딩과 연결 이벤트를 먼저 보낸다.
        yield ":" + (" " * 2048) + "\n\n"
        yield 'event: connected\ndata: {"ok":true}\n\n'
        async with realtime_service.subscribe(user_id) as queue:
            while not await request.is_disconnected():
                try:
                    event = await asyncio.wait_for(queue.get(), timeout=HEARTBEAT_SECONDS)
                except TimeoutError:
                    yield ": ping\n\n"
                    continue
                yield f"data: {json.dumps(event, ensure_ascii=False)}\n\n"

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream; charset=utf-8",
        headers={
            "Cache-Control": "no-cache, no-transform",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
