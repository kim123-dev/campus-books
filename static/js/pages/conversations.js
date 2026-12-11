// 쪽지함 화면: 내가 구매자나 판매자로 참여한 대화방 목록(최신 메시지순). 로그인이 필요하다.
// 대화방을 왼쪽으로 슬라이드하면 차단·삭제 버튼이, 꾹 누르거나 우클릭하면 차단·삭제·신고 메뉴가 열린다.
// 페이지 번호는 주소창(?page=2)에 저장한다. 새로고침과 뒤로 가기에도 같은 페이지가 나오게 하기 위해서다.
import { blockUser, leaveConversation, listConversations, reportUser } from "../api.js";
import { redirectToLogin, refreshUnreadBadge, renderHeader } from "../auth.js";
import { t } from "../i18n.js";
import {
  REPORT_DONE_TEXT,
  blockDoneContent,
  confirmBlock,
  confirmLeave,
  openActionMenu,
  openReportDialog,
} from "../safety.js";
import { getToken } from "../token.js";
import { el, EMPTY_MESSAGES_IMAGE, EMPTY_SEARCH_IMAGE, formatShortDate, renderConversationSkeletons, renderEmptyState, renderPagination, setErrorText, statusBadge } from "../ui.js";

// 홈 화면(index.js)과 동일하게 한 페이지에 10개씩 나눠 길어지지 않게 한다.
const PAGE_SIZE = 10;
const MAX_BADGE_COUNT = 99;

const filterForm = document.getElementById("inbox-filter-form");
const searchInput = document.getElementById("inbox-q");
const unreadToggle = document.getElementById("inbox-unread-toggle");
const summary = document.getElementById("result-summary");
const listError = document.getElementById("list-error");
const emptyActions = document.getElementById("empty-actions");
const list = document.getElementById("conversation-list");
const pagination = document.getElementById("pagination");
const notice = document.getElementById("inbox-notice");

// 응답이 늦게 도착한 이전 요청이 최신 결과를 덮어쓰지 않도록 요청마다 번호를 붙인다.
let latestRequestId = 0;
// 한 번에 한 대화방만 슬라이드 열린 상태를 유지한다.
let closeOpenSwipe = null;
const SWIPE_BTN_WIDTH = 72;
const LONG_PRESS_MS = 480;

init();

async function init() {
  // 로그인하지 않았으면 로그인 화면으로 보낸다. 로그인 후 이 화면으로 돌아온다.
  if (!getToken()) {
    redirectToLogin();
    return;
  }

  // 헤더(/users/me)를 기다리지 않고 목록을 함께 요청한다. 왕복 한 번만큼 빨리 뜬다.
  // 토큰이 만료됐으면 목록이 401을 받아 load가 로그인 화면으로 보내고, 서버 연결 실패도 load가 안내한다.
  // 뒤로 가기/앞으로 가기로 주소가 바뀌면 그 페이지를 다시 불러온다.
  window.addEventListener("popstate", load);
  filterForm?.addEventListener("submit", (event) => {
    event.preventDefault();
    applyFilters({ q: searchInput?.value.trim() ?? "", unreadOnly: readFilters().unreadOnly });
  });
  unreadToggle?.addEventListener("click", () => {
    const current = readFilters();
    applyFilters({ q: searchInput?.value.trim() ?? current.q, unreadOnly: !current.unreadOnly });
  });
  document.addEventListener("pointerdown", (event) => {
    if (closeOpenSwipe && !event.target.closest(".conversation-swipe")) {
      closeOpenSwipe();
    }
  });
  const [me] = await Promise.all([renderHeader(document.getElementById("site-header")), load()]);
  // renderHeader는 401이면 토큰을 지우고 null을 돌려준다. (목록 요청보다 늦게 알게 된 경우)
  if (me === null && !getToken()) redirectToLogin();
}

// ---------- 불러오기와 그리기 ----------

function readFilters() {
  const params = new URLSearchParams(window.location.search);
  return {
    // page는 서버가 검증한다. (0이나 문자이면 422 메시지를 보여준다)
    page: params.get("page") ?? "1",
    q: (params.get("q") ?? "").trim(),
    unreadOnly: params.get("unread_only") === "1",
  };
}

