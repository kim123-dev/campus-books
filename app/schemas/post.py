import re
from datetime import datetime
from typing import Annotated, Any

from fastapi import Query
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.models import MAX_IMAGES_PER_POST, BookCondition, BookTag, PostStatus
from app.schemas.location import LocationInput, LocationResponse
from app.schemas.review import MannerSummary

MAX_PRICE = 10_000_000
MAX_PAGE_SIZE = 100
MAX_OPEN_CHAT_URL_LENGTH = 200

# 카카오 오픈채팅 주소만 허용한다. 접두사를 "/"까지 고정해 open.kakao.com.evil.com 같은 주소를 막고,
# 뒤쪽 글자도 URL에 흔히 쓰는 문자로 제한해 따옴표·꺾쇠·공백·역슬래시가 섞인 주소를 거절한다.
OPEN_CHAT_URL_PATTERN = re.compile(r"https://open\.kakao\.com/[A-Za-z0-9._~\-/?=&%]+")
OPEN_CHAT_URL_ERROR = "카카오 오픈채팅 주소(https://open.kakao.com/...)만 입력할 수 있습니다."

# 목록 API들이 같은 규칙을 쓰도록 쿼리 파라미터 정의를 한곳에 둔다.
# 범위를 벗어나면 FastAPI가 422를 돌려준다.
MAX_PAGE = 10_000
PageQuery = Annotated[int, Query(ge=1, le=MAX_PAGE, description="페이지 번호 (1~10000)")]
SizeQuery = Annotated[int, Query(ge=1, le=MAX_PAGE_SIZE, description="페이지당 글 수")]


# 사진 번호 목록(임시 사진·글 사진). 문자열 "1"을 숫자로 바꾸지 않고 거절하며, 한 번에 3개까지만 받는다.
ImageId = Annotated[int, Field(strict=True, gt=0)]


def _image_ids_field(description: str) -> Any:
    return Field(default_factory=list, max_length=MAX_IMAGES_PER_POST, description=description)


def _check_unique_ids(value: list[int]) -> list[int]:
    if len(set(value)) != len(value):
        raise ValueError("같은 사진을 두 번 보낼 수 없습니다.")
    return value


# 작성과 수정이 같은 규칙으로 입력을 정리하도록 공용 함수로 둔다.
def _strip(value: Any) -> Any:
    """공백만 있는 필수 값을 막기 위해 길이 검사 전에 앞뒤 공백을 제거한다."""
    return value.strip() if isinstance(value, str) else value


def _blank_to_none(value: Any) -> Any:
    """선택 값은 빈 문자열과 '없음'을 구분할 이유가 없으므로 None으로 통일한다."""
    if isinstance(value, str):
        return value.strip() or None
    return value


def _check_open_chat_url(value: str | None) -> str | None:
    """javascript:, http:, 다른 도메인 주소가 링크로 저장되지 않게 형식을 검사한다."""
    if value is not None and not OPEN_CHAT_URL_PATTERN.fullmatch(value):
        raise ValueError(OPEN_CHAT_URL_ERROR)
    return value


class TradeOptionSchema(BaseModel):
    """거래 방식(직거래·택배) 및 희망 장소."""

    model_config = ConfigDict(extra="forbid", from_attributes=True)

    direct_trade: bool = True
    parcel_trade: bool = False
    meet_place: str | None = Field(default=None, max_length=100, description="직거래 희망 장소 (선택)")

    @field_validator("meet_place", mode="before")
    @classmethod
    def clean_meet_place(cls, value: Any) -> Any:
        return _blank_to_none(value)


