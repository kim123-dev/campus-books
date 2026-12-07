"""학교·학과: 공개 목록·검색, 정제 JSON 시드, 관리자 추가·수정, 내 학교(7일 제한), 글의 학교·학과."""

import json
import logging
import re
import time
from datetime import datetime, timedelta
from pathlib import Path

from sqlalchemy import ColumnElement, delete, insert, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.exceptions import (
    DepartmentNotFoundError,
    DepartmentSchoolMismatchError,
    DuplicateSchoolNameError,
    InactiveDepartmentError,
    InactiveSchoolError,
    SameSchoolError,
    SchoolChangeTooSoonError,
    SchoolNotFoundError,
)
from app.models import Department, Post, PostDepartment, PostSchool, School, User, UserDepartment, UserSchool
from app.schemas.school import AdminSchoolCreate, AdminSchoolUpdate
from app.services import user_service

logger = logging.getLogger(__name__)

# 앱을 처음 띄울 때 넣는 학교. 이미 있으면 건너뛴다.
DEFAULT_SCHOOL_NAME = "울산과학대학교"
# 학교를 자주 바꾸면 학교 필터의 의미가 흐려진다. 닉네임(30일)보다는 짧게 둔다.
SCHOOL_CHANGE_INTERVAL = timedelta(days=7)
# 정제된 학교·학과 JSON 경로 (저장소에 함께 커밋해 운영 배포 시 자동 적재)
SEED_DATA_PATH = Path(__file__).resolve().parent.parent.parent / "data" / "schools_departments.json"
SEED_BATCH_SIZE = 2000
_SEARCH_STRIP_RE = re.compile(r"[\s()]")


def normalize_search_text(text: str) -> str:
    """캠퍼스 괄호·공백 표기 차이('고려대 세종' vs '고려대학교(세종)')를 흡수하기 위한 검색용 정규화."""
    return _SEARCH_STRIP_RE.sub("", text).lower()


def seed_default(db: Session) -> None:
    """기본 학교를 넣는다(앱 시작 시). 이름이 같은 학교가 이미 있으면 아무것도 하지 않는다."""
    if db.scalar(select(School.id).where(School.name == DEFAULT_SCHOOL_NAME)) is not None:
        return
    db.add(School(name=DEFAULT_SCHOOL_NAME))
    try:
        db.commit()
    except IntegrityError:
        # 서버 여러 대가 동시에 시작해 같은 이름을 넣으면 unique 제약이 하나만 남긴다.
        db.rollback()


def seed_schools_and_departments(db: Session, data_path: Path = SEED_DATA_PATH) -> tuple[int, int]:
    """정제 JSON에서 학교·학과를 일괄 적재한다(멱등). 기존 schools 행의 id는 유지한다.

    departments 테이블에 이미 행이 있으면 즉시 건너뛴다.
    """
    if db.scalar(select(Department.id).limit(1)) is not None:
        return 0, 0
    if not data_path.is_file():
        seed_default(db)
        return 0, 0

    started = time.monotonic()
    entries: list[dict[str, object]] = json.loads(data_path.read_text(encoding="utf-8"))
    if not entries:
        return 0, 0

    # 기존 학교 행(예: 운영의 울산과학대학교 id=1)을 그대로 두고 없는 학교만 일괄 추가한다.
    existing_schools = dict(db.execute(select(School.name, School.id)).all())
    missing_schools = [
        {"name": str(entry["name"])}
        for entry in entries
        if str(entry["name"]) not in existing_schools
    ]
    try:
        if missing_schools:
            db.execute(insert(School), missing_schools)
            db.flush()

        school_ids = dict(db.execute(select(School.name, School.id)).all())
        dept_rows: list[dict[str, object]] = []
        for entry in entries:
            school_id = school_ids.get(str(entry["name"]))
            if school_id is None:
                continue
            for dept_name in entry.get("departments", []):
                dept_rows.append({"school_id": school_id, "name": str(dept_name)})

        for start in range(0, len(dept_rows), SEED_BATCH_SIZE):
            db.execute(insert(Department), dept_rows[start : start + SEED_BATCH_SIZE])

        db.commit()
    except IntegrityError:
        # 여러 프로세스가 동시에 기동해도 schools.name / departments(school_id, name) UNIQUE가 중복을 막는다.
        db.rollback()
        logger.info("학교·학과 시드 동시 기동 충돌 감지, 이미 적재된 데이터를 사용합니다.")
        return 0, 0

    elapsed_ms = (time.monotonic() - started) * 1000
    logger.info(
        "학교·학과 시드 적재 완료: 학교 +%d개, 학과 +%d개 (%.0fms)",
        len(missing_schools),
        len(dept_rows),
        elapsed_ms,
    )
    return len(missing_schools), len(dept_rows)


