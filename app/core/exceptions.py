class DomainError(Exception):
    """서비스 계층의 업무 예외. 서비스가 HTTP 상태 코드를 몰라도 되게 분리했다."""

    message: str = "요청을 처리할 수 없습니다."

    def __init__(self, message: str | None = None) -> None:
        if message is not None:
            self.message = message
        super().__init__(self.message)


class ConflictError(DomainError):
    """이미 존재하는 데이터와 충돌. main.py에서 409로 변환한다."""


class DuplicateReportError(ConflictError):
    message = "이미 신고한 대상입니다."


class ReportAlreadyResolvedError(ConflictError):
    message = "이미 처리된 신고입니다."


class DuplicateEmailError(ConflictError):
    message = "이미 사용 중인 이메일입니다."


class DuplicateNicknameError(ConflictError):
    message = "이미 사용 중인 닉네임입니다."


class DuplicateAlertError(ConflictError):
    message = "이미 등록한 키워드입니다."


class AlreadySoldError(ConflictError):
    message = "이미 판매 완료된 글입니다. 구매자를 바꾸려면 구매자 변경을 이용해 주세요."


class NoTradeToChangeError(ConflictError):
    message = "구매자를 고르지 않고 판매 완료한 글은 나중에 구매자를 지정할 수 없습니다."


class TradeHasReviewsError(ConflictError):
    message = "후기가 남은 거래는 구매자를 바꿀 수 없습니다."


class SoldRevertHasReviewsError(ConflictError):
    # 후기는 수정·삭제할 수 없으므로, 후기가 달린 거래는 판매 완료를 되돌려 없앨 수 없다.
    message = "후기가 이미 있어 되돌릴 수 없어요."


class DuplicateReviewError(ConflictError):
    message = "이미 이 거래의 후기를 남겼습니다."


class UserWithdrawnError(ConflictError):
    message = "이미 탈퇴한 사용자입니다."


class UserNotSuspendedError(ConflictError):
    message = "정지 중인 사용자가 아닙니다."


class ReviewNotHiddenError(ConflictError):
    message = "숨긴 후기가 아닙니다."


class AppointmentConflictError(ConflictError):
    """두 사람이 거의 동시에 제안해, 진행 중인 약속이 이미 생겼다. (DB unique가 막는다)"""

    message = "방금 다른 약속 제안이 먼저 등록되었습니다. 대화를 새로 고친 뒤 다시 시도해 주세요."


class AppointmentStateChangedError(ConflictError):
    """수락·거절·취소하려는 사이에 약속 상태가 이미 바뀌었다."""

    message = "약속 상태가 이미 바뀌었습니다. 대화를 새로 고쳐 확인해 주세요."


class NotFoundError(DomainError):
    """요청한 데이터가 없음. main.py에서 404로 변환한다."""


class PostNotFoundError(NotFoundError):
    message = "게시글을 찾을 수 없습니다."


class UserNotFoundError(NotFoundError):
    message = "사용자를 찾을 수 없습니다."


class MessageNotFoundError(NotFoundError):
    message = "메시지를 찾을 수 없습니다."


class ReportNotFoundError(NotFoundError):
    message = "신고를 찾을 수 없습니다."


class ImageNotFoundError(NotFoundError):
    message = "사진을 찾을 수 없습니다."


class AlertNotFoundError(NotFoundError):
    message = "찾는 교재 조건을 찾을 수 없습니다."


class NotificationNotFoundError(NotFoundError):
    message = "알림을 찾을 수 없습니다."



class ConversationNotFoundError(NotFoundError):
    message = "대화방을 찾을 수 없습니다."


class TradeNotFoundError(NotFoundError):
    message = "거래를 찾을 수 없습니다."


class WithdrawnRevieweeError(NotFoundError):
    message = "탈퇴한 사용자에게는 후기를 남길 수 없습니다."


class AppointmentNotFoundError(NotFoundError):
    message = "약속을 찾을 수 없습니다."


class ReviewNotFoundError(NotFoundError):
    message = "후기를 찾을 수 없습니다."


