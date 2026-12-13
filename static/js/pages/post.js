// 상세 화면: 글 정보를 보여주고, 내 글이면 상태 변경과 삭제를 할 수 있게 한다.
// 권한과 상태 규칙의 최종 판단은 서버가 한다. 화면은 누를 수 없는 버튼을 미리 숨기는 정도만 한다.
import {
  blockUser,
  bumpPost,
  changePostBuyer,
  changePostStatus,
  deletePost,
  getPost,
  getPostBuyer,
  getPriceStats,
  listProfilePosts,
  listSimilarPosts,
  reportPost,
  startConversation,
  unblockUser,
} from "../api.js";
import { LOGIN_PAGE, authPageUrl, redirectToLogin, renderHeader } from "../auth.js";
import { t, tNodes } from "../i18n.js";
import { autoTranslateElements, isAutoTranslateLang, isTranslateEnabled, translateBatch } from "../translate.js";
import {
  REPORT_DONE_TEXT,
  UNBLOCK_DONE_TEXT,
  blockDoneContent,
  confirmBlock,
  confirmUnblock,
  openReportDialog,
} from "../safety.js";
import {
  CONDITION_LABELS,
  MOBILE_QUERY,
  el,
  formatDate,
  formatPrice,
  icon,
  readPostIdFromUrl,
  renderDetailSkeleton,
  renderPostCard,
  safeImageUrl,
  setErrorText,
  statusBadge,
} from "../ui.js";
import { openPhotoLightbox } from "../photo-lightbox.js";
import { addRecentPost } from "../recent.js";
import { openBuyerDialog } from "../trade.js";
import { createWishlistButton } from "../wishlist-button.js";

const HOME_PAGE = "/static/index.html";

// 현재 상태에서 바꿀 수 있는 상태. 서버 app/services/post_service.py의 ALLOWED_TRANSITIONS와 같아야 한다.
// 어긋나더라도 서버가 400으로 막으므로, 여기서는 누르면 실패할 버튼을 보여주지 않는 용도다.
const ALLOWED_TRANSITIONS = {
  ON_SALE: ["RESERVED", "SOLD"],
  RESERVED: ["ON_SALE", "SOLD"],
  SOLD: ["ON_SALE"],
};

// "판매 완료으로"처럼 조사가 틀리지 않도록 버튼 문구를 따로 둔다.
const STATUS_BUTTON_LABELS = {
  ON_SALE: t("post.status_to.ON_SALE"),
  RESERVED: t("post.status_to.RESERVED"),
  SOLD: t("post.status_to.SOLD"),
};
// 판매 완료에서 판매 중으로 가는 버튼은 "변경"이 아니라 실수를 되돌리는 동작이라 문구와 색을 따로 둔다.
const REVERT_SOLD_LABEL = t("post.revert_sold");

const pageStatus = document.getElementById("page-status");
const pageError = document.getElementById("page-error");
const pageErrorText = document.getElementById("page-error-text");
const detail = document.getElementById("post-detail");
const ownerPanel = document.getElementById("owner-panel");
const ownerActions = document.getElementById("owner-actions");
const actionError = document.getElementById("action-error");

// 로그인한 사용자(없으면 null). 내 글인지, 연락 방법 안내를 어떻게 할지 고를 때 쓴다.
let currentUser = null;

// 모바일 하단 연락 바: 가격·찜 하트·문의 버튼을 화면 아래에 고정해, 긴 설명을 읽다가도 바로 문의할 수 있게 한다.
// 하트와 문의 버튼은 새로 만들지 않고 글 영역에서 옮겨 온다. (같은 버튼이 두 개면 찜 상태가 어긋나기 때문)
// PC(768px 이상)로 바뀌면 원래 자리로 되돌린다.
const mobileQuery = window.matchMedia(MOBILE_QUERY);
const contactBarRow = el("div", { className: "contact-bar__row" });
const contactBar = el("section", { className: "contact-bar", attrs: { "aria-label": t("post.contact_bar_aria") }, hidden: true }, contactBarRow);
document.body.append(contactBar);
// 바에 넣을 것들. 바가 필요 없는 글(내 글·판매 완료·차단)이면 null.
let barParts = null;
mobileQuery.addEventListener("change", placeContactBar);

// 헤더(/users/me)와 글 조회를 동시에 시작한다. renderHeader는 실패해도 null을 돌려주고 멈추지 않는다.
const mePromise = renderHeader(document.getElementById("site-header"));
const postId = readPostIdFromUrl();

if (postId === null) {
  showPageError(t("post.bad_url"));
} else {
  load(postId);
}

// ---------- 불러오기 ----------

async function load(id) {
  pageStatus.hidden = true;
  renderDetailSkeleton(detail);
  detail.hidden = false;
  let post;
  try {
    post = await getPost(id);
  } catch (error) {
    // 404 "게시글을 찾을 수 없습니다." 같은 서버 메시지를 그대로 보여준다. (다른 언어는 상태 코드별 문장 + 원문)
    showPageError(error.message, error.original);
    return;
  }
  currentUser = await mePromise;
  pageStatus.hidden = true;
  render(post);
}

function showPageError(message, original = null) {
  pageStatus.hidden = true;
  detail.hidden = true;
  ownerPanel.hidden = true;
  setErrorText(pageErrorText, message, original);
  pageError.hidden = false;
}

