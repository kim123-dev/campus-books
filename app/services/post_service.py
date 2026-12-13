import math
from datetime import UTC, datetime, timedelta

from sqlalchemy import ColumnElement, case, delete, func, or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload

from app.core.exceptions import (
    AlreadySoldError,
    BumpCooldownError,
    BumpOnlyOnSaleError,
    BuyerOnlyForSoldError,
    ImageNotFoundError,
    InvalidStatusTransitionError,
    NoTradeToChangeError,
    NotPostOwnerError,
    PostNotFoundError,
    PostNotSoldError,
    SoldPostNotEditableError,
    TooManyRequestsError,
)
from app.models import (
    Conversation,
    Post,
    PostBump,
    PostDepartment,
    PostLocation,
    PostStatus,
    PostTag,
    PostTradeOption,
    User,
    Wishlist,
)
from app.schemas.post import PostCreate, PostDetailResponse, PostResponse, PostSearchParams, PostUpdate
from app.schemas.review import MannerSummary
from app.schemas.trade import PostBuyerResponse
from app.services import (
    alert_service,
    block_service,
    image_storage,
    location_service,
    pending_image_service,
    school_service,
    trade_service,
    user_service,
)

# LIKE 패턴에서 특수문자를 일반 글자로 다루기 위한 이스케이프 문자
LIKE_ESCAPE = "\\"

# 현재 상태에서 바꿀 수 있는 상태 목록. 판매 완료(SOLD)는 실수를 고칠 수 있게 판매 중으로만 되돌릴 수 있다.
# 되돌릴 때 거래 기록을 지우므로, 후기가 남은 거래는 되돌릴 수 없다(change_status의 409).
# 같은 상태로의 변경은 이 표와 상관없이 항상 허용한다(멱등).
ALLOWED_TRANSITIONS: dict[PostStatus, set[PostStatus]] = {
    PostStatus.ON_SALE: {PostStatus.RESERVED, PostStatus.SOLD},
    PostStatus.RESERVED: {PostStatus.ON_SALE, PostStatus.SOLD},
    PostStatus.SOLD: {PostStatus.ON_SALE},
}


# 글 도배 및 알림 매칭 과부하 방지: 사용자당 10분 10건, 24시간 30건 제한
POST_WINDOW_SECONDS = 600
MAX_POSTS_PER_WINDOW = 10
POST_DAY_SECONDS = 86400
MAX_POSTS_PER_DAY = 30
# 끌올(위로 올리기) 쿨다운: 작성 또는 직전 끌올 후 72시간(3일)
BUMP_COOLDOWN = timedelta(hours=72)


def _check_post_rate_limit(db: Session, seller: User) -> None:
    now = datetime.now(UTC).replace(tzinfo=None)
    window_since = now - timedelta(seconds=POST_WINDOW_SECONDS)
    recent = (
        db.scalar(
            select(func.count())
            .select_from(Post)
            .where(Post.seller_id == seller.id, Post.created_at >= window_since)
        )
        or 0
    )
    if recent >= MAX_POSTS_PER_WINDOW:
        raise TooManyRequestsError(
            retry_after=POST_WINDOW_SECONDS,
            message="글을 너무 자주 올리고 있습니다. 잠시 후 다시 시도해 주세요.",
        )
    day_since = now - timedelta(seconds=POST_DAY_SECONDS)
    daily = (
        db.scalar(
            select(func.count())
            .select_from(Post)
            .where(Post.seller_id == seller.id, Post.created_at >= day_since)
        )
        or 0
    )
    if daily >= MAX_POSTS_PER_DAY:
        raise TooManyRequestsError(
            retry_after=POST_DAY_SECONDS,
            message="하루에 올릴 수 있는 글 수(30건)를 넘었습니다. 내일 다시 시도해 주세요.",
        )


