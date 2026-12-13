// 목록 화면: 필터 → API 호출 → 카드 그리기 → 페이지 이동.
// 필터와 페이지는 주소창(?q=...&page=2)에 저장한다. 새로고침, 뒤로 가기, 링크 공유에도 같은 결과가 나오게 하기 위해서다.
import { getDepartment, getMySchool, getSchool, listDepartments, listPosts, listSchools, lookupBookByIsbn } from "../api.js";
import { renderHeader } from "../auth.js";
import { t } from "../i18n.js";
import { openIsbnScanner, searchTermFromBookTitle } from "../isbn-scanner.js";
import {
  loadSavedLocation,
  loadSavedRadius,
  openLocationModal,
  storeSavedRadius,
  syncUserLocation,
} from "../location.js";
import { autoTranslateElements, translateBatch } from "../translate.js";
import { showInstallGuide } from "../pwa.js";
import {
  addRecentSearch,
  clearRecentPosts,
  clearRecentSearches,
  getRecentPosts,
  getRecentSearches,
  removeRecentSearch,
} from "../recent.js";
import { createAutocomplete } from "../school-picker.js";
import {
  clearFormErrors,
  el,
  EMPTY_POSTS_IMAGE,
  EMPTY_SEARCH_IMAGE,
  formatPrice,
  MOBILE_QUERY,
  renderEmptyState,
  renderPagination,
  renderPostCard,
  renderPostSkeletons,
  safeImageUrl,
  showFormErrors,
} from "../ui.js";
import { createWishlistButton } from "../wishlist-button.js";

const PAGE_SIZE = 10;
const FILTER_KEYS = ["q", "school_id", "department_id", "department_name", "status", "course_name", "min_price", "max_price"];
// 홈의 학교 안내를 닫았는지(이 브라우저에만 기록).
const SCHOOL_HINT_KEY = "campus-books.school-hint-dismissed";
// "우리 학교만 보기" / "우리 학과만 보기" 토글 상태(기본 꺼짐, 켜면 다음 방문에도 유지).
const MY_SCHOOL_ONLY_KEY = "campus-books.my-school-only";
const MY_DEPARTMENT_ONLY_KEY = "campus-books.my-department-only";
// "필터" 버튼 안에 접어 두는 조건. 검색어(q)는 항상 보이는 한 줄 검색창에 있다.
const FOLDED_KEYS = FILTER_KEYS.filter((key) => key !== "q");
// "판매 완료 글도 보기" 체크(주소에는 켰을 때만 show_sold=1). 기본은 꺼짐이라 필터 개수에는 세지 않는다.
const SHOW_SOLD_KEY = "show_sold";
// 정렬 기준(주소에는 기본 latest가 아닐 때만 sort=price_asc|price_desc). 필터 개수에는 세지 않는다.
const SORT_KEY = "sort";
const SORT_VALUES = new Set(["latest", "distance", "price_asc", "price_desc"]);
const RADIUS_KEY = "radius_km";
// "무료 나눔만" 빠른 토글(주소에는 켰을 때만 free=1). API에는 max_price=0으로 보낸다.
const FREE_ONLY_KEY = "free";

const form = document.getElementById("filter-form");
const filterError = document.getElementById("filter-error");
const summary = document.getElementById("result-summary");
const sortSelect = document.getElementById("sort-select");
const statusSelect = document.getElementById("status");
const customSelectSyncers = [];

/**
 * 네이티브 <select>를 웹 폰트(LINE Seed Sans KR) + 스르륵 펼쳐지는 커스텀 드롭다운으로 감싼다.
 * 기존 <select>는 숨겨 동기화하므로 readForm/fillForm/i18n/이벤트 로직과 100% 호환된다.
 */
function enhanceSelect(selectEl, { alignRight = false, extraClass = "" } = {}) {
  if (!selectEl || selectEl.dataset.enhanced === "1") return;
  selectEl.dataset.enhanced = "1";

  const labelSpan = el("span", { className: "custom-select__label" });
  const chevron = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  chevron.setAttribute("class", "custom-select__chevron");
  chevron.setAttribute("viewBox", "0 0 24 24");
  chevron.setAttribute("width", "18");
  chevron.setAttribute("height", "18");
  chevron.setAttribute("aria-hidden", "true");
  const chevronPath = document.createElementNS("http://www.w3.org/2000/svg", "path");
  chevronPath.setAttribute("d", "M6 9l6 6 6-6");
  chevronPath.setAttribute("fill", "none");
  chevronPath.setAttribute("stroke", "currentColor");
  chevronPath.setAttribute("stroke-width", "2.2");
  chevronPath.setAttribute("stroke-linecap", "round");
  chevronPath.setAttribute("stroke-linejoin", "round");
  chevron.append(chevronPath);
  const trigger = el(
    "button",
    {
      className: `custom-select__trigger ${extraClass}`.trim(),
      attrs: {
        type: "button",
        "aria-haspopup": "listbox",
        "aria-expanded": "false",
        "aria-label": selectEl.getAttribute("aria-label") || "",
      },
    },
    labelSpan,
    chevron,
  );
  const menu = el("ul", {
    className: `custom-select__menu${alignRight ? " custom-select__menu--right" : ""}`,
    attrs: { role: "listbox" },
  });
  const wrap = el("div", { className: "custom-select" }, trigger, menu);

  selectEl.classList.add("visually-hidden");
  selectEl.setAttribute("tabindex", "-1");
  selectEl.setAttribute("aria-hidden", "true");
  selectEl.after(wrap);

  function setOpen(open) {
    wrap.classList.toggle("is-open", open);
    trigger.setAttribute("aria-expanded", String(open));
  }

  function sync() {
    const options = [...selectEl.options];
    const current = options.find((opt) => opt.value === selectEl.value) ?? options[0];
    labelSpan.textContent = current ? current.textContent : "";
    menu.replaceChildren(
      ...options.map((opt) => {
        const selected = opt.value === selectEl.value;
        const itemBtn = el(
          "button",
          {
            className: `custom-select__option${selected ? " is-selected" : ""}`,
            attrs: { type: "button", role: "option", "aria-selected": String(selected) },
          },
          el("span", { text: opt.textContent }),
          selected ? el("span", { className: "custom-select__check", text: "✓", attrs: { "aria-hidden": "true" } }) : null,
        );
        itemBtn.addEventListener("click", () => {
          setOpen(false);
          if (selectEl.value !== opt.value) {
            selectEl.value = opt.value;
            sync();
            selectEl.dispatchEvent(new Event("change", { bubbles: true }));
          }
        });
        return el("li", {}, itemBtn);
      }),
    );
  }

  trigger.addEventListener("click", (e) => {
    e.stopPropagation();
    const willOpen = !wrap.classList.contains("is-open");
    for (const other of document.querySelectorAll(".custom-select.is-open")) {
      if (other !== wrap) {
        other.classList.remove("is-open");
        other.querySelector(".custom-select__trigger")?.setAttribute("aria-expanded", "false");
      }
    }
    setOpen(willOpen);
  });

  document.addEventListener("click", (e) => {
    if (!wrap.contains(e.target)) setOpen(false);
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && wrap.classList.contains("is-open")) {
      setOpen(false);
      trigger.focus();
    }
  });

  sync();
  customSelectSyncers.push(sync);
}

