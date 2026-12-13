import html
import logging
import mimetypes
import re
import time
import uuid
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated

from fastapi import Depends, FastAPI, Request, status
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse, Response
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session
from starlette.types import ASGIApp, Receive, Scope, Send

import app.models  # noqa: F401  모델을 등록해야 create_all이 테이블을 만든다.
from app.core.config import get_settings
from app.core.database import Base, SessionLocal, engine, get_db
from app.core.exceptions import (
    AuthenticationError,
    BadRequestError,
    ConflictError,
    ForbiddenError,
    ImageTooLargeError,
    NotFoundError,
    PayloadTooLargeError,
    ServiceUnavailableError,
    TooManyRequestsError,
    UnprocessableError,
)
from app.core.static_assets import NO_CACHE, StaticAssets
from app.models import Post
from app.routers import (
    admin,
    admin_content,
    admin_schools,
    admin_users,
    alerts,
    appointments,
    auth,
    blocks,
    conversations,
    events,
    images,
    internal_backup,
    locations,
    oauth,
    pending_images,
    posts,
    price_offers,
    profiles,
    reports,
    reviews,
    schools,
    translate,
    users,
    wishlist,
)
from app.services import pending_image_service, school_service
from app.services.image_service import MAX_IMAGE_BYTES

logger = logging.getLogger(__name__)

# 실행 위치와 상관없이 프로젝트 루트의 static/ 폴더를 가리키도록 이 파일 기준으로 잡는다.
STATIC_DIR = Path(__file__).resolve().parent.parent / "static"

# Windows는 레지스트리 설정에 따라 .js를 text/plain으로 알려주는 경우가 있다.
# 그러면 브라우저가 ES 모듈 실행을 거부하므로 MIME 타입을 직접 지정한다.
mimetypes.add_type("application/javascript", ".js")
mimetypes.add_type("text/css", ".css")


# MVP에서는 마이그레이션 도구 없이 서버 시작 시 없는 테이블만 생성한다.
@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    Base.metadata.create_all(bind=engine)
    # 글에 붙지 않은 채 24시간이 지난 임시 사진을 치운다. (평소에는 사진을 올리는 요청이 함께 치운다)
    # 정리에 실패해도 서버는 떠야 하므로 기록만 남긴다.
    try:
        with SessionLocal() as db:
            pending_image_service.purge_expired(db)
    except Exception:
        logger.warning("오래된 임시 사진을 정리하지 못했습니다.", exc_info=True)
    # 정제 JSON에서 학교·학과를 멱등 적재한다(이미 있으면 건너뜀). 실패해도 서버는 뜬다.
    try:
        with SessionLocal() as db:
            school_service.seed_schools_and_departments(db)
    except Exception:
        logger.warning("학교·학과 시드를 넣지 못했습니다.", exc_info=True)
    yield


def api_docs_urls(is_production: bool) -> dict[str, str | None]:
    """운영에서는 API 문서(/docs, /redoc, /openapi.json)를 끈다. 누구나 전체 API 구조를 훑어보지 못하게 하기 위해서다."""
    if is_production:
        return {"docs_url": None, "redoc_url": None, "openapi_url": None}
    return {"docs_url": "/docs", "redoc_url": "/redoc", "openapi_url": "/openapi.json"}


app = FastAPI(
    title="Campus Books",
    description="캠퍼스 중고 교재 거래 게시판 API",
    lifespan=lifespan,
    **api_docs_urls(get_settings().is_production),
)
app.include_router(auth.router)
app.include_router(users.router)
app.include_router(posts.router)
app.include_router(conversations.router)
app.include_router(images.router)
app.include_router(pending_images.router)
app.include_router(wishlist.router)
app.include_router(blocks.router)
app.include_router(reports.router)
app.include_router(admin.router)
app.include_router(admin_users.router)
app.include_router(admin_content.router)
app.include_router(alerts.router)
app.include_router(schools.router)
app.include_router(admin_schools.router)
app.include_router(profiles.router)
app.include_router(reviews.router)
app.include_router(appointments.router)
app.include_router(internal_backup.router)
app.include_router(oauth.router)
app.include_router(events.router)
app.include_router(price_offers.router)
app.include_router(translate.router)
app.include_router(locations.router)

