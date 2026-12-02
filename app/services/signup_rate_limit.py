"""회원가입 IP 속도 제한(봇 대량 가입 · bcrypt CPU 고갈 방어).

- 같은 IP에서 1시간(3600초) 안에 10회를 초과해 가입을 시도하면 429(TooManyRequestsError)를 반환한다.
- login_rate_limit과 마찬가지로 서버 메모리에서 관리하며, 테스트는 conftest.py에서 매번 reset()한다.
"""

from __future__ import annotations

import math
import threading
import time
from collections import deque

from app.core.exceptions import TooManyRequestsError

WINDOW_SECONDS = 3600
MAX_SIGNUPS_PER_IP = 10
MAX_TRACKED_IPS = 10_000

_lock = threading.Lock()
_attempts: dict[str, deque[float]] = {}


def check_and_record(ip: str, now: float | None = None) -> None:
    """가입 요청을 검사하고 기록한다. 한도를 넘으면 Retry-After가 담긴 429 예외를 던진다."""
    ts = time.monotonic() if now is None else now
    cutoff = ts - WINDOW_SECONDS
    with _lock:
        if len(_attempts) >= MAX_TRACKED_IPS and ip not in _attempts:
            _prune_stale(cutoff)
        bucket = _attempts.setdefault(ip, deque())
        while bucket and bucket[0] <= cutoff:
            bucket.popleft()
        if len(bucket) >= MAX_SIGNUPS_PER_IP:
            retry_after = max(1, math.ceil(bucket[0] + WINDOW_SECONDS - ts))
            raise TooManyRequestsError(
                retry_after=retry_after,
                message="가입 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
            )
        bucket.append(ts)


def _prune_stale(cutoff: float) -> None:
    stale = [key for key, q in _attempts.items() if not q or q[-1] <= cutoff]
    for key in stale:
        del _attempts[key]


def reset() -> None:
    with _lock:
        _attempts.clear()