// ---------- 그리기 ----------

// 처음 상세를 받을 때 온 판매자의 매너 학점. (renderDetail 참고)
let sellerManner = null;

function render(post) {
  document.title = `${post.title} | Campus Books`; // document.title은 글자로만 처리되어 안전하다.
  addRecentPost(post);
  renderDetail(post);
  detail.hidden = false;

  if (currentUser !== null && currentUser.id === post.seller.id) {
    renderOwnerActions(post);
    ownerPanel.hidden = false;
  } else {
    ownerPanel.hidden = true;
  }
}

function renderDetail(post) {
  const created = formatDate(post.created_at);
  const updated = formatDate(post.updated_at);

  const info = el("dl", { className: "post-detail__info" });
  // value: 글자 또는 요소(판매자 프로필 링크). 반환한 <dd>는 실시간 번역 대상으로 쓸 수 있다.
  const addInfo = (label, value) => {
    const dd = typeof value === "string" ? el("dd", { text: value }) : el("dd", {}, value);
    info.append(el("dt", { text: label }), dd);
    return dd;
  };
  const translatableFields = [];
  const trackField = (node, original) => {
    if (node && original) translatableFields.push({ node, original });
  };
  trackField(addInfo(t("field.book_title"), post.book_title), post.book_title);
  if (post.course_name) trackField(addInfo(t("field.course"), post.course_name), post.course_name);
  // 학교·학과 이름도 외국어 화면에서는 실시간 번역 대상에 포함한다.
  if (post.school) trackField(addInfo(t("term.school"), post.school.name), post.school.name);
  if (post.department) trackField(addInfo(t("term.department"), post.department.name), post.department.name);
  if (post.location) addInfo("거래 동네", `📍 ${post.location.region_name}`);
  addInfo(t("field.condition"), CONDITION_LABELS[post.condition] ?? post.condition);
  if (Array.isArray(post.tags) && post.tags.length > 0) {
    addInfo(
      t("post.book_tags"),
      el(
        "span",
        { className: "post-detail__tags" },
        ...post.tags.map((tag) => el("span", { className: "post-detail__tag", text: t(`enum.tag.${tag}`) })),
      ),
    );
  }
  if (post.trade_option) {
    const methods = [];
    if (post.trade_option.direct_trade) methods.push(t("form.trade_direct"));
    if (post.trade_option.parcel_trade) methods.push(t("form.trade_parcel"));
    if (methods.length > 0) addInfo(t("post.trade_method"), methods.join(" · "));
    if (post.trade_option.meet_place) {
      trackField(addInfo(t("field.meet_place"), post.trade_option.meet_place), post.trade_option.meet_place);
    }
  }
  // 판매자 이름을 누르면 프로필(매너 학점·받은 후기)로 간다.
  // 이름 옆에 매너 학점을 붙여, 프로필에 들어가지 않아도 어떤 판매자인지 보이게 한다.
  // 서버는 상세 조회에서만 학점을 준다. 상태 변경 응답으로 다시 그릴 때는 처음 받은 값을 그대로 쓴다.
  if (post.seller_manner) sellerManner = post.seller_manner;
  const manner = sellerManner;
  addInfo(
    t("term.seller"),
    el(
      "span",
      { className: "post-detail__seller" },
      el("a", {
        className: "post-detail__seller-link",
        href: `/static/user.html?id=${encodeURIComponent(post.seller.id)}`,
        text: post.seller.nickname,
      }),
      post.seller_campus_verified && el("span", { className: "campus-badge", text: t("badge.campus_verified") }),
      manner && el("span", { className: "post-detail__seller-gpa", text: t("post.seller_gpa", { gpa: manner.gpa.toFixed(1), grade: manner.grade }) }),
    ),
  );
  addInfo(t("post.created"), created);
  if (post.bumped_at) addInfo(t("post.bumped"), formatDate(post.bumped_at));
  // 분 단위로 같으면 작성 직후라 수정 표시를 하지 않는다.
  if (updated !== created) addInfo(t("post.updated"), updated);

  const description = post.description
    ? el("p", { className: "post-detail__description", text: post.description })
    : el("p", { className: "post-detail__description post-detail__description--empty", text: t("post.no_description") });

  const titleEl = el("h1", { className: "post-detail__title", text: post.title });
  trackField(titleEl, post.title);
  if (post.description) trackField(description, post.description);

  let wishCount = Math.max(0, Number(post.wishlist_count ?? 0));
  const wishCountEl = el(
    "span",
    { className: "post-detail__wish-count", attrs: { id: "post-wish-count" } },
    icon("heart"),
    el("span", { text: t("post.wishlist_count", { count: wishCount }) }),
  );
  const updateWishCount = (wished) => {
    wishCount = Math.max(0, wishCount + (wished ? 1 : -1));
    const label = wishCountEl.querySelector("span");
    if (label) label.textContent = t("post.wishlist_count", { count: wishCount });
  };

  const heart = renderWishlistButton(post, updateWishCount);
  const share = renderShareButton(post);
  const translateBtn = renderPostTranslateButton(translatableFields);
  const contact = renderContact(post);
  const sellerOther = renderSellerOtherSection(post);
  const similarPosts = renderSimilarPostsSection(post);
  const gallery = renderGallery(post);
  const summary = el(
    "div",
    { className: "post-detail__summary" },
    ...[
      el(
        "div",
        { className: "post-detail__top" },
        statusBadge(post.status),
        el("div", { className: "post-detail__top-actions" }, ...[translateBtn, share, heart].filter(Boolean)),
      ),
      titleEl,
      el(
        "div",
        { className: "post-detail__price-row" },
        el("p", { className: "post-detail__price", text: formatPrice(post.price) }),
        wishCountEl,
      ),
      renderPriceStatsBox(post),
      contact,
    ].filter(Boolean),
  );
  const hero = el(
    "div",
    { className: gallery ? "post-detail__hero post-detail__hero--has-gallery" : "post-detail__hero" },
    ...[gallery, summary].filter(Boolean),
  );
  // replaceChildren은 null을 건너뛰지 않으므로, 연락 영역이 없을 때를 대비해 걸러낸다.
  detail.replaceChildren(
    ...[
      hero,
      info,
      el("h2", { className: "post-detail__subtitle", text: t("post.description") }),
      description,
      renderSafety(post),
      sellerOther,
      similarPosts,
    ].filter(Boolean),
  );
  setupContactBar(post, heart, contact);
}

