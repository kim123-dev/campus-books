"""학과: 정제 JSON 멱등 시드(기존 학교 id 보존), 학교·학과 정규화 검색, 글 작성·수정·필터·삭제 연동."""

from collections.abc import Callable

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Department, PostDepartment, School
from app.services import school_service


@pytest.fixture
def seller(make_auth_headers: Callable[..., dict[str, str]]) -> dict[str, str]:
    return make_auth_headers("dept-seller@campus.ac.kr", "학과판매자")


@pytest.fixture
def sample_schools_and_depts(db_session: Session) -> dict[str, int]:
    """검색·필터 테스트용 학교 3개(괄호·캠퍼스 포함)와 학과 3개(비활성 포함)."""
    pnu = School(name="부산대학교")
    ku_sejong = School(name="고려대학교(세종)")
    poly = School(name="한국폴리텍 VII 대학 부산캠퍼스")
    db_session.add_all([pnu, ku_sejong, poly])
    db_session.flush()

    cs = Department(school_id=pnu.id, name="컴퓨터공학과")
    ee = Department(school_id=pnu.id, name="전기전자공학부")
    closed_dept = Department(school_id=pnu.id, name="폐지예정학과", is_active=False)
    ku_biz = Department(school_id=ku_sejong.id, name="경영학부")
    db_session.add_all([cs, ee, closed_dept, ku_biz])
    db_session.commit()

    return {
        "pnu": pnu.id,
        "ku_sejong": ku_sejong.id,
        "poly": poly.id,
        "cs": cs.id,
        "ee": ee.id,
        "closed_dept": closed_dept.id,
        "ku_biz": ku_biz.id,
    }


def _post_payload(**overrides: object) -> dict[str, object]:
    base: dict[str, object] = {
        "title": "자료구조 교재",
        "book_title": "C로 쓴 자료구조론",
        "condition": "GOOD",
        "price": 15000,
    }
    base.update(overrides)
    return base


# ---------- 정제 JSON 멱등 시드 ----------


def test_seed_schools_and_departments_preserves_existing_id_and_is_idempotent(db_session: Session) -> None:
    school_service.seed_default(db_session)
    original_id = db_session.scalar(select(School.id).where(School.name == school_service.DEFAULT_SCHOOL_NAME))
    assert original_id is not None

    added_schools, added_depts = school_service.seed_schools_and_departments(db_session)
    assert added_schools == 389
    assert added_depts == 14935
    assert db_session.scalar(select(func.count()).select_from(School)) == 390
    assert db_session.scalar(select(func.count()).select_from(Department)) == 14935
    # 기존 울산과학대학교의 id는 그대로 유지된다.
    assert (
        db_session.scalar(select(School.id).where(School.name == school_service.DEFAULT_SCHOOL_NAME))
        == original_id
    )

    # 두 번째 호출은 즉시 건너뛴다.
    assert school_service.seed_schools_and_departments(db_session) == (0, 0)
    assert db_session.scalar(select(func.count()).select_from(Department)) == 14935


# ---------- 학교·학과 검색 (공백·괄호 무시) ----------


def test_school_search_ignores_spaces_and_parentheses(
    client: TestClient, sample_schools_and_depts: dict[str, int]
) -> None:
    res = client.get("/schools", params={"q": "고려대학교 세종", "limit": 10})
    assert res.status_code == 200
    assert [s["name"] for s in res.json()["items"]] == ["고려대학교(세종)"]

    res_poly = client.get("/schools", params={"q": "폴리텍VII대학부산"})
    assert res_poly.status_code == 200
    assert [s["name"] for s in res_poly.json()["items"]] == ["한국폴리텍 VII 대학 부산캠퍼스"]

    res_limited = client.get("/schools", params={"limit": 2})
    assert res_limited.status_code == 200
    assert len(res_limited.json()["items"]) == 2