# multipart 본문에는 파일 말고도 경계 문자열·헤더가 붙으므로 그만큼 여유를 둔다.
MAX_UPLOAD_REQUEST_BYTES = MAX_IMAGE_BYTES + 64 * 1024
# 일반 JSON·폼 API 요청 본문 상한(1MB). chunked 전송 포함 실제 수신 바이트로 검사한다.
MAX_API_BODY_BYTES = 1 * 1024 * 1024

# 실시간 SSE 스트림(버퍼링 금지)과 이미 압축된 바이너리(이미지·백업 아카이브)는 GZip을 건너뛴다.
GZIP_SKIP_PREFIXES = ("/events/", "/images/", "/internal/backup")


class SelectiveGZipMiddleware:
    """텍스트·JSON·정적 자산(CSS/JS/HTML)은 GZip 압축하고, SSE·바이너리 경로는 그대로 통과시킨다."""

    def __init__(self, app: ASGIApp, minimum_size: int = 500, compresslevel: int = 5) -> None:
        self.raw_app = app
        self.gzip_app = GZipMiddleware(app, minimum_size=minimum_size, compresslevel=compresslevel)

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "http" and scope.get("path", "").startswith(GZIP_SKIP_PREFIXES):
            await self.raw_app(scope, receive, send)
            return
        await self.gzip_app(scope, receive, send)


app.add_middleware(SelectiveGZipMiddleware, minimum_size=500, compresslevel=5)


SECURITY_CSP = (
    "default-src 'self'; "
    "img-src 'self' data: blob:; "
    "style-src 'self' 'unsafe-inline'; "
    "script-src 'self'; "
    "connect-src 'self'; "
    "frame-ancestors 'none'; "
    "base-uri 'self'; "
    "form-action 'self'"
)
SAFE_REQUEST_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
SLOW_REQUEST_THRESHOLD_MS = 500.0


def _resolve_request_id(request: Request) -> str:
    """외부 X-Request-ID는 안전한 영숫자 형식일 때만 이어받고(로그 인젝션 방어), 아니면 새로 만든다."""
    incoming = (request.headers.get("x-request-id") or "").strip()
    if incoming and SAFE_REQUEST_ID_RE.match(incoming):
        return incoming
    return uuid.uuid4().hex[:16]


@app.middleware("http")
async def trace_and_log_requests(
    request: Request, call_next: Callable[[Request], Awaitable[Response]]
) -> Response:
    req_id = _resolve_request_id(request)
    request.state.request_id = req_id
    started = time.perf_counter()
    try:
        response = await call_next(request)
    except Exception:
        duration_ms = (time.perf_counter() - started) * 1000.0
        logger.exception(
            "Unhandled error [request_id=%s] %s %s (%.1fms)",
            req_id,
            request.method,
            request.url.path,
            duration_ms,
        )
        raise

    duration_ms = (time.perf_counter() - started) * 1000.0
    response.headers["X-Request-ID"] = req_id
    if response.status_code >= 500:
        logger.error(
            "HTTP %d [request_id=%s] %s %s (%.1fms)",
            response.status_code,
            req_id,
            request.method,
            request.url.path,
            duration_ms,
        )
    elif duration_ms >= SLOW_REQUEST_THRESHOLD_MS and request.url.path != "/events/stream":
        logger.warning(
            "Slow request [request_id=%s] %s %s -> %d (%.1fms)",
            req_id,
            request.method,
            request.url.path,
            response.status_code,
            duration_ms,
        )
    return response


@app.middleware("http")
async def add_security_headers(
    request: Request, call_next: Callable[[Request], Awaitable[Response]]
) -> Response:
    response = await call_next(request)
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
    response.headers.setdefault("Permissions-Policy", "camera=(self), microphone=(), geolocation=(self)")
    if get_settings().is_production:
        # up.railway.app은 공용 도메인이므로 includeSubDomains·preload 없이 max-age만 설정한다.
        response.headers.setdefault("Strict-Transport-Security", "max-age=31536000")
    if not request.url.path.startswith(("/docs", "/redoc")):
        response.headers.setdefault("Content-Security-Policy", SECURITY_CSP)
    return response


class _BodyTooLargeError(Exception):
    """스트리밍 수신 중 요청 본문이 허용 상한을 초과했음을 알리는 내부 예외."""

    def __init__(self, detail: str) -> None:
        super().__init__(detail)
        self.detail = detail