def create_post(db: Session, seller: User, data: PostCreate) -> Post:
    """판매글 작성. status는 모델 기본값(ON_SALE)을 따른다.

    image_ids로 받은 임시 사진을 글과 한 트랜잭션으로 붙인다. 사진 없는 글이 먼저 공개되는 순간이 없고,
    찾는 교재 알림도 사진이 붙은 글로 나간다. 400: 없는(지워진) 임시 사진.
    """
    _check_post_rate_limit(db, seller)
    # 학교·학과는 글을 저장하기 전에 확인한다. (없는 학교·학과 404, 비활성·소속 불일치 400)
    school_service.check_post_school(db, data.school_id)
    school_service.check_post_department(db, data.school_id, data.department_id)
    post = Post(
        seller_id=seller.id,
        **data.model_dump(exclude={"image_ids", "school_id", "department_id", "tags", "trade_option", "location"}),
    )
    db.add(post)
    moved: list[str] = []
    try:
        # 사진과 알림에 글 번호가 필요하므로 먼저 INSERT한다. 글·사진·알림은 한 트랜잭션으로 함께 저장된다.
        db.flush()
        moved = pending_image_service.attach(db, post.id, seller, data.image_ids, used_slots=set())
        school_service.set_post_school(db, post, data.school_id)
        school_service.set_post_department(db, post, data.department_id)
        if data.location is not None:
            location_service.set_post_location(db, post.id, data.location)
        for tag in data.tags:
            db.add(PostTag(post_id=post.id, tag=tag.value))
        if data.trade_option is not None:
            db.add(
                PostTradeOption(
                    post_id=post.id,
                    direct_trade=data.trade_option.direct_trade,
                    parcel_trade=data.trade_option.parcel_trade,
                    meet_place=data.trade_option.meet_place,
                )
            )
        alert_service.notify_matching(db, post)
        db.commit()
    except Exception:
        # 글을 저장하지 못했으면 옮긴 사진 파일을 임시 폴더로 되돌려, 화면이 같은 번호로 다시 시도할 수 있게 한다.
        db.rollback()
        pending_image_service.restore_files(moved)
        raise
    # created_at/updated_at은 DB가 채우므로 다시 읽어와야 응답에 담을 수 있다.
    db.refresh(post)
    return post


def get_post(db: Session, post_id: int) -> Post:
    """글 상세 조회. 없으면 PostNotFoundError(404)."""
    post = db.scalar(
        select(Post).options(joinedload(Post.seller)).where(Post.id == post_id)
    )
    if post is None:
        raise PostNotFoundError()
    return post


def to_detail_response(
    post: Post,
    show_contact: bool,
    is_wishlisted: bool | None = None,
    is_seller_blocked: bool | None = None,
    seller_manner: MannerSummary | None = None,
    seller_campus_verified: bool = False,
    wishlist_count: int = 0,
) -> PostDetailResponse:
    """상세 응답을 만든다. show_contact가 False면 오픈채팅 링크를 null로 비운다."""
    # 링크를 모아 스팸을 보내는 수집을 막기 위해, 연락 방법은 로그인한 사용자에게만 보여준다.
    # ORM 객체를 직접 고치면 같은 세션의 다음 commit에 null이 저장될 수 있어 응답 객체에서만 바꾼다.
    detail = PostDetailResponse.model_validate(post).model_copy(
        update={
            "is_wishlisted": is_wishlisted,
            "is_seller_blocked": is_seller_blocked,
            "seller_manner": seller_manner,
            "seller_campus_verified": seller_campus_verified,
            "wishlist_count": wishlist_count,
        }
    )
    if not show_contact:
        detail = detail.model_copy(update={"open_chat_url": None})
    return detail


