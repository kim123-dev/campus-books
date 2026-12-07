"""실시간 쪽지·알림 Server-Sent Events(SSE) 스트림 라우터.

URL 쿼리에 JWT를 넣으면 서버 로그에 남을 수 있으므로, 프론트가 fetch 스트림으로
Authorization: Bearer 헤더를 붙여 연결한다.
"""

from __future__ import annotations

import asyncio
import inspect
import json
import time
from collections.abc import AsyncIterator
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import StreamingResponse

from app.core.database import get_db
from app.core.deps import get_current_user
from app.core.security import oauth2_scheme
from app.services import realtime_service

router = APIRouter(prefix="/events", tags=["events"])

HEARTBEAT_SECONDS = 25.0
# JWT 만료·비밀번호 변경·계정 정지가 반영되도록 연결 최대 수명을 60분으로 제한해 재인증을 유도한다.
MAX_CONNECTION_SECONDS = 3600.0


def _authenticate_sse_user_id(request: Request, token: str | None) -> int:
    """SSE 연결 시작 시 짧은 DB 세션만 열어 인증을 끝내고 스트림 진입 전 즉시 반납한다.

    FastAPI의 Depends(get_db)를 StreamingResponse 엔드포인트에 직접 걸면 스트림이 닫힐 때까지
    DB 커넥션을 점유해 커넥션 풀이 고갈되므로, 여기서 수동으로 열고 바로 닫는다.
    """
    db_provider = request.app.dependency_overrides.get(get_db, get_db)
    provided = db_provider()
    if inspect.isgenerator(provided):
        db = next(provided)
        try:
            user = get_current_user(token=token, db=db)
            return user.id
        finally:
            try:
                next(provided)
            except StopIteration:
                pass
            else:
                provided.close()
    # 테스트에서 dependency_overrides[get_db]가 Session을 직접 반환하는 경우를 지원한다.
    user = get_current_user(token=token, db=provided)
    return user.id


@router.get(
    "/stream",
    summary="실시간 쪽지·알림 SSE 스트림 (Authorization: Bearer 헤더 인증)",
    responses={
        401: {"description": "로그인 필요"},
        429: {"description": "사용자 동시 SSE 연결 상한 초과"},
        503: {"description": "서버 전체 SSE 연결 상한 초과"},
    },
)
async def stream_events(
    token: Annotated[str | None, Depends(oauth2_scheme)],
    request: Request,
) -> StreamingResponse:
    user_id = await run_in_threadpool(_authenticate_sse_user_id, request, token)
    try:
        realtime_service.check_capacity(user_id)
    except realtime_service.SSELimitError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc

    async def event_generator() -> AsyncIterator[str]:
        deadline = time.monotonic() + MAX_CONNECTION_SECONDS
        try:
            async with realtime_service.subscribe(user_id) as queue:
                # WebKit/Safari·프록시가 작은 첫 청크를 버퍼링하지 않도록 2KB 주석 패딩과 연결 이벤트를 먼저 보낸다.
                yield ":" + (" " * 2048) + "\n\n"
                yield 'event: connected\ndata: {"ok":true}\n\n'
                while not await request.is_disconnected():
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    try:
                        event = await asyncio.wait_for(
                            queue.get(), timeout=min(HEARTBEAT_SECONDS, remaining)
                        )
                    except TimeoutError:
                        if time.monotonic() >= deadline:
                            break
                        yield ": ping\n\n"
                        continue
                    yield f"data: {json.dumps(event, ensure_ascii=False)}\n\n"
        except realtime_service.SSELimitError:
            return

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream; charset=utf-8",
        headers={
            "Cache-Control": "no-cache, no-transform",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
