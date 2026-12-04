// 작성·수정 공용 화면. 주소에 ?id=가 있으면 수정 모드, 없으면 작성 모드다.
// 입력 규칙 검사는 서버가 하고, 화면은 서버 메시지를 칸 아래(422)나 폼 아래(400·403·404)에 보여준다.
// 사진은 고르는 즉시 "임시 사진"으로 올려 두고, 저장할 때 글(JSON)과 함께 사진 번호만 보낸다.
// 글을 쓰는 동안 업로드가 끝나므로 저장 버튼을 누른 뒤 기다리는 시간이 거의 없다.
import { createPost, deletePendingImage, getMySchool, getPost, getPriceStats, listDepartments, listSchools, lookupBookByIsbn, updatePost, uploadPendingImage } from "../api.js";
import { redirectToLogin, renderHeader } from "../auth.js";
import { decodeIsbnFromCanvas } from "../barcode-ean13.js";
import { t } from "../i18n.js";
import { preparePhoto } from "../photo-resize.js";
import { createAutocomplete } from "../school-picker.js";
import { getToken } from "../token.js";
import { clearFormErrors, el, formatPrice, readPostIdFromUrl, safeImageUrl, setErrorText, showFormErrors } from "../ui.js";

const HOME_PAGE = "/static/index.html";
// 새 글 작성 중 입력 내용을 자동 보관하는 localStorage 키 (수정 모드에서는 쓰지 않는다)
const DRAFT_STORAGE_KEY = "campus-books.post-draft.v1";
// 오픈채팅 링크(open_chat_url)는 화면에서 받지 않는다. 수정 요청에 넣지 않으므로 서버의 기존 값은 그대로 남는다.
const TEXT_FIELDS = ["title", "book_title", "course_name", "description"];

// 서버 규칙과 같은 값. 서버가 최종 검사하고(400·413·422), 화면은 올리기 전에 미리 알려주는 용도다.
// 용량은 줄인 뒤의 크기로 본다. 보통 1MB 안팎으로 줄어들어, 줄이지 못한 사진(원본 그대로 보냄)에만 걸린다.
const MAX_PHOTOS = 3;
const MAX_PHOTO_BYTES = 25 * 1024 * 1024;
const PHOTO_TYPES = ["image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"];
// 일부 브라우저는 HEIC 파일의 형식(type)을 비워서 주므로 확장자로도 확인한다.
const HEIC_NAME = /\.hei[cf]$/i;
// 이 브라우저가 열 수 없어 미리보기를 못 그리는 사진(예: 안드로이드 크롬의 HEIC)에 대신 보여줄 그림
const NO_PREVIEW_IMAGE = "/static/img/book-placeholder.svg";

const isEdit = new URLSearchParams(window.location.search).has("id");
const postId = isEdit ? readPostIdFromUrl() : null;
const submitLabel = isEdit ? t("form.save") : t("form.create");
// 내 학교({id, name}, 없으면 null). 학교 칸을 미리 고르고, 비어 있을 때 안내를 띄우는 데 쓴다.
let mySchool = null;
let myDepartment = null;
let schoolPicker = null;
let deptPicker = null;

// 이미 올라간 사진: {id, url, thumbnail_url, removed}. removed면 저장할 때 지운다.
let existingPhotos = [];
// 새로 고른 사진: {file, previewUrl, state, pendingId, controller, done}.
// - file은 올리기 좋게 줄인 사진, previewUrl은 브라우저 안에서만 쓰는 임시 주소다. (브라우저가 열 수 없는 사진이면 null)
// - state: "uploading"(올리는 중) → "done"(서버에 임시 사진으로 올라감, pendingId가 생김) 또는 "failed"(다시 시도 가능)
// - controller는 올리는 중에 사진을 빼면 전송을 멈추는 데 쓰고, done은 올리기가 끝나면(성공·실패 모두) 끝나는 Promise다.
let newPhotos = [];
// 고른 사진을 줄이는 중이면 true. 그동안에는 저장과 사진 추가를 막는다.
let preparing = false;
// 저장하는 중이면 true. 그동안에는 사진 추가·빼기를 막는다.
let submitting = false;

const pageStatus = document.getElementById("page-status");
const formSkeleton = document.getElementById("form-skeleton");
const pageError = document.getElementById("page-error");
const pageErrorText = document.getElementById("page-error-text");
const pageErrorLink = document.getElementById("page-error-link");
const formCard = document.getElementById("form-card");
const form = document.getElementById("post-form");
const formError = document.getElementById("form-error");
const submitButton = form.querySelector('button[type="submit"]');
const photoInput = document.getElementById("photos");
const photoList = document.getElementById("photo-list");
const photoCount = document.getElementById("photo-count");
const photosError = document.getElementById("photos-error");
const photoStatus = document.getElementById("photo-status");
const priceStatsHint = document.getElementById("price-stats-hint");
let priceStatsTimer = null;
let priceStatsSeq = 0;