def update_post(db: Session, post_id: int, user: User, data: PostUpdate) -> Post:
    """글 내용 수정. 보낸 필드만 바꾸고, 판매 완료된 글은 SoldPostNotEditableError(400).

    사진 변경(remove_image_ids로 지우기, add_image_ids로 임시 사진 붙이기)도 같은 트랜잭션으로 저장한다.
    순서: 404 → 403 → 400 판매 완료 → 404 이 글에 없는 사진 → 400 없는 임시 사진·3장 초과.
    """
    post = get_editable_post(db, post_id, user)

    # exclude_unset: 요청에 없던 필드를 None으로 덮어쓰지 않게 한다. 빈 본문이면 아무것도 바뀌지 않는다.
    changes = data.model_dump(exclude_unset=True)
    remove_ids = changes.pop("remove_image_ids", [])
    add_ids = changes.pop("add_image_ids", [])
    tags_sent = "tags" in changes
    new_tags = changes.pop("tags", None)
    trade_option_sent = "trade_option" in changes
    new_trade_option = changes.pop("trade_option", None)
    location_sent = "location" in changes
    changes.pop("location", None)
    # 학교: 보내지 않으면 그대로, null이면 해제. 지금 학교를 그대로 보내면(비활성이 됐더라도) 바꾸지 않는다.
    school_changed = "school_id" in changes and changes["school_id"] != post.school_ref_id
    new_school_id = changes.pop("school_id", None)
    effective_school_id = new_school_id if school_changed else post.school_ref_id
    if school_changed:
        school_service.check_post_school(db, new_school_id)
    # 학과: 학교가 바뀌었는데 department_id를 안 보냈으면 이전 학교의 학과가 남지 않도록 자동 해제한다.
    dept_sent = "department_id" in changes
    new_dept_id = changes.pop("department_id", None)
    if dept_sent:
        dept_changed = new_dept_id != post.department_ref_id or school_changed
    elif school_changed and post.department_ref_id is not None:
        dept_changed = True
        new_dept_id = None
    else:
        dept_changed = False
    if dept_changed:
        school_service.check_post_department(db, effective_school_id, new_dept_id)
    rematch = alert_service.match_fields_changed(post, changes)
    for field, value in changes.items():
        setattr(post, field, value)

    removed_names: list[str] = []
    moved: list[str] = []
    try:
        removed_names = _remove_images(db, post, remove_ids)
        moved = pending_image_service.attach(
            db, post.id, user, add_ids, used_slots={image.slot for image in post.images}
        )
        if school_changed:
            school_service.set_post_school(db, post, new_school_id)
        if dept_changed:
            school_service.set_post_department(db, post, new_dept_id)
        if location_sent:
            location_service.set_post_location(db, post.id, data.location)
        if tags_sent:
            db.execute(delete(PostTag).where(PostTag.post_id == post.id))
            for tag in new_tags or []:
                db.add(PostTag(post_id=post.id, tag=tag.value if hasattr(tag, "value") else str(tag)))
        if trade_option_sent:
            db.execute(delete(PostTradeOption).where(PostTradeOption.post_id == post.id))
            if new_trade_option is not None:
                db.add(
                    PostTradeOption(
                        post_id=post.id,
                        direct_trade=bool(new_trade_option.get("direct_trade", True)),
                        parcel_trade=bool(new_trade_option.get("parcel_trade", False)),
                        meet_place=new_trade_option.get("meet_place"),
                    )
                )
        # 교재명·과목명·가격이 바뀌어 조건에 새로 맞게 된 사람에게 알린다. (이미 받은 사람은 건너뛴다)
        if rematch:
            alert_service.notify_matching(db, post)
        # 값이 실제로 바뀐 경우에만 UPDATE가 나가므로, 변경이 없으면 updated_at도 그대로다.
        db.commit()
    except Exception:
        db.rollback()
        pending_image_service.restore_files(moved)
        raise
    # 지운 사진의 파일은 DB 커밋이 성공한 뒤에 지운다. (글 삭제와 같은 순서)
    image_storage.remove_files(removed_names)
    # 사진 목록을 다음 조회에서 다시 읽게 하고, DB가 갱신한 updated_at·첫 사진 썸네일을 다시 읽어온다.
    db.expire(post, ["images"])
    db.refresh(post)
    return post