def _ordered():
    return select(School).order_by(School.sort_order, School.name, School.id)


def list_active(db: Session) -> list[School]:
    """화면의 학교 선택 목록. 비활성 학교는 뺀다."""
    return list(db.scalars(_ordered().where(School.is_active.is_(True))).all())


def search_active_schools(db: Session, q: str | None = None, limit: int | None = None) -> list[School]:
    """활성 학교 목록 조회·검색. 공백과 괄호를 무시한 부분 일치로 캠퍼스 표기 차이를 흡수한다."""
    schools = list_active(db)
    norm_q = normalize_search_text(q) if q else ""
    if norm_q:
        matched = [s for s in schools if norm_q in normalize_search_text(s.name)]
        # 앞부분 일치를 먼저 보여 자동완성 체감 정확도를 높인다.
        matched.sort(key=lambda s: (0 if normalize_search_text(s.name).startswith(norm_q) else 1, s.sort_order, s.name, s.id))
        schools = matched
    if limit is not None:
        schools = schools[:limit]
    return schools


def list_active_departments(
    db: Session, school_id: int, q: str | None = None, limit: int | None = None
) -> list[Department]:
    """특정 학교의 활성 학과 목록 조회·검색. 없는 학교면 404."""
    if db.get(School, school_id) is None:
        raise SchoolNotFoundError()
    departments = list(
        db.scalars(
            select(Department)
            .where(Department.school_id == school_id, Department.is_active.is_(True))
            .order_by(Department.name, Department.id)
        ).all()
    )
    norm_q = normalize_search_text(q) if q else ""
    if norm_q:
        matched = [d for d in departments if norm_q in normalize_search_text(d.name)]
        matched.sort(key=lambda d: (0 if normalize_search_text(d.name).startswith(norm_q) else 1, d.name, d.id))
        departments = matched
    if limit is not None:
        departments = departments[:limit]
    return departments


def list_all(db: Session) -> list[School]:
    """관리자 목록. 비활성 학교도 보여준다."""
    return list(db.scalars(_ordered()).all())


def get_school_by_id(db: Session, school_id: int) -> School:
    """단일 학교 조회(URL 필터 복원용). 없으면 404."""
    school = db.get(School, school_id)
    if school is None:
        raise SchoolNotFoundError()
    return school


def get_department_by_id(db: Session, school_id: int, department_id: int) -> Department:
    """특정 학교 소속 단일 학과 조회(URL 필터 복원용). 없거나 소속 불일치면 404."""
    dept = db.get(Department, department_id)
    if dept is None or dept.school_id != school_id:
        raise DepartmentNotFoundError()
    return dept


def get_selectable(db: Session, school_id: int) -> School:
    """새로 고를 수 있는 학교. 없으면 404, 비활성이면 400."""
    school = db.get(School, school_id)
    if school is None:
        raise SchoolNotFoundError()
    if not school.is_active:
        raise InactiveSchoolError()
    return school


# ---------- 관리자 ----------


def create_school(db: Session, data: AdminSchoolCreate) -> School:
    """학교 추가. 같은 이름이면 409."""
    school = School(name=data.name, sort_order=data.sort_order)
    db.add(school)
    _commit_unique_name(db)
    db.refresh(school)
    return school