function syncFilterControls({ q, unreadOnly }) {
  if (searchInput) searchInput.value = q;
  if (unreadToggle) unreadToggle.setAttribute("aria-pressed", String(unreadOnly));
}

function buildUrl({ page = 1, q = "", unreadOnly = false }) {
  const params = new URLSearchParams();
  if (q) params.set("q", q);
  if (unreadOnly) params.set("unread_only", "1");
  if (page > 1) params.set("page", String(page));
  const qs = params.toString();
  return qs ? `?${qs}` : window.location.pathname;
}

function applyFilters({ q, unreadOnly }) {
  history.pushState(null, "", buildUrl({ page: 1, q, unreadOnly }));
  load();
}

async function load() {
  const requestId = ++latestRequestId;
  const filters = readFilters();
  syncFilterControls(filters);
  summary.classList.add("visually-hidden");
  summary.textContent = t("common.loading");
  listError.hidden = true;
  emptyActions.hidden = true;
  renderConversationSkeletons(list, 4);
  pagination.replaceChildren();

  const query = { page: filters.page, size: PAGE_SIZE };
  if (filters.unreadOnly) query.unread_only = "true";
  if (filters.q) query.q = filters.q;

  let data;
  try {
    data = await listConversations(query);
  } catch (error) {
    if (requestId !== latestRequestId) return;
    if (error.status === 401) {
      redirectToLogin();
      return;
    }
    showError(error.fieldErrors?.page ?? error.message, error.fieldErrors?.page ? error.fieldOriginals?.page : error.original);
    return;
  }
  if (requestId !== latestRequestId) return;
  render(data, filters);
}

function render({ items, total, page, size }, filters = readFilters()) {
  summary.classList.remove("visually-hidden");
  const totalPages = Math.max(1, Math.ceil(total / size));
  const hasFilter = Boolean(filters.q || filters.unreadOnly);

  if (total === 0) {
    list.replaceChildren();
    renderEmptyState(summary, hasFilter ? t("inbox.empty_filtered") : t("inbox.empty"), {
      image: hasFilter ? EMPTY_SEARCH_IMAGE : EMPTY_MESSAGES_IMAGE,
    });
    emptyActions.hidden = hasFilter;
    return;
  }

  summary.textContent =
    items.length === 0
      ? t("inbox.page_empty", { total, pages: totalPages })
      : t("inbox.total", { count: total });
  list.replaceChildren(...items.map(renderConversationCard));
  renderPagination(pagination, page, totalPages, goToPage);
}

