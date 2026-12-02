"""ISBN(10·13자리)으로 교재 제목·저자·출판사를 조회하는 서비스.

별도 유료 API 키 없이 Google Books API를 우선 조회하고, 결과가 없으면 Open Library API로 폴백한다.
"""

from __future__ import annotations

import logging
import re
from dataclasses import dataclass

import httpx

from app.core.exceptions import BookNotFoundError, InvalidIsbnError

logger = logging.getLogger(__name__)

GOOGLE_BOOKS_URL = "https://www.googleapis.com/books/v1/volumes"
OPEN_LIBRARY_URL = "https://openlibrary.org/api/books"
LOOKUP_TIMEOUT_SECONDS = 6.0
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


def lookup_isbn(raw_isbn: str) -> IsbnBook:
    """ISBN으로 도서 정보를 조회한다. Google Books → Open Library 순서로 시도한다."""
    isbn = normalize_isbn(raw_isbn)
    book = _query_google_books(isbn) or _query_open_library(isbn)
    if book is None:
        raise BookNotFoundError()
    return book


def _query_google_books(isbn: str) -> IsbnBook | None:
    try:
        res = httpx.get(
            GOOGLE_BOOKS_URL,
            params={"q": f"isbn:{isbn}", "maxResults": 1},
            timeout=LOOKUP_TIMEOUT_SECONDS,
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


def _query_open_library(isbn: str) -> IsbnBook | None:
    key = f"ISBN:{isbn}"
    try:
        res = httpx.get(
            OPEN_LIBRARY_URL,
            params={"bibkeys": key, "format": "json", "jscmd": "data"},
            timeout=LOOKUP_TIMEOUT_SECONDS,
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