enhanceSelect(sortSelect, { alignRight: true, extraClass: "custom-select__trigger--sort" });
enhanceSelect(statusSelect);
// i18n 번역이 DOM에 적용된 직후 라벨도 함께 맞춘다.
queueMicrotask(() => customSelectSyncers.forEach((fn) => fn()));
const locationPickerBtn = document.getElementById("location-picker-btn");
const locationPickerLabel = document.getElementById("location-picker-label");
const radiusPills = document.getElementById("radius-pills");
let currentLocation = loadSavedLocation();
let currentRadiusKm = loadSavedRadius();
const emptyActions = document.getElementById("empty-actions");
const mySchoolEmptyActions = document.getElementById("my-school-empty-actions");
const showAllSchoolsBtn = document.getElementById("show-all-schools");
const mySchoolBar = document.getElementById("my-school-bar");
const mySchoolToggle = document.getElementById("my-school-toggle");
const myDepartmentBar = document.getElementById("my-department-bar");
const myDepartmentToggle = document.getElementById("my-department-toggle");
const onSaleOnlyToggle = document.getElementById("on-sale-only-toggle");
const freeOnlyToggle = document.getElementById("free-only-toggle");
const list = document.getElementById("post-list");
const viewModeToggle = document.getElementById("view-mode-toggle");
const VIEW_MODE_KEY = "campus-books.view-mode";

/** PC 그리드형·리스트형 보기 전환 및 localStorage 저장(초기화 순서상 list 선언 뒤에 실행). */
function applyViewMode(mode) {
  const normalized = mode === "list" ? "list" : "grid";
  list?.classList.toggle("post-list--list", normalized === "list");
  if (viewModeToggle) {
    for (const btn of viewModeToggle.querySelectorAll(".view-toggle__btn")) {
      btn.setAttribute("aria-pressed", String(btn.dataset.view === normalized));
    }
  }
}

try {
  applyViewMode(window.localStorage.getItem(VIEW_MODE_KEY) || "grid");
} catch {
  applyViewMode("grid");
}

viewModeToggle?.addEventListener("click", (e) => {
  const btn = e.target.closest(".view-toggle__btn");
  if (!btn) return;
  const mode = btn.dataset.view === "list" ? "list" : "grid";
  applyViewMode(mode);
  try {
    window.localStorage.setItem(VIEW_MODE_KEY, mode);
  } catch {
    // 저장소 제한 시 무시
  }
});
const pagination = document.getElementById("pagination");
const filterToggle = document.getElementById("filter-toggle");
const activeChips = document.getElementById("active-filter-chips");
const recentSearchesBox = document.getElementById("recent-searches");
const recentSearchesList = document.getElementById("recent-searches-list");
const recentSearchesClearBtn = document.getElementById("recent-searches-clear");
const recentPostsSection = document.getElementById("recent-posts");
const recentPostsRail = document.getElementById("recent-posts-rail");
const recentPostsClearBtn = document.getElementById("recent-posts-clear");

// 응답이 늦게 도착한 이전 요청이 최신 결과를 덮어쓰지 않도록 요청마다 번호를 붙인다.
let latestRequestId = 0;
// 로그인 사용자의 내 학교·학과(user_schools, user_departments). 없거나 비로그인이면 null.
let mySchool = null;
let myDepartment = null;
// 마지막으로 그린 목록 결과(내 학교 정보가 조금 늦게 도착했을 때 빈 상태 문구를 즉시 맞추는 데 쓴다).
let lastRendered = null;

/**
 * 초기화 단계 하나를 실행한다. 한 단계가 예외를 내도(예: 휴대폰 브라우저에서만 없는 기능)
 * 나머지 단계와 목록 불러오기는 그대로 진행되게 단계마다 따로 감싼다.
 */
function safely(label, step, fallback = undefined) {
  try {
    return step();
  } catch (error) {
    console.error(`[home] ${label} 실패`, error);
    return fallback;
  }
}

// 로그인한 사용자(없으면 null). 내 글에는 하트를 그리지 않으려고 쓴다.
// 헤더를 그리다 실패해도 목록은 "로그인 안 함"으로 그린다.
const mePromise = Promise.resolve(
  safely("헤더", () => renderHeader(document.getElementById("site-header")), null),
).catch(() => null);

// 검색 폼은 스크립트가 붙기 전 기본 제출(새로고침)로도 동작하지만, 붙은 뒤에는 화면 안에서 처리한다.
// 목록 불러오기보다 먼저 붙여서, 다른 단계가 실패해도 검색 버튼이 새로고침 없이 동작하게 한다.
form.addEventListener("submit", (event) => {
  event.preventDefault();
  // 검색하면 필터와 최근 검색어 패널을 접어 결과가 바로 보이게 한다. (오류가 나면 load가 다시 펼친다)
  setFilterOpen(false);
  if (recentSearchesBox) recentSearchesBox.hidden = true;
  const next = readForm();
  if (next.q) {
    safely("최근 검색어 저장", () => addRecentSearch(next.q));
  }
  // 필터에서 다른 학교를 고르거나 비웠으면 "우리 학교만 보기" 토글은 자동으로 끈다.
  if (mySchool && String(next.school_id ?? "") !== String(mySchool.id)) {
    saveMySchoolOnly(false);
  }
  // 필터에서 특정 학과(department_id)를 직접 골랐으면 계열 학과 토글은 끈다.
  if (next.department_id) {
    saveMyDepartmentOnly(false);
    delete next.department_name;
  }
  navigate(next, 1); // 조건이 바뀌면 첫 페이지부터 본다.
});