def change_status(
    db: Session, post_id: int, user: User, new_status: PostStatus, buyer_id: int | None = None
) -> Post:
    """판매 상태 변경. 판매 완료로 바꿀 때 구매자(buyer_id)를 함께 기록할 수 있다.
    순서: 404 → 403 → 400 SOLD가 아닌데 구매자 → 409 이미 판매 완료(다른 구매자) → 400 전이 불가
    → 400 후보 아님 / 409 되돌리려는 거래에 후기가 있음.
    상태 변경과 거래 기록(추가·삭제)은 한 트랜잭션으로 저장한다.

    판매 완료 → 판매 중(되돌리기): 거래 기록을 지워 대화 화면의 "후기 남기기"도 사라지게 한다.
    찾는 교재 알림은 새 글·조건에 맞게 바뀐 글에만 보내므로, 되돌려도 다시 보내지 않는다.
    """
    post = _get_own_post(db, post_id, user)
    if buyer_id is not None and new_status != PostStatus.SOLD:
        raise BuyerOnlyForSoldError()
    # 같은 상태 요청은 재시도해도 안전하도록 에러 없이 그대로 돌려준다(SOLD → SOLD 포함).
    # 다만 이미 판매 완료된 글에 다른 구매자를 보내면, 조용히 무시하지 않고 구매자 변경 기능으로 안내한다.
    if post.status == new_status:
        if buyer_id is not None and not trade_service.is_recorded_buyer(db, post.id, buyer_id):
            raise AlreadySoldError()
        return post
    if new_status not in ALLOWED_TRANSITIONS[post.status]:
        raise InvalidStatusTransitionError()

    if buyer_id is not None:
        trade_service.record(db, post, buyer_id)
    if post.status == PostStatus.SOLD:
        trade_service.remove_for_revert(db, post.id)
    post.status = new_status
    try:
        db.commit()
    except IntegrityError:
        # 같은 글을 동시에 판매 완료하며 둘 다 구매자를 기록하려 했다. (글당 거래 하나 unique 제약)
        db.rollback()
        raise AlreadySoldError() from None
    db.refresh(post)
    return post


def get_buyer(db: Session, post_id: int, user: User) -> PostBuyerResponse:
    """판매자용 구매자 정보와 후보. 순서: 404 → 403."""
    post = _get_own_post(db, post_id, user)
    return trade_service.buyer_info(db, post)


def change_buyer(db: Session, post_id: int, user: User, buyer_id: int | None) -> PostBuyerResponse:
    """판매 완료된 글의 구매자를 바꾸거나 "선택 안 함"(None)으로 되돌린다.
    순서: 404 → 403 → 400 판매 완료 아님 → 409 구매자를 고르지 않은 글 → 400 후보 아님.
    """
    post = _get_own_post(db, post_id, user)
    if post.status != PostStatus.SOLD:
        raise PostNotSoldError()
    trade = trade_service.get_for_post(db, post.id)
    # 구매자 없이 완료한 글에 나중에 구매자를 붙이면, 아무 대화 상대에게나 후기 자격을 줄 수 있어 막는다.
    if trade is None:
        raise NoTradeToChangeError()
    trade_service.change_buyer(db, post, trade, buyer_id)
    db.commit()
    db.expire_all()
    return trade_service.buyer_info(db, post)


def get_editable_post(db: Session, post_id: int, user: User) -> Post:
    """내용·사진을 바꿀 수 있는 내 글. 순서: 404 글 없음 → 403 작성자 아님 → 400 판매 완료."""
    post = _get_own_post(db, post_id, user)
    if post.status == PostStatus.SOLD:
        raise SoldPostNotEditableError()
    return post