/** 게시글 상세 실시간 번역 버튼. 영어·중국어 화면에서는 진입 즉시 자동 번역하고 원문 토글을 제공한다. */
function renderPostTranslateButton(fields) {
  if (!fields.length) return null;
  const btn = el("button", {
    type: "button",
    className: "button translate-toggle-btn",
    text: t("translate.action"),
    hidden: true,
    attrs: { "aria-pressed": "false" },
  });
  let showingTranslated = false;
  let translatedCache = null;

  const applyTranslated = async () => {
    if (btn.disabled) return;
    btn.disabled = true;
    btn.textContent = t("translate.loading");
    try {
      if (!translatedCache) {
        const res = await translateBatch(fields.map((f) => f.original));
        if (!res) return;
        translatedCache = res;
      }
      let anyChanged = false;
      fields.forEach((f, idx) => {
        const item = translatedCache[idx];
        if (item && item.text && !item.sameLang) {
          f.node.textContent = item.text;
          anyChanged = true;
        }
      });
      if (!anyChanged) {
        // 이미 현재 언어와 같은 글이면 버튼만 조용히 숨긴다.
        btn.hidden = true;
        return;
      }
      showingTranslated = true;
      btn.setAttribute("aria-pressed", "true");
      btn.textContent = t("translate.show_original");
    } catch {
      btn.textContent = t("translate.action");
    } finally {
      btn.disabled = false;
    }
  };

  const applyOriginal = () => {
    fields.forEach((f) => {
      f.node.textContent = f.original;
    });
    showingTranslated = false;
    btn.setAttribute("aria-pressed", "false");
    btn.textContent = t("translate.action");
  };

  btn.addEventListener("click", () => {
    if (showingTranslated) applyOriginal();
    else applyTranslated();
  });

  isTranslateEnabled().then((enabled) => {
    if (!enabled || !btn.isConnected) return;
    btn.hidden = false;
    if (isAutoTranslateLang()) applyTranslated();
  });

  return btn;
}

/** 비슷한 교재의 평균·최저·최고가 시세를 비동기로 불러와 가격 아래에 시각 게이지 바와 함께 보여준다. */
function renderPriceStatsBox(post) {
  const title = (post.book_title ?? "").trim();
  if (title.length < 2) return null;
  const box = el("aside", { className: "price-stats-box", hidden: true });
  getPriceStats(title, post.id)
    .then((stats) => {
      if (!stats || stats.count < 1 || stats.avg_price === null) return;
      const isCheaper = post.price > 0 && post.price < stats.avg_price;
      const hasRange = stats.max_price > stats.min_price;
      const head = el(
        "div",
        { className: "price-stats-box__head" },
        el("span", { className: "price-stats-box__title", text: t("post.price_stats_title") }),
        isCheaper && el("span", { className: "price-stats-box__badge", text: t("post.price_stats_cheaper") }),
      );
      const summary = el("p", {
        className: "price-stats-box__summary",
        text: hasRange
          ? t("post.price_stats_summary", {
              avg: formatPrice(stats.avg_price),
              min: formatPrice(stats.min_price),
              max: formatPrice(stats.max_price),
              count: stats.count,
            })
          : t("post.price_stats_single", {
              avg: formatPrice(stats.avg_price),
              count: stats.count,
            }),
      });
      // 최저~최고 범위가 있을 때 현재 글 가격의 상대 위치를 가로 게이지 바로 시각화한다.
      let rangeBar = null;
      const spanMin = Math.min(stats.min_price, post.price > 0 ? post.price : stats.min_price);
      const spanMax = Math.max(stats.max_price, post.price > 0 ? post.price : stats.max_price);
      if (spanMax > spanMin) {
        const toPct = (v) => Math.max(4, Math.min(96, Math.round(((v - spanMin) / (spanMax - spanMin)) * 100)));
        const avgMark = el("span", {
          className: "price-stats-range__avg",
          attrs: { title: `${t("post.price_stats_avg_label")} ${formatPrice(stats.avg_price)}` },
        });
        avgMark.style.left = `${toPct(stats.avg_price)}%`;
        const currentDot =
          post.price > 0
            ? el("span", {
                className: isCheaper ? "price-stats-range__dot price-stats-range__dot--cheaper" : "price-stats-range__dot",
                attrs: { title: `${t("post.price_stats_current")} ${formatPrice(post.price)}` },
              })
            : null;
        if (currentDot) currentDot.style.left = `${toPct(post.price)}%`;
        rangeBar = el(
          "div",
          { className: "price-stats-range", attrs: { "aria-hidden": "true" } },
          el("div", { className: "price-stats-range__track" }, avgMark, currentDot),
          el(
            "div",
            { className: "price-stats-range__labels" },
            el("span", { text: formatPrice(spanMin) }),
            el("span", { text: `${t("post.price_stats_avg_label")} ${formatPrice(stats.avg_price)}` }),
            el("span", { text: formatPrice(spanMax) }),
          ),
        );
      }
      const sold =
        stats.sold_count > 0 && stats.sold_avg_price !== null
          ? el("p", {
              className: "price-stats-box__sold",
              text: t("post.price_stats_sold", {
                avg: formatPrice(stats.sold_avg_price),
                count: stats.sold_count,
              }),
            })
          : null;
      box.replaceChildren(...[head, summary, rangeBar, sold].filter(Boolean));
      box.hidden = false;
    })
    .catch(() => {
      // 보조 정보이므로 실패해도 상세 화면을 방해하지 않는다.
    });
  return box;
}

