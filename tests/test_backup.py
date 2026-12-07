"""내부 백업(/internal/backup): 토큰 검증(404/401), 202 비동기 생성, 상태 폴링, 다운로드·정리, 동시 실행 잠금(409), 실패 상태."""

import tarfile
import threading
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.routers import internal_backup
from app.services import backup_service


@pytest.fixture(autouse=True)
def clean_backup_state() -> None:
    backup_service.reset_state()
    yield
    backup_service.reset_state()


def _fake_settings(tmp_path: Path, **overrides: object) -> Settings:
    data: dict[str, object] = {
        "SECRET_KEY": "test-secret-key-for-backup",
        "DATABASE_URL": "postgresql+psycopg://u:p@localhost:5432/campus",
        "UPLOAD_DIR": str(tmp_path),
        "BACKUP_TOKEN": "super-secret-backup-token-32bytes",
    }
    data.update(overrides)
    return Settings(**data)


def _wait_done(client: TestClient, headers: dict[str, str], timeout: float = 3.0) -> dict:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        res = client.get("/internal/backup/status", headers=headers)
        assert res.status_code == 200
        body = res.json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.02)
    raise AssertionError("백업이 제한 시간 안에 끝나지 않았습니다.")


def test_backup_disabled_when_token_not_configured(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path, BACKUP_TOKEN=None)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    assert client.post("/internal/backup").status_code == 404
    assert client.get("/internal/backup/status").status_code == 404
    assert client.get("/internal/backup/download/db").status_code == 404
    assert client.delete("/internal/backup/files").status_code == 404


def test_backup_rejects_missing_or_wrong_token(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    assert client.post("/internal/backup").status_code == 401
    assert client.post("/internal/backup", headers={"X-Backup-Token": "wrong"}).status_code == 401
    assert client.get("/internal/backup/status", headers={"X-Backup-Token": "wrong"}).status_code == 401
    assert client.get("/internal/backup/download/db", headers={"X-Backup-Token": "wrong"}).status_code == 401
    assert client.delete("/internal/backup/files", headers={"X-Backup-Token": "wrong"}).status_code == 401


def test_backup_db_and_uploads_download_and_cleanup(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    (tmp_path / "posts").mkdir()
    (tmp_path / "posts" / "a.webp").write_bytes(b"post-image")
    (tmp_path / "messages").mkdir()
    (tmp_path / "messages" / "m.webp").write_bytes(b"msg-image")
    (tmp_path / "pending").mkdir()
    (tmp_path / "pending" / "temp.webp").write_bytes(b"should-skip")

    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    def fake_pg_dump(database_url: str, output_path: Path) -> int:
        assert database_url.startswith("postgresql")
        output_path.write_bytes(b"PGDMP-fake-bytes")
        return output_path.stat().st_size

    monkeypatch.setattr(backup_service, "run_pg_dump", fake_pg_dump)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    res = client.post("/internal/backup", json={"include_uploads": True}, headers=headers)
    assert res.status_code == 202
    assert res.json()["status"] == "running"

    done = _wait_done(client, headers)
    assert done["status"] == "succeeded"
    assert done["db_filename"].startswith("db-") and done["db_filename"].endswith(".dump")
    assert done["db_size_bytes"] == len(b"PGDMP-fake-bytes")
    assert done["uploads_filename"].startswith("uploads-") and done["uploads_filename"].endswith(".tar.gz")
    assert done["uploads_size_bytes"] > 0
    assert done["error"] is None

    # DB·사진 다운로드 확인
    db_dl = client.get("/internal/backup/download/db", headers=headers)
    assert db_dl.status_code == 200 and db_dl.content == b"PGDMP-fake-bytes"

    up_dl = client.get("/internal/backup/download/uploads", headers=headers)
    assert up_dl.status_code == 200
    tar_path = tmp_path / "verify.tar.gz"
    tar_path.write_bytes(up_dl.content)
    with tarfile.open(tar_path, "r:gz") as tar:
        names = tar.getnames()
    assert any(n.endswith("a.webp") for n in names)
    assert any(n.endswith("m.webp") for n in names)
    assert not any("pending" in n for n in names)

    # 임시 파일 정리 후에는 404
    assert client.delete("/internal/backup/files", headers=headers).status_code == 204
    assert client.get("/internal/backup/download/db", headers=headers).status_code == 404


def test_backup_prevents_concurrent_runs(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    gate = threading.Event()

    def slow_dump(_url: str, output_path: Path) -> int:
        gate.wait(timeout=3.0)
        output_path.write_bytes(b"PGDMP")
        return 5

    monkeypatch.setattr(backup_service, "run_pg_dump", slow_dump)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    assert client.post("/internal/backup", headers=headers).status_code == 202
    assert client.post("/internal/backup", headers=headers).status_code == 409

    gate.set()
    assert _wait_done(client, headers)["status"] == "succeeded"


def test_backup_records_failure_status(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    def failing_dump(_url: str, _output_path: Path) -> int:
        raise RuntimeError("pg_dump 실패(exit=1): connection refused")

    monkeypatch.setattr(backup_service, "run_pg_dump", failing_dump)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    assert client.post("/internal/backup", headers=headers).status_code == 202
    done = _wait_done(client, headers)
    assert done["status"] == "failed"
    assert "pg_dump 실패" in (done["error"] or "")


def test_run_pg_dump_passes_password_via_env_and_redacts_stderr(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    captured: dict[str, object] = {}

    class _FakeCompleted:
        returncode = 1
        stderr = "pg_dump: error: connection to postgresql://u:super_secret_pw@db.internal:5432/campus failed"

    def fake_run(cmd: list[str], **kwargs: object) -> _FakeCompleted:
        captured["cmd"] = cmd
        captured["env"] = kwargs.get("env")
        return _FakeCompleted()

    monkeypatch.setattr(backup_service.subprocess, "run", fake_run)

    with pytest.raises(RuntimeError) as exc_info:
        backup_service.run_pg_dump(
            "postgresql+psycopg://u:super_secret_pw@db.internal:5432/campus?sslmode=require",
            tmp_path / "out.dump",
        )

    cmd = captured["cmd"]
    assert isinstance(cmd, list)
    # 비밀번호는 CLI 인자에 절대 들어가지 않고 PGPASSWORD 환경변수로만 전달돼야 한다.
    assert all("super_secret_pw" not in arg for arg in cmd)
    assert "postgresql://u@db.internal:5432/campus?sslmode=require" in cmd
    env = captured["env"]
    assert isinstance(env, dict) and env.get("PGPASSWORD") == "super_secret_pw"
    # 에러 메시지에서도 비밀번호와 원문 URL이 노출되지 않아야 한다.
    assert "super_secret_pw" not in str(exc_info.value)


def test_backup_failure_status_redacts_pg_url_without_psycopg_prefix(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(
        tmp_path,
        DATABASE_URL="postgresql+psycopg://dbuser:MyS3cret!Pass@pg.railway.internal:5432/railway",
    )
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    def failing_dump(_url: str, _output_path: Path) -> int:
        raise RuntimeError(
            "pg_dump 실패: postgresql://dbuser:MyS3cret!Pass@pg.railway.internal:5432/railway timeout"
        )

    monkeypatch.setattr(backup_service, "run_pg_dump", failing_dump)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    assert client.post("/internal/backup", headers=headers).status_code == 202
    done = _wait_done(client, headers)
    assert done["status"] == "failed"
    assert "MyS3cret!Pass" not in (done["error"] or "")
    assert "postgresql://dbuser:MyS3cret!Pass" not in (done["error"] or "")
