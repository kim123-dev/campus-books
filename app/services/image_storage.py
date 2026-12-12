"""사진 파일을 로컬 디스크 또는 Supabase Storage에 쓰고 지우는 일만 맡는다.

글 서비스(글 삭제 시 파일 정리)와 사진 서비스(업로드·삭제)가 함께 쓰므로,
두 서비스가 서로를 불러오는 순환 참조를 피하려고 따로 떼어 두었다.
"""

import logging
import re
import secrets
from pathlib import Path
from typing import Any

import httpx

from app.core.config import get_settings

logger = logging.getLogger(__name__)

# 서버가 만든 이름만 허용한다. 이 형식이 아니면 저장소를 찾지 않으므로 "../" 같은 경로 조작이 통하지 않는다.
FILENAME_PATTERN = re.compile(r"[0-9a-f]{32}(_thumb)?\.webp")
IMAGE_SUBDIR = "posts"
# 쪽지 사진은 판매글 사진과 다른 폴더에 둔다. /images/{filename}은 posts 폴더만 찾으므로
# 쪽지 사진 이름을 알아도 공개 주소로는 열 수 없다.
MESSAGE_IMAGE_SUBDIR = "messages"
# 글에 붙기 전의 임시 사진도 다른 폴더에 둔다. 글을 저장하기 전에는 공개 주소로 열 수 없다.
PENDING_IMAGE_SUBDIR = "pending"

# Supabase Storage 요청은 TLS 연결을 재사용해 사진 응답 지연을 줄인다.
_supabase_client: httpx.Client | None = None
_SUPABASE_TIMEOUT = 15.0


def is_supabase_enabled() -> bool:
    """Supabase Storage 환경변수가 모두 설정되어 있는지 확인한다."""
    return get_settings().use_supabase_storage


def _get_supabase_client() -> httpx.Client:
    """Supabase Storage 호출용 HTTP 클라이언트를 지연 생성해 재사용한다."""
    global _supabase_client
    if _supabase_client is None or _supabase_client.is_closed:
        _supabase_client = httpx.Client(timeout=_SUPABASE_TIMEOUT)
    return _supabase_client


def _supabase_request(method: str, path: str, **kwargs: Any) -> httpx.Response:
    """Supabase Storage REST API에 인증 헤더를 붙여 요청을 보낸다."""
    settings = get_settings()
    base_url = (settings.SUPABASE_URL or "").rstrip("/")
    api_key = settings.SUPABASE_SERVICE_ROLE_KEY or ""
    headers = {
        "Authorization": f"Bearer {api_key}",
        "apikey": api_key,
        **kwargs.pop("headers", {}),
    }
    return _get_supabase_client().request(method, f"{base_url}{path}", headers=headers, **kwargs)


def _storage_key(name: str, directory: Path | None = None) -> str:
    """로컬 폴더 이름(posts/messages/pending)을 그대로 버킷 내 경로 접두사로 쓴다."""
    subdir = (directory or get_image_dir()).name
    return f"{subdir}/{name}"


def get_image_dir() -> Path:
    """판매글 사진 폴더. 테스트는 이 함수를 바꿔 끼워 임시 폴더를 쓴다."""
    return Path(get_settings().UPLOAD_DIR) / IMAGE_SUBDIR


def get_message_image_dir() -> Path:
    """쪽지 사진 폴더. 테스트는 이 함수도 바꿔 끼운다."""
    return Path(get_settings().UPLOAD_DIR) / MESSAGE_IMAGE_SUBDIR


def get_pending_image_dir() -> Path:
    """임시 사진 폴더. 테스트는 이 함수도 바꿔 끼운다."""
    return Path(get_settings().UPLOAD_DIR) / PENDING_IMAGE_SUBDIR


def new_filenames() -> tuple[str, str]:
    """(원본, 썸네일) 파일 이름. 원본 파일 이름은 쓰지 않고 추측할 수 없는 임의 값으로 만든다."""
    token = secrets.token_hex(16)
    return f"{token}.webp", f"{token}_thumb.webp"


def is_valid_filename(name: str) -> bool:
    return FILENAME_PATTERN.fullmatch(name) is not None


def path_for(name: str, directory: Path | None = None) -> Path | None:
    """이름이 형식에 맞을 때만 경로를 돌려준다. directory를 주지 않으면 판매글 사진 폴더다."""
    return (directory or get_image_dir()) / name if is_valid_filename(name) else None


def read_file(name: str, directory: Path | None = None) -> bytes | None:
    """Supabase Storage에서 사진 바이트를 읽는다. 없는 파일이거나 잘못된 이름이면 None을 돌려준다."""
    if not is_valid_filename(name):
        return None
    bucket = get_settings().SUPABASE_STORAGE_BUCKET
    key = _storage_key(name, directory)
    response = _supabase_request("GET", f"/storage/v1/object/{bucket}/{key}")
    # Supabase Storage는 없는 객체에 대해 404 또는 400(not_found)을 반환할 수 있다.
    if response.status_code == 404 or (response.status_code == 400 and "not_found" in response.text.lower()):
        return None
    response.raise_for_status()
    return response.content