def delete_post(db: Session, post_id: int, user: User) -> None:
    """글 삭제(hard delete). 판매 완료된 글도 삭제할 수 있다. 쪽지 대화방은 남기고 사진은 지운다."""
    post = _get_own_post(db, post_id, user)
    image_names = delete_post_rows(db, post)
    db.commit()
    # 파일은 DB 커밋이 성공한 뒤에 지운다. 순서가 반대면 커밋 실패 시 행은 있는데 파일이 없는 사진이 생긴다.
    image_storage.remove_files(image_names)


def delete_post_rows(db: Session, post: Post) -> list[str]:
    """글과 딸린 행을 지운다(커밋 전). 커밋 뒤에 지울 사진 파일 이름을 돌려준다.
    작성자 삭제와 관리자 삭제(신고 처리)가 같은 규칙으로 지우도록 한 곳에 모았다.
    """
    # 대화 기록은 거래 분쟁 때 필요하므로 지우지 않고 글 연결만 끊는다.
    # FK의 ondelete="SET NULL"은 SQLite가 FK를 검사하지 않아 동작하지 않으므로 직접 바꾼다.
    db.execute(update(Conversation).where(Conversation.post_id == post.id).values(post_id=None))
    # 거래와 후기도 같은 이유로 남기고 글 연결만 끊는다.
    trade_service.detach_post(db, post.id)
    # 찜은 글이 없으면 의미가 없으므로 함께 지운다. (SQLite는 FK의 CASCADE를 실행하지 않는다)
    db.execute(delete(Wishlist).where(Wishlist.post_id == post.id))
    # 찾는 교재 알림도 글이 없으면 의미가 없으므로 함께 지운다.
    alert_service.delete_for_post(db, post.id)
    school_service.delete_for_post(db, post.id)
    db.execute(delete(PostLocation).where(PostLocation.post_id == post.id))
    image_names = [name for image in post.images for name in (image.filename, image.thumb_filename)]
    db.delete(post)  # 사진 행은 relationship cascade로 함께 지워진다.
    return image_names


def list_posts(
    db: Session,
    page: int,
    size: int,
    search: PostSearchParams | None = None,
    viewer: User | None = None,
) -> tuple[list[Post], int]:
    """글 목록(정렬 지원). (현재 페이지 글, 검색 조건에 맞는 전체 글 수)를 돌려준다.
    viewer가 있으면 그 사람이 차단한 사용자의 글을 뺀다. (전체 글 수도 같은 조건)
    """
    conditions = _search_conditions(search) if search is not None else []
    if viewer is not None:
        # 하위 쿼리로 같은 SELECT 안에 넣어, 차단 목록을 따로 조회하는 쿼리가 늘지 않게 한다.
        conditions.append(Post.seller_id.not_in(block_service.blocked_ids_query(viewer.id)))
    sort = search.sort if search is not None else "latest"
    has_geo = search is not None and search.lat is not None and search.lng is not None
    if has_geo and (search.radius_km is not None or sort == "distance"):
        return _list_posts_by_geo(db, page, size, conditions, search)
    return _paginate(db, page, size, *conditions, order_by=_order_by(sort))


def _list_posts_by_geo(
    db: Session,
    page: int,
    size: int,
    conditions: list[ColumnElement[bool]],
    search: PostSearchParams,
) -> tuple[list[Post], int]:
    """반경 필터 또는 가까운 순 정렬 시 사각 바운딩 박스로 1차 거른 뒤 Haversine 정밀 거리로 정렬·페이지네이션한다."""
    assert search.lat is not None and search.lng is not None
    geo_conditions = list(conditions)
    if search.radius_km is not None:
        min_lat, max_lat, min_lng, max_lng = location_service.bounding_box(
            search.lat, search.lng, search.radius_km
        )
        geo_conditions.append(
            Post.id.in_(
                select(PostLocation.post_id).where(
                    PostLocation.lat >= min_lat,
                    PostLocation.lat <= max_lat,
                    PostLocation.lng >= min_lng,
                    PostLocation.lng <= max_lng,
                )
            )
        )
    stmt = (
        select(Post)
        .options(joinedload(Post.seller))
        .where(*geo_conditions)
        .order_by(*_order_by("latest" if search.sort == "distance" else search.sort))
    )
    candidates = list(db.scalars(stmt))
    filtered: list[tuple[float, Post]] = []
    for post in candidates:
        if post.location_lat is not None and post.location_lng is not None:
            dist = location_service.haversine_km(search.lat, search.lng, post.location_lat, post.location_lng)
            if search.radius_km is not None and dist > search.radius_km:
                continue
            filtered.append((dist, post))
        elif search.radius_km is None:
            # 반경 제한 없이 가까운 순 정렬일 때는 위치 없는 글을 뒤로 보낸다.
            filtered.append((float("inf"), post))

    if search.sort == "distance":
        filtered.sort(key=lambda pair: (pair[0], -pair[1].id))

    total = len(filtered)
    start = (page - 1) * size
    page_items = [post for _, post in filtered[start : start + size]]
    return page_items, total