class EmailBanNotFoundError(NotFoundError):
    message = "재가입 차단 목록에 없는 이메일입니다."


class ForbiddenError(DomainError):
    """로그인은 했지만 권한이 없음. main.py에서 403으로 변환한다."""


class NotPostOwnerError(ForbiddenError):
    message = "본인이 작성한 글만 수정·삭제할 수 있습니다."


class AdminOnlyError(ForbiddenError):
    message = "관리자만 사용할 수 있습니다."


class SuspendedUserError(ForbiddenError):
    # 실제 메시지는 정지 종료 시각을 넣어 만든다. (user_service.suspension_message)
    message = "이용이 정지되었습니다."


class NotConversationParticipantError(ForbiddenError):
    message = "대화에 참여한 사용자만 볼 수 있습니다."


class NotTradePartyError(ForbiddenError):
    message = "거래한 두 사람만 후기를 남길 수 있습니다."


class BadRequestError(DomainError):
    """형식은 맞지만 현재 상태에서 허용되지 않는 요청. main.py에서 400으로 변환한다."""


class TooManyImagesError(BadRequestError):
    message = "사진은 글 하나에 3장까지 올릴 수 있습니다."


class PendingImageMissingError(BadRequestError):
    # 임시 사진이 이미 지워졌거나(24시간 경과·직접 삭제) 내 사진이 아닐 때. 어느 쪽인지는 구분해 알려주지 않는다.
    message = "올려 둔 사진을 찾을 수 없습니다. 사진을 다시 골라 주세요."


class SoldPostNotEditableError(BadRequestError):
    message = "판매 완료된 글은 수정할 수 없습니다."


class InvalidStatusTransitionError(BadRequestError):
    # 판매 완료에서 갈 수 있는 곳은 "판매 중으로 되돌리기"뿐이다. (예약 중으로는 못 감)
    message = "판매 완료된 글은 판매 중으로만 되돌릴 수 있습니다."


class CannotContactOwnPostError(BadRequestError):
    message = "본인 글에는 문의할 수 없습니다."


class SoldPostNotContactableError(BadRequestError):
    message = "판매 완료된 글에는 새로 문의할 수 없습니다."


class CannotWishlistOwnPostError(BadRequestError):
    message = "본인 글은 찜할 수 없습니다."


class SoldPostNotWishlistableError(BadRequestError):
    message = "판매 완료된 글은 새로 찜할 수 없습니다."


class CannotBlockSelfError(BadRequestError):
    message = "자기 자신은 차단할 수 없습니다."


class BlockedUserMessageError(BadRequestError):
    """내가 상대를 차단한 경우. 해제하면 다시 보낼 수 있다는 것까지 알려준다."""

    message = "차단한 사용자에게는 쪽지를 보낼 수 없습니다. 차단을 해제하면 다시 보낼 수 있어요."


class BlockedByUserMessageError(BadRequestError):
    """상대가 나를 차단한 경우. "차단당했다"고 직접 알리지 않는다."""

    message = "이 사용자에게는 쪽지를 보낼 수 없습니다."


class CannotReportOwnPostError(BadRequestError):
    message = "본인 글은 신고할 수 없습니다."


class CannotReportOwnMessageError(BadRequestError):
    message = "내가 보낸 메시지는 신고할 수 없습니다."


class CannotDeletePostForMessageReportError(BadRequestError):
    message = "쪽지 신고에는 글 삭제를 할 수 없습니다."


class CannotReportSelfError(BadRequestError):
    message = "자기 자신은 신고할 수 없습니다."


class CannotDeletePostForUserReportError(BadRequestError):
    message = "사용자 신고에는 글 삭제를 할 수 없습니다."


class CannotDeletePostForReviewReportError(BadRequestError):
    message = "후기 신고에는 글 삭제를 할 수 없습니다."


class CannotHideReviewForOtherReportError(BadRequestError):
    message = "후기 숨김은 후기 신고에만 쓸 수 있습니다."


class CannotReportOwnReviewError(BadRequestError):
    message = "내가 쓴 후기는 신고할 수 없습니다."


