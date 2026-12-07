"""서버 자원 고갈(DoS) 방어(P0-D) 테스트: chunked 본문 제한, 업로드 삭제 우회 차단, page 상한."""

from __future__ import annotations

import io

import pytest
from fastapi.testclient import TestClient
from PIL import Image

import app.main as main_mod
from app.services import image_service


def _tiny_png_bytes() -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (8, 8), color=(91, 63, 214)).save(buf, format="PNG")
    return buf.getvalue()


def test_api_body_limit_blocks_large_content_length_and_chunked(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(main_mod, "MAX_API_BODY_BYTES", 512)

    # 1) Content-Length가 상한을 넘으면 즉시 413
    res = client.post("/translate", content=b'{"texts":["' + b"a" * 600 + b'"],"target_lang":"en"}')
    assert res.status_code == 413

    # 2) Content-Length 없는 스트리밍(Transfer-Encoding: chunked) 요청도 실제 바이트를 세어 413으로 차단한다.
    def chunked_body():
        yield b'{"texts":["'
        for _ in range(10):
            yield b"a" * 100
        yield b'"],"target_lang":"en"}'

    res_chunked = client.post(
        "/translate",
        content=chunked_body(),
        headers={"Content-Type": "application/json"},
    )
    assert res_chunked.status_code == 413


def test_pending_image_upload_and_delete_cannot_bypass_rate_limit(
    client: TestClient, auth_headers: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(
        image_service,
        "IMAGE_UPLOAD_RATE_LIMIT",
        image_service.UploadRateLimit(max_uploads=2, window_seconds=600),
    )
    png = _tiny_png_bytes()

    for _ in range(2):
        up = client.post(
            "/pending-images",
            files={"file": ("a.png", png, "image/png")},
            headers=auth_headers,
        )
        assert up.status_code == 201
        pid = up.json()["id"]
        # 업로드 직후 삭제해도 시도 횟수는 슬라이딩 윈도우에 남는다.
        assert client.delete(f"/pending-images/{pid}", headers=auth_headers).status_code == 204

    blocked = client.post(
        "/pending-images",
        files={"file": ("a.png", png, "image/png")},
        headers=auth_headers,
    )
    assert blocked.status_code == 429


def test_page_query_upper_bound_rejects_huge_offset(client: TestClient) -> None:
    res = client.get("/posts", params={"page": 999999999})
    assert res.status_code == 422