// ---------- 바코드로 검색 ----------

const barcodeButton = document.getElementById("barcode-search-button");
const barcodeStatus = document.getElementById("barcode-search-status");

function setBarcodeStatus(text, isError = false) {
  if (!barcodeStatus) return;
  barcodeStatus.textContent = text || "";
  barcodeStatus.hidden = !text;
  barcodeStatus.classList.toggle("barcode-search-status--error", isError);
}

// ISBN 조회 API는 로그인 사용자만 쓸 수 있으므로(익명 프록시 악용 방지) 로그인했을 때만 버튼을 보인다.
mePromise.then((me) => {
  if (!me || !barcodeButton) return;
  barcodeButton.hidden = false;
  barcodeButton.addEventListener("click", onBarcodeSearch);
});

async function onBarcodeSearch() {
  setBarcodeStatus("");
  const isbn = await openIsbnScanner();
  if (!isbn) return;
  barcodeButton.disabled = true;
  setBarcodeStatus(t("home.barcode_looking_up", { isbn }));
  try {
    const book = await lookupBookByIsbn(isbn);
    const term = searchTermFromBookTitle(book.title);
    form.elements.q.value = term;
    setBarcodeStatus(t("home.barcode_found", { title: book.title }));
    form.requestSubmit();
  } catch (error) {
    setBarcodeStatus(error.status === 404 ? t("home.barcode_not_found") : error.message, true);
  } finally {
    barcodeButton.disabled = false;
  }
}

// ---------- 최근 검색어·최근 본 교재 ----------

function renderRecentSearches({ open = false } = {}) {
  if (!recentSearchesBox || !recentSearchesList) return;
  const items = getRecentSearches();
  if (items.length === 0) {
    recentSearchesBox.hidden = true;
    recentSearchesList.replaceChildren();
    return;
  }
  recentSearchesList.replaceChildren(
    ...items.map((query) => {
      const chip = el("span", { className: "recent-chip" });
      const pick = el("button", { type: "button", className: "recent-chip__text", text: query });
      pick.addEventListener("click", () => {
        form.elements.q.value = query;
        addRecentSearch(query);
        recentSearchesBox.hidden = true;
        setFilterOpen(false);
        const next = readForm();
        navigate(next, 1);
      });
      const del = el("button", {
        type: "button",
        className: "recent-chip__remove",
        text: "×",
        attrs: { "aria-label": t("home.recent_search_remove", { query }) },
      });
      del.addEventListener("click", () => {
        removeRecentSearch(query);
        renderRecentSearches({ open: true });
      });
      chip.append(pick, del);
      return chip;
    }),
  );
  if (open) recentSearchesBox.hidden = false;
}

form.elements.q?.addEventListener("focus", () => {
  safely("최근 검색어 표시", () => renderRecentSearches({ open: true }));
});

document.addEventListener("click", (event) => {
  if (!recentSearchesBox || recentSearchesBox.hidden) return;
  const searchArea = form.querySelector(".filter-form__search");
  if (searchArea && !searchArea.contains(event.target)) {
    recentSearchesBox.hidden = true;
  }
});

recentSearchesClearBtn?.addEventListener("click", () => {
  clearRecentSearches();
  renderRecentSearches({ open: false });
});

function renderRecentPosts() {
  if (!recentPostsSection || !recentPostsRail) return;
  const items = getRecentPosts();
  if (items.length === 0) {
    recentPostsSection.hidden = true;
    recentPostsRail.replaceChildren();
    return;
  }
  recentPostsRail.replaceChildren(
    ...items.map((item) => {
      const card = el(
        "a",
        {
          className: "recent-post-card",
          href: `/static/post.html?id=${encodeURIComponent(item.id)}`,
        },
        el("img", {
          className: "recent-post-card__thumb",
          src: safeImageUrl(item.thumb),
          alt: "",
          loading: "lazy",
        }),
        el("span", { className: "recent-post-card__title", text: item.title }),
        el("span", { className: "recent-post-card__price", text: formatPrice(item.price) }),
      );
      return card;
    }),
  );
  recentPostsSection.hidden = false;
}

recentPostsClearBtn?.addEventListener("click", () => {
  clearRecentPosts();
  renderRecentPosts();
});

safely("최근 본 교재", renderRecentPosts);

document.getElementById("filter-reset").addEventListener("click", () => {
  saveMySchoolOnly(false);
  saveMyDepartmentOnly(false);
  form.reset();
  schoolPicker.clear({ notify: false });
  deptPicker.setDisabled(true, t("form.department_need_school"));
  setFilterOpen(false);
  navigate({}, 1);
});

mySchoolToggle?.addEventListener("click", () => {
  if (!mySchool) return;
  const current = readUrl().filters;
  const isOn = isMySchoolFilter(current);
  const next = { ...current };
  if (isOn) {
    saveMySchoolOnly(false);
    delete next.school_id;
    delete next.department_id;
    schoolPicker.clear({ notify: false });
    deptPicker.setDisabled(true, t("form.department_need_school"));
  } else {
    saveMySchoolOnly(true);
    next.school_id = String(mySchool.id);
    delete next.department_id;
    schoolPicker.select(mySchool, { notify: false });
    deptPicker.setDisabled(false, t("form.department_search_placeholder"));
  }
  navigate(next, 1);
});

myDepartmentToggle?.addEventListener("click", () => {
  if (!myDepartment) return;
  const current = readUrl().filters;
  const isOn = isMyDepartmentFilter(current);
  const next = { ...current };
  if (isOn) {
    saveMyDepartmentOnly(false);
    delete next.department_name;
  } else {
    saveMyDepartmentOnly(true);
    // 학교와 무관하게 전국 타 대학의 유사 학과(컴퓨터학부·정보컴퓨터학부 등)까지 함께 보여준다.
    next.department_name = myDepartment.name;
    delete next.department_id;
    deptPicker.clear({ notify: false });
  }
  navigate(next, 1);
});

