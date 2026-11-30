"""운영 DB(pg_dump) 및 사진 볼륨(/data/uploads) 백업을 백그라운드로 실행해 Cloudflare R2에 올린다."""

from __future__ import annotations

import hmac
import logging
import subprocess
import tarfile
import tempfile
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import boto3

from app.core.config import Settings
from app.core.exceptions import AuthenticationError, BadRequestError, ConflictError, NotFoundError

logger = logging.getLogger(__name__)

# 백업 대상 사진 하위 폴더(24시간 임시 파일인 pending/은 제외한다).
UPLOAD_BACKUP_SUBDIRS = ("posts", "messages")
PG_DUMP_TIMEOUT_SECONDS = 300

_lock = threading.Lock()
_running = False
_state: dict[str, Any] = {
    "status": "idle",
    "started_at": None,
    "finished_at": None,
    "include_uploads": False,
    "db_key": None,
    "db_size_bytes": None,
    "uploads_key": None,
    "uploads_size_bytes": None,
    "error": None,
}


def verify_backup_token(provided: str | None, expected: str | None) -> None:
    """BACKUP_TOKEN이 없으면 404로 숨기고, 있으면 타이밍 공격 방지를 위해 compare_digest로 비교한다."""
    if not expected:
        raise NotFoundError("백업 기능이 설정되지 않았습니다.")
    if not provided or not hmac.compare_digest(provided, expected):
        raise AuthenticationError("백업 토큰이 올바르지 않습니다.")


def get_status() -> dict[str, Any]:
    """현재(또는 마지막) 백업 상태를 스레드 안전하게 돌려준다."""
    with _lock:
        return dict(_state)


def reset_state() -> None:
    """테스트 격리를 위해 백업 상태를 초기화한다."""
    global _running
    with _lock:
        _running = False
        _state.update(
            {
                "status": "idle",
                "started_at": None,
                "finished_at": None,
                "include_uploads": False,
                "db_key": None,
                "db_size_bytes": None,
                "uploads_key": None,
                "uploads_size_bytes": None,
                "error": None,
            }
        )


def _pg_dump_url(database_url: str) -> str:
    """SQLAlchemy 전용 드라이버 접두사(postgresql+psycopg://)를 pg_dump가 이해하는 postgresql://로 바꾼다."""
    if database_url.startswith("postgresql+psycopg://"):
        return "postgresql://" + database_url.removeprefix("postgresql+psycopg://")
    return database_url


def run_pg_dump(database_url: str, output_path: Path) -> int:
    """운영 PostgreSQL을 custom 포맷으로 덤프하고 생성된 파일 크기(바이트)를 돌려준다."""
    url = _pg_dump_url(database_url)
    if not url.startswith(("postgresql://", "postgres://")):
        raise RuntimeError("PostgreSQL DATABASE_URL이 아닙니다.")
    cmd = [
        "pg_dump",
        "--format=custom",
        "--compress=9",
        "--no-owner",
        "--no-privileges",
        f"--file={output_path}",
        url,
    ]
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=PG_DUMP_TIMEOUT_SECONDS, check=False)
    if result.returncode != 0:
        stderr = (result.stderr or "").strip()
        raise RuntimeError(f"pg_dump 실패(exit={result.returncode}): {stderr[:300]}")
    return output_path.stat().st_size


def archive_uploads(upload_dir: Path, output_path: Path) -> int:
    """UPLOAD_DIR 아래 posts/·messages/만 tar.gz로 묶고 파일 크기(바이트)를 돌려준다."""
    with tarfile.open(output_path, "w:gz") as tar:
        for sub in UPLOAD_BACKUP_SUBDIRS:
            sub_path = upload_dir / sub
            if sub_path.is_dir():
                tar.add(sub_path, arcname=sub)
    return output_path.stat().st_size


def upload_file_to_r2(settings: Settings, local_path: Path, object_key: str) -> None:
    """S3 호환 API로 Cloudflare R2에 백업 파일을 올린다."""
    client = boto3.client(
        "s3",
        endpoint_url=settings.R2_ENDPOINT,
        aws_access_key_id=settings.R2_ACCESS_KEY_ID,
        aws_secret_access_key=settings.R2_SECRET_ACCESS_KEY,
        region_name="auto",
    )
    client.upload_file(str(local_path), settings.R2_BUCKET, object_key)


def _validate_r2_settings(settings: Settings) -> None:
    missing = [
        name
        for name in ("R2_ENDPOINT", "R2_BUCKET", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY")
        if not getattr(settings, name)
    ]
    if missing:
        raise BadRequestError(f"R2 백업 설정이 빠져 있습니다: {', '.join(missing)}")


def _execute_backup(settings: Settings, include_uploads: bool) -> None:
    """백그라운드 스레드에서 실제 DB 덤프·사진 압축·R2 업로드를 수행하고 상태를 갱신한다."""
    global _running
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d_%H%M%S")
    db_key = f"db/{stamp}.dump"
    uploads_key = f"uploads/{stamp}.tar.gz" if include_uploads else None
    db_size: int | None = None
    uploads_size: int | None = None

    try:
        with tempfile.TemporaryDirectory(prefix="campus-books-backup-") as tmp:
            tmp_dir = Path(tmp)
            db_file = tmp_dir / "db.dump"
            db_size = run_pg_dump(settings.DATABASE_URL, db_file)
            upload_file_to_r2(settings, db_file, db_key)

            if include_uploads and uploads_key is not None:
                uploads_file = tmp_dir / "uploads.tar.gz"
                uploads_size = archive_uploads(Path(settings.UPLOAD_DIR), uploads_file)
                upload_file_to_r2(settings, uploads_file, uploads_key)

        with _lock:
            _state.update(
                {
                    "status": "succeeded",
                    "finished_at": datetime.now(timezone.utc),
                    "db_key": db_key,
                    "db_size_bytes": db_size,
                    "uploads_key": uploads_key,
                    "uploads_size_bytes": uploads_size,
                    "error": None,
                }
            )
        logger.info(
            "백업 완료: db=%s(%sB), uploads=%s(%sB)",
            db_key,
            db_size,
            uploads_key,
            uploads_size,
        )
    except Exception as exc:
        logger.exception("백업 실패")
        # 혹시 에러 메시지에 DB 접속 문자열이 섞이지 않도록 간단히 방어한다.
        msg = str(exc)
        if settings.DATABASE_URL and settings.DATABASE_URL in msg:
            msg = msg.replace(settings.DATABASE_URL, "<DATABASE_URL>")
        with _lock:
            _state.update(
                {
                    "status": "failed",
                    "finished_at": datetime.now(timezone.utc),
                    "error": msg[:500],
                }
            )
    finally:
        with _lock:
            _running = False


def start_backup(settings: Settings, include_uploads: bool = False) -> dict[str, Any]:
    """동시 실행을 막고 백그라운드 스레드로 백업을 시작한다. 이미 실행 중이면 409."""
    global _running
    _validate_r2_settings(settings)

    with _lock:
        if _running:
            raise ConflictError("백업이 이미 진행 중입니다.")
        _running = True
        _state.update(
            {
                "status": "running",
                "started_at": datetime.now(timezone.utc),
                "finished_at": None,
                "include_uploads": include_uploads,
                "db_key": None,
                "db_size_bytes": None,
                "uploads_key": None,
                "uploads_size_bytes": None,
                "error": None,
            }
        )
        snapshot = dict(_state)

    thread = threading.Thread(
        target=_execute_backup,
        args=(settings, include_uploads),
        name="campus-books-backup",
        daemon=True,
    )
    thread.start()
    return snapshot