function schedulePriceStatsHint() {
  if (!priceStatsHint || !form.elements.book_title) return;
  if (priceStatsTimer) clearTimeout(priceStatsTimer);
  const title = form.elements.book_title.value.trim();
  if (title.length < 2) {
    priceStatsHint.hidden = true;
    priceStatsHint.replaceChildren();
    return;
  }
  const seq = ++priceStatsSeq;
  priceStatsTimer = setTimeout(async () => {
    try {
      const stats = await getPriceStats(title, postId);
      if (seq !== priceStatsSeq) return;
      if (!stats || stats.count < 1 || stats.avg_price === null) {
        priceStatsHint.hidden = true;
        priceStatsHint.replaceChildren();
        return;
      }
      const applyBtn = el("button", {
        type: "button",
        className: "price-stats-hint__apply",
        text: t("form.price_stats_apply"),
      });
      applyBtn.addEventListener("click", () => {
        if (form.elements.price) {
          form.elements.price.value = String(stats.avg_price);
          form.elements.price.dispatchEvent(new Event("input", { bubbles: true }));
        }
      });
      priceStatsHint.replaceChildren(
        el("span", {
          className: "price-stats-hint__text",
          text: t("form.price_stats_hint", {
            avg: formatPrice(stats.avg_price),
            min: formatPrice(stats.min_price),
            max: formatPrice(stats.max_price),
            count: stats.count,
          }),
        }),
        applyBtn,
      );
      priceStatsHint.hidden = false;
    } catch {
      // 보조 시세 안내이므로 실패해도 폼 입력을 방해하지 않는다.
    }
  }, 350);
}

form.addEventListener("submit", onSubmit);
photoInput.addEventListener("change", onPhotosSelected);
// 새 글 작성 시 제목을 입력하면 교재명 칸을 자동으로 채워 중복 입력 부담을 줄인다.
// 사용자가 교재명 칸을 직접 수정하거나 기존 글 수정 화면이면 자동 채우기를 멈춘다.
let bookTitleTouched = isEdit;
form.elements.book_title?.addEventListener("input", () => {
  bookTitleTouched = true;
  schedulePriceStatsHint();
});
form.elements.title?.addEventListener("input", () => {
  if (bookTitleTouched || !form.elements.book_title) return;
  const cleaned = form.elements.title.value
    .trim()
    .replace(/\s*(팝니다|팔아요|판매합니다|판매|무료\s*나눔|나눔)\.?$/u, "")
    .trim();
  form.elements.book_title.value = cleaned || form.elements.title.value.trim();
  schedulePriceStatsHint();
});
setupIsbnLookup();
setupDraftAutosave();
renderPhotos();
init();

// ---------- 자동 임시저장(초안 복구) ----------

/** 저장된 새 글 초안을 읽는다. 내용이 비어 있거나 깨졌으면 null. */
function readDraftFromStorage() {
  try {
    const raw = window.localStorage.getItem(DRAFT_STORAGE_KEY);
    if (!raw) return null;
    const data = JSON.parse(raw);
    if (!data || typeof data !== "object") return null;
    const hasContent =
      Boolean(data.title?.trim()) ||
      Boolean(data.book_title?.trim()) ||
      Boolean(data.course_name?.trim()) ||
      Boolean(data.condition) ||
      Boolean(String(data.price ?? "").trim()) ||
      Boolean(data.meet_place?.trim()) ||
      Boolean(data.description?.trim()) ||
      (Array.isArray(data.tags) && data.tags.length > 0);
    return hasContent ? data : null;
  } catch {
    return null;
  }
}

/** 현재 입력된 폼 값을 초안으로 저장한다. 모두 비어 있으면 기존 초안을 지운다. */
function writeDraftToStorage() {
  const draft = {
    title: form.elements.title?.value ?? "",
    book_title: form.elements.book_title?.value ?? "",
    course_name: form.elements.course_name?.value ?? "",
    condition: form.elements.condition?.value ?? "",
    price: form.elements.price?.value ?? "",
    tags: [...form.querySelectorAll('input[name="tags"]:checked')].map((input) => input.value),
    direct_trade: Boolean(document.getElementById("trade-direct")?.checked),
    parcel_trade: Boolean(document.getElementById("trade-parcel")?.checked),
    meet_place: document.getElementById("meet_place")?.value ?? "",
    description: form.elements.description?.value ?? "",
  };
  const hasContent =
    Boolean(draft.title.trim()) ||
    Boolean(draft.book_title.trim()) ||
    Boolean(draft.course_name.trim()) ||
    Boolean(draft.condition) ||
    Boolean(draft.price.trim()) ||
    Boolean(draft.meet_place.trim()) ||
    Boolean(draft.description.trim()) ||
    draft.tags.length > 0;
  try {
    if (!hasContent) window.localStorage.removeItem(DRAFT_STORAGE_KEY);
    else window.localStorage.setItem(DRAFT_STORAGE_KEY, JSON.stringify(draft));
  } catch {
    // 프라이빗 모드 등으로 저장이 막혀 있어도 글쓰기 자체는 정상 동작하게 둔다.
  }
}