showAllSchoolsBtn?.addEventListener("click", () => {
  saveMySchoolOnly(false);
  saveMyDepartmentOnly(false);
  const next = { ...readUrl().filters };
  delete next.school_id;
  delete next.department_id;
  delete next.department_name;
  schoolPicker.clear({ notify: false });
  deptPicker.setDisabled(true, t("form.department_need_school"));
  navigate(next, 1);
});

sortSelect?.addEventListener("change", () => {
  const next = { ...readUrl().filters };
  const val = sortSelect.value;
  if (val === "distance" && !currentLocation) {
    // 가까운 순을 골랐는데 내 동네가 없으면 바로 동네 설정 창을 연다.
    openHomeLocationModal({ autoSortDistance: true });
    return;
  }
  if (SORT_VALUES.has(val) && val !== "latest") next[SORT_KEY] = val;
  else delete next[SORT_KEY];
  navigate(next, 1);
});

function renderLocationBar() {
  if (!locationPickerLabel || !radiusPills) return;
  if (currentLocation) {
    locationPickerLabel.textContent = currentLocation.verified
      ? `${currentLocation.region_name} ✓`
      : currentLocation.region_name;
    locationPickerBtn?.classList.add("is-active");
    radiusPills.hidden = false;
  } else {
    locationPickerLabel.textContent = t("home.location_set");
    locationPickerBtn?.classList.remove("is-active");
    radiusPills.hidden = true;
  }
  for (const btn of radiusPills.querySelectorAll(".radius-pill")) {
    const val = btn.dataset.radius ? Number(btn.dataset.radius) : null;
    btn.setAttribute("aria-pressed", String(val === currentRadiusKm));
  }
}

function openHomeLocationModal({ autoSortDistance = false } = {}) {
  mePromise.then((me) => {
    openLocationModal({
      current: currentLocation,
      loggedIn: Boolean(me),
      onSelect: (loc) => {
        currentLocation = loc;
        renderLocationBar();
        const next = { ...readUrl().filters };
        if (autoSortDistance) next[SORT_KEY] = "distance";
        navigate(next, 1);
      },
      onClear: () => {
        currentLocation = null;
        currentRadiusKm = null;
        renderLocationBar();
        const next = { ...readUrl().filters };
        delete next[RADIUS_KEY];
        if (next[SORT_KEY] === "distance") delete next[SORT_KEY];
        navigate(next, 1);
      },
    });
  });
}

locationPickerBtn?.addEventListener("click", () => openHomeLocationModal());

radiusPills?.addEventListener("click", (e) => {
  const btn = e.target.closest(".radius-pill");
  if (!btn || !currentLocation) return;
  const val = btn.dataset.radius ? Number(btn.dataset.radius) : null;
  currentRadiusKm = val;
  storeSavedRadius(val);
  renderLocationBar();
  const next = { ...readUrl().filters };
  if (val) next[RADIUS_KEY] = String(val);
  else delete next[RADIUS_KEY];
  navigate(next, 1);
});

renderLocationBar();
mePromise.then((me) => {
  if (!me) return;
  syncUserLocation(true).then((synced) => {
    const changed =
      Boolean(synced) !== Boolean(currentLocation) ||
      (synced && currentLocation && synced.region_name !== currentLocation.region_name);
    if (synced) {
      currentLocation = synced;
      renderLocationBar();
      if (changed) load();
    }
  });
});

onSaleOnlyToggle?.addEventListener("click", () => {
  const next = { ...readUrl().filters };
  if (next.status === "ON_SALE") {
    delete next.status;
  } else {
    next.status = "ON_SALE";
    delete next[SHOW_SOLD_KEY];
  }
  navigate(next, 1);
});

freeOnlyToggle?.addEventListener("click", () => {
  const next = { ...readUrl().filters };
  if (next[FREE_ONLY_KEY] === "1") {
    delete next[FREE_ONLY_KEY];
  } else {
    next[FREE_ONLY_KEY] = "1";
    delete next.min_price;
    delete next.max_price;
  }
  navigate(next, 1);
});

// 학교·학과 자동완성 초기화가 실패(예: 캐시된 옛 HTML과 어긋남)해도 목록 로딩은 멈추지 않게 빈 구현으로 대체한다.
const NOOP_PICKER = { clear() {}, setDisabled() {}, getSelected: () => null, select() {} };

// 학교·학과 검색형 자동완성: 2글자 이상 입력 시 250ms 디바운스 후 조회, 학교가 바뀌면 학과를 초기화한다.
const deptPicker = safely(
  "학과 자동완성",
  () =>
    createAutocomplete({
      input: document.getElementById("department-search"),
      hiddenInput: form.elements.department_id,
      listEl: document.getElementById("department-list"),
      clearBtn: document.getElementById("department-clear"),
      emptyText: t("form.autocomplete_empty"),
      fetchItems: async (q) => {
        const schoolId = form.elements.school_id?.value;
        if (!schoolId) return [];
        const { items } = await listDepartments(schoolId, { q, limit: 10 });
        return items;
      },
    }),
  NOOP_PICKER,
);

const schoolPicker = safely(
  "학교 자동완성",
  () =>
    createAutocomplete({
      input: document.getElementById("school-search"),
      hiddenInput: form.elements.school_id,
      listEl: document.getElementById("school-list"),
      clearBtn: document.getElementById("school-clear"),
      emptyText: t("form.autocomplete_empty"),
      fetchItems: async (q) => {
        const { items } = await listSchools({ q, limit: 10 });
        return items;
      },
      onSelect: () => {
        deptPicker.clear({ notify: false });
        deptPicker.setDisabled(false, t("form.department_search_placeholder"));
      },
      onClear: () => {
        deptPicker.setDisabled(true, t("form.department_need_school"));
      },
    }),
  NOOP_PICKER,
);

