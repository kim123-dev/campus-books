"""ISBN 교재 조회(GET /posts/isbn/{isbn}) 통합 테스트."""

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.services import isbn_service


def test_isbn_lookup_kakao_books_primary(
    client: TestClient, auth_headers: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("KAKAO_CLIENT_ID", "kakao-rest-key-test")
    get_settings.cache_clear()
    try:
        def fake_get(url: str, *, headers: dict | None = None, params: dict, timeout: float):
            assert url == isbn_service.KAKAO_BOOKS_URL
            assert headers == {"Authorization": "KakaoAK kakao-rest-key-test"}
            assert params["query"] == "9791192932477"
            return httpx.Response(
                200,
                json={
                    "documents": [
                        {
                            "title": "한국 최신 전공교재",
                            "authors": ["김저자"],
                            "publisher": "테스트출판사",
                        }
                    ]
                },
            )

        monkeypatch.setattr(httpx, "get", fake_get)
        res = client.get("/posts/isbn/979-11-92932-47-7", headers=auth_headers)
        assert res.status_code == 200
        assert res.json() == {
            "isbn": "9791192932477",
            "title": "한국 최신 전공교재",
            "authors": "김저자",
            "publisher": "테스트출판사",
        }
    finally:
        get_settings.cache_clear()


def test_isbn_lookup_requires_login_and_valid_format(client: TestClient, auth_headers: dict[str, str]) -> None:
    assert client.get("/posts/isbn/9788966262281").status_code == 401
    assert client.get("/posts/isbn/12345", headers=auth_headers).status_code == 400
    assert client.get("/posts/isbn/abcdefghij", headers=auth_headers).status_code == 400


def test_isbn_lookup_google_books_success(
    client: TestClient, auth_headers: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    def fake_get(url: str, *, params: dict, timeout: float):
        assert url == isbn_service.GOOGLE_BOOKS_URL
        assert params["q"] == "isbn:9788966262281"
        return httpx.Response(
            200,
            json={
                "items": [
                    {
                        "volumeInfo": {
                            "title": "클린 코드",
                            "authors": ["로버트 C. 마틴"],
                            "publisher": "인사이트",
                        }
                    }
                ]
            },
        )

    monkeypatch.setattr(httpx, "get", fake_get)
    res = client.get("/posts/isbn/978-89-6626-228-1", headers=auth_headers)
    assert res.status_code == 200
    assert res.json() == {
        "isbn": "9788966262281",
        "title": "클린 코드",
        "authors": "로버트 C. 마틴",
        "publisher": "인사이트",
    }


def test_isbn_lookup_falls_back_to_open_library_and_404_when_missing(
    client: TestClient, auth_headers: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    def fake_get_fallback(url: str, *, params: dict, timeout: float):
        if url == isbn_service.GOOGLE_BOOKS_URL:
            return httpx.Response(200, json={"totalItems": 0})
        return httpx.Response(
            200,
            json={
                "ISBN:0134685997": {
                    "title": "Effective Java",
                    "authors": [{"name": "Joshua Bloch"}],
                    "publishers": [{"name": "Addison-Wesley"}],
                }
            },
        )

    monkeypatch.setattr(httpx, "get", fake_get_fallback)
    res = client.get("/posts/isbn/0134685997", headers=auth_headers)
    assert res.status_code == 200
    assert res.json() == {
        "isbn": "0134685997",
        "title": "Effective Java",
        "authors": "Joshua Bloch",
        "publisher": "Addison-Wesley",
    }

    # 둘 다 못 찾으면 404
    monkeypatch.setattr(httpx, "get", lambda *a, **kw: httpx.Response(200, json={}))
    assert client.get("/posts/isbn/9780000000000", headers=auth_headers).status_code == 404
