"""대학 이메일(.ac.kr / .edu) 6자리 인증 코드 발송·검증 및 재학생 인증 배지 조회."""

from __future__ import annotations

import hashlib
import hmac
import math
import secrets
from datetime import datetime, timedelta

from sqlalchemy import delete, func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import (
    AlreadyCampusVerifiedError,
    CampusEmailAlreadyUsedError,
    CampusVerificationRateLimitError,
    EmailResetDisabledError,
    InvalidCampusCodeError,
    InvalidCampusEmailError,
    ServiceUnavailableError,
)
from app.core.rate_limiter import SlidingWindowLimiter
from app.models import CampusEmailVerification, User, UserCampusVerification
from app.services import email_ban_service, email_service, usage_counter_service, user_service

CODE_MINUTES = 10
CODE_TTL = timedelta(minutes=CODE_MINUTES)
SEND_COOLDOWN = timedelta(seconds=60)
DAY_WINDOW = timedelta(hours=24)
MAX_SENDS_PER_DAY = 5
MAX_CODE_ATTEMPTS = 5
CODE_RETENTION = timedelta(days=2)

# 타인 대학 이메일 폭탄·Brevo 일일 할당량 소진을 막기 위한 수신 주소별·IP별 시간당 제한.
EMAIL_HOUR_LIMIT = 3
IP_HOUR_LIMIT = 15
_email_hour_limiter = SlidingWindowLimiter()
_ip_hour_limiter = SlidingWindowLimiter()


def reset_rate_limits() -> None:
    """테스트용: 대학 이메일 인증 발송 속도 제한 기록을 초기화한다."""
    _email_hour_limiter.reset()
    _ip_hour_limiter.reset()


def is_enabled() -> bool:
    """Brevo 이메일 발송이 설정되어 있으면 대학 이메일 인증을 활성화한다."""
    return email_service.is_email_configured()


def extract_campus_domain(email: str) -> str | None:
    """대학 이메일(.ac.kr 또는 .edu)이면 소문자 도메인을 돌려주고, 아니면 None."""
    normalized = email.strip().lower()
    if "@" not in normalized:
        return None
    _, domain = normalized.rsplit("@", 1)
    parts = [p for p in domain.split(".") if p]
    if domain.endswith(".ac.kr") and len(parts) >= 3:
        return domain
    if domain.endswith(".edu") and len(parts) >= 2:
        return domain
    return None


def get_verification(db: Session, user_id: int) -> UserCampusVerification | None:
    return db.get(UserCampusVerification, user_id)


def is_verified(db: Session, user_id: int) -> bool:
    return get_verification(db, user_id) is not None