// URL 쿼리(school_id, department_id)로 새로고침했을 때 단일 조회로 이름만 복원한다(전체 목록 조회 금지).
async function syncPickersFromUrl(filters) {
  const schoolId = filters.school_id ?? "";
  const deptId = filters.department_id ?? "";
  if (!schoolId) {
    schoolPicker.clear({ notify: false });
    deptPicker.setDisabled(true, t("form.department_need_school"));
    renderActiveChips(filters);
    return;
  }
  const currentSchool = schoolPicker.getSelected();
  if (!currentSchool || String(currentSchool.id) !== schoolId) {
    try {
      const matchedSchool = await getSchool(schoolId);
      schoolPicker.select(matchedSchool, { notify: false });
    } catch {
      // 이름을 못 찾아도 hidden input의 school_id로 필터는 동작한다.
    }
  }
  deptPicker.setDisabled(false, t("form.department_search_placeholder"));
  if (!deptId) {
    deptPicker.clear({ notify: false });
    renderActiveChips(filters);
    return;
  }
  const currentDept = deptPicker.getSelected();
  if (!currentDept || String(currentDept.id) !== deptId) {
    try {
      const matchedDept = await getDepartment(schoolId, deptId);
      deptPicker.select(matchedDept, { notify: false });
    } catch {
      // 이름을 못 찾아도 hidden input의 department_id로 필터는 동작한다.
    }
  }
  renderActiveChips(filters);
}

/** 학교·학과 필터가 걸려 있으면 검색창 아래에 칩을 보여준다. 학교 ×는 둘 다, 학과 ×는 학과만 해제한다. */
function renderActiveChips(filters) {
  if (!activeChips) return;
  const chips = [];
  const selectedSchool = schoolPicker.getSelected();
  const selectedDept = deptPicker.getSelected();

  if (filters.school_id && selectedSchool && String(selectedSchool.id) === String(filters.school_id)) {
    const chip = el(
      "button",
      {
        type: "button",
        className: "active-chip",
        attrs: { "aria-label": `${selectedSchool.name} ${t("form.autocomplete_clear")}` },
      },
      el("span", { text: selectedSchool.name }),
      el("span", { className: "active-chip__x", text: "×", attrs: { "aria-hidden": "true" } }),
    );
    chip.addEventListener("click", () => {
      saveMySchoolOnly(false);
      saveMyDepartmentOnly(false);
      const next = { ...readUrl().filters };
      delete next.school_id;
      delete next.department_id;
      schoolPicker.clear({ notify: false });
      deptPicker.setDisabled(true, t("form.department_need_school"));
      navigate(next, 1);
    });
    chips.push(chip);
  }

  if (filters.department_id && selectedDept && String(selectedDept.id) === String(filters.department_id)) {
    const chip = el(
      "button",
      {
        type: "button",
        className: "active-chip",
        attrs: { "aria-label": `${selectedDept.name} ${t("form.autocomplete_clear")}` },
      },
      el("span", { text: selectedDept.name }),
      el("span", { className: "active-chip__x", text: "×", attrs: { "aria-hidden": "true" } }),
    );
    chip.addEventListener("click", () => {
      const next = { ...readUrl().filters };
      delete next.department_id;
      deptPicker.clear({ notify: false });
      navigate(next, 1);
    });
    chips.push(chip);
  } else if (filters.department_name) {
    const chip = el(
      "button",
      {
        type: "button",
        className: "active-chip",
        attrs: { "aria-label": `${filters.department_name} ${t("form.autocomplete_clear")}` },
      },
      el("span", { text: filters.department_name }),
      el("span", { className: "active-chip__x", text: "×", attrs: { "aria-hidden": "true" } }),
    );
    chip.addEventListener("click", () => {
      saveMyDepartmentOnly(false);
      const next = { ...readUrl().filters };
      delete next.department_name;
      navigate(next, 1);
    });
    chips.push(chip);
  }

  function makeFilterChip(label, onRemove) {
    const chip = el(
      "button",
      {
        type: "button",
        className: "active-chip",
        attrs: { "aria-label": `${label} ${t("form.autocomplete_clear")}` },
      },
      el("span", { text: label }),
      el("span", { className: "active-chip__x", text: "×", attrs: { "aria-hidden": "true" } }),
    );
    chip.addEventListener("click", onRemove);
    return chip;
  }

  if (filters.status) {
    const statusLabel = t(`enum.status.${filters.status}`);
    chips.push(
      makeFilterChip(statusLabel, () => {
        const next = { ...readUrl().filters };
        delete next.status;
        navigate(next, 1);
      }),
    );
  }

  if (filters[SHOW_SOLD_KEY] === "1") {
    chips.push(
      makeFilterChip(t("home.show_sold"), () => {
        const next = { ...readUrl().filters };
        delete next[SHOW_SOLD_KEY];
        navigate(next, 1);
      }),
    );
  }

  if (filters.course_name) {
    chips.push(
      makeFilterChip(filters.course_name, () => {
        const next = { ...readUrl().filters };
        delete next.course_name;
        navigate(next, 1);
      }),
    );
  }

  if (filters[FREE_ONLY_KEY] === "1") {
    chips.push(
      makeFilterChip(t("home.free_only"), () => {
        const next = { ...readUrl().filters };
        delete next[FREE_ONLY_KEY];
        navigate(next, 1);
      }),
    );
  } else if (filters.min_price || filters.max_price) {
    const minText = filters.min_price ? formatPrice(Number(filters.min_price)) : "";
    const maxText = filters.max_price ? formatPrice(Number(filters.max_price)) : "";
    const priceLabel =
      minText && maxText ? `${minText} ~ ${maxText}` : minText ? `${minText} 이상` : `${maxText} 이하`;
    chips.push(
      makeFilterChip(priceLabel, () => {
        const next = { ...readUrl().filters };
        delete next.min_price;
        delete next.max_price;
        navigate(next, 1);
      }),
    );
  }

  activeChips.replaceChildren(...chips);
  activeChips.hidden = chips.length === 0;
}

// ---------- 필터 접기 ----------
// PC·모바일 모두 검색창 한 줄만 보이고, 필터 버튼을 누르면 판매 상태·과목명·가격 칸이 펼쳐진다.