/** 대화방 카드 하나(li). 누르면 대화 화면으로 간다. */
function renderConversationCard(conversation) {
  const { post, partner, my_role: role, last_message: last, unread_count: unread } = conversation;
  const unreadText = unread > MAX_BADGE_COUNT ? `${MAX_BADGE_COUNT}+` : String(unread);

  // 글이 삭제되면 서버가 post를 null로 준다. 대화 기록은 남아 있으므로 카드는 그대로 보여준다.
  const postLine = post
    ? el("p", { className: "conversation-card__post" }, statusBadge(post.status), el("span", { text: post.title }))
    : el("p", { className: "conversation-card__post conversation-card__post--deleted", text: t("common.post_deleted") });

  // 사진만 보낸 메시지는 내용이 비어 있으므로 "사진"이라고 보여준다.
  const photo = t("term.photo");
  const lastText = last?.has_image ? (last.content ? `${photo} · ${last.content}` : photo) : last?.content;
  const preview = last
    ? el("p", { className: "conversation-card__preview", text: `${last.is_mine ? t("common.me_prefix") : ""}${lastText}` })
    : el("p", { className: "conversation-card__preview conversation-card__preview--empty", text: t("inbox.no_messages") });

  // 점 3개 버튼 대신 왼쪽 슬라이드(차단·삭제)와 꾹 누르기/우클릭(차단·삭제·신고)으로 조작한다.
  const swipeButtons = [];
  if (!partner.withdrawn) {
    const blockBtn = el("button", {
      type: "button",
      className: "conversation-swipe__btn conversation-swipe__btn--block",
      text: t("term.block"),
    });
    blockBtn.addEventListener("click", async () => {
      closeOpenSwipe?.();
      await performBlock(conversation);
    });
    swipeButtons.push(blockBtn);
  }
  const deleteBtn = el("button", {
    type: "button",
    className: "conversation-swipe__btn conversation-swipe__btn--delete",
    text: t("common.delete"),
  });
  deleteBtn.addEventListener("click", async () => {
    closeOpenSwipe?.();
    await performDelete(conversation);
  });
  swipeButtons.push(deleteBtn);

  const actionsTray = el("div", { className: "conversation-swipe__actions" }, ...swipeButtons);
  const maxSwipe = swipeButtons.length * SWIPE_BTN_WIDTH;

  const card = el(
    "a",
    {
      className: `card conversation-card conversation-swipe__content${unread > 0 ? " conversation-card--unread" : ""}`,
      href: `/static/chat.html?id=${encodeURIComponent(conversation.id)}`,
    },
    el(
      "div",
      { className: "conversation-card__top" },
      el("span", { className: "conversation-card__partner", text: partner.nickname }),
      el("span", { className: "conversation-card__role", text: role === "BUYER" ? t("inbox.role_buyer") : t("inbox.role_seller") }),
      el("span", { className: "conversation-card__time", text: formatShortDate(last?.created_at ?? conversation.last_message_at) }),
    ),
    postLine,
    el(
      "div",
      { className: "conversation-card__bottom" },
      preview,
      unread > 0
        ? el(
            "span",
            { className: "count-badge" },
            // span의 aria-label은 화면 낭독기가 무시하는 경우가 많아, 보이지 않는 글자로 뜻을 붙인다.
            // 언어마다 숫자 위치가 달라 문장 하나로 읽히게 하고, 보이는 숫자는 낭독기에서 숨긴다.
            el("span", { className: "visually-hidden", text: t("inbox.unread_aria", { count: unread }) }),
            el("span", { text: unreadText, attrs: { "aria-hidden": "true" } }),
          )
        : null,
    ),
  );

  const itemEl = el("li", { className: "conversation-list__item conversation-swipe" }, actionsTray, card);
  attachSwipeAndLongPress(itemEl, card, maxSwipe, () => openCardMenu(conversation, card));
  return itemEl;
}

/** 왼쪽 슬라이드(차단·삭제)와 꾹 누르기/우클릭(차단·삭제·신고) 제스처를 카드에 연결한다. */
function attachSwipeAndLongPress(itemEl, card, maxSwipe, onLongPress) {
  let offset = 0;
  let startX = 0;
  let startY = 0;
  let startOffset = 0;
  let pointerId = null;
  let dragging = false;
  let axisLocked = null; // "x" | "y" | null
  let suppressClick = false;
  let longPressTimer = 0;
  let longPressFired = false;

  const setOffset = (next, animate = true) => {
    offset = Math.max(0, Math.min(maxSwipe, next));
    card.classList.toggle("is-dragging", !animate);
    card.style.transform = offset > 0 ? `translateX(-${offset}px)` : "";
    itemEl.classList.toggle("is-swiped", offset > 0);
  };

  const closeSelf = () => {
    setOffset(0, true);
    if (closeOpenSwipe === closeSelf) closeOpenSwipe = null;
  };

  const openSelf = () => {
    if (closeOpenSwipe && closeOpenSwipe !== closeSelf) closeOpenSwipe();
    setOffset(maxSwipe, true);
    closeOpenSwipe = closeSelf;
  };

  const clearLongPress = () => {
    window.clearTimeout(longPressTimer);
    longPressTimer = 0;
  };

  card.addEventListener("pointerdown", (event) => {
    if (event.pointerType === "mouse" && event.button !== 0) return;
    if (closeOpenSwipe && closeOpenSwipe !== closeSelf) closeOpenSwipe();
    pointerId = event.pointerId;
    startX = event.clientX;
    startY = event.clientY;
    startOffset = offset;
    dragging = false;
    axisLocked = null;
    longPressFired = false;
    clearLongPress();
    longPressTimer = window.setTimeout(() => {
      longPressFired = true;
      suppressClick = true;
      closeSelf();
      onLongPress();
    }, LONG_PRESS_MS);
  });

  card.addEventListener("pointermove", (event) => {
    if (pointerId !== event.pointerId) return;
    const dx = event.clientX - startX;
    const dy = event.clientY - startY;
    if (Math.abs(dx) > 8 || Math.abs(dy) > 8) clearLongPress();
    if (axisLocked === null && (Math.abs(dx) > 10 || Math.abs(dy) > 10)) {
      axisLocked = Math.abs(dx) > Math.abs(dy) * 1.15 ? "x" : "y";
    }
    if (axisLocked !== "x") return;
    if (!dragging) {
      dragging = true;
      try {
        card.setPointerCapture(event.pointerId);
      } catch {
        // 캡처 미지원 환경 무시
      }
    }
    setOffset(startOffset - dx, false);
  });

  const finishPointer = (event) => {
    if (pointerId !== event.pointerId) return;
    pointerId = null;
    clearLongPress();
    if (!dragging) return;
    dragging = false;
    suppressClick = true;
    if (offset >= maxSwipe * 0.38) openSelf();
    else closeSelf();
  };

  card.addEventListener("pointerup", finishPointer);
  card.addEventListener("pointercancel", finishPointer);

  // PC 우클릭 및 모바일 길게 누르기 기본 메뉴 대신 차단·삭제·신고 메뉴를 연다.
  card.addEventListener("contextmenu", (event) => {
    event.preventDefault();
    clearLongPress();
    if (longPressFired) return;
    closeSelf();
    onLongPress();
  });

  card.addEventListener("click", (event) => {
    if (suppressClick) {
      event.preventDefault();
      suppressClick = false;
      return;
    }
    if (offset > 0) {
      event.preventDefault();
      closeSelf();
    }
  });
}