function clearDraftFromStorage() {
  try {
    window.localStorage.removeItem(DRAFT_STORAGE_KEY);
  } catch {
    // 무시
  }
}

function applyDraftToForm(draft) {
  if (form.elements.title) form.elements.title.value = draft.title ?? "";
  if (form.elements.book_title) {
    form.elements.book_title.value = draft.book_title ?? "";
    if (draft.book_title) bookTitleTouched = true;
  }
  if (form.elements.course_name) form.elements.course_name.value = draft.course_name ?? "";
  if (form.elements.condition) form.elements.condition.value = draft.condition ?? "";
  if (form.elements.price) form.elements.price.value = draft.price ?? "";
  const selectedTags = new Set(Array.isArray(draft.tags) ? draft.tags : []);
  for (const input of form.querySelectorAll('input[name="tags"]')) {
    input.checked = selectedTags.has(input.value);
  }
  const directInput = document.getElementById("trade-direct");
  const parcelInput = document.getElementById("trade-parcel");
  const meetPlaceInput = document.getElementById("meet_place");
  if (directInput && typeof draft.direct_trade === "boolean") directInput.checked = draft.direct_trade;
  if (parcelInput && typeof draft.parcel_trade === "boolean") parcelInput.checked = draft.parcel_trade;
  if (meetPlaceInput) meetPlaceInput.value = draft.meet_place ?? "";
  if (form.elements.description) form.elements.description.value = draft.description ?? "";
}

function setupDraftAutosave() {
  if (isEdit) return;
  const banner = document.getElementById("draft-banner");
  const bannerText = document.getElementById("draft-banner-text");
  const restoreBtn = document.getElementById("draft-restore-btn");
  const discardBtn = document.getElementById("draft-discard-btn");
  const existingDraft = readDraftFromStorage();
  if (banner && existingDraft) {
    banner.hidden = false;
    restoreBtn?.addEventListener("click", () => {
      applyDraftToForm(existingDraft);
      if (bannerText) bannerText.textContent = t("form.draft_restored");
      if (restoreBtn) restoreBtn.hidden = true;
      if (discardBtn) discardBtn.hidden = true;
      window.setTimeout(() => {
        banner.hidden = true;
      }, 2200);
    });
    discardBtn?.addEventListener("click", () => {
      clearDraftFromStorage();
      banner.hidden = true;
    });
  }

  let saveTimer = null;
  const scheduleSave = () => {
    if (banner && !banner.hidden && restoreBtn && !restoreBtn.hidden) {
      banner.hidden = true;
    }
    if (saveTimer !== null) window.clearTimeout(saveTimer);
    saveTimer = window.setTimeout(() => {
      saveTimer = null;
      writeDraftToStorage();
    }, 400);
  };
  form.addEventListener("input", scheduleSave);
  form.addEventListener("change", scheduleSave);
}

// ---------- ISBN 조회 & 바코드 스캔 ----------

