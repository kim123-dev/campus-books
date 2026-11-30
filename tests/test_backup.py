"""내부 백업(/internal/backup): 토큰 검증(404/401), 202 비동기 실행, 상태 폴링, 동시 실행 잠금(409), 사진 tar.gz, 실패 상태."""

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
        "R2_ENDPOINT": "https://example.r2.cloudflarestorage.com",
        "R2_BUCKET": "campus-books-backups",
        "R2_ACCESS_KEY_ID": "key-id",
        "R2_SECRET_ACCESS_KEY": "secret-key",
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


def test_backup_rejects_missing_or_wrong_token(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    assert client.post("/internal/backup").status_code == 401
    assert client.post("/internal/backup", headers={"X-Backup-Token": "wrong"}).status_code == 401
    assert client.get("/internal/backup/status", headers={"X-Backup-Token": "wrong"}).status_code == 401


def test_backup_db_and_uploads_async_success(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # posts/, messages/는 포함되고 pending/은 제외되는지 확인하기 위해 샘플 파일을 만든다.
    (tmp_path / "posts").mkdir()
    (tmp_path / "posts" / "a.webp").write_bytes(b"post-image")
    (tmp_path / "messages").mkdir()
    (tmp_path / "messages" / "m.webp").write_bytes(b"msg-image")
    (tmp_path / "pending").mkdir()
    (tmp_path / "pending" / "temp.webp").write_bytes(b"should-skip")

    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    uploaded: dict[str, bytes] = {}

    def fake_pg_dump(database_url: str, output_path: Path) -> int:
        assert database_url.startswith("postgresql")
        output_path.write_bytes(b"PGDMP-fake-bytes")
        return output_path.stat().st_size

    def fake_upload(_settings: Settings, local_path: Path, object_key: str) -> None:
        uploaded[object_key] = local_path.read_bytes()

    monkeypatch.setattr(backup_service, "run_pg_dump", fake_pg_dump)
    monkeypatch.setattr(backup_service, "upload_file_to_r2", fake_upload)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    res = client.post("/internal/backup", json={"include_uploads": True}, headers=headers)
    assert res.status_code == 202
    assert res.json()["status"] == "running"

    done = _wait_done(client, headers)
    assert done["status"] == "succeeded"
    assert done["db_key"].startswith("db/") and done["db_key"].endswith(".dump")
    assert done["db_size_bytes"] == len(b"PGDMP-fake-bytes")
    assert done["uploads_key"].startswith("uploads/") and done["uploads_key"].endswith(".tar.gz")
    assert done["uploads_size_bytes"] > 0
    assert done["error"] is None

    # 업로드된 tar.gz 안에 posts/·messages/만 있고 pending/은 없는지 검증한다.
    tar_path = tmp_path / "verify.tar.gz"
    tar_path.write_bytes(uploaded[done["uploads_key"]])
    with tarfile.open(tar_path, "r:gz") as tar:
        names = tar.getnames()
    assert any(n.endswith("a.webp") for n in names)
    assert any(n.endswith("m.webp") for n in names)
    assert not any("pending" in n for n in names)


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
    monkeypatch.setattr(backup_service, "upload_file_to_r2", lambda *_a, **_k: None)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    first = client.post("/internal/backup", headers=headers)
    assert first.status_code == 202

    second = client.post("/internal/backup", headers=headers)
    assert second.status_code == 409

    gate.set()
    done = _wait_done(client, headers)
    assert done["status"] == "succeeded"


def test_backup_records_failure_status(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = _fake_settings(tmp_path)
    monkeypatch.setattr(internal_backup, "get_settings", lambda: settings)

    def failing_dump(_url: str, _output_path: Path) -> int:
        raise RuntimeError("pg_dump 실패(exit=1): connection refused")

    monkeypatch.setattr(backup_service, "run_pg_dump", failing_dump)

    headers = {"X-Backup-Token": settings.BACKUP_TOKEN}
    res = client.post("/internal/backup", headers=headers)
    assert res.status_code == 202

    done = _wait_done(client, headers)
    assert done["status"] == "failed"
    assert "pg_dump 실패" in (done["error"] or "")
