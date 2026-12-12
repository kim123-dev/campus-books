"""Supabase Storage 연동 모드에서의 사진 저장·이동·삭제·서빙 동작을 검증한다."""

from pathlib import Path
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings, get_settings
from app.routers.images import private_image_response
from app.services import image_storage


def _enable_supabase(monkeypatch: pytest.MonkeyPatch, bucket: str = "campus-books") -> None:
    """테스트 동안 Supabase Storage 설정이 켜진 Settings를 반환하도록 바꾼다."""
    settings = Settings(
        SECRET_KEY="test-secret-key-with-at-least-32-bytes-length!",
        DATABASE_URL="sqlite://",
        SUPABASE_URL="https://demo.supabase.co/",
        SUPABASE_SERVICE_ROLE_KEY="service-role-secret",
        SUPABASE_STORAGE_BUCKET=bucket,
    )
    monkeypatch.setattr(image_storage, "get_settings", lambda: settings)


class _FakeSupabaseStorage:
    """네트워크 없이 Supabase Storage REST API 동작을 흉내 내는 인메모리 저장소."""

    def __init__(self) -> None:
        self.objects: dict[str, bytes] = {}
        self.calls: list[tuple[str, str]] = []
        self.fail_on_keys: set[str] = set()

    def request(self, method: str, path: str, **kwargs: Any) -> httpx.Response:
        self.calls.append((method, path))
        req = httpx.Request(method, f"https://demo.supabase.co{path}")

        if method == "POST" and path == "/storage/v1/object/move":
            body = kwargs["json"]
            src = f"{body['bucketId']}/{body['sourceKey']}"
            dst = f"{body['bucketId']}/{body['destinationKey']}"
            if body["sourceKey"] in self.fail_on_keys or src not in self.objects:
                return httpx.Response(404, json={"statusCode": "404", "error": "not_found"}, request=req)
            self.objects[dst] = self.objects.pop(src)
            return httpx.Response(200, json={"message": "Successfully moved"}, request=req)

        prefix = "/storage/v1/object/"
        assert path.startswith(prefix), path
        rest = path.removeprefix(prefix)

        if method == "POST":
            key_without_bucket = rest.split("/", 1)[1]
            if key_without_bucket in self.fail_on_keys:
                return httpx.Response(500, json={"error": "boom"}, request=req)
            self.objects[rest] = kwargs["content"]
            return httpx.Response(200, json={"Key": rest}, request=req)

        if method == "GET":
            if rest not in self.objects:
                return httpx.Response(400, json={"statusCode": "404", "error": "not_found"}, request=req)
            return httpx.Response(200, content=self.objects[rest], request=req)

        if method == "DELETE":
            bucket = rest
            for key in kwargs["json"]["prefixes"]:
                self.objects.pop(f"{bucket}/{key}", None)
            return httpx.Response(200, json=[], request=req)

        raise AssertionError(f"Unexpected call: {method} {path}")


def test_supabase_write_read_move_remove_flow(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    _enable_supabase(monkeypatch)
    fake = _FakeSupabaseStorage()
    monkeypatch.setattr(image_storage, "_supabase_request", fake.request)

    filename, thumb = image_storage.new_filenames()
    pending_dir = tmp_path / "pending"
    posts_dir = tmp_path / "posts"

    # 1) 임시 경로 업로드
    image_storage.write_files({filename: b"orig-bytes", thumb: b"thumb-bytes"}, pending_dir)
    assert f"campus-books/pending/{filename}" in fake.objects
    assert f"campus-books/pending/{thumb}" in fake.objects

    # 2) 임시 경로 -> 판매글 경로 이동
    image_storage.move_files([filename, thumb], pending_dir, posts_dir)
    assert f"campus-books/pending/{filename}" not in fake.objects
    assert image_storage.read_file(filename, posts_dir) == b"orig-bytes"
    assert image_storage.read_file(thumb, posts_dir) == b"thumb-bytes"

    # 3) 삭제 후 조회 시 None
    image_storage.remove_files([filename, thumb], posts_dir)
    assert image_storage.read_file(filename, posts_dir) is None


def test_supabase_write_rolls_back_on_partial_failure(monkeypatch: pytest.MonkeyPatch) -> None:
    _enable_supabase(monkeypatch)
    fake = _FakeSupabaseStorage()
    monkeypatch.setattr(image_storage, "_supabase_request", fake.request)

    filename, thumb = image_storage.new_filenames()
    fake.fail_on_keys.add(f"posts/{thumb}")

    with pytest.raises(httpx.HTTPStatusError):
        image_storage.write_files({filename: b"orig", thumb: b"thumb"})

    # 첫 번째 파일까지 롤백 삭제되어 고아 파일이 남지 않아야 한다.
    assert f"campus-books/posts/{filename}" not in fake.objects


def test_supabase_move_rolls_back_on_partial_failure(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    _enable_supabase(monkeypatch)
    fake = _FakeSupabaseStorage()
    monkeypatch.setattr(image_storage, "_supabase_request", fake.request)

    filename, thumb = image_storage.new_filenames()
    pending_dir = tmp_path / "pending"
    posts_dir = tmp_path / "posts"

    # 원본만 올려 두어 썸네일 이동 단계에서 실패하게 만든다.
    image_storage.write_files({filename: b"orig"}, pending_dir)

    with pytest.raises(httpx.HTTPStatusError):
        image_storage.move_files([filename, thumb], pending_dir, posts_dir)

    # 이미 옮겼던 원본은 다시 pending으로 되돌려져야 한다.
    assert f"campus-books/pending/{filename}" in fake.objects
    assert f"campus-books/posts/{filename}" not in fake.objects


def test_supabase_read_rejects_invalid_filename(monkeypatch: pytest.MonkeyPatch) -> None:
    _enable_supabase(monkeypatch)
    fake = _FakeSupabaseStorage()
    monkeypatch.setattr(image_storage, "_supabase_request", fake.request)

    assert image_storage.read_file("../secret.txt") is None
    assert fake.calls == []


def test_get_image_and_private_image_serve_from_supabase(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    _enable_supabase(monkeypatch)
    fake = _FakeSupabaseStorage()
    monkeypatch.setattr(image_storage, "_supabase_request", fake.request)

    post_file, _ = image_storage.new_filenames()
    msg_file, _ = image_storage.new_filenames()
    image_storage.write_files({post_file: b"webp-post"})
    image_storage.write_files({msg_file: b"webp-msg"}, tmp_path / "messages")

    # 공개 판매글 사진 응답 확인
    res = client.get(f"/images/{post_file}")
    assert res.status_code == 200
    assert res.content == b"webp-post"
    assert res.headers["content-type"] == "image/webp"
    assert res.headers["x-content-type-options"] == "nosniff"
    assert "immutable" in res.headers["cache-control"]

    # 없는 사진은 404
    missing, _ = image_storage.new_filenames()
    assert client.get(f"/images/{missing}").status_code == 404

    # 비공개 쪽지 사진 응답 확인
    private_res = private_image_response(msg_file, tmp_path / "messages")
    assert private_res.body == b"webp-msg"
    assert private_res.media_type == "image/webp"
    assert private_res.headers["cache-control"] == "private, no-store"


def test_supabase_disabled_by_default() -> None:
    # 기본 테스트 환경에서는 Supabase 설정이 비어 있어 로컬 디스크 모드로 동작한다.
    assert get_settings().use_supabase_storage is False
    assert image_storage.is_supabase_enabled() is False