class ReportedPostAlreadyDeletedError(BadRequestError):
    message = "이미 삭제된 글입니다. 기각이나 정지로 처리해 주세요."


class ReportedUserNotFoundError(BadRequestError):
    message = "신고당한 사용자가 없어 정지할 수 없습니다."


class CannotSuspendAdminError(BadRequestError):
    message = "관리자는 정지할 수 없습니다."


class CannotWithdrawAdminError(BadRequestError):
    message = "관리자는 강제 탈퇴할 수 없습니다."


class BannedEmailError(BadRequestError):
    # 차단 사유는 알려주지 않는다. (관리자 메모가 본인에게 그대로 노출되지 않게)
    message = "이 이메일로는 가입할 수 없습니다."


class WrongPasswordError(BadRequestError):
    # 로그인한 상태에서 본인 확인에 실패한 경우라 401(로그인 풀림)이 아니라 400으로 돌려준다.
    message = "현재 비밀번호가 올바르지 않습니다."


class SameNicknameError(BadRequestError):
    message = "지금 쓰고 있는 닉네임과 같습니다."


class NicknameChangeTooSoonError(BadRequestError):
    # 실제 메시지는 다시 바꿀 수 있는 날짜를 넣어 만든다. (account_service.change_nickname)
    message = "닉네임은 30일에 한 번만 바꿀 수 있습니다."


class InvalidSecurityAnswerError(BadRequestError):
    # 없는 이메일, 틀린 답, 질문을 등록하지 않은 계정, 탈퇴한 계정, 관리자 계정 모두 이 메시지다. (가입 여부를 숨긴다)
    # 실제 메시지에는 남은 시도 횟수를 붙인다. (password_reset_service.verify_answer)
    message = "이메일 또는 답이 맞지 않습니다."


class InvalidResetTokenError(BadRequestError):
    # 확인증이 없거나, 10분이 지났거나, 이미 썼거나(비밀번호가 바뀜), 위조된 경우 모두 이 메시지다.
    message = "본인 확인이 만료되었거나 올바르지 않습니다. 처음부터 다시 확인해 주세요."


class AdminSecurityQuestionError(BadRequestError):
    message = "관리자 계정은 본인 확인 질문을 쓸 수 없습니다. 비밀번호를 잊으면 서버 명령으로 재설정합니다."


class SecurityQuestionChangeTooSoonError(BadRequestError):
    # 실제 메시지는 다시 바꿀 수 있는 날짜를 넣어 만든다. (security_question_service.set_question)
    message = "본인 확인 질문으로 비밀번호가 재설정된 뒤 7일 동안은 질문을 바꿀 수 없어요."


class AdminCannotWithdrawError(BadRequestError):
    # 관리자가 모두 탈퇴하면 신고를 처리할 사람이 없어진다. 관리자 해제는 서버(CLI)에서 한다.
    message = "관리자 계정은 탈퇴할 수 없습니다."


class WithdrawnPartnerMessageError(BadRequestError):
    message = "탈퇴한 사용자에게는 쪽지를 보낼 수 없습니다."


class TooManyAlertsError(BadRequestError):
    # 숫자는 서비스가 MAX_ALERTS_PER_USER로 채운다.
    message = "찾는 교재는 최대 10개까지 등록할 수 있습니다."


class BuyerOnlyForSoldError(BadRequestError):
    message = "구매자는 판매 완료로 바꿀 때만 고를 수 있습니다."


class InvalidBuyerError(BadRequestError):
    message = "이 글로 쪽지를 주고받은 사람만 구매자로 고를 수 있습니다."


class PostNotSoldError(BadRequestError):
    message = "판매 완료된 글만 구매자를 바꿀 수 있습니다."


class ReviewPeriodOverError(BadRequestError):
    # 기간은 서비스가 trade_service.REVIEW_PERIOD로 채운다.
    message = "후기는 거래 후 14일 안에만 남길 수 있습니다."


# ---------- 거래 약속 ----------
# 대화 화면은 전송의 403을 이용 정지로 다루므로, 약속 규칙 위반은 모두 400으로 둔다.


class PostNotProposableError(BadRequestError):
    message = "판매 완료되었거나 삭제된 글에서는 새 약속을 제안할 수 없습니다."