def update_school(db: Session, school_id: int, data: AdminSchoolUpdate) -> School:
    """이름·순서·활성 여부 수정(보낸 것만). 없으면 404, 다른 학교와 이름이 같으면 409."""
    school = db.get(School, school_id)
    if school is None:
        raise SchoolNotFoundError()
    for field, value in data.model_dump(exclude_unset=True, exclude_none=True).items():
        setattr(school, field, value)
    _commit_unique_name(db)
    db.refresh(school)
    return school


def _commit_unique_name(db: Session) -> None:
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise DuplicateSchoolNameError() from None


# ---------- 내 학교 ----------


def get_user_school(db: Session, user: User) -> UserSchool | None:
    return db.scalar(select(UserSchool).where(UserSchool.user_id == user.id))


def school_of(db: Session, row: UserSchool | None) -> School | None:
    return db.get(School, row.school_id) if row is not None and row.school_id is not None else None


def changeable_at(row: UserSchool | None, now: datetime | None = None) -> datetime | None:
    """학교를 다시 바꿀 수 있는 시각(UTC). 지금 바꿀 수 있으면 None. 처음 정할 때는 바로 정할 수 있다."""
    if row is None:
        return None
    available = user_service.as_utc(row.changed_at) + SCHOOL_CHANGE_INTERVAL
    return available if available > (now or user_service.utc_now()) else None


def change_user_school(db: Session, user: User, school_id: int | None, now: datetime | None = None) -> UserSchool:
    """내 학교 변경(None이면 비움). 순서: 400 지금과 같음 → 400 7일 안에 이미 바꿈 → 404/400 없거나 비활성 학교."""
    now = now or user_service.utc_now()
    row = get_user_school(db, user)
    current = row.school_id if row is not None else None
    if school_id == current:
        raise SameSchoolError()
    available = changeable_at(row, now)
    if available is not None:
        local = available.astimezone(user_service.KST)
        raise SchoolChangeTooSoonError(
            f"학교는 7일에 한 번만 바꿀 수 있습니다. {local.month}월 {local.day}일 {local:%H:%M}부터 바꿀 수 있어요."
        )
    if school_id is not None:
        get_selectable(db, school_id)

    # DB에는 시간대 없이 UTC로 저장한다. (닉네임 변경 기록과 같은 방식)
    if row is None:
        row = UserSchool(user_id=user.id)
        db.add(row)
    row.school_id = school_id
    row.changed_at = now.replace(tzinfo=None)
    # 학교가 바뀌거나 비워지면 이전 학교에 속했던 내 학과도 함께 비운다.
    db.execute(delete(UserDepartment).where(UserDepartment.user_id == user.id))
    db.commit()
    db.refresh(row)
    return row


def get_user_department(db: Session, user: User) -> Department | None:
    """사용자의 내 학과. 없으면 None."""
    row = db.scalar(select(UserDepartment).where(UserDepartment.user_id == user.id))
    return db.get(Department, row.department_id) if row is not None else None


def change_user_department(db: Session, user: User, department_id: int | None) -> Department | None:
    """내 학과 변경(None이면 비움). 내 학교에 속한 활성 학과만 고를 수 있다."""
    school_row = get_user_school(db, user)
    school_id = school_row.school_id if school_row is not None else None
    if department_id is not None:
        check_post_department(db, school_id, department_id)
    db.execute(delete(UserDepartment).where(UserDepartment.user_id == user.id))
    if department_id is not None:
        db.add(UserDepartment(user_id=user.id, department_id=department_id))
    db.commit()
    return db.get(Department, department_id) if department_id is not None else None


def add_for_signup(db: Session, user: User, school_id: int) -> None:
    """가입 때 고른 학교를 저장한다(커밋 전, 학교 확인은 호출한 쪽에서).
    가입 때 고른 값은 잘못 골랐을 수 있으므로 7일 제한을 걸지 않는다. 바꾼 시각을 7일 전으로 적어 바로 바꿀 수 있게 한다.
    """
    changed_at = (user_service.utc_now() - SCHOOL_CHANGE_INTERVAL).replace(tzinfo=None)
    db.add(UserSchool(user_id=user.id, school_id=school_id, changed_at=changed_at))


