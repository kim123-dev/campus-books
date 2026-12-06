"""회원가입 IP 속도 제한(봇 대량 가입 · bcrypt CPU 고갈 방어).

- 같은 IP에서 1시간(3600초) 안에 10회를 초과해 가입을 시도하면 429(TooManyRequestsError)를 반환한다.
- 공통 SlidingWindowLimiter를 사용하며, 테스트는 conftest.py에서 매번 reset()한다.
"""

from __future__ import annotations

from app.core.exceptions import TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter

WINDOW_SECONDS = 3600
MAX_SIGNUPS_PER_IP = 10
MAX_TRACKED_IPS = 10_000

_limiter = SlidingWindowLimiter(max_tracked_keys=MAX_TRACKED_IPS)


def check_and_record(ip: str, now: float | None = None) -> None:
    """가입 요청을 검사하고 기록한다. 한도를 넘으면 Retry-After가 담긴 429 예외를 던진다."""
    retry_after = _limiter.check_and_record(
        ip,
        max_requests=MAX_SIGNUPS_PER_IP,
        window_seconds=WINDOW_SECONDS,
        now=now,
    )
    if retry_after is not None:
        raise TooManyRequestsError(
            retry_after=retry_after,
            message="가입 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
        )


def reset() -> None:
    _limiter.reset()