/** 같은 판매자의 다른 판매 중 교재를 비동기로 불러와 상세 하단에 최대 3건 보여준다. */
function renderSellerOtherSection(post) {
  if (post.is_seller_blocked === true) return null;
  const listEl = el("ul", { className: "post-list seller-other__list" });
  const section = el(
    "section",
    { className: "seller-other", attrs: { id: "seller-other-posts", "aria-labelledby": "seller-other-title" }, hidden: true },
    el(
      "div",
      { className: "seller-other__head" },
      el("h2", { className: "post-detail__subtitle seller-other__title", attrs: { id: "seller-other-title" }, text: t("post.seller_other_posts") }),
      el("a", {
        className: "seller-other__more",
        href: `/static/user.html?id=${encodeURIComponent(post.seller.id)}`,
        text: t("post.seller_other_more"),
      }),
    ),
    listEl,
  );
  listProfilePosts(post.seller.id, { page: 1, size: 5 })
    .then(({ items }) => {
      const others = (items ?? []).filter((item) => item.id !== post.id).slice(0, 3);
      if (others.length === 0) return;
      listEl.replaceChildren(...others.map((item) => renderPostCard(item)));
      autoTranslateElements(listEl, ".post-card__title, .post-card__school");
      section.hidden = false;
    })
    .catch(() => {
      // 보조 영역이므로 실패해도 상세 화면을 방해하지 않는다.
    });
  return section;
}

/** 같은 과목·학과·교재명의 다른 판매 중 교재를 비동기로 불러와 상세 하단에 최대 3건 추천한다. */
function renderSimilarPostsSection(post) {
  const listEl = el("ul", { className: "post-list seller-other__list" });
  const section = el(
    "section",
    { className: "seller-other", attrs: { id: "similar-posts", "aria-labelledby": "similar-posts-title" }, hidden: true },
    el(
      "div",
      { className: "seller-other__head" },
      el("h2", { className: "post-detail__subtitle seller-other__title", attrs: { id: "similar-posts-title" }, text: t("post.similar_posts") }),
    ),
    listEl,
  );
  listSimilarPosts(post.id)
    .then((items) => {
      if (!Array.isArray(items) || items.length === 0) return;
      listEl.replaceChildren(...items.slice(0, 3).map((item) => renderPostCard(item)));
      autoTranslateElements(listEl, ".post-card__title, .post-card__school");
      section.hidden = false;
    })
    .catch(() => {
      // 보조 추천 영역이므로 실패해도 상세 화면을 방해하지 않는다.
    });
  return section;
}

// ---------- 모바일 하단 연락 바 ----------

/**
 * 문의할 수 있는 글(내 글·판매 완료·차단한 판매자가 아님)에만 바를 만든다.
 * - 로그인: 찜 하트 + 가격 + "쪽지로 문의하기" (오픈채팅은 보조 버튼이라 글 영역에 남긴다)
 * - 비로그인: 찜 하트 + 가격 + "로그인하고 문의하기"
 */
function setupContactBar(post, heart, contact) {
  // 다시 그릴 때(상태 변경·차단) 이전 바의 버튼은 이미 지워진 글 영역의 것이므로 비운다.
  contactBarRow.replaceChildren();
  contactBar.querySelector("#contact-error")?.remove();
  barParts = null;
  const isOwner = currentUser !== null && currentUser.id === post.seller.id;
  if (post.status !== "SOLD" && post.is_seller_blocked !== true && !isOwner && contact !== null) {
    const inquiry = contact.querySelector("#inquiry-button") ?? contact.querySelector("#login-inquiry-button");
    const error = contact.querySelector("#contact-error");
    const moved = [heart, inquiry, error].filter(Boolean).map((node) => {
      // 원래 자리를 표시해 두었다가 PC로 바뀌면 그 자리로 되돌린다.
      const marker = document.createComment("");
      node.before(marker);
      return { node, marker };
    });
    barParts = {
      heart,
      error,
      // 가격은 글 영역에도 있으므로 화면 낭독기에는 한 번만 읽히게 숨긴다.
      price: el("p", { className: "contact-bar__price", text: formatPrice(post.price), attrs: { "aria-hidden": "true" } }),
      primary:
        inquiry ?? el("a", { className: "button button--primary", href: authPageUrl(LOGIN_PAGE), text: t("post.login_to_inquire") }),
      moved,
      contact,
    };
  }
  placeContactBar();
}

