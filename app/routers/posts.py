from typing import Annotated

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.deps import ActiveUser, CurrentUser, OptionalCurrentUser
from app.models import Post
from app.schemas.post import (
    IsbnBookResponse,
    PageQuery,
    PostCreate,
    PostDetailResponse,
    PostListResponse,
    PostResponse,
    PostSearchParams,
    PostStatusUpdate,
    PostUpdate,
    PriceStatsResponse,
    SizeQuery,
)
from app.schemas.trade import BuyerUpdate, PostBuyerResponse
from app.services import action_rate_limit, block_service, campus_verification_service, isbn_service, post_service, review_service, wishlist_service

router = APIRouter(prefix="/posts", tags=["posts"])


@router.post(
    "",
    response_model=PostDetailResponse,
    status_code=status.HTTP_201_CREATED,
    summary="판매글 작성",
    responses={401: {"description": "로그인 필요"}},
)
def create_post(
    data: PostCreate, current_user: ActiveUser, db: Annotated[Session, Depends(get_db)]
) -> Post:
    action_rate_limit.check_post_create(current_user.id)
    return post_service.create_post(db, current_user, data)


# 목록은 로그인 없이도 볼 수 있다. (구매자가 둘러보는 화면)
# 로그인했으면 글마다 찜 여부(is_wishlisted)를 채우고, 내가 차단한 사용자의 글은 뺀다.
@router.get("", response_model=PostListResponse, summary="판매글 목록 (검색·필터, 최신순)")
def list_posts(
    db: Annotated[Session, Depends(get_db)],
    current_user: OptionalCurrentUser,
    search: Annotated[PostSearchParams, Query()],
    page: PageQuery = 1,
    size: SizeQuery = 20,
) -> PostListResponse:
    posts, total = post_service.list_posts(db, page, size, search, viewer=current_user)
    items = wishlist_service.with_wishlist_flags(db, posts, current_user)
    items = post_service.attach_distances(items, search.lat, search.lng)
    return PostListResponse(items=items, total=total, page=page, size=size)