def attach_distances(
    items: list[PostResponse],
    lat: float | None,
    lng: float | None,
) -> list[PostResponse]:
    """기준 좌표(lat/lng)가 주어지면 위치 정보가 있는 글에 직선 거리(km, 소수 첫째 자리)를 채운다."""
    if lat is None or lng is None:
        return items
    result: list[PostResponse] = []
    for item in items:
        if item.location is not None:
            dist = round(location_service.haversine_km(lat, lng, item.location.lat, item.location.lng), 1)
            result.append(item.model_copy(update={"distance_km": dist}))
        else:
            result.append(item)
    return result


def list_posts_by_seller(
    db: Session, seller_id: int, page: int, size: int
) -> tuple[list[Post], int]:
    """특정 판매자의 글 목록(최신순). 상태와 상관없이 모두 포함한다."""
    return _paginate(db, page, size, Post.seller_id == seller_id)


def list_selling_posts_by_seller(
    db: Session, seller_id: int, page: int, size: int
) -> tuple[list[Post], int]:
    """프로필용: 판매 중·예약 중인 글만(최신순). 판매 완료된 글은 빼서 지금 살 수 있는 글만 보여준다."""
    return _paginate(
        db, page, size, Post.seller_id == seller_id, Post.status.in_([PostStatus.ON_SALE, PostStatus.RESERVED])
    )


def _search_conditions(search: PostSearchParams) -> list[ColumnElement[bool]]:
    """검색 조건을 WHERE 절 조건 목록으로 바꾼다. 보내지 않은 조건은 건너뛴다."""
    conditions: list[ColumnElement[bool]] = []

    if search.q is not None:
        pattern = f"%{escape_like(search.q)}%"
        # 대소문자를 무시해 SQLite와 MySQL의 결과를 같게 맞춘다.
        conditions.append(
            or_(
                Post.title.ilike(pattern, escape=LIKE_ESCAPE),
                Post.book_title.ilike(pattern, escape=LIKE_ESCAPE),
                Post.course_name.ilike(pattern, escape=LIKE_ESCAPE),
            )
        )
    if search.status is not None:
        conditions.append(Post.status == search.status)
    elif not search.include_sold:
        # 기존 status 필터와 같은 열을 쓰는 조건이라, 전체 글 수(total)도 숨긴 뒤의 개수가 된다.
        conditions.append(Post.status != PostStatus.SOLD)
    if search.course_name is not None:
        # 부분 검색은 q가 담당하므로, 과목 필터는 정확히 일치하는 글만 고른다.
        conditions.append(func.lower(Post.course_name) == search.course_name.lower())
    if search.min_price is not None:
        conditions.append(Post.price >= search.min_price)
    if search.max_price is not None:
        conditions.append(Post.price <= search.max_price)
    if search.school_id is not None:
        conditions.append(school_service.search_condition(search.school_id))
    if search.department_id is not None:
        conditions.append(school_service.department_search_condition(search.department_id))
    if search.department_name is not None and search.department_name.strip():
        conditions.append(school_service.department_name_search_condition(search.department_name.strip()))
    return conditions