/** 화면 폭에 맞춰 하트·문의 버튼을 바(모바일) 또는 글 영역(PC)에 둔다. */
function placeContactBar() {
  const onMobile = barParts !== null && mobileQuery.matches;
  if (barParts !== null) {
    const { heart, error, price, primary, moved, contact } = barParts;
    if (onMobile) {
      contactBarRow.replaceChildren(...[heart, price, primary].filter(Boolean));
      if (error) contactBar.prepend(error);
    } else {
      for (const { node, marker } of moved) marker.after(node);
    }
    // 문의 버튼을 옮긴 뒤 글 영역의 "연락하기"에 남은 것이 없으면 제목만 남지 않게 숨긴다.
    const actions = contact.querySelector(".post-detail__contact-actions");
    contact.hidden = onMobile && actions !== null && actions.children.length === 0;
  }
  contactBar.hidden = !onMobile;
  document.body.classList.toggle("has-contact-bar", onMobile);
}

// ---------- 신고·차단 ----------

/**
 * "이 글 신고"·"판매자 차단(또는 차단 해제)" 버튼과 결과 안내. 로그인한 사용자에게만, 내 글에는 없다.
 * 실제 권한 검사(본인 글·자기 자신 400)는 서버가 한다.
 */
function renderSafety(post) {
  if (currentUser === null || currentUser.id === post.seller.id) return null;
  const nickname = post.seller.nickname;

  const reportButton = el("button", { type: "button", className: "link-button", text: t("post.report_post") });
  reportButton.addEventListener("click", async () => {
    const reported = await openReportDialog({
      heading: t("post.report_post"),
      targetText: t("post.report_target", { title: post.title, nickname }),
      send: (data) => reportPost(post.id, data),
    });
    if (reported) showSafetyNotice(REPORT_DONE_TEXT);
  });

  const blockButton = post.is_seller_blocked
    ? el("button", { type: "button", className: "link-button", text: t("post.unblock_seller") })
    : el("button", { type: "button", className: "link-button link-button--danger", text: t("post.block_seller") });
  blockButton.addEventListener("click", () => (post.is_seller_blocked ? onUnblock(post) : onBlock(post)));

  return el(
    "section",
    { className: "post-detail__safety", attrs: { "aria-label": t("post.safety_aria") } },
    el("div", { className: "post-detail__safety-actions" }, reportButton, blockButton),
    el("p", { className: "safety-notice", attrs: { id: "safety-notice", role: "status" }, hidden: true }),
  );
}

async function onBlock(post) {
  if (!confirmBlock(post.seller.nickname)) return;
  await runSafetyAction(async () => {
    await blockUser(post.seller.id);
    // 서버 기준으로 다시 그려 문의·찜 버튼을 숨기고 "차단 해제"로 바꾼다.
    render(await getPost(post.id));
    showSafetyNotice(...blockDoneContent());
  });
}

async function onUnblock(post) {
  if (!confirmUnblock(post.seller.nickname)) return;
  await runSafetyAction(async () => {
    await unblockUser(post.seller.id);
    render(await getPost(post.id));
    showSafetyNotice(UNBLOCK_DONE_TEXT);
  });
}

async function runSafetyAction(task) {
  try {
    await task();
  } catch (error) {
    if (error.status === 401) {
      redirectToLogin();
      return;
    }
    // 404(그사이 탈퇴·삭제) 등은 서버 메시지를 그대로 보여준다. (다른 언어는 상태 코드별 문장 + 원문)
    const notice = document.getElementById("safety-notice");
    if (notice === null) return;
    setErrorText(notice, error.message, error.original);
    notice.hidden = false;
  }
}

function showSafetyNotice(...content) {
  const notice = document.getElementById("safety-notice");
  if (notice === null) return;
  notice.replaceChildren(...content);
  notice.hidden = false;
}

/**
 * 찜 하트. 내 글에는 없다. 판매 완료된 글은 찜해 둔 경우에만 (해제할 수 있게) 보여준다.
 * 로그인하지 않았으면 하트를 보여주고, 누르면 로그인 화면으로 보낸다.
 */
function renderWishlistButton(post, onChange = null) {
  if (currentUser !== null && currentUser.id === post.seller.id) return null;
  // 차단한 판매자의 글은 찜도 쪽지도 하지 않도록 하트를 숨긴다. (해제하면 다시 보인다)
  if (post.is_seller_blocked === true) return null;
  if (post.status === "SOLD" && post.is_wishlisted !== true) return null;
  return createWishlistButton(post, { className: "wish-button--detail", onChange });
}

let shareToastTimer = null;

function showShareToast(message) {
  let toast = document.getElementById("share-toast");
  if (!toast) {
    toast = el("p", { className: "toast toast--info", attrs: { id: "share-toast", role: "status", "aria-live": "polite" } });
    document.body.append(toast);
  }
  toast.textContent = message;
  toast.hidden = false;
  clearTimeout(shareToastTimer);
  shareToastTimer = setTimeout(() => {
    toast.hidden = true;
  }, 2400);
}