// ---------- 카드 메뉴: 차단·삭제·신고 ----------

async function performBlock(conversation) {
  const { partner } = conversation;
  if (!confirmBlock(partner.nickname)) return;
  await runAction(() => blockUser(partner.id), () => showNotice(...blockDoneContent()));
}

async function performDelete(conversation) {
  const { partner } = conversation;
  if (!confirmLeave(partner.nickname)) return;
  await runAction(
    () => leaveConversation(conversation.id),
    () => {
      // 이 방이 빠졌으니 목록을 다시 받는다. (페이지 수·전체 개수가 바뀐다) 쪽지 배지도 함께 줄어든다.
      showNotice(t("inbox.left"));
      load();
      refreshUnreadBadge();
    },
  );
}

async function openCardMenu(conversation, focusTarget) {
  const { partner } = conversation;
  // 탈퇴한 상대는 차단·신고할 사람이 없으므로 삭제만 둔다.
  const items = [];
  if (!partner.withdrawn) items.push({ key: "block", label: t("term.block") });
  items.push({ key: "leave", label: t("common.delete"), danger: true });
  if (!partner.withdrawn) items.push({ key: "report", label: t("safety.report_user") });

  const choice = await openActionMenu({ heading: t("inbox.menu_heading", { nickname: partner.nickname }), items });
  if (choice === "report") {
    const reported = await openReportDialog({
      heading: t("safety.report_user"),
      targetText: t("inbox.report_target", { nickname: partner.nickname }),
      send: (data) => reportUser(partner.id, data),
    });
    if (reported) showNotice(REPORT_DONE_TEXT);
  } else if (choice === "block") {
    await performBlock(conversation);
  } else if (choice === "leave") {
    await performDelete(conversation);
  }
  if (focusTarget?.isConnected) focusTarget.focus();
}

async function runAction(action, onDone) {
  try {
    await action();
  } catch (error) {
    if (error.status === 401) {
      redirectToLogin();
      return;
    }
    setErrorText(notice, error.message, error.original);
    notice.hidden = false;
    return;
  }
  onDone();
}

function showNotice(...content) {
  notice.replaceChildren(...content);
  notice.hidden = false;
}

function goToPage(page) {
  const { q, unreadOnly } = readFilters();
  history.pushState(null, "", buildUrl({ page, q, unreadOnly }));
  load();
  window.scrollTo({ top: 0 });
}

function showError(message, original = null) {
  list.replaceChildren();
  summary.classList.remove("visually-hidden");
  summary.textContent = "";
  setErrorText(listError, message, original);
  listError.hidden = false;
}