class AppointmentTimeInPastError(BadRequestError):
    message = "약속 시각은 지금 이후로 정해 주세요."


class AppointmentTooFarError(BadRequestError):
    message = "약속은 60일 안으로 정해 주세요."


class InvalidMeetingPlaceError(BadRequestError):
    message = "고를 수 없는 장소입니다. 목록을 새로 고치거나 직접 입력해 주세요."


class CannotRespondOwnAppointmentError(BadRequestError):
    message = "내가 제안한 약속은 수락하거나 거절할 수 없습니다."


class NotAppointmentProposerError(BadRequestError):
    message = "약속을 제안한 사람만 취소할 수 있습니다."


class AppointmentAlreadyStartedError(BadRequestError):
    message = "약속 시각이 지나 바꿀 수 없습니다."


class InvalidEmailResetCodeError(BadRequestError):
    message = "인증 코드가 올바르지 않거나 만료되었습니다."


class BumpOnlyOnSaleError(BadRequestError):
    message = "판매 중인 글만 끌어올릴 수 있습니다."


class BumpCooldownError(BadRequestError):
    message = "끌올은 3일에 한 번만 할 수 있습니다."


class InvalidCampusEmailError(BadRequestError):
    message = "대학 이메일(.ac.kr 또는 .edu)만 인증할 수 있습니다."


class InvalidCampusCodeError(BadRequestError):
    message = "인증 코드가 올바르지 않거나 만료되었습니다."


class InvalidIsbnError(BadRequestError):
    message = "ISBN은 숫자 10자리 또는 13자리로 입력해 주세요."


class BookNotFoundError(NotFoundError):
    message = "해당 ISBN의 교재 정보를 찾을 수 없습니다."


class PriceOfferNotFoundError(NotFoundError):
    message = "가격 제안을 찾을 수 없습니다."


class OfferBuyerOnlyError(BadRequestError):
    message = "구매자만 가격을 제안할 수 있습니다."


class OfferNotAvailableError(BadRequestError):
    message = "판매 중인 유료 교재에만 가격을 제안할 수 있습니다."


class InvalidOfferPriceError(BadRequestError):
    message = "현재 판매가보다 낮은 가격만 제안할 수 있습니다."


class OfferAlreadyPendingError(ConflictError):
    message = "이미 응답을 기다리는 가격 제안이 있습니다."


class OfferAlreadyResolvedError(ConflictError):
    message = "이미 처리된 가격 제안입니다."


class OfferActionForbiddenError(ForbiddenError):
    message = "이 가격 제안에 해당 조치를 할 권한이 없습니다."


class AlreadyCampusVerifiedError(ConflictError):
    message = "이미 대학 이메일 인증을 완료했습니다."


class CampusEmailAlreadyUsedError(ConflictError):
    message = "이미 다른 계정에서 인증한 대학 이메일입니다."


class EmailResetDisabledError(BadRequestError):
    message = "이메일 인증 기능이 설정되지 않았습니다."


class ServiceUnavailableError(DomainError):
    """외부 연동(이메일 발송 등) 일시 장애. main.py에서 503으로 변환한다."""


class EmailDeliveryError(ServiceUnavailableError):
    message = "인증 메일을 보내지 못했습니다. 잠시 후 다시 시도해 주세요."


class PayloadTooLargeError(DomainError):
    """요청 본문(업로드 파일)이 너무 큼. main.py에서 413으로 변환한다."""


class ImageTooLargeError(PayloadTooLargeError):
    message = "사진은 한 장에 25MB까지 올릴 수 있습니다."


class UnprocessableError(DomainError):
    """형식은 받았지만 내용을 처리할 수 없음(예: 이미지가 아닌 파일). main.py에서 422로 변환한다."""


class UnsupportedImageError(UnprocessableError):
    message = "JPG, PNG, WebP, HEIC 사진만 올릴 수 있습니다."


class ImageResolutionTooLargeError(UnprocessableError):
    message = "사진 해상도가 너무 큽니다. 크기를 줄여서 올려 주세요."