async function copyText(text) {
  if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
    await navigator.clipboard.writeText(text);
    return;
  }
  const textarea = el("textarea", { attrs: { readonly: "" } });
  textarea.value = text;
  textarea.style.position = "fixed";
  textarea.style.opacity = "0";
  document.body.append(textarea);
  textarea.select();
  const ok = document.execCommand("copy");
  textarea.remove();
  if (!ok) throw new Error("copy failed");
}

function renderShareButton(post) {
  const button = el(
    "button",
    {
      type: "button",
      className: "button share-button",
      attrs: { id: "share-button", "aria-label": t("post.share") },
    },
    icon("share"),
    el("span", { text: t("post.share") }),
  );
  button.addEventListener("click", async () => {
    const url = window.location.href;
    const summary = post.school ? `${formatPrice(post.price)} · ${post.school.name}` : formatPrice(post.price);
    if (typeof navigator.share === "function") {
      try {
        await navigator.share({ title: post.title, text: summary, url });
        return;
      } catch (error) {
        if (error?.name === "AbortError") return;
      }
    }
    try {
      await copyText(url);
      showShareToast(t("post.share_copied"));
    } catch {
      showShareToast(t("post.share_failed"));
    }
  });
  return button;
}

/**
 * 사진 영역. 사진이 없으면 null.
 * 사진을 가로로 이어 붙인 줄(track)을 한 장 너비의 칸으로 보여준다.
 * - 모바일: 손가락으로 좌우로 넘기고(scroll-snap), "1 / 3"으로 몇 번째인지 보여준다.
 * - PC: 줄이 스크롤되지 않게 두고, 아래 작은 사진 버튼을 누르면 그 사진으로 넘어간다. (이전과 같은 모습)
 * 작은 사진 버튼은 두 화면 모두에 있고, 보이는 사진과 눌린 버튼(aria-pressed)을 항상 같게 맞춘다.
 */
function renderGallery(post) {
  const images = Array.isArray(post.images) ? post.images : [];
  if (images.length === 0) return null;

  const slides = images.map((image, index) => {
    const imgEl = el("img", {
      className: "gallery__main",
      src: safeImageUrl(image.url),
      alt: t("post.photo_alt", { title: post.book_title, index: index + 1, total: images.length }),
      decoding: "async",
      attrs: { tabindex: "0", role: "button" },
    });
    const open = () => openPhotoLightbox(images, { startIndex: index, title: post.book_title });
    imgEl.addEventListener("click", open);
    imgEl.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        open();
      }
    });
    return imgEl;
  });
  const track = el("div", { className: "gallery__track" }, ...slides);
  const frame = el("div", { className: "gallery__frame" }, track);
  const gallery = el("div", { className: "gallery" }, frame);
  if (images.length === 1) return gallery;

  // 몇 번째 사진인지. 사진의 대체 글에 같은 내용이 있어 화면 낭독기에는 숨긴다.
  const counter = el("span", { className: "gallery__counter mobile-only", attrs: { "aria-hidden": "true" } });
  frame.append(counter);
  let shownIndex = -1;
  const showIndex = (index) => {
    if (index === shownIndex) return;
    shownIndex = index;
    counter.textContent = `${index + 1} / ${images.length}`;
    for (const [i, thumb] of thumbs.entries()) thumb.setAttribute("aria-pressed", String(i === index));
  };
  // 넘기는 동안 scroll이 계속 오므로, 한 프레임에 한 번만 지금 보이는 사진을 계산한다.
  let frameRequested = false;
  track.addEventListener(
    "scroll",
    () => {
      if (frameRequested) return;
      frameRequested = true;
      window.requestAnimationFrame(() => {
        frameRequested = false;
        const index = Math.round(track.scrollLeft / Math.max(1, track.clientWidth));
        showIndex(Math.min(images.length - 1, Math.max(0, index)));
      });
    },
    { passive: true },
  );

  const thumbs = images.map((image, index) => {
    const button = el(
      "button",
      {
        type: "button",
        className: "gallery__thumb",
        attrs: { "aria-label": t("post.photo_thumb_aria", { index: index + 1 }), "aria-pressed": String(index === 0) },
      },
      el("img", { src: safeImageUrl(image.thumbnail_url), alt: "", loading: "lazy" }),
    );
    button.addEventListener("click", () => {
      track.scrollTo({ left: index * track.clientWidth });
      showIndex(index);
    });
    return button;
  });
  gallery.append(el("div", { className: "gallery__thumbs" }, ...thumbs));
  showIndex(0);
  return gallery;
}

/**
 * 연락 방법 영역. 보여줄 것이 없으면 null을 돌려준다.
 * - 판매 완료: 더 연락할 이유가 없으므로 아무것도 보여주지 않는다. (이미 시작한 대화는 쪽지함에서 이어 간다)
 * - 로그인한 구매자: "문의하기"(쪽지). 내 글에는 보여주지 않는다. 서버도 400으로 막는다.
 * - 로그인하지 않음: 서버가 링크를 비워 보냈을 수 있고 쪽지도 로그인이 필요하므로 로그인을 안내한다.
 */