def test_department_list_and_search(
    client: TestClient, sample_schools_and_depts: dict[str, int]
) -> None:
    pnu = sample_schools_and_depts["pnu"]
    # 비활성 학과는 제외된다.
    res = client.get(f"/schools/{pnu}/departments")
    assert res.status_code == 200
    assert [d["name"] for d in res.json()["items"]] == ["전기전자공학부", "컴퓨터공학과"]

    # 공백을 넣어도 부분 일치로 찾는다.
    res_q = client.get(f"/schools/{pnu}/departments", params={"q": "컴퓨터 공학", "limit": 5})
    assert res_q.status_code == 200
    assert [d["name"] for d in res_q.json()["items"]] == ["컴퓨터공학과"]

    # 없는 학교는 404.
    assert client.get("/schools/999999/departments").status_code == 404


def test_single_school_and_department_lookup(
    client: TestClient, sample_schools_and_depts: dict[str, int]
) -> None:
    pnu = sample_schools_and_depts["pnu"]
    cs = sample_schools_and_depts["cs"]
    ku_biz = sample_schools_and_depts["ku_biz"]

    # 정상 조회
    assert client.get(f"/schools/{pnu}").status_code == 200
    assert client.get(f"/schools/{pnu}").json() == {"id": pnu, "name": "부산대학교"}
    assert client.get(f"/schools/{pnu}/departments/{cs}").status_code == 200
    assert client.get(f"/schools/{pnu}/departments/{cs}").json() == {"id": cs, "name": "컴퓨터공학과"}

    # 없는 school_id / department_id → 404
    assert client.get("/schools/999999").status_code == 404
    assert client.get(f"/schools/999999/departments/{cs}").status_code == 404
    assert client.get(f"/schools/{pnu}/departments/999999").status_code == 404

    # 다른 학교에 속한 department_id → 404 (학교·학과 불일치 차단)
    assert client.get(f"/schools/{pnu}/departments/{ku_biz}").status_code == 404


# ---------- 글 작성·수정·필터·삭제 ----------


def test_post_create_optional_and_validation(
    client: TestClient, seller: dict[str, str], sample_schools_and_depts: dict[str, int]
) -> None:
    ids = sample_schools_and_depts

    # 학과 없이도 글 작성 가능
    no_dept = client.post("/posts", json=_post_payload(school_id=ids["pnu"]), headers=seller)
    assert no_dept.status_code == 201
    assert no_dept.json()["school"] == {"id": ids["pnu"], "name": "부산대학교"}
    assert no_dept.json()["department"] is None

    # 학교 + 소속 학과 함께 작성
    with_dept = client.post(
        "/posts", json=_post_payload(school_id=ids["pnu"], department_id=ids["cs"]), headers=seller
    )
    assert with_dept.status_code == 201
    assert with_dept.json()["department"] == {"id": ids["cs"], "name": "컴퓨터공학과"}

    # 학교 없이 학과만 보내면 400
    assert (
        client.post("/posts", json=_post_payload(department_id=ids["cs"]), headers=seller).status_code
        == 400
    )
    # 다른 학교의 학과를 보내면 400
    assert (
        client.post(
            "/posts", json=_post_payload(school_id=ids["pnu"], department_id=ids["ku_biz"]), headers=seller
        ).status_code
        == 400
    )
    # 비활성 학과는 400, 없는 학과는 404
    assert (
        client.post(
            "/posts",
            json=_post_payload(school_id=ids["pnu"], department_id=ids["closed_dept"]),
            headers=seller,
        ).status_code
        == 400
    )
    assert (
        client.post(
            "/posts", json=_post_payload(school_id=ids["pnu"], department_id=999999), headers=seller
        ).status_code
        == 404
    )