class PostCreate(BaseModel):
    """판매글 작성 요청. status는 서버가 정하므로 받지 않는다."""

    # 모르는 필드(status 등)를 조용히 무시하지 않고 422로 알려준다.
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=100)
    book_title: str = Field(min_length=1, max_length=200, description="교재명")
    course_name: str | None = Field(default=None, max_length=100, description="과목명")
    condition: BookCondition = Field(description="책 상태 (GOOD/FAIR/POOR)")
    # strict: "1000" 같은 문자열이나 1000.5 같은 실수를 정수로 바꾸지 않고 거절한다.
    price: int = Field(ge=0, le=MAX_PRICE, strict=True, description="가격 (원)")
    description: str | None = Field(default=None, max_length=2000)
    open_chat_url: str | None = Field(
        default=None, max_length=MAX_OPEN_CHAT_URL_LENGTH, description="카카오 오픈채팅 주소"
    )
    # 미리 올려 둔 임시 사진(POST /pending-images)의 번호. 보낸 순서대로 글의 사진이 된다.
    image_ids: list[ImageId] = _image_ids_field("글에 붙일 임시 사진 번호 (최대 3개)")
    school_id: int | None = Field(default=None, ge=1, description="학교 (선택). 없거나 비활성 학교면 404/400")
    department_id: int | None = Field(
        default=None, ge=1, description="학과 (선택). 선택한 학교 소속 활성 학과만 가능"
    )
    tags: list[BookTag] = Field(default_factory=list, max_length=10, description="교재 상태 체크 태그")
    trade_option: TradeOptionSchema | None = Field(default=None, description="거래 방식·희망 장소 (선택)")
    location: LocationInput | None = Field(default=None, description="거래 희망 동네·좌표 (선택)")

    @field_validator("tags")
    @classmethod
    def deduplicate_tags(cls, value: list[BookTag]) -> list[BookTag]:
        return list(dict.fromkeys(value))

    @field_validator("title", "book_title", mode="before")
    @classmethod
    def strip_required(cls, value: Any) -> Any:
        return _strip(value)

    @field_validator("course_name", "description", "open_chat_url", mode="before")
    @classmethod
    def clean_optional(cls, value: Any) -> Any:
        return _blank_to_none(value)

    @field_validator("open_chat_url")
    @classmethod
    def check_open_chat_url(cls, value: str | None) -> str | None:
        return _check_open_chat_url(value)

    @field_validator("image_ids")
    @classmethod
    def check_unique_image_ids(cls, value: list[int]) -> list[int]:
        return _check_unique_ids(value)


class PostUpdate(BaseModel):
    """판매글 수정 요청. 보낸 필드만 바뀐다. status는 상태 변경 API로만 바꾼다."""

    model_config = ConfigDict(extra="forbid")

    # 기본값 None은 '보내지 않음'을 뜻한다. 서비스에서 exclude_unset으로 보낸 필드만 반영한다.
    title: str | None = Field(default=None, min_length=1, max_length=100)
    book_title: str | None = Field(default=None, min_length=1, max_length=200)
    course_name: str | None = Field(default=None, max_length=100)
    condition: BookCondition | None = None
    price: int | None = Field(default=None, ge=0, le=MAX_PRICE, strict=True)
    description: str | None = Field(default=None, max_length=2000)
    open_chat_url: str | None = Field(
        default=None, max_length=MAX_OPEN_CHAT_URL_LENGTH, description="카카오 오픈채팅 주소"
    )
    # 사진 변경도 글 내용과 한 번에 저장한다. 지우기를 먼저 하므로 "3장 중 1장 바꾸기"가 3장 제한에 걸리지 않는다.
    remove_image_ids: list[ImageId] = _image_ids_field("지울 사진 번호 (이 글의 사진)")
    add_image_ids: list[ImageId] = _image_ids_field("새로 붙일 임시 사진 번호 (빈 칸에 순서대로, 지운 사진의 자리부터)")
    school_id: int | None = Field(default=None, ge=1, description="학교. null을 보내면 학교 해제, 보내지 않으면 그대로")
    department_id: int | None = Field(
        default=None, ge=1, description="학과. null을 보내면 학과 해제, 보내지 않으면 그대로(학교가 바뀌면 자동 해제)"
    )
    tags: list[BookTag] | None = Field(default=None, max_length=10, description="교재 상태 체크 태그(보내면 전체 교체)")
    trade_option: TradeOptionSchema | None = Field(default=None, description="거래 방식·희망 장소(null이면 초기화)")
    location: LocationInput | None = Field(default=None, description="거래 희망 동네·좌표(null이면 해제)")

    @field_validator("tags")
    @classmethod
    def deduplicate_update_tags(cls, value: list[BookTag] | None) -> list[BookTag] | None:
        return list(dict.fromkeys(value)) if value is not None else None

    @field_validator("title", "book_title", mode="before")
    @classmethod
    def strip_required(cls, value: Any) -> Any:
        return _strip(value)

    @field_validator("course_name", "description", "open_chat_url", mode="before")
    @classmethod
    def clean_optional(cls, value: Any) -> Any:
        return _blank_to_none(value)

    @field_validator("open_chat_url")
    @classmethod
    def check_open_chat_url(cls, value: str | None) -> str | None:
        return _check_open_chat_url(value)

    @field_validator("remove_image_ids", "add_image_ids")
    @classmethod
    def check_unique_image_ids(cls, value: list[int]) -> list[int]:
        return _check_unique_ids(value)

    # 필수 컬럼에 null을 명시적으로 보내면 DB 제약 위반(500)이 되기 전에 422로 막는다.
    # (검증기는 직접 보낸 값에만 실행되므로, 생략한 필드는 여기에 걸리지 않는다)
    @field_validator("title", "book_title", "condition", "price")
    @classmethod
    def reject_null_for_required(cls, value: Any) -> Any:
        if value is None:
            raise ValueError("필수 항목은 null로 바꿀 수 없습니다.")
        return value