function renderContact(post) {
  if (post.status === "SOLD") return null;
  // 차단한 판매자에게는 서버도 문의를 막으므로(400) 버튼 대신 이유를 보여준다.
  if (post.is_seller_blocked === true) {
    return contactSection(
      el("p", {
        className: "post-detail__contact-login",
        text: t("post.blocked_seller"),
      }),
    );
  }

  const isOwner = currentUser !== null && currentUser.id === post.seller.id;
  const actions = [];
  if (currentUser !== null && !isOwner) {
    actions.push(renderInquiryButton(post));
    if (post.status === "ON_SALE" && post.price > 0) actions.push(renderOfferButton(post));
  }

  if (currentUser === null) {
    return contactSection(
      el(
        "div",
        { className: "post-detail__contact-actions" },
        el("a", {
          className: "button button--primary",
          href: authPageUrl(LOGIN_PAGE),
          text: t("post.login_to_inquire"),
          attrs: { id: "login-inquiry-button" },
        }),
      ),
      el(
        "p",
        { className: "post-detail__contact-login" },
        ...tNodes("post.login_hint", { login: el("a", { href: authPageUrl(LOGIN_PAGE), text: t("term.login") }) }),
      ),
    );
  }
  if (actions.length === 0) return null;
  return contactSection(
    el("div", { className: "post-detail__contact-actions" }, ...actions),
    el("p", { className: "form-error", attrs: { id: "contact-error", role: "alert" }, hidden: true }),
  );
}

// 누르면 대화방을 만들거나(201) 이미 있는 방(200)을 받아 대화 화면으로 이동한다.
function renderInquiryButton(post) {
  const button = el("button", {
    type: "button",
    className: "button button--primary",
    text: t("post.inquire"),
    attrs: { id: "inquiry-button" },
  });
  button.addEventListener("click", async () => {
    const errorText = document.getElementById("contact-error");
    errorText.hidden = true;
    button.disabled = true;
    try {
      const conversation = await startConversation(post.id);
      window.location.href = `/static/chat.html?id=${encodeURIComponent(conversation.id)}`;
    } catch (error) {
      if (error.status === 401) {
        redirectToLogin();
        return;
      }
      // 400(내 글, 그사이 판매 완료됨), 404(그사이 삭제됨)는 서버 메시지를 그대로 보여준다. (다른 언어는 상태 코드별 문장 + 원문)
      setErrorText(errorText, error.message, error.original);
      errorText.hidden = false;
      button.disabled = false;
    }
  });
  return button;
}

function renderOfferButton(post) {
  const button = el("button", {
    type: "button",
    className: "button",
    text: t("offer.propose_btn"),
    attrs: { id: "post-offer-button" },
  });
  button.addEventListener("click", async () => {
    const errorText = document.getElementById("contact-error");
    errorText.hidden = true;
    button.disabled = true;
    try {
      const conversation = await startConversation(post.id);
      window.location.href = `/static/chat.html?id=${encodeURIComponent(conversation.id)}&offer=1`;
    } catch (error) {
      if (error.status === 401) {
        redirectToLogin();
        return;
      }
      setErrorText(errorText, error.message, error.original);
      errorText.hidden = false;
      button.disabled = false;
    }
  });
  return button;
}

function contactSection(...content) {
  return el(
    "section",
    { className: "post-detail__contact", attrs: { "aria-label": t("post.contact_aria") } },
    el("h2", { className: "post-detail__subtitle", text: t("post.contact_title") }),
    ...content,
  );
}

function renderOwnerActions(post) {
  const nextStatuses = ALLOWED_TRANSITIONS[post.status] ?? [];

  // 판매 완료된 글은 서버가 수정을 막으므로(400) 수정 버튼을 보여주지 않는다.
  const editLink =
    post.status !== "SOLD"
      ? el("a", { className: "button", href: `/static/post-form.html?id=${encodeURIComponent(post.id)}`, text: t("common.edit") })
      : null;

  const statusButtons = nextStatuses.map((status) => {
    const isRevert = post.status === "SOLD" && status === "ON_SALE";
    const button = el("button", {
      type: "button",
      className: isRevert ? "button button--primary" : "button",
      text: isRevert ? REVERT_SOLD_LABEL : STATUS_BUTTON_LABELS[status],
    });
    button.addEventListener("click", () => onChangeStatus(post, status));
    return button;
  });

  // 판매 중인 글만 끌올할 수 있다. (3일 쿨다운 미만이면 서버가 400 안내를 돌려준다)
  const bumpButton =
    post.status === "ON_SALE"
      ? el("button", { type: "button", className: "button", text: t("post.bump"), attrs: { id: "bump-button" } })
      : null;
  if (bumpButton) bumpButton.addEventListener("click", () => onBump(post, bumpButton));

  const deleteButton = el("button", { type: "button", className: "button button--danger", text: t("common.delete") });
  deleteButton.addEventListener("click", () => onDelete(post));

  // 후기가 있어 되돌릴 수 없는 경우에도 버튼은 숨기지 않고, 누르면 서버의 409 메시지를 보여준다.
  const soldNotice =
    post.status === "SOLD"
      ? el("p", {
          className: "owner-panel__notice",
          text: t("post.sold_notice"),
        })
      : null;

  // 판매 완료된 글은 거래한 사람(구매자)을 보여주고, 후기가 없으면 바꿀 수 있게 한다. (서버에서 따로 불러온다)
  const buyerLine = post.status === "SOLD" ? el("div", { className: "owner-panel__buyer", attrs: { id: "buyer-line" } }) : null;

  ownerActions.replaceChildren(
    ...[
      soldNotice,
      buyerLine,
      el("div", { className: "owner-actions__buttons" }, ...[editLink, bumpButton, ...statusButtons, deleteButton].filter(Boolean)),
    ].filter(Boolean),
  );
  if (buyerLine !== null) loadBuyerLine(post, buyerLine);
}

