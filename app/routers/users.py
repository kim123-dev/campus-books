from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.client_ip import client_ip
from app.core.database import get_db
from app.core.deps import ActiveUser, CurrentUser
from app.models import OAuthAccount, User
from app.schemas.post import PageQuery, PostListResponse, SizeQuery
from app.schemas.security_question import SecurityQuestionUpdate
from app.schemas.user import (
    CampusEmailSendRequest,
    CampusEmailSendResponse,
    CampusEmailVerifyRequest,
    CampusVerificationResponse,
    MeResponse,
    NicknameUpdate,
    PasswordChange,
    TokenResponse,
    WithdrawRequest,
)
from app.services import (
    account_service,
    action_rate_limit,
    campus_verification_service,
    password_reset_service,
    post_service,
    security_question_service,
    user_service,
    wishlist_service,
)

router = APIRouter(prefix="/users", tags=["users"])


# 인증은 CurrentUser 의존성이 처리하고, response_model이 password_hash를 걸러낸다.
# role과 정지 상태는 이 응답에만 넣는다. 다른 사용자에 대한 응답에는 닉네임까지만 나간다.
@router.get(
    "/me",
    response_model=MeResponse,
    summary="내 정보 조회",
    responses={401: {"description": "토큰 없음, 만료·변조된 토큰, 존재하지 않는 사용자"}},
)
def read_me(current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]) -> MeResponse:
    return _me_response(db, current_user)


# 내 정보 화면에서 닉네임을 바꾼다. 정지 중에는 바꿀 수 없다(403). 신고를 받은 뒤 이름을 바꿔 피하지 못하게 하기 위해서다.
@router.patch(
    "/me",
    response_model=MeResponse,
    summary="내 닉네임 변경 (30일에 한 번)",
    responses={
        400: {"description": "지금과 같은 닉네임, 30일 안에 이미 바꿈"},
        401: {"description": "로그인 필요"},
        403: {"description": "이용 정지 중"},
        409: {"description": "다른 사람이 쓰는 닉네임"},
    },
)
def update_me(
    data: NicknameUpdate, current_user: ActiveUser, db: Annotated[Session, Depends(get_db)]
) -> MeResponse:
    return _me_response(db, account_service.change_nickname(db, current_user, data))


def _me_response(db: Session, user: User) -> MeResponse:
    # 기간이 지난 정지는 null로 보여준다. 화면은 이 값이 있을 때만 정지 안내를 띄운다.
    campus_row = campus_verification_service.get_verification(db, user.id)
    oauth_providers = list(db.scalars(select(OAuthAccount.provider).where(OAuthAccount.user_id == user.id)))
    return MeResponse.model_validate(user).model_copy(
        update={
            "suspended_until": user_service.active_suspension_end(user),
            "nickname_changeable_at": account_service.nickname_changeable_at(db, user),
            "security_question": security_question_service.current_question(db, user),
            "security_question_changeable_at": security_question_service.changeable_at(db, user),
            "password_reset_notice": password_reset_service.pending_notice(db, user),
            "campus_verified": campus_row is not None,
            "campus_domain": campus_row.domain if campus_row is not None else None,
            "campus_verification_enabled": campus_verification_service.is_enabled(),
            "oauth_providers": oauth_providers,
        }
    )


# 내 글 관리 화면용. 판매 완료된 글도 보여야 하므로 상태로 거르지 않는다.
@router.get(
    "/me/posts",
    response_model=PostListResponse,
    summary="내 판매글 목록 (최신순)",
    responses={401: {"description": "로그인 필요"}},
)
def read_my_posts(
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
    page: PageQuery = 1,
    size: SizeQuery = 20,
) -> PostListResponse:
    posts, total = post_service.list_posts_by_seller(db, current_user.id, page, size)
    return PostListResponse(items=posts, total=total, page=page, size=size)


# 찜 목록 화면용. 찜해 둔 뒤 판매 완료된 글도 보여준다. (카드에 판매 완료 배지가 붙는다)
@router.get(
    "/me/wishlist",
    response_model=PostListResponse,
    summary="내 찜 목록 (찜한 순서 최신순)",
    responses={401: {"description": "로그인 필요"}},
)
def read_my_wishlist(
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
    page: PageQuery = 1,
    size: SizeQuery = 20,
) -> PostListResponse:
    items, total = wishlist_service.list_wishlist(db, current_user, page, size)
    return PostListResponse(items=items, total=total, page=page, size=size)