function setupIsbnLookup() {
  const input = document.getElementById("isbn-input");
  const lookupBtn = document.getElementById("isbn-lookup-btn");
  const scanBtn = document.getElementById("isbn-scan-btn");
  const scannerBox = document.getElementById("isbn-scanner");
  const video = document.getElementById("isbn-video");
  const closeScanBtn = document.getElementById("isbn-scan-close");
  const statusEl = document.getElementById("isbn-status");
  const errorEl = document.getElementById("isbn-error");
  if (!input || !lookupBtn) return;

  let scanStream = null;
  let scanFrameId = null;

  const stopScanner = () => {
    if (scanFrameId !== null) {
      window.cancelAnimationFrame(scanFrameId);
      scanFrameId = null;
    }
    if (scanStream) {
      for (const track of scanStream.getTracks()) track.stop();
      scanStream = null;
    }
    if (video) video.srcObject = null;
    if (scannerBox) scannerBox.hidden = true;
  };

  const runLookup = async (rawValue) => {
    statusEl.hidden = true;
    errorEl.hidden = true;
    const cleaned = String(rawValue || "").replace(/[\s-]+/g, "").trim();
    if (!cleaned) {
      errorEl.textContent = t("form.isbn_required");
      errorEl.hidden = false;
      input.focus();
      return;
    }
    lookupBtn.disabled = true;
    lookupBtn.textContent = t("form.isbn_searching");
    try {
      const book = await lookupBookByIsbn(cleaned);
      if (form.elements.book_title) {
        form.elements.book_title.value = book.title;
        bookTitleTouched = true;
        schedulePriceStatsHint();
      }
      if (form.elements.title && !form.elements.title.value.trim()) {
        form.elements.title.value = book.title;
      }
      const meta = [book.authors, book.publisher].filter(Boolean).join(" · ");
      statusEl.textContent = meta
        ? t("form.isbn_found_meta", { title: book.title, meta })
        : t("form.isbn_found", { title: book.title });
      statusEl.hidden = false;
    } catch (error) {
      setErrorText(errorEl, error.message, error.original);
      errorEl.hidden = false;
    } finally {
      lookupBtn.disabled = false;
      lookupBtn.textContent = t("form.isbn_lookup");
    }
  };

  lookupBtn.addEventListener("click", () => runLookup(input.value));
  input.addEventListener("keydown", (event) => {
    if (event.key === "Enter") {
      event.preventDefault();
      runLookup(input.value);
    }
  });

  // 카메라 접근이 가능한 모든 브라우저(아이폰 Safari·안드로이드 Chrome·PC)에서 바코드 스캔을 지원한다.
  if (scanBtn && navigator.mediaDevices?.getUserMedia) {
    scanBtn.hidden = false;
    closeScanBtn?.addEventListener("click", stopScanner);
    window.addEventListener("pagehide", stopScanner);

    scanBtn.addEventListener("click", async () => {
      errorEl.hidden = true;
      statusEl.hidden = true;
      try {
        const nativeDetector =
          typeof window.BarcodeDetector === "function"
            ? new window.BarcodeDetector({ formats: ["ean_13", "ean_8"] })
            : null;
        const canvas = document.createElement("canvas");
        const ctx = canvas.getContext("2d", { willReadFrequently: true });
        scanStream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: "environment" }, width: { ideal: 1280 } },
          audio: false,
        });
        video.srcObject = scanStream;
        await video.play();
        scannerBox.hidden = false;

        let lastScanAt = 0;
        const tick = async (ts) => {
          if (!scanStream) return;
          if (ts - lastScanAt >= 150 && video.readyState >= 2 && video.videoWidth > 0) {
            lastScanAt = ts;
            let detected = null;
            if (nativeDetector) {
              try {
                const codes = await nativeDetector.detect(video);
                detected = codes.find((item) => item?.rawValue)?.rawValue ?? null;
              } catch {
                detected = null;
              }
            }
            // 아이폰 Safari 등 BarcodeDetector 미지원 브라우저는 순수 JS EAN-13 디코더로 읽는다.
            if (!detected && ctx) {
              const targetW = Math.min(960, video.videoWidth);
              const targetH = Math.round((video.videoHeight / video.videoWidth) * targetW);
              if (canvas.width !== targetW || canvas.height !== targetH) {
                canvas.width = targetW;
                canvas.height = targetH;
              }
              ctx.drawImage(video, 0, 0, targetW, targetH);
              detected = decodeIsbnFromCanvas(canvas);
            }
            if (detected) {
              stopScanner();
              input.value = detected;
              runLookup(detected);
              return;
            }
          }
          scanFrameId = window.requestAnimationFrame(tick);
        };
        scanFrameId = window.requestAnimationFrame(tick);
      } catch {
        stopScanner();
        errorEl.textContent = t("form.isbn_camera_error");
        errorEl.hidden = false;
      }
    });
  }
}

// ---------- 화면 준비 ----------

async function init() {
  // 로그인하지 않았으면 폼을 그리지 않고 로그인 화면으로 보낸다. 로그인 후 이 화면으로 돌아온다.
  if (!getToken()) {
    redirectToLogin();
    return;
  }

  const me = await renderHeader(document.getElementById("site-header"));
  if (me === null) {
    // renderHeader는 401이면 토큰을 지우고 null을, 서버 연결 실패면 토큰을 남긴 채 null을 돌려준다.
    if (!getToken()) {
      redirectToLogin();
    } else {
      showPageError(t("err.network"), HOME_PAGE, t("common.back_to_list"));
    }
    return;
  }

  // 학교·학과 자동완성을 먼저 연결하고 내 학교 정보를 불러온다.
  setupSchoolDepartmentPickers();
  mySchool = await loadMySchool();
  if (!isEdit) {
    preselectMySchool();
    showForm();
    return;
  }
  if (postId === null) {
    showPageError(t("post.bad_url"), HOME_PAGE, t("common.back_to_list"));
    return;
  }

  let post;
  try {
    post = await getPost(postId);
  } catch (error) {
    // 404 "게시글을 찾을 수 없습니다." 같은 서버 메시지를 그대로 보여준다. (다른 언어는 상태 코드별 문장 + 원문)
    showPageError(error.message, HOME_PAGE, t("common.back_to_list"), error.original);
    return;
  }

  // 아래 두 검사는 수정할 수 없는 글에 폼을 보여주지 않기 위한 UX용이다.
  // 최종 권한·상태 검사는 저장(PATCH)할 때 서버가 한다. 화면을 연 뒤 다른 탭에서 판매 완료로 바꾸는 등
  // 상황이 바뀌면, 저장할 때 서버의 403·400 메시지가 폼 아래에 표시된다.
  const detailUrl = postDetailUrl(post.id);
  if (post.seller.id !== me.id) {
    showPageError(t("form.not_owner"), detailUrl, t("form.to_detail"));
    return;
  }
  if (post.status === "SOLD") {
    showPageError(t("form.sold"), detailUrl, t("form.to_detail"));
    return;
  }

  fillForm(post);
  showForm();
}