filterToggle.addEventListener("click", () => setFilterOpen(!form.classList.contains("is-open")));
document.getElementById("filter-backdrop")?.addEventListener("click", () => setFilterOpen(false));
document.getElementById("filter-close")?.addEventListener("click", () => setFilterOpen(false));
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && form.classList.contains("is-open")) setFilterOpen(false);
});

function setFilterOpen(open) {
  form.classList.toggle("is-open", open);
  filterToggle.setAttribute("aria-expanded", String(open));
  document.body.classList.toggle("filter-sheet-open", open && window.matchMedia(MOBILE_QUERY).matches);
}

// 화면에는 숫자 배지를 노출하지 않고, 스크린 리더용 aria-label에만 적용된 필터 개수를 반영한다.
function showFilterCount(filters) {
  const count = FOLDED_KEYS.filter((key) => filters[key]).length;
  filterToggle.setAttribute("aria-label", count > 0 ? t("home.filter_aria", { count }) : t("term.filter"));
}

// 접힌 칸에 오류가 있으면(예: 최소 가격 > 최대 가격 422) 펼쳐서 보여준다.
function openIfFoldedError() {
  const more = document.getElementById("filter-more");
  if (more.querySelector('[aria-invalid="true"]') || !filterError.hidden) setFilterOpen(true);
}

// 뒤로 가기/앞으로 가기로 주소가 바뀌면 그 주소의 조건으로 다시 불러온다.
window.addEventListener("popstate", load);

// 목록은 이벤트(DOMContentLoaded 등)를 기다리지 않고 모듈이 실행될 때 바로 1회 불러온다.
// (모듈은 문서를 다 읽은 뒤 실행되므로 이 시점에 HTML 요소가 모두 있다)
load();

// ---------- 목록과 따로 도는 초기화 ----------

// 아이폰 Safari에서 처음 열었을 때만 "홈 화면에 추가" 안내를 목록 위에 보여준다.
safely("홈 화면 추가 안내", () => showInstallGuide(document.querySelector("main")));

// 학교가 하나 이상 있는지 확인(학교 안내 표시 여부 판단용). 목록 로딩은 기다리지 않는다.
const schoolsReady = safely(
  "학교 확인",
  () =>
    listSchools({ limit: 1 })
      .then(({ items }) => items.length)
      .catch(() => 0),
  Promise.resolve(0),
);

// 내 학교가 있으면 "우리 학교만 보기" 토글을, 비어 있으면 제목 아래 학교 안내를 띄운다.
safely("내 학교", () => initMySchool().catch((error) => console.error("[home] 내 학교 확인 실패", error)));

// ---------- 주소창 ↔ 조건 ----------

function readUrl() {
  const params = new URLSearchParams(window.location.search);
  const filters = {};
  for (const key of FILTER_KEYS) {
    const value = params.get(key);
    if (value) filters[key] = value;
  }
  if (params.get(SHOW_SOLD_KEY) === "1") filters[SHOW_SOLD_KEY] = "1";
  if (params.get(FREE_ONLY_KEY) === "1") filters[FREE_ONLY_KEY] = "1";
  const radius = params.get(RADIUS_KEY);
  if (radius && ["2", "5", "10"].includes(radius)) {
    filters[RADIUS_KEY] = radius;
    currentRadiusKm = Number(radius);
  }
  const sort = params.get(SORT_KEY);
  if (sort && SORT_VALUES.has(sort) && sort !== "latest") filters[SORT_KEY] = sort;
  // page는 서버가 검증한다. (0이나 문자이면 422 메시지를 보여준다)
  return { filters, page: params.get("page") ?? "1" };
}

function readForm() {
  const filters = {};
  for (const key of FILTER_KEYS) {
    const field = form.elements.namedItem(key);
    if (!field) continue;
    const value = String(field.value).trim();
    if (value) filters[key] = value;
  }
  const showSold = form.elements.namedItem(SHOW_SOLD_KEY);
  if (showSold?.checked) filters[SHOW_SOLD_KEY] = "1";
  // 가격 범위를 직접 지정하지 않았을 때만 무료 나눔 토글을 유지한다.
  if (freeOnlyToggle?.getAttribute("aria-pressed") === "true" && !filters.min_price && !filters.max_price) {
    filters[FREE_ONLY_KEY] = "1";
  }
  // 특정 학과(department_id)를 직접 고르지 않았으면 계열 학과 필터(department_name)를 유지한다.
  const currentDeptName = readUrl().filters.department_name;
  if (currentDeptName && !filters.department_id) {
    filters.department_name = currentDeptName;
  }
  const sort = sortSelect?.value;
  if (sort && SORT_VALUES.has(sort) && sort !== "latest") filters[SORT_KEY] = sort;
  return filters;
}

function fillForm(filters) {
  for (const key of FILTER_KEYS) {
    const field = form.elements.namedItem(key);
    if (field) field.value = filters[key] ?? "";
  }
  const showSold = form.elements.namedItem(SHOW_SOLD_KEY);
  if (showSold) showSold.checked = filters[SHOW_SOLD_KEY] === "1";
  if (sortSelect) sortSelect.value = filters[SORT_KEY] ?? "latest";
  customSelectSyncers.forEach((fn) => fn());
  if (onSaleOnlyToggle) onSaleOnlyToggle.setAttribute("aria-pressed", String(filters.status === "ON_SALE"));
  if (freeOnlyToggle) freeOnlyToggle.setAttribute("aria-pressed", String(filters[FREE_ONLY_KEY] === "1"));
  syncPickersFromUrl(filters);
}

// 화면 조건 → API 조건. 서버 기본은 판매 완료 포함이므로, 홈은 체크가 꺼져 있으면 include_sold=false를 보낸다.
function toApiParams(filters) {
  const { [SHOW_SOLD_KEY]: showSold, [FREE_ONLY_KEY]: freeOnly, [RADIUS_KEY]: radiusFromUrl, ...rest } = filters;
  const params = { ...rest, include_sold: showSold === "1" ? "true" : "false" };
  if (freeOnly === "1") {
    delete params.min_price;
    params.max_price = "0";
  }
  if (currentLocation) {
    params.lat = String(currentLocation.lat);
    params.lng = String(currentLocation.lng);
    const radius = radiusFromUrl ?? (currentRadiusKm ? String(currentRadiusKm) : null);
    if (radius) params.radius_km = radius;
  }
  return params;
}