async function onBump(post, button) {
  actionError.hidden = true;
  button.disabled = true;
  try {
    const updated = await bumpPost(post.id);
    render(updated);
    window.alert(t("post.bump_done"));
  } catch (error) {
    if (error.status === 401) {
      redirectToLogin();
      return;
    }
    setErrorText(actionError, error.message, error.original);
    actionError.hidden = false;
    button.disabled = false;
  }
}

async function loadBuyerLine(post, line) {
  let info;
  try {
    info = await getPostBuyer(post.id);
  } catch {
    // 구매자 정보는 보조 정보라, 불러오지 못해도 나머지 관리 기능은 그대로 쓰게 한다.
    line.remove();
    return;
  }
  const name = info.buyer === null ? t("buyer.none_short") : info.buyer.nickname;
  const parts = [el("span", { text: t("post.buyer_line", { name }) })];
  if (info.changeable) {
    const button = el("button", { type: "button", className: "link-button", text: t("post.change_buyer") });
    button.addEventListener("click", () => onChangeBuyer(post, info));
    parts.push(button);
  } else if (info.buyer !== null) {
    parts.push(el("span", { className: "owner-panel__buyer-note", text: t("post.buyer_locked") }));
  }
  line.replaceChildren(...parts);
}

// ---------- 동작 ----------

function onChangeStatus(post, status) {
  if (status === "SOLD") {
    onSell(post);
    return;
  }
  // 되돌리면 거래 기록이 지워져 구매자가 후기를 남길 수 없게 되므로 한 번 확인한다.
  if (
    post.status === "SOLD" &&
    !window.confirm(t("post.confirm_revert"))
  ) {
    return;
  }
  runAction(async () => {
    const updated = await changePostStatus(post.id, status);
    // 서버가 돌려준 최신 글로 배지, 버튼, 수정 시각, 연락 버튼을 다시 그린다.
    render(updated);
  });
}

/** 판매 완료: 거래한 사람을 고르는 창을 띄운다. 후기가 남으면 되돌릴 수 없어 창 안에서 한 번 더 알린다. */
function onSell(post) {
  runAction(async () => {
    const info = await getPostBuyer(post.id);
    const updated = await openBuyerDialog({
      heading: t("post.status_to.SOLD"),
      intro: t("post.sell_intro"),
      candidates: info.candidates,
      currentBuyer: null,
      preselect: false,
      submitText: t("post.sell_submit"),
      send: (buyerId) => changePostStatus(post.id, "SOLD", buyerId),
    });
    // 취소했으면 그대로 두고 버튼만 다시 켠다.
    if (updated === null) {
      setBusy(false);
      return;
    }
    render(updated);
  });
}

/** 잘못 고른 구매자를 다른 사람이나 "선택 안 함"으로 바꾼다. 후기가 하나라도 있으면 서버가 409로 막는다. */
function onChangeBuyer(post, info) {
  runAction(async () => {
    const changed = await openBuyerDialog({
      heading: t("post.change_buyer"),
      intro: t("post.change_buyer_intro"),
      candidates: info.candidates,
      currentBuyer: info.buyer,
      preselect: true,
      submitText: t("post.change_submit"),
      send: (buyerId) => changePostBuyer(post.id, buyerId),
    });
    if (changed === null) {
      setBusy(false);
      return;
    }
    render(await getPost(post.id));
  });
}

function onDelete(post) {
  if (!window.confirm(t("post.confirm_delete"))) return;

  runAction(async () => {
    await deletePost(post.id);
    // replace를 써서, 뒤로 가기를 눌렀을 때 삭제된 글 화면이 다시 나오지 않게 한다.
    window.location.replace(HOME_PAGE);
  });
}

/**
 * 상태 변경·삭제의 공통 처리: 중복 클릭 방지, 에러 표시, 토큰 만료 처리.
 * 성공하면 task가 화면을 다시 그리거나 이동하므로 버튼을 다시 켜지 않는다.
 */
async function runAction(task) {
  hideActionError();
  setBusy(true);
  try {
    await task();
  } catch (error) {
    if (error.status === 401) {
      // 토큰이 만료되었다. (api.js가 토큰을 이미 지웠다) 로그인 후 이 글로 돌아오게 한다.
      redirectToLogin();
      return;
    }
    // 400(바꿀 수 없는 상태), 403(남의 글), 404(이미 삭제된 글), 409(후기가 있어 되돌릴 수 없음)는 서버 메시지를 그대로 보여준다.
    // 다른 언어 화면에서는 상태 코드별 문장 + 한국어 원문이다.
    setErrorText(actionError, error.message, error.original);
    actionError.hidden = false;
    setBusy(false);
  }
}

function setBusy(isBusy) {
  for (const button of ownerActions.querySelectorAll("button")) button.disabled = isBusy;
}

function hideActionError() {
  actionError.textContent = "";
  actionError.hidden = true;
}