class BrokenImageError(UnprocessableError):
    message = "사진 파일이 손상되어 열 수 없습니다. 다른 사진을 골라 주세요."


class TooManyRequestsError(DomainError):
    """짧은 시간에 요청이 너무 많음. main.py에서 429로 변환한다."""

    # 다시 시도해도 되는 시점(초). 429 응답의 Retry-After 헤더로 알려준다.
    retry_after: int = 1

    def __init__(self, retry_after: int | None = None, message: str | None = None) -> None:
        if retry_after is not None:
            self.retry_after = retry_after
        super().__init__(message)


class MessageRateLimitError(TooManyRequestsError):
    message = "메시지를 너무 빠르게 보내고 있습니다. 잠시 후 다시 시도해 주세요."


class ReportRateLimitError(TooManyRequestsError):
    message = "신고를 너무 많이 하고 있습니다. 잠시 후 다시 시도해 주세요."


class LoginRateLimitError(TooManyRequestsError):
    message = "로그인 실패가 너무 많습니다. 잠시 후 다시 시도해 주세요."


class PasswordResetRateLimitError(TooManyRequestsError):
    message = "비밀번호 재설정을 너무 많이 시도했습니다. 잠시 후 다시 시도해 주세요."


class PasswordResetLockedError(TooManyRequestsError):
    message = "답을 여러 번 틀려 24시간 동안 이 이메일로 비밀번호를 재설정할 수 없습니다."


class CampusVerificationRateLimitError(TooManyRequestsError):
    message = "인증 코드를 너무 자주 요청하고 있습니다. 잠시 후 다시 시도해 주세요."


class ImageUploadRateLimitError(TooManyRequestsError):
    message = "사진을 너무 많이 올리고 있습니다. 잠시 후 다시 시도해 주세요."


class AuthenticationError(DomainError):
    """인증 실패. main.py에서 401로 변환한다."""


class InvalidCredentialsError(AuthenticationError):
    # 이메일이 없는 경우와 비밀번호가 틀린 경우를 같은 메시지로 처리해,
    # 어떤 이메일이 가입되어 있는지 알아낼 수 없게 한다.
    message = "이메일 또는 비밀번호가 올바르지 않습니다."


class NotAuthenticatedError(AuthenticationError):
    # 토큰 자체가 없는 경우. 토큰 오류와 메시지를 나눠 프론트가 안내를 구분할 수 있게 한다.
    message = "로그인이 필요합니다."


class InvalidTokenError(AuthenticationError):
    message = "인증 정보가 유효하지 않거나 만료되었습니다."


class InvalidRefreshTokenError(AuthenticationError):
    """갱신 토큰이 없거나·만료·폐기·재사용됨, 또는 비밀번호가 바뀌었거나 탈퇴함. 앱은 로그인 화면으로 보낸다."""

    message = "로그인이 만료되었습니다. 다시 로그인해 주세요."


class SuspendedRefreshError(AuthenticationError):
    """정지 중에는 갱신 토큰으로 새 토큰을 받을 수 없다(401). 메시지는 정지 종료 시각 안내로 바꿔 넣는다."""


class SchoolNotFoundError(NotFoundError):
    message = "학교를 찾을 수 없습니다."


class InactiveSchoolError(BadRequestError):
    message = "지금은 선택할 수 없는 학교입니다."


class DuplicateSchoolNameError(ConflictError):
    message = "이미 있는 학교 이름입니다."


class SameSchoolError(BadRequestError):
    message = "지금 설정한 학교와 같습니다."


class SchoolChangeTooSoonError(BadRequestError):
    # 실제 메시지는 다시 바꿀 수 있는 날짜를 넣어 만든다. (school_service.change_user_school)
    message = "학교는 7일에 한 번만 바꿀 수 있습니다."


class DepartmentNotFoundError(NotFoundError):
    message = "학과를 찾을 수 없습니다."


class InactiveDepartmentError(BadRequestError):
    message = "지금은 선택할 수 없는 학과입니다."


class DepartmentSchoolMismatchError(BadRequestError):
    message = "선택한 학교에 속한 학과가 아닙니다."