class BodySizeLimitMiddleware:
    """Content-Length와 실제 스트리밍 수신 바이트(Transfer-Encoding: chunked 포함)를 모두 제한하는 ASGI 미들웨어."""

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: dict[str, Any], receive: Any, send: Any) -> None:
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return

        method = scope.get("method", "GET").upper()
        if method not in {"POST", "PUT", "PATCH", "DELETE"}:
            await self.app(scope, receive, send)
            return

        path = scope.get("path", "")
        is_upload = method == "POST" and path.endswith(("/images", "/pending-images"))
        limit = MAX_UPLOAD_REQUEST_BYTES if is_upload else MAX_API_BODY_BYTES
        detail = ImageTooLargeError().message if is_upload else "요청 본문이 너무 큽니다."

        # Content-Length가 있으면 본문을 받기 전에 즉시 413으로 거절한다.
        for name, value in scope.get("headers") or ():
            if name.lower() == b"content-length":
                try:
                    if int(value.decode("ascii")) > limit:
                        response = JSONResponse(
                            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
                            content={"detail": detail},
                        )
                        await response(scope, receive, send)
                        return
                except ValueError:
                    pass
                break

        received = 0
        exceeded = False
        response_started = False

        async def limited_receive() -> dict[str, Any]:
            nonlocal received, exceeded
            message = await receive()
            if message.get("type") == "http.request":
                body = message.get("body") or b""
                received += len(body)
                if received > limit:
                    exceeded = True
                    raise _BodyTooLargeError(detail)
            return message

        async def tracked_send(message: dict[str, Any]) -> None:
            nonlocal response_started
            # FastAPI가 본문 파싱 중 _BodyTooLargeError를 잡아 400으로 바꾼 응답은 버리고 413을 대신 보낸다.
            if exceeded:
                return
            if message.get("type") == "http.response.start":
                response_started = True
            await send(message)

        try:
            await self.app(scope, limited_receive, tracked_send)
        except _BodyTooLargeError:
            exceeded = True

        if exceeded and not response_started:
            response = JSONResponse(
                status_code=status.HTTP_413_CONTENT_TOO_LARGE,
                content={"detail": detail},
            )
            await response(scope, receive, send)


app.add_middleware(BodySizeLimitMiddleware)

static_assets = StaticAssets(directory=STATIC_DIR, html=True)
POST_HTML_TEMPLATE = (STATIC_DIR / "post.html").read_text(encoding="utf-8")


def _request_origin(request: Request) -> str:
    """프록시(Railway 등) 뒤에서도 https://도메인 형태의 절대 주소를 만든다."""
    proto = request.headers.get("x-forwarded-proto", request.url.scheme).split(",")[0].strip()
    host = request.headers.get("x-forwarded-host", request.headers.get("host", request.url.netloc)).split(",")[0].strip()
    return f"{proto}://{host}" if host else ""


def _build_post_og_tags(request: Request, post: Post) -> str:
    origin = _request_origin(request)
    title = f"{post.title} | Campus Books"
    price_text = "무료 나눔" if post.price == 0 else f"{post.price:,}원"
    school_name = post.school["name"] if isinstance(post.school, dict) else getattr(post.school, "name", None)
    desc = f"{price_text} · {school_name}" if school_name else price_text
    image_path = f"/images/{post.images[0].filename}" if post.images else "/static/img/icon-512.png"
    image_url = f"{origin}{image_path}"
    page_url = f"{origin}/static/post.html?id={post.id}"
    pairs = [
        ("og:type", "article"),
        ("og:site_name", "Campus Books"),
        ("og:title", title),
        ("og:description", desc),
        ("og:image", image_url),
        ("og:url", page_url),
    ]
    return "\n".join(
        f'    <meta property="{prop}" content="{html.escape(val, quote=True)}" />' for prop, val in pairs
    )


# 카카오톡·문자 공유 시 미리보기 카드가 뜨도록 ?id=가 있는 글 상세 HTML에만 OG 메타 태그를 서버에서 끼워 넣는다.
# id가 없거나 삭제·미존재 글이면 원본 정적 HTML 그대로 돌려주어 삭제된 글 내용이 미리보기에 노출되지 않게 한다.
@app.get("/static/post.html", include_in_schema=False)
async def post_detail_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    id: str | None = None,
) -> Response:
    if id is None or not id.isdigit() or int(id) < 1:
        return await static_assets.get_response("post.html", request.scope)
    post = db.get(Post, int(id))
    if post is None or getattr(post, "is_hidden", False):
        return await static_assets.get_response("post.html", request.scope)
    og_block = _build_post_og_tags(request, post)
    rendered = POST_HTML_TEMPLATE.replace("</head>", f"{og_block}\n  </head>", 1)
    return HTMLResponse(rendered, headers={"Cache-Control": NO_CACHE})