def test_post_update_filter_and_delete_department(
    client: TestClient,
    seller: dict[str, str],
    sample_schools_and_depts: dict[str, int],
    db_session: Session,
) -> None:
    ids = sample_schools_and_depts
    p1 = client.post(
        "/posts", json=_post_payload(school_id=ids["pnu"], department_id=ids["cs"]), headers=seller
    ).json()["id"]
    p2 = client.post(
        "/posts", json=_post_payload(school_id=ids["pnu"], department_id=ids["ee"]), headers=seller
    ).json()["id"]

    # 학과 필터
    filtered = client.get("/posts", params={"school_id": ids["pnu"], "department_id": ids["cs"]})
    assert filtered.status_code == 200
    assert [item["id"] for item in filtered.json()["items"]] == [p1]
    assert filtered.json()["items"][0]["department"] == {"id": ids["cs"], "name": "컴퓨터공학과"}

    # 학교를 바꾸면서 department_id를 보내지 않으면 기존 학과가 자동 해제된다.
    moved = client.patch(f"/posts/{p1}", json={"school_id": ids["ku_sejong"]}, headers=seller)
    assert moved.status_code == 200
    assert moved.json()["school"] == {"id": ids["ku_sejong"], "name": "고려대학교(세종)"}
    assert moved.json()["department"] is None

    # 새 학교의 학과로 지정 후 null로 해제
    set_new = client.patch(f"/posts/{p1}", json={"department_id": ids["ku_biz"]}, headers=seller)
    assert set_new.status_code == 200 and set_new.json()["department"]["id"] == ids["ku_biz"]

    # 수정 시 학교·학과 불일치(현재 학교와 다른 학교 학과, 학교 변경 + 불일치 학과, 학교 해제 + 학과 지정) → 400
    assert (
        client.patch(f"/posts/{p1}", json={"department_id": ids["cs"]}, headers=seller).status_code
        == 400
    )
    assert (
        client.patch(
            f"/posts/{p1}",
            json={"school_id": ids["pnu"], "department_id": ids["ku_biz"]},
            headers=seller,
        ).status_code
        == 400
    )
    assert (
        client.patch(
            f"/posts/{p1}",
            json={"school_id": None, "department_id": ids["ku_biz"]},
            headers=seller,
        ).status_code
        == 400
    )

    cleared = client.patch(f"/posts/{p1}", json={"department_id": None}, headers=seller)
    assert cleared.status_code == 200 and cleared.json()["department"] is None

    # 글 삭제 시 post_departments 행도 함께 정리된다.
    assert client.delete(f"/posts/{p2}", headers=seller).status_code == 204
    assert db_session.scalar(select(func.count()).select_from(PostDepartment)) == 0


def test_department_name_filter_matches_similar_departments_across_schools(
    client: TestClient, seller: dict[str, str], db_session: Session
) -> None:
    s1 = School(name="울산과학대학교", sort_order=1, is_active=True)
    s2 = School(name="부산대학교", sort_order=2, is_active=True)
    s3 = School(name="경북대학교", sort_order=3, is_active=True)
    db_session.add_all([s1, s2, s3])
    db_session.flush()

    d_cs = Department(school_id=s1.id, name="컴퓨터공학과", is_active=True)
    d_info_cs = Department(school_id=s2.id, name="정보컴퓨터학부", is_active=True)
    d_comp_fac = Department(school_id=s3.id, name="컴퓨터학부", is_active=True)
    d_biz = Department(school_id=s2.id, name="경영학과", is_active=True)
    db_session.add_all([d_cs, d_info_cs, d_comp_fac, d_biz])
    db_session.commit()

    p1 = client.post("/posts", json=_post_payload(school_id=s1.id, department_id=d_cs.id), headers=seller).json()["id"]
    p2 = client.post("/posts", json=_post_payload(school_id=s2.id, department_id=d_info_cs.id), headers=seller).json()["id"]
    p3 = client.post("/posts", json=_post_payload(school_id=s3.id, department_id=d_comp_fac.id), headers=seller).json()["id"]
    client.post("/posts", json=_post_payload(school_id=s2.id, department_id=d_biz.id), headers=seller)

    assert school_service.department_core_keyword("컴퓨터공학과") == "컴퓨터"
    assert school_service.department_core_keyword("컴퓨터공학과(야간)") == "컴퓨터"
    assert school_service.department_core_keyword("법학과") == "법학"

    # 학교 필터 없이 department_name=컴퓨터공학과로 조회하면 타 대학 컴퓨터학부·정보컴퓨터학부까지 모두 나온다.
    res = client.get("/posts", params={"department_name": "컴퓨터공학과"})
    assert res.status_code == 200
    assert {item["id"] for item in res.json()["items"]} == {p1, p2, p3}

    # 학교 필터와 함께 쓰면 해당 학교의 컴퓨터 계열 글만 좁혀진다.
    narrowed = client.get("/posts", params={"school_id": s1.id, "department_name": "컴퓨터공학과"})
    assert narrowed.status_code == 200
    assert [item["id"] for item in narrowed.json()["items"]] == [p1]
