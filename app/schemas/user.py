from datetime import datetime
from typing import Annotated, Any, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, EmailStr, Field, field_validator

from app.core.security import BCRYPT_MAX_BYTES
from app.models import UserRole
from app.schemas.security_question import ANSWER_RAW_MAX, PasswordResetNoticeResponse, SecurityQuestionInput


# 가입과 비밀번호 변경이 같은 규칙을 쓰도록 한 곳에 둔다.
# 글자 수 제한(64자)만으로는 한글 비밀번호가 72바이트를 넘을 수 있어 바이트도 검사한다.
def _check_password_bytes(value: str) -> str:
    if len(value.encode("utf-8")) > BCRYPT_MAX_BYTES:
        raise ValueError(f"비밀번호는 {BCRYPT_MAX_BYTES}바이트 이하여야 합니다.")
    return value


NewPassword = Annotated[str, Field(min_length=8, max_length=64), AfterValidator(_check_password_bytes)]


class UserCreate(BaseModel):
    """회원가입 요청. 형식이 틀린 입력은 서비스에 닿기 전에 422로 걸러낸다."""

    # role 같은 모르는 필드를 조용히 무시하지 않고 422로 거절한다. 가입으로 관리자가 될 수 없음을 분명히 한다.
    model_config = ConfigDict(extra="forbid")

    email: EmailStr
    password: NewPassword
    nickname: str = Field(min_length=2, max_length=30)
    # 비밀번호를 잊었을 때 본인을 확인할 질문과 답. 가입할 때 꼭 정한다.
    security_question: SecurityQuestionInput
    # 내 학교 (선택). 없거나 비활성 학교면 404/400. 내 정보에서 정하는 것과 같은 user_schools 행에 저장한다.
    school_id: int | None = Field(default=None, ge=1)

    # 대소문자만 다른 이메일로 중복 가입하는 것을 막기 위해 소문자로 통일한다.
    @field_validator("email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()

    # 공백만 넣은 닉네임을 막기 위해 길이 검사 전에(before) 앞뒤 공백을 제거한다.
    @field_validator("nickname", mode="before")
    @classmethod
    def strip_nickname(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value


# 탈퇴한 계정은 닉네임을 이 값으로 시작하게 바꾼다(account_service.erase_account). 다른 사람이 같은 모양의
# 닉네임을 쓰면 관리 화면에서 탈퇴 계정처럼 보이므로 닉네임 변경에서 막는다.
WITHDRAWN_NICKNAME_PREFIX = "withdrawn-"


class NicknameUpdate(BaseModel):
    """닉네임 변경 요청. 가입과 같은 규칙(앞뒤 공백 제거, 2~30자)으로 검사한다."""

    model_config = ConfigDict(extra="forbid")

    nickname: str = Field(min_length=2, max_length=30)

    @field_validator("nickname", mode="before")
    @classmethod
    def strip_nickname(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value

    @field_validator("nickname")
    @classmethod
    def reject_withdrawn_prefix(cls, value: str) -> str:
        if value.lower().startswith(WITHDRAWN_NICKNAME_PREFIX):
            raise ValueError(f"'{WITHDRAWN_NICKNAME_PREFIX}'로 시작하는 닉네임은 쓸 수 없습니다.")
        return value


class UserResponse(BaseModel):
    """회원 정보 응답. password_hash는 포함하지 않는다."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    email: str
    nickname: str
    created_at: datetime


class MeResponse(UserResponse):
    """내 정보(/users/me)에만 쓰는 응답. 권한과 정지 상태는 본인에게만 보여준다."""

    role: UserRole
    # 정지 중이면 종료 시각(UTC), 아니면 null. 기간이 지난 정지는 null로 보여준다.
    suspended_until: datetime | None = None
    # 닉네임을 다시 바꿀 수 있는 시각(UTC). 지금 바꿀 수 있으면 null. 화면이 변경 버튼 옆에 안내한다.
    nickname_changeable_at: datetime | None = None
    # 등록한 본인 확인 질문. 없으면(또는 관리자면) null이고, 화면이 등록을 권한다. 답은 어디에도 보여주지 않는다.
    security_question: str | None = None
    # 질문을 다시 바꿀 수 있는 시각(UTC). 질문으로 비밀번호가 재설정된 지 7일이 안 됐을 때만 값이 있다.
    security_question_changeable_at: datetime | None = None
    # 아직 확인하지 않은 "비밀번호가 재설정됐어요" 안내. 없으면 null.
    password_reset_notice: PasswordResetNoticeResponse | None = None
    # 대학 이메일(.ac.kr / .edu) 재학생 인증 여부와 인증된 도메인(예: snu.ac.kr).
    campus_verified: bool = False
    campus_domain: str | None = None
    campus_verification_enabled: bool = False
    # 연동된 소셜 로그인 제공자 목록(예: ["kakao"], ["google"]). 소셜 계정이면 본인 확인 질문 설정을 숨긴다.
    oauth_providers: list[str] = []


class LoginForm(BaseModel):
    """로그인 요청(form). OAuth2 규격상 필드 이름은 username이지만 이메일을 받는다."""

    username: EmailStr = Field(description="가입한 이메일")
    # 로그인에서는 길이 규칙을 알려줄 필요가 없으므로 빈 값만 막는다.
    password: str = Field(min_length=1)

    # 가입 때와 같은 규칙으로 소문자로 바꿔야 대소문자와 상관없이 로그인된다.
    @field_validator("username")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()


class TokenResponse(BaseModel):
    """토큰 응답. Swagger Authorize가 이 형식(access_token, token_type)을 기대한다."""

    access_token: str
    token_type: Literal["bearer"] = "bearer"


class AppLoginForm(LoginForm):
    """앱 로그인 요청(form). 웹 로그인과 같은 필드에 기기 이름(선택)만 더한다."""

    device_name: str | None = Field(default=None, max_length=100, description="기기 이름 (예: Galaxy S24)")


class TokenPairResponse(TokenResponse):
    """앱용 토큰 두 개. 액세스 토큰이 만료(401)되면 refresh_token으로 /auth/refresh를 불러 새로 받는다."""

    # 액세스 토큰 유효 시간(초)
    expires_in: int
    # 쓸 때마다 새 값으로 바뀐다. 받은 새 값으로 저장해 두어야 한다(옛 값을 다시 쓰면 모든 기기 로그아웃).
    refresh_token: str
    refresh_expires_at: datetime


class RefreshRequest(BaseModel):
    """갱신·로그아웃 요청. 토큰은 본문으로 받아 서버 접속 기록(주소)에 남지 않게 한다."""

    model_config = ConfigDict(extra="forbid")

    refresh_token: str = Field(min_length=1, max_length=200)


class PasswordChange(BaseModel):
    """비밀번호 변경 요청. 새 비밀번호는 가입 때와 같은 규칙으로 검사한다."""

    model_config = ConfigDict(extra="forbid")

    # 현재 비밀번호는 맞는지만 확인하므로 빈 값만 막는다. (로그인과 같은 기준)
    current_password: str = Field(min_length=1)
    new_password: NewPassword


class WithdrawRequest(BaseModel):
    """회원 탈퇴 요청. 토큰만 훔친 사람이 계정을 지우지 못하게 비밀번호를 다시 받는다."""

    model_config = ConfigDict(extra="forbid")

    password: str = Field(min_length=1)


class PasswordResetVerifyRequest(BaseModel):
    """비밀번호 재설정 2단계: 본인 확인 질문의 답 확인 (로그인하지 않은 상태)."""

    model_config = ConfigDict(extra="forbid")

    email: EmailStr
    # 답의 길이 규칙은 검사하지 않는다(틀린 답과 같은 400). 형식 오류(422)는 시도 횟수에 들어가지 않기 때문이다.
    answer: str = Field(min_length=1, max_length=ANSWER_RAW_MAX)

    # 가입·로그인과 같은 규칙으로 소문자로 맞춘다.
    @field_validator("email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()


class PasswordResetRequest(BaseModel):
    """비밀번호 재설정 3단계: 답 확인 때 받은 확인증 + 새 비밀번호. 새 비밀번호는 가입 때와 같은 규칙으로 검사한다."""

    model_config = ConfigDict(extra="forbid")

    reset_token: str = Field(min_length=1, max_length=1000)
    new_password: NewPassword


class CampusEmailSendRequest(BaseModel):
    """대학 이메일(.ac.kr / .edu) 6자리 인증 코드 발송 요청."""

    model_config = ConfigDict(extra="forbid")

    campus_email: EmailStr

    @field_validator("campus_email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()


class CampusEmailSendResponse(BaseModel):
    """대학 이메일 인증 코드 발송 응답."""

    message: str
    expires_in: int = Field(description="인증 코드 유효 시간(초)")
    cooldown_seconds: int = Field(description="재요청 대기 시간(초)")


class CampusEmailVerifyRequest(BaseModel):
    """대학 이메일 6자리 인증 코드 확인 요청."""

    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1, max_length=20)

    @field_validator("code")
    @classmethod
    def normalize_code(cls, value: str) -> str:
        digits = value.strip().replace(" ", "")
        if len(digits) != 6 or not digits.isdigit():
            raise ValueError("인증 코드는 숫자 6자리로 입력해 주세요.")
        return digits


class CampusVerificationResponse(BaseModel):
    """대학 이메일 인증 완료 결과."""

    verified: bool
    domain: str | None = None
    verified_at: datetime | None = None