function navigate(filters, page, { replace = false } = {}) {
  const params = new URLSearchParams(filters);
  if (Number(page) > 1) params.set("page", page);
  const query = params.toString();
  const nextUrl = query ? `?${query}` : window.location.pathname;
  if (replace) history.replaceState(null, "", nextUrl);
  else history.pushState(null, "", nextUrl);
  load();
}

// ---------- 내 학교 토글 · 학교 안내 ----------

function isMyDepartmentFilter(filters) {
  return Boolean(myDepartment && filters.department_name && filters.department_name === myDepartment.name);
}

function isMySchoolFilter(filters) {
  return Boolean(mySchool && filters.school_id && String(filters.school_id) === String(mySchool.id));
}

function syncMySchoolToggle(filters) {
  if (mySchool && mySchoolToggle) {
    mySchoolToggle.setAttribute("aria-pressed", String(isMySchoolFilter(filters)));
  }
  if (myDepartment && myDepartmentToggle) {
    myDepartmentToggle.setAttribute("aria-pressed", String(isMyDepartmentFilter(filters)));
  }
}

function readMySchoolOnly() {
  try {
    return window.localStorage.getItem(MY_SCHOOL_ONLY_KEY) === "1";
  } catch {
    return false;
  }
}

function saveMySchoolOnly(on) {
  try {
    if (on) window.localStorage.setItem(MY_SCHOOL_ONLY_KEY, "1");
    else window.localStorage.removeItem(MY_SCHOOL_ONLY_KEY);
  } catch {
    // 사생활 보호 모드 등에서 저장이 막혀도 이번 화면에서는 정상 동작한다.
  }
}

function readMyDepartmentOnly() {
  try {
    return window.localStorage.getItem(MY_DEPARTMENT_ONLY_KEY) === "1";
  } catch {
    return false;
  }
}

function saveMyDepartmentOnly(on) {
  try {
    if (on) window.localStorage.setItem(MY_DEPARTMENT_ONLY_KEY, "1");
    else window.localStorage.removeItem(MY_DEPARTMENT_ONLY_KEY);
  } catch {
    // 사생활 보호 모드 등에서 저장이 막혀도 이번 화면에서는 정상 동작한다.
  }
}

async function initMySchool() {
  const me = await mePromise;
  if (me === null) return;
  let school = null;
  let department = null;
  try {
    const res = await getMySchool();
    school = res.school ?? null;
    department = res.department ?? null;
  } catch {
    return;
  }
  if (school === null) {
    await showSchoolHint();
    return;
  }
  mySchool = school;
  myDepartment = department;
  if (mySchoolToggle && mySchoolBar) {
    mySchoolToggle.replaceChildren(
      el("span", { className: "my-school-toggle__dot", attrs: { "aria-hidden": "true" } }),
      el("span", { className: "my-school-toggle__label", text: t("home.my_school_only", { school: mySchool.name }) }),
    );
    mySchoolBar.hidden = false;
  }
  if (myDepartment && myDepartmentToggle && myDepartmentBar) {
    myDepartmentToggle.replaceChildren(
      el("span", { className: "my-school-toggle__dot", attrs: { "aria-hidden": "true" } }),
      el("span", { className: "my-school-toggle__label", text: t("home.my_department_only", { department: myDepartment.name }) }),
    );
    myDepartmentBar.hidden = false;
  }
  const { filters, page } = readUrl();
  const nextAuto = { ...filters };
  let autoChanged = false;
  if (readMySchoolOnly() && !nextAuto.school_id) {
    schoolPicker.select(mySchool, { notify: false });
    deptPicker.setDisabled(false, t("form.department_search_placeholder"));
    nextAuto.school_id = String(mySchool.id);
    autoChanged = true;
  }
  if (myDepartment && readMyDepartmentOnly() && !nextAuto.department_name && !nextAuto.department_id) {
    nextAuto.department_name = myDepartment.name;
    autoChanged = true;
  }
  if (autoChanged) {
    navigate(nextAuto, 1, { replace: true });
    return;
  }
  if (filters.school_id && String(filters.school_id) !== String(mySchool.id)) {
    saveMySchoolOnly(false);
  }
  if (myDepartment && filters.department_name && filters.department_name !== myDepartment.name) {
    saveMyDepartmentOnly(false);
  }
  syncMySchoolToggle(filters);
  // ?school_id=내학교(&department_id=내학과)로 직접 열렸고 글이 0개였던 경우 전용 문구로 즉시 맞춘다.
  if (lastRendered && lastRendered.data.total === 0 && (isMySchoolFilter(lastRendered.filters) || isMyDepartmentFilter(lastRendered.filters))) {
    render(lastRendered.data, lastRendered.filters, lastRendered.me);
  }
}

// 로그인했는데 내 학교가 비어 있으면 제목 아래에 작은 안내 한 줄(+ 선택하기, 닫기). 닫으면 다시 보이지 않는다.
// 고를 학교가 없으면 보여주지 않는다(보조 안내라 조용히 넘어간다).
async function showSchoolHint() {
  if (readSchoolHintDismissed()) return;
  const schoolCount = await schoolsReady;
  if (schoolCount === 0) return;
  const close = el("button", { type: "button", className: "school-hint__close", text: "×", attrs: { "aria-label": t("home.school_hint_close") } });
  const hint = el(
    "aside",
    { className: "school-hint", attrs: { "aria-label": t("term.school") } },
    el(
      "p",
      { className: "school-hint__text" },
      t("home.school_hint"),
      " ",
      // 내 정보의 학교 설정 행으로 가서 학교 목록을 펼친다(me.js가 #school-row를 보고 연다).
      el("a", { className: "school-hint__link", href: "/static/me.html#school-row", text: t("home.school_hint_link") }),
    ),
    close,
  );
  close.addEventListener("click", () => {
    saveSchoolHintDismissed();
    hint.remove();
  });
  document.querySelector(".page-title").after(hint);
}