def _write_files_supabase(files: dict[str, bytes], directory: Path | None = None) -> None:
    """여러 사진을 Supabase Storage에 올린다. 하나라도 실패하면 이미 올린 것을 지우고 예외를 다시 던진다."""
    bucket = get_settings().SUPABASE_STORAGE_BUCKET
    written: list[str] = []
    try:
        for name, data in files.items():
            key = _storage_key(name, directory)
            response = _supabase_request(
                "POST",
                f"/storage/v1/object/{bucket}/{key}",
                content=data,
                headers={"Content-Type": "image/webp", "x-upsert": "false"},
            )
            response.raise_for_status()
            written.append(name)
    except Exception:
        remove_files(written, directory)
        raise


def write_files(files: dict[str, bytes], directory: Path | None = None) -> None:
    """여러 파일을 쓴다. 하나라도 실패하면 이미 쓴 것을 지우고 예외를 다시 던진다."""
    if is_supabase_enabled():
        _write_files_supabase(files, directory)
        return
    directory = directory or get_image_dir()
    directory.mkdir(parents=True, exist_ok=True)
    written: list[str] = []
    try:
        for name, data in files.items():
            # "xb": 같은 이름이 이미 있으면 덮어쓰지 않고 실패한다. (임의 이름이라 사실상 일어나지 않는다)
            with open(directory / name, "xb") as file:
                file.write(data)
            written.append(name)
    except Exception:
        remove_files(written, directory)
        raise


def _move_files_supabase(names: list[str], source: Path, target: Path) -> None:
    """Supabase Storage 안에서 파일을 다른 경로로 옮긴다. 실패하면 이미 옮긴 것을 되돌린다."""
    bucket = get_settings().SUPABASE_STORAGE_BUCKET
    moved: list[str] = []
    try:
        for name in names:
            if not is_valid_filename(name):
                raise FileNotFoundError(name)
            response = _supabase_request(
                "POST",
                "/storage/v1/object/move",
                json={
                    "bucketId": bucket,
                    "sourceKey": _storage_key(name, source),
                    "destinationKey": _storage_key(name, target),
                },
            )
            response.raise_for_status()
            moved.append(name)
    except Exception:
        for name in moved:
            try:
                rollback = _supabase_request(
                    "POST",
                    "/storage/v1/object/move",
                    json={
                        "bucketId": bucket,
                        "sourceKey": _storage_key(name, target),
                        "destinationKey": _storage_key(name, source),
                    },
                )
                rollback.raise_for_status()
            except Exception:
                logger.warning("옮긴 Supabase 사진 파일을 되돌리지 못했습니다: %s", name, exc_info=True)
        raise


def move_files(names: list[str], source: Path, target: Path) -> None:
    """파일을 다른 폴더로 옮긴다. 하나라도 실패하면 이미 옮긴 것을 되돌리고 예외를 다시 던진다.

    같은 볼륨 안의 이름 바꾸기라 내용을 복사하지 않아 빠르다. (임시 사진을 글에 붙일 때 쓴다)
    """
    if is_supabase_enabled():
        _move_files_supabase(names, source, target)
        return
    target.mkdir(parents=True, exist_ok=True)
    moved: list[str] = []
    try:
        for name in names:
            if not is_valid_filename(name):
                raise FileNotFoundError(name)
            (source / name).rename(target / name)
            moved.append(name)
    except OSError:
        for name in moved:
            try:
                (target / name).rename(source / name)
            except OSError:
                logger.warning("옮긴 사진 파일을 되돌리지 못했습니다: %s", target / name, exc_info=True)
        raise


def _remove_files_supabase(names: list[str], directory: Path | None = None) -> None:
    """Supabase Storage에서 파일을 지운다. DB는 이미 커밋된 뒤라 실패해도 로그만 남긴다."""
    keys = [_storage_key(name, directory) for name in names if is_valid_filename(name)]
    if not keys:
        return
    bucket = get_settings().SUPABASE_STORAGE_BUCKET
    try:
        response = _supabase_request(
            "DELETE",
            f"/storage/v1/object/{bucket}",
            json={"prefixes": keys},
        )
        response.raise_for_status()
    except Exception:
        logger.warning("Supabase 사진 파일을 지우지 못했습니다: %s", keys, exc_info=True)


def remove_files(names: list[str], directory: Path | None = None) -> None:
    """파일을 지운다. DB는 이미 커밋된 뒤라, 실패해도 요청을 실패시키지 않고 기록만 남긴다."""
    if is_supabase_enabled():
        _remove_files_supabase(names, directory)
        return
    for name in names:
        path = path_for(name, directory)
        if path is None:
            continue
        try:
            path.unlink(missing_ok=True)
        except OSError:
            logger.warning("사진 파일을 지우지 못했습니다: %s", path, exc_info=True)