function showForm() {
  const title = isEdit ? t("form.title_edit") : t("form.title_new");
  document.title = `${title} | Campus Books`;
  document.getElementById("form-title").textContent = title;
  submitButton.textContent = submitLabel;
  // 취소하면 작성은 목록으로, 수정은 보던 글로 돌아간다.
  document.getElementById("cancel-link").href = isEdit ? postDetailUrl(postId) : HOME_PAGE;

  pageStatus.hidden = true;
  if (formSkeleton) formSkeleton.hidden = true;
  formCard.hidden = false;
  form.elements.title.focus();
}

function showPageError(message, linkHref, linkText, original = null) {
  pageStatus.hidden = true;
  if (formSkeleton) formSkeleton.hidden = true;
  formCard.hidden = true;
  setErrorText(pageErrorText, message, original);
  pageErrorLink.href = linkHref;
  pageErrorLink.textContent = linkText;
  pageError.hidden = false;
}

// ---------- 학교·학과 (선택, 검색형 자동완성) ----------

function setupSchoolDepartmentPickers() {
  deptPicker = createAutocomplete({
    input: document.getElementById("department-search"),
    hiddenInput: form.elements.department_id,
    listEl: document.getElementById("department-list"),
    clearBtn: document.getElementById("department-clear"),
    emptyText: t("form.autocomplete_empty"),
    fetchItems: async (q) => {
      const schoolId = form.elements.school_id.value;
      if (!schoolId) return [];
      const { items } = await listDepartments(schoolId, { q, limit: 10 });
      return items;
    },
  });

  schoolPicker = createAutocomplete({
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
      // 학교를 바꾸면 기존 선택한 학과는 초기화하고 새 학교의 학과 검색을 연다.
      deptPicker.clear({ notify: false });
      deptPicker.setDisabled(false, t("form.department_search_placeholder"));
      updateSchoolNote();
    },
    onClear: () => {
      deptPicker.setDisabled(true, t("form.department_need_school"));
      updateSchoolNote();
    },
  });
}

/** 내 학교·학과(없으면 null). 보조 기능이라 받지 못해도 null로 두고 글은 쓸 수 있다. */
async function loadMySchool() {
  try {
    const res = await getMySchool();
    myDepartment = res.department ?? null;
    return res.school ?? null;
  } catch {
    myDepartment = null;
    return null;
  }
}

/** 학교 칸이 비어 있으면 내 학교(및 내 학과)를 미리 고른다. 그 뒤 안내 문구를 맞춘다. */
function preselectMySchool() {
  if (form.elements.school_id.value === "" && mySchool) {
    schoolPicker.select(mySchool, { notify: false });
    deptPicker.setDisabled(false, t("form.department_search_placeholder"));
    if (form.elements.department_id.value === "" && myDepartment) {
      deptPicker.select(myDepartment, { notify: false });
    }
  }
  updateSchoolNote();
}

/** 내 학교도 없이 학교를 비워 두면 "학교별 목록에 안 보여요" 안내. 등록은 막지 않는다. */
function updateSchoolNote() {
  document.getElementById("school-note").hidden = !(form.elements.school_id.value === "" && mySchool === null);
}

/** 수정: 글의 학교·학과를 채운다. 글에 학교가 없으면 새 글처럼 내 학교를 미리 고른다. */
function selectPostSchoolAndDepartment(school, department) {
  if (school) {
    schoolPicker.select(school, { notify: false });
    deptPicker.setDisabled(false, t("form.department_search_placeholder"));
    if (department) deptPicker.select(department, { notify: false });
  } else {
    schoolPicker.clear({ notify: false });
    deptPicker.setDisabled(true, t("form.department_need_school"));
    preselectMySchool();
  }
  updateSchoolNote();
}

// 입력칸의 value는 HTML로 해석되지 않으므로 사용자 값을 그대로 넣어도 안전하다.
function fillForm(post) {
  for (const field of TEXT_FIELDS) form.elements.namedItem(field).value = post[field] ?? "";
  const selectedTags = new Set(Array.isArray(post.tags) ? post.tags : []);
  for (const input of form.querySelectorAll('input[name="tags"]')) {
    input.checked = selectedTags.has(input.value);
  }
  const directInput = document.getElementById("trade-direct");
  const parcelInput = document.getElementById("trade-parcel");
  const meetPlaceInput = document.getElementById("meet_place");
  if (post.trade_option) {
    if (directInput) directInput.checked = Boolean(post.trade_option.direct_trade);
    if (parcelInput) parcelInput.checked = Boolean(post.trade_option.parcel_trade);
    if (meetPlaceInput) meetPlaceInput.value = post.trade_option.meet_place ?? "";
  } else {
    if (directInput) directInput.checked = true;
    if (parcelInput) parcelInput.checked = false;
    if (meetPlaceInput) meetPlaceInput.value = "";
  }
  selectPostSchoolAndDepartment(post.school, post.department);
  form.elements.condition.value = post.condition;
  form.elements.price.value = String(post.price);
  setExistingPhotos(post.images);
}