// 사생활 보호 모드 등에서 localStorage가 막혀 있으면 예외가 난다. 그때는 기록 없이 이번 화면에서만 닫힌다.
function readSchoolHintDismissed() {
  try {
    return window.localStorage.getItem(SCHOOL_HINT_KEY) === "1";
  } catch {
    return false;
  }
}

function saveSchoolHintDismissed() {
  try {
    window.localStorage.setItem(SCHOOL_HINT_KEY, "1");
  } catch {
    // 저장하지 못하면 다음에 다시 보일 수 있다.
  }
}

// ---------- 불러오기와 그리기 ----------

// 로그인 확인(/users/me)이 늦어져도 목록이 빈 화면으로 멈추지 않도록 최대 대기 시간을 둔다.
const ME_WAIT_MS = 600;
const ME_PENDING = Symbol("me-pending");

async function load() {
  const { filters, page } = readUrl();
  const requestId = ++latestRequestId;

  // 학교 목록이 아직 없으면 학교 칸은 "전체"로 보이고, 목록이 도착하면 다시 채워진다(위 학교 목록 단계).
  safely("필터 채우기", () => fillForm(filters));
  safely("필터 개수", () => showFilterCount(filters));
  safely("내 학교 토글", () => syncMySchoolToggle(filters));
  safely("오류 초기화", () => clearFormErrors(form, filterError));
  summary.classList.add("visually-hidden");
  summary.textContent = t("common.loading");
  emptyActions.hidden = true;
  if (mySchoolEmptyActions) mySchoolEmptyActions.hidden = true;
  renderPostSkeletons(list, 6);
  pagination.replaceChildren();

  try {
    const apiParams = { ...toApiParams(filters), page, size: PAGE_SIZE };
    let data = await listPosts(apiParams);
    if (requestId !== latestRequestId) return;
    // 영어·중국어 검색어로 결과가 없으면 한국어로 번역해 교재·과목을 한 번 더 검색한다.
    if (data.total === 0) {
      const retryParams = { ...apiParams };
      let shouldRetry = false;
      if (filters.q && !/[가-힣]/.test(filters.q)) {
        const res = await translateBatch([filters.q], "ko").catch(() => null);
        const koQ = (res?.[0]?.text ?? "").trim();
        if (koQ && koQ !== filters.q) {
          retryParams.q = koQ;
          shouldRetry = true;
        }
      }
      if (filters.course_name && !/[가-힣]/.test(filters.course_name)) {
        const res = await translateBatch([filters.course_name], "ko").catch(() => null);
        const koCourse = (res?.[0]?.text ?? "").trim();
        if (koCourse && koCourse !== filters.course_name) {
          retryParams.course_name = koCourse;
          shouldRetry = true;
        }
      }
      if (shouldRetry && requestId === latestRequestId) {
        data = await listPosts(retryParams);
        if (requestId !== latestRequestId) return;
      }
    }
    // 로그인 확인이 이미 끝났거나 금방 끝나면 한 번에 그리고, 느리면 먼저 목록을 보여준 뒤 로그인 정보가 도착할 때 갱신한다.
    const meOrPending = await Promise.race([
      mePromise,
      new Promise((resolve) => setTimeout(() => resolve(ME_PENDING), ME_WAIT_MS)),
    ]);
    if (requestId !== latestRequestId) return;
    if (meOrPending === ME_PENDING) {
      render(data, filters, null);
      mePromise.then((me) => {
        if (me !== null && requestId === latestRequestId) render(data, filters, me);
      });
    } else {
      render(data, filters, meOrPending);
    }
  } catch (error) {
    if (requestId !== latestRequestId) return;
    list.replaceChildren();
    summary.classList.remove("visually-hidden");
    summary.textContent = "";
    showFormErrors(form, filterError, error);
    openIfFoldedError();
  }
}

function render(data, filters, me) {
  summary.classList.remove("visually-hidden");
  lastRendered = { data, filters, me };
  const { items, total, page, size } = data;
  const totalPages = Math.max(1, Math.ceil(total / size));
  const hasFilters = Object.keys(filters).some((key) => key !== SORT_KEY);
  emptyActions.hidden = true;
  if (mySchoolEmptyActions) mySchoolEmptyActions.hidden = true;

  if (total === 0) {
    list.replaceChildren();
    // 우리 학과만 / 우리 학교만 보기 결과가 0건이면 전용 문구 + "전체 보기" 버튼을 보여준다.
    if (isMyDepartmentFilter(filters)) {
      renderEmptyState(summary, t("home.empty_my_department"), { image: EMPTY_SEARCH_IMAGE });
      if (mySchoolEmptyActions) mySchoolEmptyActions.hidden = false;
    } else if (isMySchoolFilter(filters)) {
      renderEmptyState(summary, t("home.empty_my_school"), { image: EMPTY_SEARCH_IMAGE });
      if (mySchoolEmptyActions) mySchoolEmptyActions.hidden = false;
    } else if (hasFilters) {
      renderEmptyState(summary, t("home.empty_search"), { image: EMPTY_SEARCH_IMAGE });
    } else {
      renderEmptyState(summary, t("home.empty"), { image: EMPTY_POSTS_IMAGE });
      emptyActions.hidden = false; // "첫 교재 올리기"
    }
    return;
  }

  summary.textContent =
    items.length === 0
      ? t("home.page_empty", { total, pages: totalPages })
      : t("home.total", { count: total });
  list.replaceChildren(...items.map((post) => renderPostCard(post, { action: wishlistAction(post, me) })));
  autoTranslateElements(list, ".post-card__title, .post-card__school");
  renderPagination(pagination, page, totalPages, (nextPage) => goToPage(filters, nextPage));
}

/**
 * 카드 위 하트. 내 글에는 없고, 판매 완료된 글은 찜해 둔 경우에만(해제할 수 있게) 보여준다.
 * 로그인하지 않았으면 하트를 보여주고, 누르면 로그인 화면으로 보낸다.
 */
function wishlistAction(post, me) {
  if (me !== null && me.id === post.seller.id) return null;
  if (post.status === "SOLD" && post.is_wishlisted !== true) return null;
  return createWishlistButton(post, { className: "wish-button--card" });
}

function goToPage(filters, page) {
  navigate(filters, page);
  window.scrollTo({ top: 0 });
}
