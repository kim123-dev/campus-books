from typing import Annotated

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.deps import ActiveUser, CurrentUser
from app.models import User
from app.schemas.post import DepartmentBrief, SchoolBrief
from app.schemas.school import (
    DepartmentListResponse,
    DepartmentResponse,
    MyDepartmentUpdate,
    MySchoolResponse,
    MySchoolUpdate,
    SchoolListResponse,
    SchoolResponse,
)
from app.services import school_service

router = APIRouter(tags=["schools"])


@router.get("/schools", response_model=SchoolListResponse, summary="학교 목록·검색 (활성 학교만, 로그인 불필요)")
def list_schools(
    db: Annotated[Session, Depends(get_db)],
    q: Annotated[str | None, Query(max_length=100, description="학교명 검색 (공백·괄호 무시 부분 일치)")] = None,
    limit: Annotated[int | None, Query(ge=1, le=500, description="최대 반환 개수")] = None,
) -> SchoolListResponse:
    schools = school_service.search_active_schools(db, q=q, limit=limit)
    return SchoolListResponse(items=[SchoolResponse.model_validate(s) for s in schools])


@router.get(
    "/schools/{school_id}",
    response_model=SchoolResponse,
    summary="단일 학교 조회 (로그인 불필요)",
    responses={404: {"description": "없는 학교"}},
)
def read_school(school_id: int, db: Annotated[Session, Depends(get_db)]) -> SchoolResponse:
    return SchoolResponse.model_validate(school_service.get_school_by_id(db, school_id))


@router.get(
    "/schools/{school_id}/departments",
    response_model=DepartmentListResponse,
    summary="학교별 학과 목록·검색 (활성 학과만, 로그인 불필요)",
    responses={404: {"description": "없는 학교"}},
)
def list_school_departments(
    school_id: int,
    db: Annotated[Session, Depends(get_db)],
    q: Annotated[str | None, Query(max_length=100, description="학과명 검색 (공백·괄호 무시 부분 일치)")] = None,
    limit: Annotated[int | None, Query(ge=1, le=500, description="최대 반환 개수")] = None,
) -> DepartmentListResponse:
    departments = school_service.list_active_departments(db, school_id=school_id, q=q, limit=limit)
    return DepartmentListResponse(items=[DepartmentResponse.model_validate(d) for d in departments])


@router.get(
    "/schools/{school_id}/departments/{department_id}",
    response_model=DepartmentResponse,
    summary="단일 학과 조회 (로그인 불필요)",
    responses={404: {"description": "없는 학과"}},
)
def read_school_department(
    school_id: int, department_id: int, db: Annotated[Session, Depends(get_db)]
) -> DepartmentResponse:
    return DepartmentResponse.model_validate(school_service.get_department_by_id(db, school_id, department_id))


@router.get(
    "/users/me/school",
    response_model=MySchoolResponse,
    summary="내 학교",
    responses={401: {"description": "로그인 필요"}},
)
def read_my_school(current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]) -> MySchoolResponse:
    return _my_school(db, current_user)


# 정지 중에는 바꿀 수 없다(403). 닉네임 변경과 같은 기준이다.
@router.put(
    "/users/me/school",
    response_model=MySchoolResponse,
    summary="내 학교 변경 (7일에 한 번, null이면 비움)",
    responses={
        400: {"description": "지금과 같음, 7일 안에 이미 바꿈, 비활성 학교"},
        401: {"description": "로그인 필요"},
        403: {"description": "이용 정지 중"},
        404: {"description": "없는 학교"},
    },
)
def update_my_school(
    data: MySchoolUpdate, current_user: ActiveUser, db: Annotated[Session, Depends(get_db)]
) -> MySchoolResponse:
    school_service.change_user_school(db, current_user, data.school_id)
    return _my_school(db, current_user)


@router.put(
    "/users/me/department",
    response_model=MySchoolResponse,
    summary="내 학과 변경 (null이면 비움)",
    responses={
        400: {"description": "내 학교 미설정, 다른 학교의 학과, 비활성 학과"},
        401: {"description": "로그인 필요"},
        403: {"description": "이용 정지 중"},
        404: {"description": "없는 학과"},
    },
)
def update_my_department(
    data: MyDepartmentUpdate, current_user: ActiveUser, db: Annotated[Session, Depends(get_db)]
) -> MySchoolResponse:
    school_service.change_user_department(db, current_user, data.department_id)
    return _my_school(db, current_user)


def _my_school(db: Session, user: User) -> MySchoolResponse:
    row = school_service.get_user_school(db, user)
    school = school_service.school_of(db, row)
    dept = school_service.get_user_department(db, user) if school is not None else None
    return MySchoolResponse(
        school=SchoolBrief.model_validate(school) if school is not None else None,
        department=DepartmentBrief.model_validate(dept) if dept is not None else None,
        changeable_at=school_service.changeable_at(row),
    )
