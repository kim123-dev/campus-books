"""민감 작업(bcrypt·토큰 갱신·백업 인증 실패) 및 쓰기 도배(글·가격 제안) 속도 제한."""

from __future__ import annotations

from app.core.exceptions import TooManyRequestsError
from app.core.rate_limiter import SlidingWindowLimiter

_auth_refresh_limiter = SlidingWindowLimiter()
_auth_logout_limiter = SlidingWindowLimiter()
_user_sensitive_limiter = SlidingWindowLimiter()
_backup_fail_limiter = SlidingWindowLimiter()
_post_create_limiter = SlidingWindowLimiter()
_price_offer_limiter = SlidingWindowLimiter()


def reset() -> None:
    """테스트 격리를 위해 모든 액션 속도 제한 기록을 비운다."""
    _auth_refresh_limiter.reset()
    _auth_logout_limiter.reset()
    _user_sensitive_limiter.reset()
    _backup_fail_limiter.reset()
    _post_create_limiter.reset()
    _price_offer_limiter.reset()


def check_auth_refresh(ip: str) -> None:
    retry = _auth_refresh_limiter.check_and_record(ip, max_requests=30, window_seconds=60)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="토큰 갱신 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.")


def check_auth_logout(ip: str) -> None:
    retry = _auth_logout_limiter.check_and_record(ip, max_requests=30, window_seconds=60)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="로그아웃 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.")


def check_user_sensitive(user_id: int) -> None:
    """bcrypt 연산이 수반되는 비밀번호 변경·탈퇴·보안질문 변경의 CPU 남용을 막는다."""
    retry = _user_sensitive_limiter.check_and_record(f"user:{user_id}", max_requests=10, window_seconds=600)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="계정 보안 변경 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.")


def check_backup_auth_failure(ip: str) -> None:
    """잘못된 백업 토큰 무차별 대입을 차단한다."""
    retry = _backup_fail_limiter.check_and_record(ip, max_requests=10, window_seconds=600)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="백업 인증 실패가 너무 많습니다. 잠시 후 다시 시도해 주세요.")


def check_post_create(user_id: int) -> None:
    retry = _post_create_limiter.check_and_record(f"user:{user_id}", max_requests=25, window_seconds=3600)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="단시간에 너무 많은 글을 작성했습니다. 잠시 후 다시 시도해 주세요.")


def check_price_offer_create(user_id: int) -> None:
    retry = _price_offer_limiter.check_and_record(f"user:{user_id}", max_requests=20, window_seconds=3600)
    if retry is not None:
        raise TooManyRequestsError(retry_after=retry, message="가격 제안 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.")