// ---------- 사진 고르기 ----------

function setExistingPhotos(images) {
  existingPhotos = (Array.isArray(images) ? images : []).map((image) => ({ ...image, removed: false }));
  renderPhotos();
}

function photoTotal() {
  return existingPhotos.filter((photo) => !photo.removed).length + newPhotos.length;
}

// 고른 파일을 미리 검사한다. 걸린 파일은 빼고 이유를 보여주며, 통과한 파일은 미리보기에 더한다.
async function onPhotosSelected() {
  const files = [...photoInput.files];
  // 같은 파일을 지웠다가 다시 고를 수 있도록 선택값을 비운다.
  photoInput.value = "";
  const problems = [];
  const accepted = [];
  for (const file of files) {
    if (!PHOTO_TYPES.includes(file.type) && !HEIC_NAME.test(file.name)) {
      problems.push(t("form.photo_type", { name: file.name }));
    } else if (photoTotal() + accepted.length >= MAX_PHOTOS) {
      problems.push(t("form.photo_limit", { max: MAX_PHOTOS, name: file.name }));
    } else {
      accepted.push(file);
    }
  }

  setPreparing(true);
  for (const [index, file] of accepted.entries()) {
    showPhotoStatus(t("form.photo_resizing", { index: index + 1, total: accepted.length }));
    const prepared = await preparePhoto(file);
    if (prepared.file.size > MAX_PHOTO_BYTES) {
      problems.push(t("form.photo_too_big", { name: file.name }));
      continue;
    }
    const previewUrl = prepared.previewable ? URL.createObjectURL(prepared.file) : null;
    const photo = { file: prepared.file, previewUrl, state: "uploading", pendingId: null, controller: null, done: null };
    newPhotos.push(photo);
    // 다음 사진을 줄이는 동안 이 사진은 먼저 올라가기 시작한다.
    startUpload(photo);
    renderPhotos();
  }
  showPhotoStatus("");
  setPreparing(false);
  showPhotosError(problems.join(" "));
  renderPhotos();
}

// 사진 한 장을 임시 사진으로 올린다. 기다리지 않고 시작만 하며, 끝나면 그 칸만 다시 그린다.
function startUpload(photo) {
  photo.state = "uploading";
  photo.controller = new AbortController();
  photo.done = uploadPendingImage(photo.file, (ratio) => showTileProgress(photo, ratio), photo.controller.signal)
    .then((saved) => {
      photo.state = "done";
      photo.pendingId = saved.id;
      // 올라가는 사이에 사진을 뺐다면 서버에 남은 임시 사진을 지운다.
      if (!newPhotos.includes(photo)) discardPending(photo);
    })
    .catch((error) => {
      if (error.aborted) return; // 사용자가 올리는 중에 뺀 사진
      if (error.status === 401) {
        // 토큰이 만료되었다. 저장도 할 수 없으므로 로그인 화면으로 보낸다. (입력한 내용은 남지 않는다)
        redirectToLogin();
        return;
      }
      photo.state = "failed";
      if (newPhotos.includes(photo)) showPhotosError(error.message, error.original);
    })
    .finally(() => {
      if (newPhotos.includes(photo)) renderPhotos();
    });
}

// 진행률은 자주 바뀌므로 목록 전체를 다시 그리지 않고 그 칸의 글자만 바꾼다. (미리보기가 깜빡이지 않게)
function showTileProgress(photo, ratio) {
  // 다 보낸 뒤에도 서버가 사진을 처리하는 동안은 끝난 것이 아니므로 99%에서 멈춰 둔다.
  if (photo.progressText) photo.progressText.textContent = `${Math.min(99, Math.floor(ratio * 100))}%`;
}

function removeNewPhoto(photo) {
  newPhotos = newPhotos.filter((item) => item !== photo);
  if (photo.state === "uploading") photo.controller.abort();
  else if (photo.state === "done") discardPending(photo);
  if (photo.previewUrl) URL.revokeObjectURL(photo.previewUrl); // 브라우저가 붙잡고 있는 미리보기 메모리를 놓아준다.
  showPhotosError("");
  renderPhotos();
}

// 뺀 사진은 서버에서도 바로 지운다. 실패해도 화면에는 알리지 않는다. (남은 임시 사진은 서버가 24시간 뒤 지운다)
function discardPending(photo) {
  deletePendingImage(photo.pendingId).catch(() => {});
}