# 사용자가 입력한 %, _ 가 와일드카드로 동작하지 않게 한다. (관리자 검색도 같은 규칙을 쓴다)
# 이스케이프 문자 자체도 먼저 바꿔야 "\%" 같은 입력이 잘못 해석되지 않는다.
def escape_like(text: str) -> str:
    return (
        text.replace(LIKE_ESCAPE, LIKE_ESCAPE * 2)
        .replace("%", LIKE_ESCAPE + "%")
        .replace("_", LIKE_ESCAPE + "_")
    )


def get_price_stats(
    db: Session,
    book_title: str,
    exclude_post_id: int | None = None,
) -> dict[str, int | None]:
    """교재명이 부분 일치하는 유료 글(price > 0)의 평균·최저·최고가와 판매 완료 평균가를 계산한다."""
    query = book_title.strip()
    if len(query) < 2:
        return {
            "count": 0,
            "avg_price": None,
            "min_price": None,
            "max_price": None,
            "sold_count": 0,
            "sold_avg_price": None,
        }

    pattern = f"%{escape_like(query)}%"
    conditions: list[ColumnElement[bool]] = [
        Post.price > 0,
        Post.book_title.ilike(pattern, escape=LIKE_ESCAPE),
    ]
    if exclude_post_id is not None:
        conditions.append(Post.id != exclude_post_id)

    # 행 전체를 파이썬 메모리에 올리지 않고 SQL 집계로 평균·최저·최고가를 계산한다.
    sold_price = case((Post.status == PostStatus.SOLD, Post.price), else_=None)
    row = db.execute(
        select(
            func.count(Post.id),
            func.avg(Post.price),
            func.min(Post.price),
            func.max(Post.price),
            func.count(sold_price),
            func.avg(sold_price),
        ).where(*conditions)
    ).one()

    total_count = int(row[0] or 0)
    if total_count == 0:
        return {
            "count": 0,
            "avg_price": None,
            "min_price": None,
            "max_price": None,
            "sold_count": 0,
            "sold_avg_price": None,
        }

    sold_count = int(row[4] or 0)
    return {
        "count": total_count,
        "avg_price": round(float(row[1])),
        "min_price": int(row[2]),
        "max_price": int(row[3]),
        "sold_count": sold_count,
        "sold_avg_price": round(float(row[5])) if sold_count > 0 and row[5] is not None else None,
    }


def list_similar_posts(
    db: Session,
    post_id: int,
    limit: int = 3,
    viewer_id: int | None = None,
) -> list[Post]:
    """같은 과목명·비슷한 교재명·같은 학과의 다른 판매 중 교재를 최신순으로 최대 limit건 추천한다."""
    post = get_post(db, post_id)
    match_clauses: list[ColumnElement[bool]] = []

    course = (post.course_name or "").strip()
    if course:
        match_clauses.append(Post.course_name == course)

    title = (post.book_title or "").strip()
    if len(title) >= 2:
        match_clauses.append(Post.book_title.ilike(f"%{escape_like(title)}%", escape=LIKE_ESCAPE))

    dept_id = post.department_ref_id
    if dept_id is not None:
        match_clauses.append(
            Post.id.in_(select(PostDepartment.post_id).where(PostDepartment.department_id == dept_id))
        )

    if not match_clauses:
        return []

    conditions: list[ColumnElement[bool]] = [
        Post.id != post.id,
        Post.status == PostStatus.ON_SALE,
        or_(*match_clauses),
    ]
    if viewer_id is not None:
        conditions.append(Post.seller_id.notin_(block_service.blocked_ids_query(viewer_id)))

    rows = db.scalars(
        select(Post)
        .options(joinedload(Post.seller))
        .where(*conditions)
        .order_by(func.coalesce(Post.bumped_at, Post.created_at).desc(), Post.id.desc())
        .limit(limit)
    ).all()
    return list(rows)


