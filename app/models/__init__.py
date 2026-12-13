# 모델을 여기서 import해야 Base.metadata에 등록되어 create_all 대상이 된다.
from app.models.admin_action import AdminAction, AdminActionType, AdminTargetType
from app.models.api_usage_counter import ApiUsageCounter
from app.models.appointment import (
    Appointment,
    AppointmentEvent,
    AppointmentMessage,
    AppointmentStatus,
    MeetingPlace,
)
from app.models.banned_email import BannedEmail
from app.models.block import UserBlock
from app.models.book_alert import MAX_ALERTS_PER_USER, AlertNotification, BookAlert
from app.models.campus_verification import CampusEmailVerification, UserCampusVerification
from app.models.conversation import Conversation, ConversationUserState, Message, MessageImage
from app.models.isbn_cache import IsbnCache
from app.models.location import PostLocation, UserLocation
from app.models.nickname_change import NicknameChange
from app.models.oauth import OAuthAccount
from app.models.oauth_exchange_code import OAuthExchangeCode
from app.models.pending_image import PendingImage
from app.models.post import BookCondition, Post, PostStatus
from app.models.post_image import MAX_IMAGES_PER_POST, PostImage
from app.models.post_meta import BookTag, PostBump, PostTag, PostTradeOption
from app.models.price_offer import PriceOffer, PriceOfferStatus
from app.models.recovery import PasswordResetAttempt, PasswordResetEmailCode
from app.models.refresh_token import RefreshToken
from app.models.revoked_token import RevokedToken
from app.models.security_question import PasswordResetMethod, PasswordResetNotice, SecurityQuestion
from app.models.report import (
    MessageReportSnapshot,
    Report,
    ReportAction,
    ReportReason,
    ReportStatus,
    ReportTargetType,
)
from app.models.review import Review, ReviewRating
from app.models.school import Department, PostDepartment, PostSchool, School, UserDepartment, UserSchool
from app.models.trade import Trade
from app.models.translation_cache import TranslationCache
from app.models.user import User, UserRole
from app.models.wishlist import Wishlist

__all__ = [
    "AdminAction",
    "AdminActionType",
    "AdminTargetType",
    "ApiUsageCounter",
    "Appointment",
    "AppointmentEvent",
    "AppointmentMessage",
    "AppointmentStatus",
    "MeetingPlace",
    "BannedEmail",
    "MAX_ALERTS_PER_USER",
    "AlertNotification",
    "BookAlert",
    "CampusEmailVerification",
    "UserCampusVerification",
    "MAX_IMAGES_PER_POST",
    "BookCondition",
    "BookTag",
    "PostBump",
    "PostTag",
    "PostTradeOption",
    "PriceOffer",
    "PriceOfferStatus",
    "Conversation",
    "IsbnCache",
    "PostLocation",
    "UserLocation",
    "ConversationUserState",
    "Message",
    "MessageImage",
    "MessageReportSnapshot",
    "NicknameChange",
    "OAuthAccount",
    "OAuthExchangeCode",
    "Department",
    "PostDepartment",
    "PostSchool",
    "School",
    "UserDepartment",
    "UserSchool",
    "PendingImage",
    "PasswordResetAttempt",
    "PasswordResetEmailCode",
    "RefreshToken",
    "RevokedToken",
    "PasswordResetMethod",
    "PasswordResetNotice",
    "Post",
    "PostImage",
    "PostStatus",
    "SecurityQuestion",
    "Report",
    "ReportAction",
    "ReportReason",
    "ReportStatus",
    "ReportTargetType",
    "Review",
    "ReviewRating",
    "Trade",
    "TranslationCache",
    "User",
    "UserRole",
    "UserBlock",
    "Wishlist",
]