function setPreparing(isPreparing) {
  preparing = isPreparing;
  submitButton.disabled = isPreparing;
  photoInput.disabled = isPreparing || submitting || photoTotal() >= MAX_PHOTOS;
}

// 사진 줄이기 진행 상황(몇 번째 사진). 올리기 진행률은 사진 칸 위에 따로 보여준다.
function showPhotoStatus(step) {
  photoStatus.textContent = step;
  photoStatus.hidden = step === "";
}

function renderPhotos() {
  const tiles = [
    ...existingPhotos.map((photo, index) =>
      photoTile(safeImageUrl(photo.thumbnail_url), t("form.photo_existing", { index: index + 1 }), photo.removed, () => {
        // 이미 올린 사진은 바로 지우지 않고 표시만 해 두었다가 저장할 때 지운다. 다시 누르면 되돌린다.
        if (photo.removed && photoTotal() >= MAX_PHOTOS) {
          showPhotosError(t("form.photo_restore_full", { max: MAX_PHOTOS }));
          return;
        }
        photo.removed = !photo.removed;
        showPhotosError("");
        renderPhotos();
      }),
    ),
    ...newPhotos.map((photo, index) => newPhotoTile(photo, t("form.photo_new", { index: index + 1 }))),
  ];
  photoList.replaceChildren(...tiles);
  photoList.hidden = tiles.length === 0;

  const total = photoTotal();
  photoCount.textContent = `${total}/${MAX_PHOTOS}`;
  // 3장이 차면 "사진 추가"를 막는다. (label은 disabled가 없으므로 input을 막고 모양만 바꾼다)
  photoInput.disabled = preparing || submitting || total >= MAX_PHOTOS;
  // 올리기가 끝나 칸을 다시 그려도 저장 중에는 버튼이 잠긴 채로 있게 한다.
  for (const button of photoList.querySelectorAll("button")) button.disabled = submitting;
}

function photoTile(src, label, removed, onToggle) {
  const button = el("button", {
    type: "button",
    className: "photo-tile__button",
    text: removed ? t("form.photo_restore") : t("form.photo_remove"),
    attrs: { "aria-label": removed ? t("form.photo_restore_aria", { label }) : t("form.photo_remove_aria", { label }) },
  });
  button.addEventListener("click", onToggle);
  return el(
    "li",
    { className: removed ? "photo-tile photo-tile--removed" : "photo-tile" },
    // 사진 위에 올리기 상태를 겹쳐 보여줄 수 있게 틀로 감싼다.
    el(
      "div",
      { className: "photo-tile__frame" },
      el("img", { className: "photo-tile__image", src, alt: removed ? t("form.photo_removed_alt", { label }) : label }),
    ),
    button,
  );
}

// 새로 고른 사진 칸. 올리는 중이면 사진 위에 %를, 실패하면 "실패"와 다시 시도 버튼을 보여준다.
function newPhotoTile(photo, label) {
  const tile = photoTile(photo.previewUrl ?? NO_PREVIEW_IMAGE, label, false, () => removeNewPhoto(photo));
  photo.progressText = null;
  if (photo.state === "done") return tile;

  const failed = photo.state === "failed";
  tile.classList.add(failed ? "photo-tile--failed" : "photo-tile--uploading");
  // 칸이 좁아(375px 화면에서 약 100px) 올리는 중에는 %만 보여준다.
  // 화면 낭독기에는 "올리는 중"만 읽히고, 자주 바뀌는 %는 읽지 않는다.
  const badge = el("span", { className: "photo-tile__state", text: failed ? t("form.photo_failed") : null });
  if (!failed) {
    photo.progressText = el("span", { text: "0%", attrs: { "aria-hidden": "true" } });
    badge.append(el("span", { className: "visually-hidden", text: t("form.photo_uploading") }), photo.progressText);
  }
  tile.querySelector(".photo-tile__frame").append(badge);
  if (failed) {
    const retry = el("button", {
      type: "button",
      className: "photo-tile__button",
      text: t("common.retry"),
      attrs: { "aria-label": t("form.photo_retry_aria", { label }) },
    });
    retry.addEventListener("click", () => {
      showPhotosError("");
      startUpload(photo);
      renderPhotos();
    });
    tile.insertBefore(retry, tile.lastElementChild);
  }
  return tile;
}

// original: 다른 언어 화면에서 서버가 보낸 한국어 원문 (setErrorText가 아래에 붙인다)
function showPhotosError(message, original = null) {
  setErrorText(photosError, message, original);
  photosError.hidden = message === "";
}

// ---------- 저장 ----------