class PostStatusUpdate(BaseModel):
    """판매 상태 변경 요청."""

    model_config = ConfigDict(extra="forbid")

    status: PostStatus
    # 판매 완료(SOLD)로 바꿀 때만 받는다. 생략하면 구매자 없이 완료한다(오프라인 거래 등).
    buyer_id: int | None = Field(default=None, description="거래한 구매자 (SOLD일 때만, 선택)")


class PostSearchParams(BaseModel):
    """목록 검색 조건(쿼리 파라미터). 보낸 조건끼리는 모두 AND로 묶인다."""

    q: str | None = Field(
        default=None, max_length=100, description="제목·교재명·과목명 부분 일치 (대소문자 무시)"
    )
    status: PostStatus | None = Field(default=None, description="판매 상태")
    course_name: str | None = Field(
        default=None, max_length=100, description="과목명 정확히 일치 (대소문자 무시)"
    )
    min_price: int | None = Field(default=None, ge=0, le=MAX_PRICE, description="최소 가격 (포함)")
    max_price: int | None = Field(default=None, ge=0, le=MAX_PRICE, description="최대 가격 (포함)")
    school_id: int | None = Field(default=None, ge=1, description="학교 (그 학교로 등록된 글만, 학교 없는 글은 빠짐)")
    department_id: int | None = Field(default=None, ge=1, description="학과 (그 학과로 등록된 글만)")
    department_name: str | None = Field(
        default=None, max_length=100, description="학과 계열명 (예: 컴퓨터공학과 → 컴퓨터학부·정보컴퓨터학부 포함)"
    )
    # 기본값 true로 기존 클라이언트의 결과를 바꾸지 않는다. 홈 화면만 false를 보내 판매 완료를 숨긴다.
    # status를 직접 고른 경우에는 그 선택을 따른다(status=SOLD면 이 값과 상관없이 판매 완료 글을 준다).
    include_sold: bool = Field(
        default=True, description="false면 판매 완료(SOLD) 글을 뺀다. status를 지정하면 무시된다."
    )
    sort: str = Field(
        default="latest",
        description="정렬 기준: latest(최신순), price_asc(낮은 가격순), price_desc(높은 가격순), distance(가까운 순)",
    )
    lat: float | None = Field(default=None, ge=-90.0, le=90.0, description="기준 위도 (거리 표시·반경 필터용)")
    lng: float | None = Field(default=None, ge=-180.0, le=180.0, description="기준 경도 (거리 표시·반경 필터용)")
    radius_km: float | None = Field(default=None, gt=0.0, le=50.0, description="반경 필터(km, lat/lng와 함께 사용)")

    @field_validator("sort", mode="before")
    @classmethod
    def normalize_sort(cls, value: Any) -> str:
        if isinstance(value, str) and value in {"latest", "price_asc", "price_desc", "distance"}:
            return value
        return "latest"

    # ?q= 처럼 빈 값이나 공백만 보내면 조건을 걸지 않은 것으로 본다.
    @field_validator("q", "course_name", mode="before")
    @classmethod
    def clean_text(cls, value: Any) -> Any:
        return _blank_to_none(value)

    # 두 필드를 함께 봐야 하는 검사라 모델 단위로 한다. 실패하면 FastAPI가 422로 바꾼다.
    @model_validator(mode="after")
    def check_price_range(self) -> "PostSearchParams":
        if (
            self.min_price is not None
            and self.max_price is not None
            and self.min_price > self.max_price
        ):
            raise ValueError("min_price는 max_price보다 클 수 없습니다.")
        return self


# 사진은 static/이 아니라 이미지 전용 경로로만 내려준다. (app/routers/images.py)
IMAGE_URL_PREFIX = "/images/"


def _to_image_url(filename: Any) -> Any:
    """DB에 저장된 파일 이름을 브라우저가 쓸 주소로 바꾼다. 사진이 없으면 None 그대로."""
    return f"{IMAGE_URL_PREFIX}{filename}" if isinstance(filename, str) else filename


