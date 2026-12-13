// 화면 요소를 만드는 공통 함수와 표시 형식.
// HTML 문자열을 해석해 요소를 만드는 API는 쓰지 않고, 값은 항상 textContent로 넣는다.
// 글 제목처럼 사용자가 입력한 값에 <script>가 들어 있어도 글자로만 보이고 실행되지 않기 때문이다.
// (tests/test_static.py가 이 규칙을 검사한다)
// 화면 문구는 i18n.js의 t()로 언어에 맞게 가져온다.
import { LANG, formatDateWith, formatNumber, formatRelative, t } from "./i18n.js";

/**
 * DOM 요소를 만든다.
 * - props.text: textContent로 넣는다.
 * - props.attrs: setAttribute로 넣는다.
 * - 그 밖의 props(className, href, type, disabled 등): 요소의 속성으로 넣는다.
 * - children: Node 또는 문자열. 문자열은 append가 텍스트 노드로 만든다.
 */
export function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  const { text, attrs, ...rest } = props;
  Object.assign(node, rest);
  if (attrs) {
    for (const [name, value] of Object.entries(attrs)) node.setAttribute(name, value);
  }
  if (text !== undefined && text !== null) node.textContent = String(text);
  node.append(...children.filter((child) => child !== null && child !== undefined && child !== false));
  return node;
}

// 모바일 화면 기준. style.css의 @media (max-width: 767.98px)와 같은 값이어야 한다. (tests/test_static.py가 확인)
export const MOBILE_QUERY = "(max-width: 767.98px)";

const SVG_NS = "http://www.w3.org/2000/svg";
// 하단 탭 바, 검색·필터 버튼, 설치 안내의 아이콘 (24×24 선 아이콘)
const ICON_PATHS = {
  home: "M3.5 10.5 12 3.5l8.5 7V20a1 1 0 0 1-1 1H15v-6H9v6H4.5a1 1 0 0 1-1-1z",
  heart: "M12 20.5s-7.5-4.6-7.5-10.2A4.3 4.3 0 0 1 12 7.6a4.3 4.3 0 0 1 7.5 2.7c0 5.6-7.5 10.2-7.5 10.2z",
  plus: "M12 5v14M5 12h14",
  // 종이비행기(보내기)
  send: "M21 3 10.5 13.5M21 3l-6.5 18-4-7.5-7.5-4z",
  chat: "M4 5.5h16v11H9l-5 4z",
  user: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4.5 20.5c0-3.6 3.4-5.5 7.5-5.5s7.5 1.9 7.5 5.5",
  search: "M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4",
  bell: "M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 2h-15zM10 20.5a2 2 0 0 0 4 0",
  filter: "M4 7h16M7 12h10M10 17h4",
  share: "M12 3.5v11M8 7.5l4-4 4 4M8 10.5H6v10h12v-10h-2", // iOS Safari의 공유 버튼 모양 (설치 안내)
  globe: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3.5 9h17M3.5 15h17M12 3c-2.4 2.5-3.6 5.5-3.6 9s1.2 6.5 3.6 9c2.4-2.5 3.6-5.5 3.6-9S14.4 5.5 12 3z", // 언어 선택
};

/** 선 아이콘(svg). HTML 문자열 없이 createElementNS로 만든다. 꾸밈용이라 화면 낭독기에서는 숨긴다. */
export function icon(name) {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("focusable", "false");
  svg.setAttribute("class", `icon icon--${name}`);
  const path = document.createElementNS(SVG_NS, "path");
  path.setAttribute("d", ICON_PATHS[name]);
  svg.append(path);
  return svg;
}

// 서버가 주는 값(ON_SALE 등)의 화면 이름. i18n.js가 사전을 받은 뒤에 이 모듈이 실행되므로 바로 t()를 쓸 수 있다.
export const STATUS_LABELS = {
  ON_SALE: t("enum.status.ON_SALE"),
  RESERVED: t("enum.status.RESERVED"),
  SOLD: t("enum.status.SOLD"),
};

export const CONDITION_LABELS = {
  GOOD: t("enum.condition.GOOD"),
  FAIR: t("enum.condition.FAIR"),
  POOR: t("enum.condition.POOR"),
};

// 후기 기한이 이 일수 이하로 남으면 "D-3" 작은 배지를 붙인다. (알림 판과 알림 화면이 함께 쓴다)
export const REVIEW_DUE_SOON_DAYS = 3;

