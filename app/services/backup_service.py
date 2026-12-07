"""운영 DB(pg_dump) 및 사진 볼륨(/data/uploads) 백업을 백그라운드로 생성하고 다운로드 후 정리한다."""

from __future__ import annotations

import hmac
import logging
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Literal
from urllib.parse import unquote, urlsplit, urlunsplit

from app.core.config import Settings
from app.core.exceptions import AuthenticationError, ConflictError, NotFoundError

logger = logging.getLogger(__name__)

# 백업 대상 사진 하위 폴더(24시간 임시 파일인 pending/은 제외한다).
UPLOAD_BACKUP_SUBDIRS = ("posts", "messages")
PG_DUMP_TIMEOUT_SECONDS = 300

_lock = threading.Lock()
_running = False
_work_dir: Path | None = None
_files: dict[str, Path | None] = {"db": None, "uploads": None}
_state: dict[str, Any] = {
    "status": "idle",
    "started_at": None,
    "finished_at": None,
    "include_uploads": False,
    "db_filename": None,
    "db_size_bytes": None,
    "uploads_filename": None,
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


def _cleanup_work_dir_unlocked() -> None:
    """이전 백업 임시 폴더를 안전하게 지운다(호출자가 _lock을 잡은 상태에서 사용)."""
    global _work_dir
    if _work_dir is not None:
        shutil.rmtree(_work_dir, ignore_errors=True)
        _work_dir = None
    _files["db"] = None
    _files["uploads"] = None


def cleanup_files() -> None:
    """GitHub Actions가 백업 파일을 내려받은 뒤 임시 파일을 지운다."""
    with _lock:
        if _running:
            raise ConflictError("백업이 진행 중이라 임시 파일을 지울 수 없습니다.")
        _cleanup_work_dir_unlocked()


def reset_state() -> None:
    """테스트 격리를 위해 백업 상태와 임시 파일을 초기화한다."""
    global _running
    with _lock:
        _running = False
        _cleanup_work_dir_unlocked()
        _state.update(
            {
                "status": "idle",
                "started_at": None,
                "finished_at": None,
                "include_uploads": False,
                "db_filename": None,
                "db_size_bytes": None,
                "uploads_filename": None,
                "uploads_size_bytes": None,
                "error": None,
            }
        )


def get_download_path(kind: Literal["db", "uploads"]) -> tuple[Path, str]:
    """다운로드할 백업 파일 경로와 파일 이름을 돌려준다. 없으면 404."""
    with _lock:
        if _running:
            raise ConflictError("백업이 아직 진행 중입니다.")
        path = _files.get(kind)
        if path is None or not path.is_file():
            raise NotFoundError("다운로드할 백업 파일이 없습니다.")
        return path, path.name


# URL 안의 비밀번호(scheme://user:password@host)를 에러·로그에서 가리기 위한 패턴.
_URL_PASSWORD_RE = re.compile(r"([a-zA-Z][a-zA-Z0-9+.-]*://[^/\s@:]+:)([^/\s@]+)(@)")


def _pg_dump_url(database_url: str) -> str:
    """SQLAlchemy 전용 드라이버 접두사(postgresql+psycopg://)를 pg_dump가 이해하는 postgresql://로 바꾼다."""
    if database_url.startswith("postgresql+psycopg://"):
        return "postgresql://" + database_url.removeprefix("postgresql+psycopg://")
    return database_url


def _split_pg_dump_connection(database_url: str) -> tuple[str, str | None]:
    """pg_dump CLI 인자에서 비밀번호를 떼어내고, 별도 PGPASSWORD 환경변수로 넘길 값을 분리한다."""
    url = _pg_dump_url(database_url)
    if not url.startswith(("postgresql://", "postgres://")):
        raise RuntimeError("PostgreSQL DATABASE_URL이 아닙니다.")
    parts = urlsplit(url)
    if parts.password is None:
        return url, None
    # 호스트·포트·사용자·쿼리(sslmode 등)는 유지하되 비밀번호만 URL에서 제거한다.
    host = parts.hostname or ""
    if ":" in host and not host.startswith("["):
        host = f"[{host}]"
    netloc = host
    if parts.port is not None:
        netloc = f"{netloc}:{parts.port}"
    if parts.username is not None:
        netloc = f"{parts.username}@{netloc}"
    sanitized_url = urlunsplit((parts.scheme, netloc, parts.path, parts.query, parts.fragment))
    return sanitized_url, unquote(parts.password)


def _redact_secrets(message: str, database_url: str | None = None) -> str:
    """에러 메시지와 상태 응답에 DB 접속 URL·비밀번호가 그대로 남지 않도록 마스킹한다."""
    cleaned = message
    if database_url:
        for candidate in (database_url, _pg_dump_url(database_url)):
            if candidate and candidate in cleaned:
                cleaned = cleaned.replace(candidate, "<DATABASE_URL>")
        parts = urlsplit(_pg_dump_url(database_url))
        if parts.password:
            for secret in {parts.password, unquote(parts.password)}:
                # 1~3글자 테스트용 짧은 비밀번호가 일반 영문 단어를 망가뜨리지 않도록 4자 이상만 직접 치환한다.
                if len(secret) >= 4 and secret in cleaned:
                    cleaned = cleaned.replace(secret, "***")
    return _URL_PASSWORD_RE.sub(r"\1***\3", cleaned)


def run_pg_dump(database_url: str, output_path: Path) -> int:
    """운영 PostgreSQL을 custom 포맷으로 덤프하고 생성된 파일 크기(바이트)를 돌려준다."""
    sanitized_url, password = _split_pg_dump_connection(database_url)
    cmd = [
        "pg_dump",
        "--format=custom",
        "--compress=9",
        "--no-owner",
        "--no-privileges",
        f"--file={output_path}",
        sanitized_url,
    ]
    env = os.environ.copy()
    if password is not None:
        # 비밀번호를 CLI 인자(/proc/cmdline) 대신 자식 프로세스 환경변수로만 전달한다.
        env["PGPASSWORD"] = password
    result = subprocess.run(
        cmd,
        env=env,
        capture_output=True,
        text=True,
        timeout=PG_DUMP_TIMEOUT_SECONDS,
        check=False,
    )
    if result.returncode != 0:
        stderr = _redact_secrets((result.stderr or "").strip(), database_url)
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


def _execute_backup(settings: Settings, include_uploads: bool) -> None:
    """백그라운드 스레드에서 DB 덤프·사진 압축을 수행하고 다운로드용 임시 경로를 보관한다."""
    global _running, _work_dir
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d_%H%M%S")
    tmp_dir = Path(tempfile.mkdtemp(prefix="campus-books-backup-"))
    db_file = tmp_dir / f"db-{stamp}.dump"
    uploads_file = tmp_dir / f"uploads-{stamp}.tar.gz" if include_uploads else None

    try:
        db_size = run_pg_dump(settings.DATABASE_URL, db_file)
        uploads_size: int | None = None
        if include_uploads and uploads_file is not None:
            uploads_size = archive_uploads(Path(settings.UPLOAD_DIR), uploads_file)

        with _lock:
            _cleanup_work_dir_unlocked()
            _work_dir = tmp_dir
            _files["db"] = db_file
            _files["uploads"] = uploads_file
            _state.update(
                {
                    "status": "succeeded",
                    "finished_at": datetime.now(timezone.utc),
                    "db_filename": db_file.name,
                    "db_size_bytes": db_size,
                    "uploads_filename": uploads_file.name if uploads_file else None,
                    "uploads_size_bytes": uploads_size,
                    "error": None,
                }
            )
        logger.info(
            "백업 생성 완료: db=%s(%sB), uploads=%s(%sB)",
            db_file.name,
            db_size,
            uploads_file.name if uploads_file else None,
            uploads_size,
        )
    except Exception as exc:
        shutil.rmtree(tmp_dir, ignore_errors=True)
        msg = _redact_secrets(str(exc), settings.DATABASE_URL)
        logger.error("백업 실패: %s", msg[:500])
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
    with _lock:
        if _running:
            raise ConflictError("백업이 이미 진행 중입니다.")
        _running = True
        _cleanup_work_dir_unlocked()
        _state.update(
            {
                "status": "running",
                "started_at": datetime.now(timezone.utc),
                "finished_at": None,
                "include_uploads": include_uploads,
                "db_filename": None,
                "db_size_bytes": None,
                "uploads_filename": None,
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
