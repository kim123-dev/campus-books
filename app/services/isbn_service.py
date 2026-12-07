"""ISBN(10·13자리)으로 교재 제목·저자·출판사를 조회하는 서비스.

KAKAO_CLIENT_ID(카카오 REST API 키)가 설정되어 있으면 한국 도서 커버리지가 가장 높은
카카오 책 검색 API를 최우선으로 조회하고, 없으면 Google Books → Open Library 순으로 폴백한다.
"""

from __future__ import annotations

import logging
import re
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

import httpx
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import BookNotFoundError, InvalidIsbnError, TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter
from app.models.isbn_cache import IsbnCache

logger = logging.getLogger(__name__)

KAKAO_BOOKS_URL = "https://dapi.kakao.com/v3/search/book"
GOOGLE_BOOKS_URL = "https://www.googleapis.com/books/v1/volumes"
OPEN_LIBRARY_URL = "https://openlibrary.org/api/books"
LOOKUP_TIMEOUT_SECONDS = 5.0
# 카카오 → Google Books → Open Library 3사 순차 조회가 동기 스레드를 오래 점유하지 않도록 총 deadline을 공유한다.
TOTAL_ISBN_DEADLINE_SECONDS = 8.0
POSITIVE_CACHE_TTL = timedelta(days=30)
NEGATIVE_CACHE_TTL = timedelta(days=1)

ISBN_MINUTE_LIMIT = 15
ISBN_HOUR_LIMIT = 100
_minute_limiter = SlidingWindowLimiter()
_hour_limiter = SlidingWindowLimiter()

_ISBN10_RE = re.compile(r"^\d{9}[\dX]$")
_ISBN13_RE = re.compile(r"^\d{13}$")


@dataclass(frozen=True)
class IsbnBook:
    isbn: str
    title: str
    authors: str | None = None
    publisher: str | None = None


def normalize_isbn(raw: str) -> str:
    """하이픈·공백을 제거하고 ISBN-10 또는 ISBN-13 형식인지 검사한다."""
    cleaned = re.sub(r"[\s-]+", "", raw or "").upper()
    if _ISBN13_RE.match(cleaned) or _ISBN10_RE.match(cleaned):
        return cleaned
    raise InvalidIsbnError()


def reset_rate_limits() -> None:
    """테스트용: ISBN 조회 속도 제한 기록을 초기화한다."""
    _minute_limiter.reset()
    _hour_limiter.reset()


def _check_rate_limit(limiter_key: str) -> None:
    retry = _minute_limiter.check_and_record(limiter_key, max_requests=ISBN_MINUTE_LIMIT, window_seconds=60)
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="ISBN 조회 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
        )
    retry = _hour_limiter.check_and_record(limiter_key, max_requests=ISBN_HOUR_LIMIT, window_seconds=3600)
    if retry is not None:
        raise TooManyRequestsError(
            retry_after=retry,
            message="시간당 ISBN 조회 한도를 초과했습니다. 잠시 후 다시 시도해 주세요.",
        )


def _remaining_timeout(deadline: float) -> float | None:
    rem = deadline - time.monotonic()
    if rem <= 0.2:
        return None
    return min(LOOKUP_TIMEOUT_SECONDS, rem)


def _as_utc(dt: datetime) -> datetime:
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def _read_cache(db: Session, isbn: str, now: datetime) -> tuple[bool, IsbnBook | None]:
    """DB 캐시 조회. (캐시 적중 여부, 도서 정보 또는 None)을 돌려준다."""
    row = db.get(IsbnCache, isbn)
    if row is None or _as_utc(row.expires_at) <= now:
        return False, None
    if not row.found or not row.title:
        return True, None
    return True, IsbnBook(isbn=row.isbn, title=row.title, authors=row.authors, publisher=row.publisher)


def _write_cache(db: Session, isbn: str, book: IsbnBook | None, now: datetime) -> None:
    ttl = POSITIVE_CACHE_TTL if book is not None else NEGATIVE_CACHE_TTL
    expires_at = now + ttl
    existing = db.get(IsbnCache, isbn)
    if existing is not None:
        existing.found = book is not None
        existing.title = book.title if book else None
        existing.authors = book.authors if book else None
        existing.publisher = book.publisher if book else None
        existing.expires_at = expires_at
        db.commit()
        return
    try:
        with db.begin_nested():
            db.add(
                IsbnCache(
                    isbn=isbn,
                    found=book is not None,
                    title=book.title if book else None,
                    authors=book.authors if book else None,
                    publisher=book.publisher if book else None,
                    expires_at=expires_at,
                )
            )
            db.flush()
        db.commit()
    except IntegrityError:
        db.rollback()