# 프론트 화면은 API와 같은 서버(같은 출처)에서 제공해 CORS 설정 없이 API를 호출한다.
# API 경로와 섞이지 않도록 /static 아래에만 둔다. Cache-Control과 서비스 워커 버전은 StaticAssets가 정한다.
app.mount("/static", static_assets, name="static")


# 주소창에 서버 주소만 입력해도 목록 화면이 열리게 한다. API 문서에는 노출하지 않는다.
@app.get("/", include_in_schema=False)
def root() -> RedirectResponse:
    return RedirectResponse("/static/index.html")


# 서비스의 업무 예외를 HTTP 응답으로 바꾸는 곳을 한 군데로 모은다.
# 응답 형식은 FastAPI 기본 에러와 같은 {"detail": ...}로 맞춘다.
@app.exception_handler(ConflictError)
async def conflict_error_handler(_: Request, exc: ConflictError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_409_CONFLICT, content={"detail": exc.message})


@app.exception_handler(NotFoundError)
async def not_found_error_handler(_: Request, exc: NotFoundError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_404_NOT_FOUND, content={"detail": exc.message})


@app.exception_handler(ForbiddenError)
async def forbidden_error_handler(_: Request, exc: ForbiddenError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_403_FORBIDDEN, content={"detail": exc.message})


@app.exception_handler(BadRequestError)
async def bad_request_error_handler(_: Request, exc: BadRequestError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_400_BAD_REQUEST, content={"detail": exc.message})


@app.exception_handler(PayloadTooLargeError)
async def payload_too_large_error_handler(_: Request, exc: PayloadTooLargeError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_413_CONTENT_TOO_LARGE, content={"detail": exc.message})


# Pydantic 검증 실패(422)와 같은 상태 코드지만, 사람이 읽을 메시지 하나만 담는다.
@app.exception_handler(UnprocessableError)
async def unprocessable_error_handler(_: Request, exc: UnprocessableError) -> JSONResponse:
    return JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_CONTENT, content={"detail": exc.message}
    )


# 429 응답에는 언제 다시 시도하면 되는지 알려주는 Retry-After 헤더(초)를 함께 보낸다.
@app.exception_handler(TooManyRequestsError)
async def too_many_requests_error_handler(_: Request, exc: TooManyRequestsError) -> JSONResponse:
    return JSONResponse(
        status_code=status.HTTP_429_TOO_MANY_REQUESTS,
        content={"detail": exc.message},
        headers={"Retry-After": str(exc.retry_after)},
    )


# 401 응답에는 어떤 방식으로 인증해야 하는지 알려주는 WWW-Authenticate 헤더가 표준이다.
@app.exception_handler(AuthenticationError)
async def authentication_error_handler(_: Request, exc: AuthenticationError) -> JSONResponse:
    return JSONResponse(
        status_code=status.HTTP_401_UNAUTHORIZED,
        content={"detail": exc.message},
        headers={"WWW-Authenticate": "Bearer"},
    )


@app.exception_handler(ServiceUnavailableError)
async def service_unavailable_error_handler(_: Request, exc: ServiceUnavailableError) -> JSONResponse:
    return JSONResponse(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, content={"detail": exc.message})


# 배포/모니터링 시 서버가 살아있는지 DB 없이 빠르게 확인하기 위한 엔드포인트
@app.get("/health", tags=["system"])
def health() -> dict[str, str]:
    return {"status": "ok"}


# 실제 DB 연결까지 정상인지 점검하는 Readiness 엔드포인트 (DB 장애 시 503)
@app.get("/health/ready", tags=["system"])
def health_ready(db: Annotated[Session, Depends(get_db)]) -> Response:
    try:
        db.execute(text("SELECT 1"))
    except SQLAlchemyError:
        logger.exception("Database readiness check failed")
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "error", "database": "unavailable"},
        )
    return JSONResponse(content={"status": "ok", "database": "ok"})
