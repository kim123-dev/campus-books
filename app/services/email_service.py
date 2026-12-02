"""Brevo HTTP API를 이용한 이메일 발송 서비스.

Railway Hobby/Free 플랜에서는 SMTP 포트(25·465·587)가 차단되므로
HTTPS(443) REST API로 발송한다. BREVO_API_KEY와 MAIL_FROM이 모두 설정된 경우에만 동작한다.
"""

from __future__ import annotations

import logging

import httpx

from app.core.config import Settings, get_settings
from app.core.exceptions import EmailDeliveryError, EmailResetDisabledError

logger = logging.getLogger(__name__)

BREVO_SEND_URL = "https://api.brevo.com/v3/smtp/email"
REQUEST_TIMEOUT_SECONDS = 10.0


def is_email_configured(settings: Settings | None = None) -> bool:
    """Brevo API 키와 발신자 이메일이 모두 설정되었는지 확인한다."""
    cfg = settings or get_settings()
    return bool((cfg.BREVO_API_KEY or "").strip() and (cfg.MAIL_FROM or "").strip())


def _send_brevo_email(
    to_email: str,
    subject: str,
    text_body: str,
    html_body: str,
    settings: Settings | None = None,
) -> None:
    """Brevo HTTP API로 단건 메일을 발송한다."""
    cfg = settings or get_settings()
    if not is_email_configured(cfg):
        raise EmailResetDisabledError()

    sender_name = (cfg.MAIL_FROM_NAME or "Campus Books").strip() or "Campus Books"
    sender_email = (cfg.MAIL_FROM or "").strip()
    api_key = (cfg.BREVO_API_KEY or "").strip()

    payload = {
        "sender": {"name": sender_name, "email": sender_email},
        "to": [{"email": to_email}],
        "subject": subject,
        "textContent": text_body,
        "htmlContent": html_body,
    }

    try:
        response = httpx.post(
            BREVO_SEND_URL,
            headers={
                "api-key": api_key,
                "Content-Type": "application/json",
                "Accept": "application/json",
            },
            json=payload,
            timeout=REQUEST_TIMEOUT_SECONDS,
        )
    except httpx.HTTPError as exc:
        logger.warning("Brevo 이메일 발송 연결 실패: %s", type(exc).__name__)
        raise EmailDeliveryError() from exc

    if response.status_code < 200 or response.status_code >= 300:
        logger.warning("Brevo 이메일 발송 실패: status=%s", response.status_code)
        raise EmailDeliveryError()


def send_password_reset_code(
    to_email: str,
    code: str,
    expires_minutes: int = 10,
    settings: Settings | None = None,
) -> None:
    """비밀번호 재설정용 6자리 인증 코드를 Brevo HTTP API로 발송한다."""
    text_body = (
        f"Campus Books 비밀번호 재설정 인증 코드입니다.\n\n"
        f"인증 코드: {code}\n"
        f"유효 시간: {expires_minutes}분\n\n"
        f"본인이 요청하지 않았다면 이 메일을 무시해 주세요."
    )
    html_body = (
        "<div style=\"font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;"
        "max-width:480px;margin:0 auto;padding:24px;color:#111827;\">"
        "<h2 style=\"margin:0 0 12px;font-size:20px;\">Campus Books 비밀번호 재설정</h2>"
        "<p style=\"margin:0 0 16px;font-size:15px;line-height:1.6;\">"
        "아래 6자리 인증 코드를 비밀번호 재설정 화면에 입력해 주세요.</p>"
        f"<div style=\"padding:16px;border-radius:10px;background:#f3f4f6;text-align:center;"
        f"font-size:28px;font-weight:700;letter-spacing:6px;\">{code}</div>"
        f"<p style=\"margin:16px 0 0;font-size:13px;color:#6b7280;\">"
        f"이 코드는 {expires_minutes}분 동안 유효합니다. 본인이 요청하지 않았다면 이 메일을 무시해 주세요.</p>"
        "</div>"
    )
    _send_brevo_email(to_email, "[Campus Books] 비밀번호 재설정 인증 코드", text_body, html_body, settings=settings)


def send_campus_verification_code(
    to_email: str,
    code: str,
    expires_minutes: int = 10,
    settings: Settings | None = None,
) -> None:
    """대학 이메일 재학생 인증용 6자리 코드를 Brevo HTTP API로 발송한다."""
    text_body = (
        f"Campus Books 대학 이메일 인증 코드입니다.\n\n"
        f"인증 코드: {code}\n"
        f"유효 시간: {expires_minutes}분\n\n"
        f"본인이 요청하지 않았다면 이 메일을 무시해 주세요."
    )
    html_body = (
        "<div style=\"font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;"
        "max-width:480px;margin:0 auto;padding:24px;color:#111827;\">"
        "<h2 style=\"margin:0 0 12px;font-size:20px;\">Campus Books 대학 이메일 인증</h2>"
        "<p style=\"margin:0 0 16px;font-size:15px;line-height:1.6;\">"
        "아래 6자리 인증 코드를 내 정보 화면에 입력하면 재학생 인증 배지가 표시됩니다.</p>"
        f"<div style=\"padding:16px;border-radius:10px;background:#f3f4f6;text-align:center;"
        f"font-size:28px;font-weight:700;letter-spacing:6px;\">{code}</div>"
        f"<p style=\"margin:16px 0 0;font-size:13px;color:#6b7280;\">"
        f"이 코드는 {expires_minutes}분 동안 유효합니다. 본인이 요청하지 않았다면 이 메일을 무시해 주세요.</p>"
        "</div>"
    )
    _send_brevo_email(to_email, "[Campus Books] 대학 이메일 인증 코드", text_body, html_body, settings=settings)