# 정지 중에도 쓸 수 있게 ActiveUser가 아닌 CurrentUser를 쓴다. (유출이 의심되면 정지 중에도 바꿀 수 있어야 한다)
@router.put(
    "/me/password",
    response_model=TokenResponse,
    summary="비밀번호 변경 (새 액세스 토큰 발급)",
    responses={
        400: {"description": "현재 비밀번호 불일치"},
        401: {"description": "로그인 필요"},
    },
)
def change_my_password(
    data: PasswordChange, current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]
) -> TokenResponse:
    action_rate_limit.check_user_sensitive(current_user.id)
    # 변경 전에 받은 토큰은 모두 무효가 되므로, 지금 기기에서 계속 쓸 새 토큰을 돌려준다.
    return TokenResponse(access_token=account_service.change_password(db, current_user, data))


# DELETE에 본문을 받는 대신 POST로 둔다. 본문이 있는 DELETE는 일부 프록시·클라이언트가 지원하지 않는다.
@router.post(
    "/me/withdraw",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="회원 탈퇴",
    responses={
        400: {"description": "비밀번호 불일치, 관리자 계정"},
        401: {"description": "로그인 필요"},
    },
)
def withdraw_me(
    data: WithdrawRequest, current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]
) -> Response:
    action_rate_limit.check_user_sensitive(current_user.id)
    account_service.withdraw(db, current_user, data)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


# 기존 가입자가 처음 등록하거나 바꾼다. 정지 중에도 계정을 지킬 수 있게 CurrentUser를 쓴다. (비밀번호 변경과 같은 이유)
@router.put(
    "/me/security-question",
    response_model=MeResponse,
    summary="본인 확인 질문 등록·변경 (현재 비밀번호 확인)",
    responses={
        400: {"description": "비밀번호 불일치, 관리자 계정, 질문으로 재설정한 지 7일 안 됨"},
        401: {"description": "로그인 필요"},
    },
)
def set_security_question(
    data: SecurityQuestionUpdate, current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]
) -> MeResponse:
    action_rate_limit.check_user_sensitive(current_user.id)
    security_question_service.set_question(db, current_user, data)
    return _me_response(db, current_user)


# 다음 로그인 때 보여준 "비밀번호가 재설정됐어요" 안내를 확인했다.
@router.post(
    "/me/password-reset-notice/dismiss",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
    summary="비밀번호 재설정 안내 확인",
    responses={401: {"description": "로그인 필요"}},
)
def dismiss_password_reset_notice(current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]) -> None:
    password_reset_service.dismiss_notices(db, current_user)


@router.post(
    "/me/campus-verification/send",
    response_model=CampusEmailSendResponse,
    summary="대학 이메일(.ac.kr / .edu) 6자리 인증 코드 발송",
    responses={
        400: {"description": "대학 이메일 아님, 이메일 기능 미설정"},
        401: {"description": "로그인 필요"},
        403: {"description": "이용 정지 중"},
        409: {"description": "이미 인증 완료, 다른 계정에서 사용 중인 대학 이메일"},
        429: {"description": "60초 쿨다운 또는 24시간 5회 초과"},
        503: {"description": "외부 메일 발송 오류"},
    },
)
def send_campus_verification_code(
    data: CampusEmailSendRequest,
    request: Request,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> CampusEmailSendResponse:
    campus_verification_service.send_code(db, current_user, data.campus_email, ip=client_ip(request))
    return CampusEmailSendResponse(
        message="대학 이메일로 6자리 인증 코드를 보냈어요. 메일함(스팸함 포함)을 확인해 주세요.",
        expires_in=campus_verification_service.CODE_MINUTES * 60,
        cooldown_seconds=int(campus_verification_service.SEND_COOLDOWN.total_seconds()),
    )


@router.post(
    "/me/campus-verification/verify",
    response_model=CampusVerificationResponse,
    summary="대학 이메일 6자리 인증 코드 확인 (재학생 인증 완료)",
    responses={
        400: {"description": "코드 불일치·만료·5회 실패, 이메일 기능 미설정"},
        401: {"description": "로그인 필요"},
        403: {"description": "이용 정지 중"},
        409: {"description": "이미 인증 완료, 다른 계정에서 사용 중인 대학 이메일"},
    },
)
def verify_campus_verification_code(
    data: CampusEmailVerifyRequest,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> CampusVerificationResponse:
    row = campus_verification_service.verify_code(db, current_user, data.code)
    return CampusVerificationResponse(verified=True, domain=row.domain, verified_at=row.verified_at)