/** 후기 알림의 기한 배지 글자("D-3"). 기한이 넉넉하면 null. days: 서버가 올림한 남은 일수 */
export function reviewDueText(days) {
  return days <= REVIEW_DUE_SOON_DAYS ? t("bell.review_due", { days }) : null;
}

// 가격은 모든 언어에서 "12,000원"으로 쓴다. 원화만 다루는 서비스라 단위를 바꾸지 않고, 숫자 형식만 언어에 맞춘다.
export function formatPrice(price) {
  return price === 0 ? t("term.free") : t("format.price", { price: formatNumber(price) });
}

// 서버(SQLite)는 UTC 시간을 시간대 표시 없이 돌려준다.
// 그대로 Date에 넣으면 브라우저가 현지 시간으로 오해하므로, 시간대가 없으면 UTC(Z)로 본다.
// 한국어는 예전 형식("2026.11.06 14:20")을 그대로 쓰고, 다른 언어는 그 언어의 날짜 형식("Nov 6, 2026, 14:20")을 쓴다.
export function formatDate(isoText) {
  const date = parseServerDate(isoText);
  if (date === null) return "";
  if (LANG !== "ko") return formatDateWith(date, { year: "numeric", month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
  return `${formatDateOnlyKo(date)} ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}

/**
 * 목록 행의 짧은 시간 ("3시간 전", "3 hours ago", "3小时前"). 일주일이 지나면 날짜만 쓴다.
 * 좁은 행에서도 잘리지 않도록 짧게 쓰고, 정확한 시각은 <time>의 title로 남긴다.
 */
export function formatAgo(isoText, now = Date.now()) {
  const date = parseServerDate(isoText);
  if (date === null) return "";
  const minutes = Math.max(1, Math.floor((now - date.getTime()) / 60000));
  if (minutes < 60) return formatRelative(-minutes, "minute");
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return formatRelative(-hours, "hour");
  const days = Math.floor(hours / 24);
  if (days < 7) return formatRelative(-days, "day");
  return formatDateOnly(isoText);
}

/** 날짜만 ("2026.11.06", "Nov 6, 2026"). 가입일·차단일처럼 시각이 필요 없는 곳에 쓴다. */
export function formatDateOnly(isoText) {
  const date = parseServerDate(isoText);
  if (date === null) return "";
  if (LANG !== "ko") return formatDateWith(date, { year: "numeric", month: "short", day: "numeric" });
  return formatDateOnlyKo(date);
}

function formatDateOnlyKo(date) {
  return `${date.getFullYear()}.${pad2(date.getMonth() + 1)}.${pad2(date.getDate())}`;
}

/**
 * 쪽지처럼 시각이 자주 보이는 곳에 쓰는 짧은 형식.
 * 오늘이면 "14:20", 올해면 "11.08 14:20", 그 밖에는 formatDate와 같다.
 */
export function formatShortDate(isoText) {
  const date = parseServerDate(isoText);
  if (date === null) return "";
  const now = new Date();
  const time = `${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
  if (date.toDateString() === now.toDateString()) return time;
  if (date.getFullYear() === now.getFullYear()) {
    if (LANG !== "ko") return formatDateWith(date, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
    return `${pad2(date.getMonth() + 1)}.${pad2(date.getDate())} ${time}`;
  }
  return formatDate(isoText);
}

/** 정지 안내처럼 "언제까지"를 알려줄 때 쓰는 형식. "11월 16일 14:00" (해가 다르면 연도도) */
export function formatMonthDayTime(isoText) {
  const date = parseServerDate(isoText);
  if (date === null) return "";
  const otherYear = date.getFullYear() !== new Date().getFullYear();
  if (LANG !== "ko") {
    return formatDateWith(date, { ...(otherYear ? { year: "numeric" } : {}), month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
  }
  const year = otherYear ? `${date.getFullYear()}년 ` : "";
  return `${year}${date.getMonth() + 1}월 ${date.getDate()}일 ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}

export function parseServerDate(isoText) {
  if (typeof isoText !== "string") return null;
  const hasZone = /(Z|[+-]\d{2}:?\d{2})$/.test(isoText);
  const date = new Date(hasZone ? isoText : `${isoText}Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}

function pad2(n) {
  return String(n).padStart(2, "0");
}

export function statusBadge(status) {
  return el("span", {
    className: `badge badge--${status.toLowerCase()}`,
    text: STATUS_LABELS[status] ?? status,
  });
}

/** 폼 안의 모든 필드 에러와 공통 에러를 지운다. */
export function clearFormErrors(form, generalErrorEl) {
  for (const node of form.querySelectorAll("[data-error-for]")) {
    node.textContent = "";
    node.hidden = true;
  }
  for (const input of form.querySelectorAll("[aria-invalid]")) input.removeAttribute("aria-invalid");
  if (generalErrorEl) {
    generalErrorEl.textContent = "";
    generalErrorEl.hidden = true;
  }
}

/**
 * ApiError를 폼에 표시한다.
 * 해당 입력칸이 있는 필드 에러는 칸 아래에, 나머지는 공통 에러 영역에 보여준다.
 * 한국어가 아닌 화면에서 서버의 한국어 문장을 번역 문장으로 바꿨으면, 원문을 아래에 작게 붙인다.
 */
export function showFormErrors(form, generalErrorEl, error) {
  const leftover = [];
  const leftoverOriginals = [];
  const originals = error.fieldOriginals ?? {};
  for (const [field, message] of Object.entries(error.fieldErrors ?? {})) {
    const slot = form.querySelector(`[data-error-for="${CSS.escape(field)}"]`);
    if (slot) {
      setErrorText(slot, message, originals[field]);
      slot.hidden = false;
      form.elements.namedItem(field)?.setAttribute("aria-invalid", "true");
    } else {
      leftover.push(message);
      if (originals[field]) leftoverOriginals.push(originals[field]);
    }
  }
  const hasFieldErrors = Object.keys(error.fieldErrors ?? {}).length > 0;
  let general = "";
  let generalOriginal = null;
  if (leftover.length > 0) {
    general = leftover.join(" ");
    generalOriginal = leftoverOriginals.join(" ") || null;
  } else if (!hasFieldErrors) {
    general = error.message;
    generalOriginal = error.original ?? null;
  }
  if (generalErrorEl && general) {
    setErrorText(generalErrorEl, general, generalOriginal);
    generalErrorEl.hidden = false;
  }
}

/**
 * 상황을 아는 화면이 "상태 코드별 일반 문장" 대신 더 정확한 번역 문장을 쓰게 한다. (예: 로그인 화면의 401 → "이메일 또는 비밀번호…")
 * 원문이 없으면(한국어 화면이거나 서버 문장이 아닌 오류) 그대로 돌려주므로, 한국어 화면은 서버 문장을 그대로 보여준다.
 * 돌려주는 값은 showFormErrors에 그대로 넘길 수 있다.
 */
export function withContextMessage(error, key) {
  if (!error.original) return error;
  return {
    status: error.status,
    message: t(key),
    original: error.original,
    fieldErrors: error.fieldErrors,
    fieldOriginals: error.fieldOriginals,
  };
}

/**
 * 오류 문구를 넣는다. original(서버가 보낸 한국어 원문)이 있으면 그 아래에 작은 회색 글씨로 붙인다.
 * 번역 문장은 상태 코드로만 고른 일반 문장이라, 원문이 있어야 정확한 사유를 알 수 있기 때문이다.
 * 화면별 오류 표시는 각 화면을 번역할 때(2~5단계) 이 함수로 바꾼다.
 */
export function setErrorText(node, message, original = null) {
  if (!original) {
    node.textContent = message;
    return;
  }
  node.replaceChildren(message, el("small", { className: "error-original", text: original, attrs: { lang: "ko" } }));
}

/**
 * 주소의 ?id= 값을 글 번호로 읽는다. 1 이상의 정수가 아니면 null.
 * 숫자가 아닌 id로 요청하면 서버는 "정수로 입력해 주세요."(422)를 주는데, 화면에서는 뜻이 통하지 않아
 * 상세·수정 화면이 요청 전에 같은 규칙으로 걸러낸다.
 */
export function readPostIdFromUrl() {
  const raw = new URLSearchParams(window.location.search).get("id");
  return raw !== null && /^[1-9]\d*$/.test(raw) ? raw : null;
}

// ---------- 빈 화면 (목록·찜·쪽지·알림·내 글이 함께 쓴다) ----------

// 빈 화면 그림. width·height는 파일의 실제 크기다(화면에서는 CSS로 줄인다).
/** 글이 하나도 없을 때 (목록, 내 글) */
export const EMPTY_POSTS_IMAGE = { src: "/static/img/empty-posts.webp", width: 400, height: 305 };
/** 찜한 글이 없을 때 */
export const EMPTY_WISHLIST_IMAGE = { src: "/static/img/empty-wishlist.webp", width: 400, height: 305 };
/** 쪽지 대화가 없을 때 */
export const EMPTY_MESSAGES_IMAGE = { src: "/static/img/empty-messages.webp", width: 400, height: 305 };
/** 검색·필터 결과가 없을 때 (글이 아예 없을 때와 구분한다) */
export const EMPTY_SEARCH_IMAGE = { src: "/static/img/empty-search.webp", width: 400, height: 305 };
/** 찾는 교재 알림을 받은 적이 없을 때 */
export const EMPTY_ALERTS_IMAGE = { src: "/static/img/empty-alerts.webp", width: 400, height: 305 };

/**
 * 빈 화면 안내를 container 안에 그린다. image를 주면 문구 위 가운데에 그림을 둔다.
 * 그림은 꾸밈이라 alt를 비우고 화면 낭독기에서 숨긴다. 문구만 읽히면 뜻이 전해지기 때문이다.
 * width·height를 넣어 두면 그림을 받기 전에도 자리를 잡아, 그림이 뜰 때 아래 내용이 밀리지 않는다.
 * @param {{src: string, width: number, height: number} | null} image
 */
export function renderEmptyState(container, text, { image = null } = {}) {
  const picture =
    image === null
      ? null
      : el("img", {
          className: "empty-state__image",
          src: image.src,
          alt: "",
          width: image.width,
          height: image.height,
          decoding: "async",
          attrs: { "aria-hidden": "true" },
        });
  container.replaceChildren(...(picture ? [picture] : []), text);
}

// ---------- 판매글 카드와 페이지 이동 (목록 화면과 내 정보 화면이 함께 쓴다) ----------

/** 사진이 없는 글에 보여줄 기본 그림 */
export const PLACEHOLDER_IMAGE = "/static/img/book-placeholder.svg";

/**
 * 서버가 준 사진 주소가 이미지 전용 경로(/images/...)일 때만 쓴다. 그 밖의 값이면 기본 그림.
 * 서버가 만든 주소만 오지만, 화면도 img의 src에 엉뚱한 주소가 들어가지 않게 한 번 더 막는다.
 */
export function safeImageUrl(url) {
  return typeof url === "string" && /^\/images\/[0-9a-f]{32}(_thumb)?\.webp$/.test(url) ? url : PLACEHOLDER_IMAGE;
}

/**
 * 판매글 카드 하나(li). 누르면 상세 화면으로 간다.
 * @param {{action?: Node|null}} options action: 카드 위에 겹쳐 놓을 버튼(찜 하트).
 *   카드 전체가 링크라 그 안에 버튼을 넣을 수 없으므로(HTML 규칙), 링크 옆에 두고 CSS로 사진 위에 겹친다.
 */
export function renderPostCard(post, { action = null } = {}) {
  // 카드 안의 제목이 링크 이름이 되므로, 사진은 꾸밈 요소로 두어(alt="") 화면 낭독기가 두 번 읽지 않게 한다.
  const thumbnail = el("img", {
    className: "post-card__thumb",
    src: safeImageUrl(post.thumbnail_url),
    alt: "",
    loading: "lazy",
    decoding: "async",
    width: 400,
    height: 300,
  });
  // 정확한 시각은 마우스를 올리면 보이게 title에 둔다. 끌올된 글은 "끌올 3분 전"처럼 보여준다.
  const displayTime = post.bumped_at ?? post.created_at;
  const time = el("time", {
    className: "post-card__meta",
    text: post.bumped_at ? t("card.bumped", { ago: formatAgo(post.bumped_at) }) : formatAgo(post.created_at),
    attrs: { datetime: displayTime, title: formatDate(displayTime) },
  });
  return el(
    "li",
    { className: "post-list__item" },
    el(
      "a",
      { className: "card post-card", href: `/static/post.html?id=${encodeURIComponent(post.id)}` },
      thumbnail,
      // 글자 묶음: 제목(최대 2줄) / 상태·책 상태·시간 / 학교·학과 / 하단(가격 좌측 · 동네/거리 우측)
      el(
        "div",
        { className: "post-card__body" },
        el("h2", { className: "post-card__title", text: post.title }),
        el(
          "div",
          { className: "post-card__top" },
          statusBadge(post.status),
          el("span", { className: "post-card__condition", text: t("card.condition", { condition: CONDITION_LABELS[post.condition] ?? post.condition }) }),
          el("span", { className: "post-card__sep", text: "·", attrs: { "aria-hidden": "true" } }),
          time,
        ),
        // 학교·학과가 있는 글만: 원문 그대로 작은 회색 한 줄로 표시
        post.school
          ? el("p", {
              className: "post-card__school",
              text: post.department ? `${post.school.name} · ${post.department.name}` : post.school.name,
            })
          : null,
        el(
          "div",
          { className: "post-card__footer" },
          el("p", { className: "post-card__price", text: formatPrice(post.price) }),
          post.location
            ? el("span", {
                className: "post-card__location",
                text:
                  typeof post.distance_km === "number"
                    ? `📍 ${post.location.region_name} · ${
                        post.distance_km < 1
                          ? `${Math.max(50, Math.round((post.distance_km * 1000) / 50) * 50)}m`
                          : `${post.distance_km.toFixed(1)}km`
                      }`
                    : `📍 ${post.location.region_name}`,
              })
            : null,
        ),
      ),
    ),
    action,
  );
}

/**
 * 현재 페이지 기준으로 표시할 번호 목록을 만든다. (최대 7개 이하면 전부, 초과 시 1·현재 주변·끝 + "…")
 * @returns {Array<number | "ellipsis">}
 */
function buildPageNumbers(current, total) {
  if (total <= 7) return Array.from({ length: total }, (_, i) => i + 1);
  const clamped = Math.min(Math.max(1, current), total);
  const items = [1];
  let start = Math.max(2, clamped - 1);
  let end = Math.min(total - 1, clamped + 1);
  if (clamped <= 3) {
    start = 2;
    end = 5;
  } else if (clamped >= total - 2) {
    start = total - 4;
    end = total - 1;
  }
  if (start > 2) items.push("ellipsis");
  for (let n = start; n <= end; n += 1) items.push(n);
  if (end < total - 1) items.push("ellipsis");
  items.push(total);
  return items;
}

/**
 * 번호형 페이지 이동("‹ 1 2 3 … 10 ›")을 그린다. 한 페이지뿐이면 아무것도 그리지 않는다.
 * 범위를 넘은 페이지(?page=99)에서 "이전"을 누르면 마지막 페이지로 가게 해, 빈 화면에서 빠져나올 수 있게 한다.
 * @param {(page: number) => void} onPageChange 버튼을 눌렀을 때 이동할 페이지 번호를 받는다.
 */
export function renderPagination(container, page, totalPages, onPageChange) {
  if (totalPages <= 1 && page === 1) {
    container.replaceChildren();
    return;
  }

  const prev = el("button", {
    type: "button",
    className: "pagination__btn",
    text: "‹",
    disabled: page <= 1,
    attrs: { "aria-label": t("common.prev") },
  });
  const next = el("button", {
    type: "button",
    className: "pagination__btn",
    text: "›",
    disabled: page >= totalPages,
    attrs: { "aria-label": t("common.next") },
  });
  prev.addEventListener("click", () => onPageChange(Math.min(page - 1, totalPages)));
  next.addEventListener("click", () => onPageChange(page + 1));

  const pageNodes = buildPageNumbers(page, totalPages).map((item) => {
    if (item === "ellipsis") {
      return el("span", { className: "pagination__ellipsis", text: "…", attrs: { "aria-hidden": "true" } });
    }
    const isActive = item === page;
    const btn = el("button", {
      type: "button",
      className: isActive ? "pagination__num is-active" : "pagination__num",
      text: String(item),
      attrs: isActive ? { "aria-current": "page" } : {},
    });
    if (!isActive) btn.addEventListener("click", () => onPageChange(item));
    return btn;
  });

  container.replaceChildren(prev, ...pageNodes, next);
}

/**
 * 로그인이 필요한 사진을 <img>에 넣는다. (쪽지 사진은 공개 주소가 없다)
 * load(): Blob을 돌려주는 함수. 받은 Blob으로 임시 주소(blob:)를 만들고, 그림이 다 그려지면 바로 해제한다.
 * 해제해도 이미 그린 그림은 그대로 보이고, 메모리에 Blob이 남지 않는다.
 * @returns {Promise<boolean>} 보여줬으면 true, 받지 못했으면 false
 */
export async function showBlobImage(img, load) {
  let blob;
  try {
    blob = await load();
  } catch {
    return false;
  }
  const url = URL.createObjectURL(blob);
  const release = () => URL.revokeObjectURL(url);
  img.addEventListener("load", release, { once: true });
  img.addEventListener("error", release, { once: true });
  img.src = url;
  return true;
}

/** 판매글 목록 스켈레톤 카드 count개를 container에 그린다. */
export function renderPostSkeletons(container, count = 6) {
  const items = Array.from({ length: count }, () =>
    el(
      "li",
      { className: "post-list__item", attrs: { "aria-hidden": "true" } },
      el(
        "div",
        { className: "card post-card skeleton-card" },
        el("span", { className: "skeleton-box skeleton-card__thumb" }),
        el(
          "div",
          { className: "skeleton-card__body" },
          el("span", { className: "skeleton-box skeleton-line skeleton-line--lg" }),
          el("span", { className: "skeleton-box skeleton-line skeleton-line--price" }),
          el("span", { className: "skeleton-box skeleton-line skeleton-line--md" }),
          el("span", { className: "skeleton-box skeleton-line skeleton-line--sm" }),
        ),
      ),
    ),
  );
  container.replaceChildren(...items);
}

/** 판매글 상세 화면 로딩 스켈레톤을 container에 그린다. (PC 2단 · 모바일 1단 실제 레이아웃과 동일한 규격) */
export function renderDetailSkeleton(container) {
  container.replaceChildren(
    el(
      "div",
      { className: "skeleton-detail", attrs: { "aria-hidden": "true" } },
      el(
        "div",
        { className: "skeleton-detail__hero" },
        el("span", { className: "skeleton-box skeleton-detail__photo" }),
        el(
          "div",
          { className: "skeleton-detail__summary" },
          el("span", { className: "skeleton-box skeleton-detail__badge" }),
          el("span", { className: "skeleton-box skeleton-detail__title" }),
          el("span", { className: "skeleton-box skeleton-detail__price" }),
          el("span", { className: "skeleton-box skeleton-detail__stats" }),
          el("span", { className: "skeleton-box skeleton-detail__cta" }),
        ),
      ),
      el(
        "div",
        { className: "skeleton-detail__info" },
        el("span", { className: "skeleton-box skeleton-line skeleton-line--lg" }),
        el("span", { className: "skeleton-box skeleton-line skeleton-line--md" }),
        el("span", { className: "skeleton-box skeleton-line skeleton-line--sm" }),
      ),
    ),
  );
}

/** 쪽지함 대화 목록 스켈레톤 카드 count개를 container에 그린다. */
export function renderConversationSkeletons(container, count = 4) {
  const items = Array.from({ length: count }, () =>
    el(
      "li",
      { className: "conversation-list__item", attrs: { "aria-hidden": "true" } },
      el(
        "div",
        { className: "card skeleton-card skeleton-inbox-card" },
        el(
          "div",
          { className: "skeleton-inbox-card__top" },
          el("span", { className: "skeleton-box skeleton-inbox-card__partner" }),
          el("span", { className: "skeleton-box skeleton-inbox-card__role" }),
          el("span", { className: "skeleton-box skeleton-inbox-card__time" }),
        ),
        el("span", { className: "skeleton-box skeleton-line skeleton-line--lg" }),
        el("span", { className: "skeleton-box skeleton-line skeleton-line--sm" }),
      ),
    ),
  );
  container.replaceChildren(...items);
}

/** 알림 목록 스켈레톤 카드 count개를 container에 그린다. */
export function renderAlertSkeletons(container, count = 4) {
  const items = Array.from({ length: count }, () =>
    el(
      "li",
      { attrs: { "aria-hidden": "true" } },
      el(
        "div",
        { className: "card skeleton-card skeleton-alert-card" },
        el("span", { className: "skeleton-box skeleton-alert-card__thumb" }),
        el(
          "div",
          { className: "skeleton-card__body" },
          el("span", { className: "skeleton-box skeleton-line skeleton-line--lg" }),
          el("span", { className: "skeleton-box skeleton-line skeleton-line--sm" }),
        ),
      ),
    ),
  );
  container.replaceChildren(...items);
}