def delete_for_user(db: Session, user_id: int) -> None:
    """탈퇴 때 내 학교·학과 행을 지운다(커밋 전)."""
    db.execute(delete(UserSchool).where(UserSchool.user_id == user_id))
    db.execute(delete(UserDepartment).where(UserDepartment.user_id == user_id))


# ---------- 글의 학교 ----------


def check_post_school(db: Session, school_id: int | None) -> None:
    """글에 붙일 학교 확인(저장 전). 없는 학교 404, 비활성 400."""
    if school_id is not None:
        get_selectable(db, school_id)


def set_post_school(db: Session, post: Post, school_id: int | None) -> None:
    """글의 학교를 바꾼다(커밋 전). None이면 행을 지워 학교 없는 글로 만든다."""
    db.execute(delete(PostSchool).where(PostSchool.post_id == post.id))
    if school_id is not None:
        db.add(PostSchool(post_id=post.id, school_id=school_id))


def delete_for_post(db: Session, post_id: int) -> None:
    """글 삭제 때 학교·학과 연결 행을 지운다(커밋 전). SQLite는 FK의 CASCADE를 실행하지 않는다."""
    db.execute(delete(PostSchool).where(PostSchool.post_id == post_id))
    db.execute(delete(PostDepartment).where(PostDepartment.post_id == post_id))


def search_condition(school_id: int) -> ColumnElement[bool]:
    """목록 필터: 그 학교로 등록된 글만. 학교 없는 글은 빠진다(전체에서만 보임)."""
    return Post.id.in_(select(PostSchool.post_id).where(PostSchool.school_id == school_id))


# ---------- 글의 학과 ----------


def check_post_department(db: Session, school_id: int | None, department_id: int | None) -> None:
    """글에 붙일 학과 확인(저장 전). 없는 학과 404, 비활성 400, 선택한 학교 소속이 아니면 400."""
    if department_id is None:
        return
    dept = db.get(Department, department_id)
    if dept is None:
        raise DepartmentNotFoundError()
    if not dept.is_active:
        raise InactiveDepartmentError()
    if school_id is None or dept.school_id != school_id:
        raise DepartmentSchoolMismatchError()


def set_post_department(db: Session, post: Post, department_id: int | None) -> None:
    """글의 학과를 바꾼다(커밋 전). None이면 행을 지워 학과 없는 글로 만든다."""
    db.execute(delete(PostDepartment).where(PostDepartment.post_id == post.id))
    if department_id is not None:
        db.add(PostDepartment(post_id=post.id, department_id=department_id))


def department_search_condition(department_id: int) -> ColumnElement[bool]:
    """목록 필터: 그 학과로 등록된 글만."""
    return Post.id.in_(select(PostDepartment.post_id).where(PostDepartment.department_id == department_id))


_DEPT_SUFFIXES = (
    "공학전공",
    "공학과",
    "공학부",
    "학전공",
    "학과군",
    "학부",
    "학과",
    "전공",
    "계열",
    "과",
)


def department_core_keyword(name: str) -> str:
    """학과명에서 학교마다 다르게 붙는 접미사(공학과·학부·전공 등)를 떼어 핵심 전공어를 추출한다.

    예: '컴퓨터공학과' → '컴퓨터' (타 대학의 '컴퓨터학부', '정보컴퓨터학부'도 함께 검색됨)
        '법학과' → '법학' (1글자로 줄어드는 경우 최소 2글자 유지)
    """
    cleaned = re.sub(r"\s*\([^)]*\)\s*", "", name).strip()
    for suffix in _DEPT_SUFFIXES:
        if cleaned.endswith(suffix):
            stem = cleaned[: -len(suffix)].strip()
            if len(stem) >= 2:
                return stem
    return cleaned


def department_name_search_condition(department_name: str) -> ColumnElement[bool]:
    """목록 필터: 학교와 무관하게 같은 계열(핵심 전공어 포함)의 학과로 등록된 글."""
    core = department_core_keyword(department_name)
    escaped = core.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    return Post.id.in_(
        select(PostDepartment.post_id)
        .join(Department, Department.id == PostDepartment.department_id)
        .where(Department.name.ilike(f"%{escaped}%", escape="\\"))
    )