/**
 * 폼 값을 API 요청 본문으로 바꾼다.
 * - 과목명·설명·오픈채팅 링크를 비우면 빈 문자열을 보내고, 서버가 "없음(null)"으로 바꾼다. (수정에서 지울 수 있게)
 * - 가격은 숫자로 보낸다. 서버가 "1000" 같은 문자열을 거절하기 때문이다.
 * - 책 상태·가격을 비우면 작성에서는 빼고 보내 서버가 "필수 항목입니다."를 주게 하고,
 *   수정에서는 null을 보내 서버가 거절하게 한다. 수정에서 빼면 "변경 안 함"으로 조용히 넘어가기 때문이다.
 * - status는 보내지 않는다. 상태는 상세 화면에서만 바꾼다.
 * - 사진은 번호만 보낸다. 작성은 올려 둔 임시 사진(image_ids), 수정은 지울 사진과 새 임시 사진을 함께 보낸다.
 */
function readPayload() {
  const payload = {};
  for (const field of TEXT_FIELDS) payload[field] = form.elements.namedItem(field).value;

  const emptyValue = isEdit ? null : undefined; // JSON.stringify는 undefined 값을 빼고 보낸다.
  const condition = form.elements.condition.value;
  const price = form.elements.price.value.trim();
  payload.condition = condition === "" ? emptyValue : condition;
  payload.price = price === "" ? emptyValue : Number(price);
  // 학교·학과: 작성은 고르지 않으면 빼고, 수정은 null을 보내 해제한다.
  const school = form.elements.school_id.value;
  const dept = form.elements.department_id.value;
  payload.school_id = school === "" ? emptyValue : Number(school);
  payload.department_id = dept === "" ? emptyValue : Number(dept);
  payload.tags = [...form.querySelectorAll('input[name="tags"]:checked')].map((input) => input.value);
  const directChecked = Boolean(document.getElementById("trade-direct")?.checked);
  const parcelChecked = Boolean(document.getElementById("trade-parcel")?.checked);
  const meetPlace = String(document.getElementById("meet_place")?.value ?? "").trim();
  if (directChecked || parcelChecked || meetPlace) {
    payload.trade_option = {
      direct_trade: directChecked,
      parcel_trade: parcelChecked,
      meet_place: meetPlace || null,
    };
  } else if (isEdit) {
    payload.trade_option = null;
  }

  const pendingIds = newPhotos.map((photo) => photo.pendingId);
  if (isEdit) {
    payload.remove_image_ids = existingPhotos.filter((photo) => photo.removed).map((photo) => photo.id);
    payload.add_image_ids = pendingIds;
  } else {
    payload.image_ids = pendingIds;
  }
  return payload;
}

async function onSubmit(event) {
  event.preventDefault();
  clearFormErrors(form, formError);
  setSubmitting(true);

  // 아직 올라가는 사진이 있으면 끝날 때까지만 기다린다. (보통은 글을 쓰는 동안 이미 끝나 있다)
  if (newPhotos.some((photo) => photo.state === "uploading")) {
    submitButton.textContent = t("form.uploading_photos");
    await Promise.all(newPhotos.map((photo) => photo.done));
    submitButton.textContent = t("form.saving");
  }
  // 올리지 못한 사진을 빼고 저장하면 사진이 빠진 글이 올라가므로, 어떻게 할지 사용자가 정하게 한다.
  if (newPhotos.some((photo) => photo.state !== "done")) {
    showPhotosError(t("form.photo_failed_remain"));
    setSubmitting(false);
    return;
  }

  let saved;
  try {
    saved = isEdit ? await updatePost(postId, readPayload()) : await createPost(readPayload());
  } catch (error) {
    if (error.status === 401) {
      // 토큰이 만료되었다. 로그인 후 이 화면으로 돌아온다. (입력한 내용은 남지 않는다)
      redirectToLogin();
      return;
    }
    // 422는 칸 아래에, 400·403·404는 서버 메시지를 폼 아래에 보여준다.
    showFormErrors(form, formError, error);
    form.querySelector('[aria-invalid="true"]')?.focus();
    setSubmitting(false);
    return;
  }

  // 글과 사진이 한 번에 저장됐다. 임시저장 초안과 미리보기 메모리를 정리하고 상세 화면으로 간다.
  if (!isEdit) clearDraftFromStorage();
  for (const photo of newPhotos) if (photo.previewUrl) URL.revokeObjectURL(photo.previewUrl);
  // replace를 써서, 뒤로 가기를 눌렀을 때 입력이 끝난 폼으로 돌아오지 않게 한다.
  window.location.replace(postDetailUrl(saved.id));
}

function setSubmitting(isSubmitting) {
  submitting = isSubmitting;
  submitButton.disabled = isSubmitting;
  submitButton.textContent = isSubmitting ? t("form.saving") : submitLabel;
  // 저장하는 동안 사진을 바꾸면 무엇이 저장되는지 헷갈리므로 사진 추가·빼기를 막는다.
  renderPhotos();
}

function postDetailUrl(id) {
  return `/static/post.html?id=${encodeURIComponent(id)}`;
}
