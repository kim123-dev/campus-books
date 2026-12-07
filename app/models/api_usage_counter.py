"""외부 유료·할당량 API의 일·월 누적 사용량 카운터(api_usage_counters).

인메모리 카운터는 Railway 재배포 시 초기화되므로 DB에 영속 저장해
번역(DeepL) 글자 수·이메일(Brevo) 발송 횟수가 한도를 넘지 않도록 제어한다.
기존 테이블을 건드리지 않는 무파괴 신규 테이블이다.
"""

from datetime import datetime

from sqlalchemy import DateTime, Integer, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class ApiUsageCounter(Base):
    """counter_key(예: translate:day:2026-12-07, email:day:2026-12-07)별 누적 사용량."""

    __tablename__ = "api_usage_counters"

    counter_key: Mapped[str] = mapped_column(String(80), primary_key=True)
    count: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
    )
