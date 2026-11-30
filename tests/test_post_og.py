"""글 상세 페이지 서버 OG 메타 태그(카카오톡·문자 미리보기) 테스트."""

from fastapi.testclient import TestClient


def test_post_html_injects_og_tags_for_existing_post(
    client: TestClient, auth_headers: dict, create_post, db_session
) -> None:
    from app.models import School

    school = School(name="테스트대학교")
    db_session.add(school)
    db_session.commit()
    db_session.refresh(school)

    post = create_post(auth_headers, title="회로이론 <7판>", price=15000, school_id=school.id)
    res = client.get(f"/static/post.html?id={post['id']}", headers={"Host": "campus-books.example"})
    assert res.status_code == 200
    assert "text/html" in res.headers["content-type"]
    assert 'property="og:title" content="회로이론 &lt;7판&gt; | Campus Books"' in res.text
    assert 'property="og:description" content="15,000원 · 테스트대학교"' in res.text
    assert 'property="og:image" content="http://campus-books.example/static/img/icon-512.png"' in res.text
    assert f'property="og:url" content="http://campus-books.example/static/post.html?id={post["id"]}"' in res.text


def test_post_html_og_uses_free_label_and_first_image(
    client: TestClient, auth_headers: dict, create_post
) -> None:
    import io

    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (10, 10), (91, 63, 214)).save(buf, format="JPEG")
    post = create_post(auth_headers, title="무료 교재", price=0)
    up = client.post(
        f"/posts/{post['id']}/images",
        files={"file": ("cover.jpg", buf.getvalue(), "image/jpeg")},
        headers=auth_headers,
    )
    assert up.status_code == 201
    image_url = up.json()["url"]

    res = client.get(
        f"/static/post.html?id={post['id']}",
        headers={"Host": "campus-books.example", "X-Forwarded-Proto": "https"},
    )
    assert res.status_code == 200
    assert 'property="og:description" content="무료 나눔"' in res.text
    assert f'property="og:image" content="https://campus-books.example{image_url}"' in res.text


def test_post_html_omits_og_for_deleted_or_missing_post(
    client: TestClient, auth_headers: dict, create_post
) -> None:
    post = create_post(auth_headers, title="삭제될 비밀 글", price=9900)
    assert client.delete(f"/posts/{post['id']}", headers=auth_headers).status_code == 204

    for query in (f"?id={post['id']}", "?id=999999", "?id=abc", ""):
        res = client.get(f"/static/post.html{query}")
        assert res.status_code == 200
        assert "삭제될 비밀 글" not in res.text
        assert 'property="og:title"' not in res.text