def send_code(db: Session, user: User, campus_email: str, *, ip: str | None = None) -> None:
    """로그인한 사용자의 대학 이메일로 6자리 인증 코드를 발송한다."""
    if not is_enabled():
        raise EmailResetDisabledError()
    if get_verification(db, user.id) is not None:
        raise AlreadyCampusVerifiedError()

    normalized = campus_email.strip().lower()
    domain = extract_campus_domain(normalized)
    if domain is None:
        raise InvalidCampusEmailError()

    email_hash = email_ban_service.hash_email(normalized)
    existing = db.scalar(select(UserCampusVerification).where(UserCampusVerification.email_hash == email_hash))
    if existing is not None:
        raise CampusEmailAlreadyUsedError()

    if ip:
        retry_ip = _ip_hour_limiter.check_and_record(ip, max_requests=IP_HOUR_LIMIT, window_seconds=3600)
        if retry_ip is not None:
            raise CampusVerificationRateLimitError(
                retry_after=retry_ip,
                message="같은 네트워크에서 인증 메일 요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.",
            )

    retry_email = _email_hour_limiter.check_and_record(
        email_hash, max_requests=EMAIL_HOUR_LIMIT, window_seconds=3600
    )
    if retry_email is not None:
        raise CampusVerificationRateLimitError(
            retry_after=retry_email,
            message="해당 이메일로 인증 코드를 너무 자주 요청했습니다. 잠시 후 다시 시도해 주세요.",
        )

    now = _db_now(db)
    now_utc = user_service.as_utc(now)

    latest_created = db.scalar(
        select(func.max(CampusEmailVerification.created_at)).where(CampusEmailVerification.user_id == user.id)
    )
    if latest_created is not None:
        elapsed = now_utc - user_service.as_utc(latest_created)
        if elapsed < SEND_COOLDOWN:
            wait = max(1, math.ceil((SEND_COOLDOWN - elapsed).total_seconds()))
            raise CampusVerificationRateLimitError(
                retry_after=wait,
                message=f"인증 코드는 {wait}초 뒤에 다시 요청할 수 있어요.",
            )

    day_count, day_oldest = db.execute(
        select(func.count(), func.min(CampusEmailVerification.created_at)).where(
            CampusEmailVerification.user_id == user.id,
            CampusEmailVerification.created_at > now - DAY_WINDOW,
        )
    ).one()
    if day_count >= MAX_SENDS_PER_DAY:
        wait = max(1, math.ceil((user_service.as_utc(day_oldest) + DAY_WINDOW - now_utc).total_seconds()))
        raise CampusVerificationRateLimitError(
            retry_after=wait,
            message=f"오늘 인증 코드 발송 한도({MAX_SENDS_PER_DAY}회)를 모두 사용했어요. 내일 다시 시도해 주세요.",
        )

    code = f"{secrets.randbelow(1_000_000):06d}"
    db.execute(
        update(CampusEmailVerification)
        .where(CampusEmailVerification.user_id == user.id, CampusEmailVerification.used_at.is_(None))
        .values(used_at=now)
    )
    db.add(
        CampusEmailVerification(
            user_id=user.id,
            email_hash=email_hash,
            domain=domain,
            code_hash=_hash_code(user.id, email_hash, code),
            expires_at=now_utc + CODE_TTL,
            attempts=0,
        )
    )
    db.execute(delete(CampusEmailVerification).where(CampusEmailVerification.created_at < now - CODE_RETENTION))

    # 전역 일일 이메일 발송 상한을 원자적으로 확인·차감한다(Brevo 할당량·비용 폭탄 방지).
    allowed = usage_counter_service.consume_quota(
        db,
        usage_counter_service.utc_day_key("email"),
        delta=1,
        limit=usage_counter_service.email_daily_send_limit(),
    )
    if not allowed:
        db.rollback()
        raise ServiceUnavailableError("오늘 이메일 발송 한도를 초과했습니다. 내일 다시 시도해 주세요.")

    # 실제 메일 발송이 실패하면 롤백해 쿨다운·발송 한도를 소모하지 않는다.
    try:
        email_service.send_campus_verification_code(normalized, code, expires_minutes=CODE_MINUTES)
    except Exception:
        db.rollback()
        raise
    db.commit()


def verify_code(db: Session, user: User, code: str) -> UserCampusVerification:
    """6자리 인증 코드를 확인하고 재학생 인증을 완료한다."""
    if not is_enabled():
        raise EmailResetDisabledError()
    if get_verification(db, user.id) is not None:
        raise AlreadyCampusVerifiedError()

    now = _db_now(db)
    now_utc = user_service.as_utc(now)
    row = db.scalar(
        select(CampusEmailVerification)
        .where(CampusEmailVerification.user_id == user.id, CampusEmailVerification.used_at.is_(None))
        .order_by(CampusEmailVerification.id.desc())
        .limit(1)
    )
    if row is None or user_service.as_utc(row.expires_at) < now_utc or row.attempts >= MAX_CODE_ATTEMPTS:
        raise InvalidCampusCodeError()

    expected_hash = _hash_code(user.id, row.email_hash, code)
    if not hmac.compare_digest(row.code_hash, expected_hash):
        row.attempts += 1
        if row.attempts >= MAX_CODE_ATTEMPTS:
            row.used_at = now
        db.commit()
        remaining = MAX_CODE_ATTEMPTS - row.attempts
        if remaining > 0:
            raise InvalidCampusCodeError(f"인증 코드가 올바르지 않아요. 남은 시도 {remaining}번")
        raise InvalidCampusCodeError("인증 코드를 5번 틀려 만료되었어요. 새 코드를 다시 받아 주세요.")

    existing = db.scalar(select(UserCampusVerification).where(UserCampusVerification.email_hash == row.email_hash))
    if existing is not None:
        raise CampusEmailAlreadyUsedError()

    row.used_at = now
    verified = UserCampusVerification(user_id=user.id, email_hash=row.email_hash, domain=row.domain)
    db.add(verified)
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise CampusEmailAlreadyUsedError() from exc
    db.refresh(verified)
    return verified


def _hash_code(user_id: int, email_hash: str, code: str) -> str:
    key = get_settings().email_hash_key
    return hmac.new(key, f"campus-verify:{user_id}:{email_hash}:{code}".encode("utf-8"), hashlib.sha256).hexdigest()


def _db_now(db: Session) -> datetime:
    return db.scalar(select(func.now()))
