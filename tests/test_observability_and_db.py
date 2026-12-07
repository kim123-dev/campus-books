"""1단계: DB 커넥션 풀 안정화 · X-Request-ID 관측성 미들웨어 · /health/ready 테스트."""

import logging
from unittest.mock import patch

from fastapi.testclient import TestClient
from sqlalchemy.exc import OperationalError

import app.main as main_mod
from app.core.database import build_engine


def test_postgres_engine_enables_pool_pre_ping_and_recycle() -> None:
    pg_engine = build_engine("postgresql+psycopg://user:pass@localhost:5432/campus_books")
    try:
        assert pg_engine.pool._pre_ping is True
        assert pg_engine.pool._recycle == 1800
        assert pg_engine.pool.size() == 5
        assert pg_engine.pool._timeout == 10
    finally:
        pg_engine.dispose()


def test_request_id_generated_propagated_and_sanitized(client: TestClient) -> None:
    # 1) 헤더가 없으면 안전한 16자 hex ID를 새로 발급한다.
    res = client.get("/health")
    assert res.status_code == 200
    rid = res.headers["x-request-id"]
    assert len(rid) == 16

    # 2) 안전한 외부 X-Request-ID는 그대로 이어받는다.
    res_keep = client.get("/health", headers={"X-Request-ID": "trace-2026-abc_123"})
    assert res_keep.headers["x-request-id"] == "trace-2026-abc_123"

    # 3) 공백·개행 등 위험 문자가 섞인 ID는 거부하고 새로 발급한다(로그 인젝션 방어).
    res_bad = client.get("/health", headers={"X-Request-ID": "bad id with spaces"})
    assert res_bad.headers["x-request-id"] != "bad id with spaces"
    assert len(res_bad.headers["x-request-id"]) == 16


def test_slow_request_emits_warning_log(client: TestClient, caplog, monkeypatch) -> None:
    monkeypatch.setattr(main_mod, "SLOW_REQUEST_THRESHOLD_MS", 0.0)
    with caplog.at_level(logging.WARNING, logger="app.main"):
        res = client.get("/health", headers={"X-Request-ID": "slow-check-1"})
    assert res.status_code == 200
    assert any("Slow request [request_id=slow-check-1]" in rec.message for rec in caplog.records)


def test_health_ready_ok_and_503_on_db_error(client: TestClient) -> None:
    ok_res = client.get("/health/ready")
    assert ok_res.status_code == 200
    assert ok_res.json() == {"status": "ok", "database": "ok"}

    with patch("sqlalchemy.orm.Session.execute", side_effect=OperationalError("SELECT 1", {}, Exception("db down"))):
        fail_res = client.get("/health/ready")
    assert fail_res.status_code == 503
    assert fail_res.json() == {"status": "error", "database": "unavailable"}
