from typing import Annotated

from fastapi import Depends
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.exceptions import (
    AdminOnlyError,
    InvalidTokenError,
    NotAuthenticatedError,
    SuspendedUserError,
)
from app.core.security import decode_access_token, oauth2_scheme, password_fingerprint
from app.models import User, UserRole
from app.services import token_service, user_service


def get_current_user(
    token: Annotated[str | None, Depends(oauth2_scheme)],
    db: Annotated[Session, Depends(get_db)],
) -> User:
    """Authorization 헤더의 Bearer 토큰으로 현재 사용자를 찾는다. 실패하면 모두 401."""
    # 헤더가 없거나 Bearer 방식이 아니면 oauth2_scheme이 None을 준다.
    if token is None:
        raise NotAuthenticatedError()

    # 만료·변조·형식 오류는 decode_access_token이 InvalidTokenError로 던진다.
    data = decode_access_token(token)
    # 웹 로그아웃으로 즉시 폐기된 토큰이면 만료 전이라도 401로 차단한다.
    if token_service.is_access_token_revoked(db, token):
        raise InvalidTokenError()

    # 서명이 맞아도 그사이 사용자가 탈퇴했을 수 있으므로 DB에서 다시 확인한다. (탈퇴한 계정은 None)
    user = user_service.get_user_by_id(db, data.user_id)
    if user is None:
        raise InvalidTokenError()
    # 비밀번호를 바꾸기 전에 발급된 토큰이면 거절한다. 토큰을 훔친 사람이 비밀번호 변경 뒤에도
    # 계속 쓰지 못하게 하기 위해서다. (자세한 이유는 security.password_fingerprint)
    if data.password_fingerprint != password_fingerprint(user.password_hash):
        raise InvalidTokenError()
    return user


# 라우터에서 `current_user: CurrentUser`만 쓰면 되도록 타입 별칭으로 묶어둔다.
CurrentUser = Annotated[User, Depends(get_current_user)]


def get_optional_current_user(
    token: Annotated[str | None, Depends(oauth2_scheme)],
    db: Annotated[Session, Depends(get_db)],
) -> User | None:
    """로그인하지 않아도 되는 API용. 토큰이 없거나 잘못·만료되었으면 401 대신 None을 준다."""
    # 비로그인 사용자도 볼 수 있는 화면에서, 오래된 토큰 때문에 글을 못 보는 일이 없게 한다.
    try:
        return get_current_user(token, db)
    except (NotAuthenticatedError, InvalidTokenError):
        return None


# 로그인 여부에 따라 응답 내용만 달라지는 API에서 쓴다.
OptionalCurrentUser = Annotated[User | None, Depends(get_optional_current_user)]


def get_active_user(current_user: CurrentUser) -> User:
    """쓰기 요청용. 이용 정지 중이면 403. 정지 전에 받은 토큰으로도 쓰기를 할 수 없게 요청마다 확인한다."""
    end = user_service.active_suspension_end(current_user)
    if end is not None:
        raise SuspendedUserError(user_service.suspension_message(end))
    return current_user


# 글쓰기·수정·사진·찜·쪽지·신고처럼 무언가를 바꾸는 API에서 쓴다.
# 읽기 API와 차단·차단 해제는 정지 중에도 쓸 수 있도록 CurrentUser를 그대로 쓴다.
ActiveUser = Annotated[User, Depends(get_active_user)]


def require_admin(current_user: CurrentUser) -> User:
    """관리자 전용. 로그인하지 않았으면 401, 관리자가 아니면 403."""
    if current_user.role != UserRole.ADMIN:
        raise AdminOnlyError()
    return current_user


AdminUser = Annotated[User, Depends(require_admin)]
