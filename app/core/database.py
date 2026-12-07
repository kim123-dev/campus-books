from collections.abc import Generator

from sqlalchemy import Engine, create_engine
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.core.config import get_settings

settings = get_settings()


def build_engine(database_url: str) -> Engine:
    """DB 종류에 맞는 커넥션 풀 옵션을 적용해 엔진을 생성한다.

    - SQLite: 멀티스레드 요청 처리를 위해 check_same_thread를 끈다.
    - PostgreSQL 등 서버형 DB: 유휴 연결 끊김(500 오류) 방지를 위해 pool_pre_ping과 pool_recycle을 켠다.
    """
    if database_url.startswith("sqlite"):
        return create_engine(database_url, connect_args={"check_same_thread": False})
    return create_engine(
        database_url,
        pool_pre_ping=True,
        pool_recycle=1800,
        pool_size=5,
        max_overflow=10,
        # 풀이 가득 찼을 때 오래 대기하며 워커 스레드를 막지 않도록 10초 내 빠르게 실패(Fail-fast)한다.
        pool_timeout=10,
    )


engine = build_engine(settings.DATABASE_URL)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


class Base(DeclarativeBase):
    """모든 모델이 상속하는 기반 클래스. 테이블 생성 시 메타데이터를 한곳에 모은다."""


# 요청마다 세션을 하나 열고, 요청이 끝나면 반드시 닫아 연결 누수를 막는다.
def get_db() -> Generator[Session, None, None]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