def bump_post(db: Session, post_id: int, user: User) -> Post:
    """판매 중인 글을 목록 최상단으로 끌어올린다. 작성자 본인만, 72시간(3일)마다 1회 가능."""
    post = _get_own_post(db, post_id, user)
    if post.status != PostStatus.ON_SALE:
        raise BumpOnlyOnSaleError()

    now = user_service.as_utc(db.scalar(select(func.now())))
    last_active = user_service.as_utc(post.bumped_at or post.created_at)
    next_allowed = last_active + BUMP_COOLDOWN
    if now < next_allowed:
        remaining_hours = max(1, math.ceil((next_allowed - now).total_seconds() / 3600))
        raise BumpCooldownError(
            f"끌올은 3일에 한 번만 할 수 있습니다. 약 {remaining_hours}시간 뒤에 다시 시도해 주세요."
        )

    if post.bump_row is None:
        db.add(PostBump(post_id=post.id, bumped_at=now, bump_count=1))
    else:
        post.bump_row.bumped_at = now
        post.bump_row.bump_count += 1
    db.commit()
    db.expire(post)
    db.refresh(post)
    return post


def _order_by(sort: str) -> tuple[ColumnElement, ...]:
    """목록 정렬 기준. 최신순은 끌올 시각(없으면 작성 시각) 내림차순이다."""
    effective_time = func.coalesce(Post.bumped_at, Post.created_at).desc()
    if sort == "price_asc":
        return (case((Post.price == 0, 1), else_=0).asc(), Post.price.asc(), effective_time, Post.id.desc())
    if sort == "price_desc":
        return (Post.price.desc(), effective_time, Post.id.desc())
    return (effective_time, Post.id.desc())


# 목록 조회 규칙(정렬, 페이지 계산, 판매자 함께 불러오기)을 한곳에서 관리한다.
def _paginate(
    db: Session,
    page: int,
    size: int,
    *conditions: ColumnElement[bool],
    order_by: tuple[ColumnElement, ...] | None = None,
) -> tuple[list[Post], int]:
    total = db.scalar(select(func.count()).select_from(Post).where(*conditions)) or 0
    ordering = order_by if order_by is not None else (Post.created_at.desc(), Post.id.desc())

    posts = db.scalars(
        select(Post)
        # 판매자를 JOIN으로 함께 가져와, 글마다 판매자 조회 쿼리가 나가는 N+1을 막는다.
        .options(joinedload(Post.seller))
        .where(*conditions)
        # SQLite는 시간을 초 단위로 저장해 같은 초에 쓴 글이 생길 수 있으므로 id로 한 번 더 정렬한다.
        .order_by(*ordering)
        .offset((page - 1) * size)
        .limit(size)
    ).all()
    return list(posts), total


# 수정·삭제 API의 공통 순서: 글이 없으면 404, 작성자가 아니면 403.
def _get_own_post(db: Session, post_id: int, user: User) -> Post:
    post = get_post(db, post_id)
    if post.seller_id != user.id:
        raise NotPostOwnerError()
    return post


def _remove_images(db: Session, post: Post, image_ids: list[int]) -> list[str]:
    """글의 사진을 지운다(커밋 전). 커밋 뒤에 지울 파일 이름을 돌려준다. 이 글의 사진이 아니면 404."""
    if not image_ids:
        return []
    by_id = {image.id: image for image in post.images}
    if any(image_id not in by_id for image_id in image_ids):
        raise ImageNotFoundError()
    names: list[str] = []
    for image_id in image_ids:
        image = by_id[image_id]
        names += [image.filename, image.thumb_filename]
        post.images.remove(image)  # delete-orphan이라 목록에서 빼면 행도 지워진다.
    # 지운 칸(slot)에 새 사진이 들어갈 수 있도록 DELETE를 먼저 내보낸다.
    # (한꺼번에 flush하면 INSERT가 DELETE보다 먼저 나가 slot unique 제약에 걸린다)
    db.flush()
    return names