def lookup_isbn(
    raw_isbn: str,
    *,
    db: Session | None = None,
    limiter_key: str | None = None,
) -> IsbnBook:
    """ISBN으로 도서 정보를 조회한다. DB 캐시 확인 후 카카오 → Google Books → Open Library 순으로 시도한다."""
    isbn = normalize_isbn(raw_isbn)
    now = datetime.now(timezone.utc)
    if db is not None:
        hit, cached_book = _read_cache(db, isbn, now)
        if hit:
            if cached_book is None:
                raise BookNotFoundError()
            return cached_book

    if limiter_key is not None:
        _check_rate_limit(limiter_key)

    deadline = time.monotonic() + TOTAL_ISBN_DEADLINE_SECONDS
    book = (
        _query_kakao_books(isbn, deadline=deadline)
        or _query_google_books(isbn, deadline=deadline)
        or _query_open_library(isbn, deadline=deadline)
    )
    if db is not None:
        _write_cache(db, isbn, book, now)
    if book is None:
        raise BookNotFoundError()
    return book


def _query_kakao_books(isbn: str, *, deadline: float | None = None) -> IsbnBook | None:
    rest_api_key = (get_settings().KAKAO_CLIENT_ID or "").strip()
    if not rest_api_key:
        return None
    timeout = _remaining_timeout(deadline) if deadline is not None else LOOKUP_TIMEOUT_SECONDS
    if timeout is None:
        return None
    try:
        res = httpx.get(
            KAKAO_BOOKS_URL,
            headers={"Authorization": f"KakaoAK {rest_api_key}"},
            params={"target": "isbn", "query": isbn, "size": 1},
            timeout=timeout,
        )
        if res.status_code != 200:
            logger.warning("카카오 책 검색 API 응답 오류: status=%s", res.status_code)
            return None
        payload = res.json()
    except (httpx.HTTPError, ValueError):
        logger.warning("카카오 책 검색 ISBN 조회 실패")
        return None

    docs = payload.get("documents") or []
    if not docs:
        return None
    doc = docs[0]
    title = str(doc.get("title") or "").strip()
    if not title:
        return None
    authors_list = [str(a).strip() for a in (doc.get("authors") or []) if str(a).strip()]
    publisher = str(doc.get("publisher") or "").strip() or None
    return IsbnBook(
        isbn=isbn,
        title=title[:200],
        authors=", ".join(authors_list)[:200] if authors_list else None,
        publisher=publisher[:100] if publisher else None,
    )


def _query_google_books(isbn: str, *, deadline: float | None = None) -> IsbnBook | None:
    timeout = _remaining_timeout(deadline) if deadline is not None else LOOKUP_TIMEOUT_SECONDS
    if timeout is None:
        return None
    try:
        res = httpx.get(
            GOOGLE_BOOKS_URL,
            params={"q": f"isbn:{isbn}", "maxResults": 1},
            timeout=timeout,
        )
        if res.status_code != 200:
            return None
        payload = res.json()
    except (httpx.HTTPError, ValueError):
        logger.warning("Google Books ISBN 조회 실패")
        return None

    items = payload.get("items") or []
    if not items:
        return None
    info = items[0].get("volumeInfo") or {}
    title = (info.get("title") or "").strip()
    if not title:
        return None
    authors_list = [str(a).strip() for a in (info.get("authors") or []) if str(a).strip()]
    publisher = (info.get("publisher") or "").strip() or None
    return IsbnBook(
        isbn=isbn,
        title=title[:200],
        authors=", ".join(authors_list)[:200] if authors_list else None,
        publisher=publisher[:100] if publisher else None,
    )


def _query_open_library(isbn: str, *, deadline: float | None = None) -> IsbnBook | None:
    timeout = _remaining_timeout(deadline) if deadline is not None else LOOKUP_TIMEOUT_SECONDS
    if timeout is None:
        return None
    key = f"ISBN:{isbn}"
    try:
        res = httpx.get(
            OPEN_LIBRARY_URL,
            params={"bibkeys": key, "format": "json", "jscmd": "data"},
            timeout=timeout,
        )
        if res.status_code != 200:
            return None
        payload = res.json()
    except (httpx.HTTPError, ValueError):
        logger.warning("Open Library ISBN 조회 실패")
        return None

    entry = payload.get(key)
    if not isinstance(entry, dict):
        return None
    title = (entry.get("title") or "").strip()
    if not title:
        return None
    authors_list = [
        str(a.get("name", "")).strip()
        for a in (entry.get("authors") or [])
        if isinstance(a, dict) and str(a.get("name", "")).strip()
    ]
    publishers = entry.get("publishers") or []
    publisher = None
    if publishers and isinstance(publishers[0], dict):
        publisher = str(publishers[0].get("name", "")).strip() or None
    return IsbnBook(
        isbn=isbn,
        title=title[:200],
        authors=", ".join(authors_list)[:200] if authors_list else None,
        publisher=publisher[:100] if publisher else None,
    )