class PostImageResponse(BaseModel):
    """사진 한 장. 업로드 응답과 상세 응답의 images 목록이 같은 모양을 쓴다."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    # ORM의 filename/thumb_filename을 읽어 주소로 바꿔 담는다.
    url: str = Field(validation_alias="filename")
    thumbnail_url: str = Field(validation_alias="thumb_filename")

    @field_validator("url", "thumbnail_url", mode="before")
    @classmethod
    def to_url(cls, value: Any) -> Any:
        return _to_image_url(value)


class PendingImageResponse(BaseModel):
    """임시 사진 올리기 응답. 글을 저장할 때 보낼 번호만 준다. (파일 주소는 글에 붙은 뒤에 생긴다)"""

    model_config = ConfigDict(from_attributes=True)

    id: int


class SchoolBrief(BaseModel):
    """글·내 정보에 붙는 학교 요약. 이름은 번역하지 않는다."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str


class DepartmentBrief(BaseModel):
    """글에 붙는 학과 요약. 이름은 번역하지 않는다."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str


class SellerResponse(BaseModel):
    """글에 함께 보여줄 판매자 정보. 이메일은 노출하지 않는다."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    nickname: str


class PostResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    title: str
    book_title: str
    course_name: str | None
    condition: BookCondition
    price: int
    description: str | None
    status: PostStatus
    seller: SellerResponse
    # 목록 카드에 보여줄 첫 사진의 썸네일 주소. 사진이 없으면 null (화면은 기본 그림을 보여준다).
    thumbnail_url: str | None = Field(default=None, validation_alias="thumbnail_filename")
    # 로그인한 사용자가 찜한 글인지. 로그인하지 않았거나 내 글 목록처럼 상관없는 응답에서는 null.
    is_wishlisted: bool | None = None
    # 글의 학교. 학교 없이 쓴 글(기존 글 포함)은 null.
    school: SchoolBrief | None = None
    # 글의 학과. 학과 없이 쓴 글(기존 글 포함)은 null.
    department: DepartmentBrief | None = None
    # 거래 희망 동네·좌표. 위치 없이 쓴 글은 null.
    location: LocationResponse | None = None
    # 목록 조회 시 기준 좌표(lat/lng)를 함께 보냈을 때 계산되는 직선 거리(km).
    distance_km: float | None = None
    # 마지막 끌올 시각(끌올한 적 없으면 null)과 누적 끌올 횟수.
    bumped_at: datetime | None = None
    bump_count: int = 0
    created_at: datetime
    updated_at: datetime

    @field_validator("thumbnail_url", mode="before")
    @classmethod
    def to_thumbnail_url(cls, value: Any) -> Any:
        return _to_image_url(value)


class PostDetailResponse(PostResponse):
    """상세·작성·수정 응답. 연락 방법은 목록에는 넣지 않고 상세에서만 보여준다."""

    # 로그인하지 않은 요청에는 라우터가 null로 바꿔 돌려준다.
    open_chat_url: str | None
    # 보여주는 순서(slot)대로. 최대 3장.
    images: list[PostImageResponse]
    # 로그인한 사용자가 이 글의 판매자를 차단했는지. 로그인하지 않았으면 null.
    # "판매자가 나를 차단했는지"는 알려주지 않는다.
    is_seller_blocked: bool | None = None
    # 이 글을 찜(관심 등록)한 사용자 수.
    wishlist_count: int = 0
    # 판매자의 매너 학점. 프로필에 들어가지 않아도 상세에서 바로 보이게 한다.
    # 상세 조회에서만 채우고, 작성·수정·상태 변경 응답에서는 null이다.
    seller_manner: MannerSummary | None = None
    # 판매자의 대학 이메일(.ac.kr / .edu) 재학생 인증 여부.
    seller_campus_verified: bool = False
    # 교재 상태 체크 태그 목록(post_tags)
    tags: list[str] = Field(default_factory=list)
    # 거래 방식·희망 장소(post_trade_options)
    trade_option: TradeOptionSchema | None = None


class WishlistStatusResponse(BaseModel):
    """찜 추가 응답. 화면이 하트 상태를 서버 기준으로 맞출 수 있게 결과를 돌려준다."""

    post_id: int
    is_wishlisted: bool


class PostListResponse(BaseModel):
    """페이지네이션 목록 응답. total로 프론트가 전체 페이지 수를 계산할 수 있다."""

    items: list[PostResponse]
    total: int
    page: int
    size: int


class IsbnBookResponse(BaseModel):
    """ISBN으로 조회한 교재 기본 정보."""

    isbn: str
    title: str
    authors: str | None = None
    publisher: str | None = None


class PriceStatsResponse(BaseModel):
    """비슷한 교재(유료 글)의 시세 통계. 상세·글쓰기 화면의 시세 안내용."""

    count: int = 0
    avg_price: int | None = None
    min_price: int | None = None
    max_price: int | None = None
    sold_count: int = 0
    sold_avg_price: int | None = None