# 글쓰기 화면의 ISBN 자동 입력용. 익명 프록시 악용을 막기 위해 로그인 사용자만 호출한다.
@router.get(
    "/isbn/{isbn}",
    response_model=IsbnBookResponse,
    summary="ISBN으로 교재 정보 조회 (글쓰기 자동 입력용)",
    responses={
        400: {"description": "ISBN 10·13자리 형식 오류"},
        401: {"description": "로그인 필요"},
        404: {"description": "교재 정보 없음"},
        429: {"description": "ISBN 조회 속도 제한 초과"},
    },
)
def lookup_book_by_isbn(
    isbn: str,
    current_user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> IsbnBookResponse:
    book = isbn_service.lookup_isbn(isbn, db=db, limiter_key=f"user:{current_user.id}")
    return IsbnBookResponse(isbn=book.isbn, title=book.title, authors=book.authors, publisher=book.publisher)


@router.get(
    "/price-stats",
    response_model=PriceStatsResponse,
    summary="비슷한 교재 시세(평균·최저·최고가) 조회",
)
def read_price_stats(
    db: Annotated[Session, Depends(get_db)],
    book_title: Annotated[str, Query(min_length=2, max_length=200, description="교재명")],
    exclude_post_id: Annotated[int | None, Query(ge=1, description="제외할 게시글 ID")] = None,
) -> PriceStatsResponse:
    return PriceStatsResponse(**post_service.get_price_stats(db, book_title, exclude_post_id=exclude_post_id))


# 상세는 로그인 없이도 볼 수 있지만, 연락 방법(오픈채팅 링크)은 로그인한 사용자에게만 준다.
# 토큰이 없거나 잘못·만료되었어도 401이 아니라 링크만 null로 비운 글을 돌려준다.
@router.get(
    "/{post_id}",
    response_model=PostDetailResponse,
    summary="판매글 상세 (오픈채팅 링크는 로그인 시에만)",
    responses={404: {"description": "없는 글"}},
)
def read_post(
    post_id: int, current_user: OptionalCurrentUser, db: Annotated[Session, Depends(get_db)]
) -> PostDetailResponse:
    post = post_service.get_post(db, post_id)
    return post_service.to_detail_response(
        post,
        show_contact=current_user is not None,
        is_wishlisted=wishlist_service.is_wishlisted(db, post.id, current_user),
        # 차단한 판매자의 글도 주소로 직접 들어오면 보여주되, 화면이 안내를 띄울 수 있게 표시한다.
        is_seller_blocked=block_service.has_blocked(db, current_user, post.seller_id),
        seller_manner=review_service.manner_summary(db, post.seller_id),
        seller_campus_verified=campus_verification_service.is_verified(db, post.seller_id),
        wishlist_count=wishlist_service.count_for_post(db, post.id),
    )


@router.get(
    "/{post_id}/similar",
    response_model=list[PostResponse],
    summary="비슷한 교재(같은 과목·교재명·학과) 판매 중 매물 추천",
    responses={404: {"description": "없는 글"}},
)
def read_similar_posts(
    post_id: int,
    current_user: OptionalCurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> list[Post]:
    return post_service.list_similar_posts(
        db,
        post_id,
        limit=3,
        viewer_id=current_user.id if current_user is not None else None,
    )


# 수정·삭제 API의 공통 에러 응답. Swagger 문서에 보이도록 정리해 둔다.
OWNER_ONLY_RESPONSES: dict[int | str, dict] = {
    401: {"description": "로그인 필요"},
    403: {"description": "작성자가 아님"},
    404: {"description": "없는 글"},
}


@router.patch(
    "/{post_id}",
    response_model=PostDetailResponse,
    summary="판매글 수정 (보낸 필드만)",
    responses={**OWNER_ONLY_RESPONSES, 400: {"description": "판매 완료된 글"}},
)
def update_post(
    post_id: int,
    data: PostUpdate,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> Post:
    return post_service.update_post(db, post_id, current_user, data)


@router.patch(
    "/{post_id}/status",
    response_model=PostDetailResponse,
    summary="판매 상태 변경",
    responses={
        **OWNER_ONLY_RESPONSES,
        400: {"description": "판매 완료된 글을 판매 중 외의 상태로 변경, SOLD가 아닌데 구매자 지정, 구매자 후보가 아님"},
        409: {"description": "이미 판매 완료된 글에 다른 구매자 지정, 후기가 있는 거래를 판매 중으로 되돌림"},
    },
)
def change_post_status(
    post_id: int,
    data: PostStatusUpdate,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> Post:
    return post_service.change_status(db, post_id, current_user, data.status, data.buyer_id)


# 판매 완료 창(후보 고르기)과 판매 완료 뒤 구매자 변경 창이 함께 쓴다. 읽기라 정지 중에도 볼 수 있다.
@router.get(
    "/{post_id}/buyer",
    response_model=PostBuyerResponse,
    summary="구매자 정보와 후보 (판매자만)",
    responses=OWNER_ONLY_RESPONSES,
)
def read_post_buyer(
    post_id: int, current_user: CurrentUser, db: Annotated[Session, Depends(get_db)]
) -> PostBuyerResponse:
    return post_service.get_buyer(db, post_id, current_user)


@router.put(
    "/{post_id}/buyer",
    response_model=PostBuyerResponse,
    summary="구매자 변경 또는 선택 안 함으로 되돌리기 (판매 완료된 글, 후기가 없을 때만)",
    responses={
        **OWNER_ONLY_RESPONSES,
        400: {"description": "판매 완료되지 않은 글, 구매자 후보가 아님"},
        409: {"description": "구매자를 고르지 않고 완료한 글, 이미 후기가 있는 거래"},
    },
)
def change_post_buyer(
    post_id: int,
    data: BuyerUpdate,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> PostBuyerResponse:
    return post_service.change_buyer(db, post_id, current_user, data.buyer_id)


@router.post(
    "/{post_id}/bump",
    response_model=PostDetailResponse,
    summary="판매글 끌올 (판매 중인 글, 3일에 1회)",
    responses={
        **OWNER_ONLY_RESPONSES,
        400: {"description": "판매 중인 글이 아니거나 3일(72시간) 쿨다운 미만"},
    },
)
def bump_post(
    post_id: int,
    current_user: ActiveUser,
    db: Annotated[Session, Depends(get_db)],
) -> Post:
    return post_service.bump_post(db, post_id, current_user)


# 삭제 성공 시 돌려줄 내용이 없으므로 본문 없는 204를 쓴다.
@router.delete(
    "/{post_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
    summary="판매글 삭제",
    responses=OWNER_ONLY_RESPONSES,
)
def delete_post(
    post_id: int, current_user: ActiveUser, db: Annotated[Session, Depends(get_db)]
) -> None:
    post_service.delete_post(db, post_id, current_user)
