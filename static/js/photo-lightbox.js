// 상세 화면 전체 화면 사진 확대 보기(라이트박스). 외부 라이브러리 없이 직접 구현.
// - 좌우 스와이프로 사진 넘기기, 두 손가락 핀치 확대(1x~4x) 및 확대 중 드래그 이동, 더블탭 확대/복원
// - 아래로 쓸어내려 닫기, 닫기 버튼(44px+), 키보드(ESC·좌우 화살표), 열려 있는 동안 뒤 화면 스크롤 차단
// - innerHTML을 쓰지 않고 el()과 textContent만 사용한다.
import { t } from "./i18n.js";
import { el, safeImageUrl } from "./ui.js";

const MIN_SCALE = 1;
const MAX_SCALE = 4;
const SWIPE_NEXT_PX = 50;
const SWIPE_CLOSE_PX = 90;

/**
 * 전체 화면 사진 뷰어를 연다.
 * @param {Array<{url: string}>} images 사진 목록
 * @param {{ startIndex?: number, title?: string }} [options]
 */
export function openPhotoLightbox(images, { startIndex = 0, title = "" } = {}) {
  if (!Array.isArray(images) || images.length === 0) return null;

  let index = Math.min(images.length - 1, Math.max(0, startIndex));
  let scale = 1;
  let tx = 0;
  let ty = 0;
  let dragY = 0;
  let lastTap = 0;

  // 제스처 상태
  let gesture = null; // "pan" | "swipe-x" | "swipe-y" | "pinch" | null
  let startX = 0;
  let startY = 0;
  let startTx = 0;
  let startTy = 0;
  let pinchStartDist = 0;
  let pinchStartScale = 1;

  const counter = el("span", { className: "lightbox__counter", attrs: { "aria-live": "polite" } });
  const closeBtn = el("button", {
    type: "button",
    className: "lightbox__close",
    text: "×",
    attrs: { id: "lightbox-close", "aria-label": t("post.lightbox_close") },
  });
  const topBar = el("div", { className: "lightbox__bar" }, counter, closeBtn);

  const img = el("img", { className: "lightbox__img", alt: "" });
  const stage = el("div", { className: "lightbox__stage" }, img);

  const prevBtn =
    images.length > 1
      ? el("button", {
          type: "button",
          className: "lightbox__nav lightbox__nav--prev",
          text: "‹",
          attrs: { "aria-label": t("post.lightbox_prev") },
        })
      : null;
  const nextBtn =
    images.length > 1
      ? el("button", {
          type: "button",
          className: "lightbox__nav lightbox__nav--next",
          text: "›",
          attrs: { "aria-label": t("post.lightbox_next") },
        })
      : null;

  const root = el(
    "div",
    {
      className: "lightbox",
      attrs: { id: "photo-lightbox", role: "dialog", "aria-modal": "true", "aria-label": t("post.lightbox_aria") },
    },
    topBar,
    stage,
    ...[prevBtn, nextBtn].filter(Boolean),
  );

  const prevFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;

  function applyTransform(animate = false) {
    img.classList.toggle("lightbox__img--animate", animate);
    img.style.transform = `translate3d(${tx}px, ${ty + dragY}px, 0) scale(${scale})`;
    const opacity = dragY > 0 ? Math.max(0.35, 1 - dragY / 320) : 1;
    root.style.backgroundColor = `rgba(0, 0, 0, ${opacity})`;
  }

  function resetZoom(animate = false) {
    scale = 1;
    tx = 0;
    ty = 0;
    dragY = 0;
    applyTransform(animate);
  }

  function show(nextIndex) {
    index = Math.min(images.length - 1, Math.max(0, nextIndex));
    resetZoom(false);
    img.src = safeImageUrl(images[index].url);
    img.alt = t("post.photo_alt", { title, index: index + 1, total: images.length });
    counter.textContent = `${index + 1} / ${images.length}`;
    if (prevBtn) prevBtn.disabled = index === 0;
    if (nextBtn) nextBtn.disabled = index === images.length - 1;
  }

  function close() {
    document.documentElement.classList.remove("lightbox-open");
    document.body.classList.remove("lightbox-open");
    window.removeEventListener("keydown", onKeyDown);
    root.remove();
    prevFocus?.focus?.();
  }

  function onKeyDown(event) {
    if (event.key === "Escape") close();
    else if (event.key === "ArrowLeft" && index > 0) show(index - 1);
    else if (event.key === "ArrowRight" && index < images.length - 1) show(index + 1);
  }

  function touchDistance(touches) {
    const dx = touches[0].clientX - touches[1].clientX;
    const dy = touches[0].clientY - touches[1].clientY;
    return Math.hypot(dx, dy);
  }

  function clampPan() {
    const maxX = ((scale - 1) * stage.clientWidth) / 2;
    const maxY = ((scale - 1) * stage.clientHeight) / 2;
    tx = Math.min(maxX, Math.max(-maxX, tx));
    ty = Math.min(maxY, Math.max(-maxY, ty));
  }

  stage.addEventListener(
    "touchstart",
    (event) => {
      if (event.touches.length === 2) {
        gesture = "pinch";
        pinchStartDist = Math.max(1, touchDistance(event.touches));
        pinchStartScale = scale;
        return;
      }
      if (event.touches.length === 1) {
        const now = Date.now();
        if (now - lastTap < 280) {
          lastTap = 0;
          if (scale > 1) {
            resetZoom(true);
          } else {
            scale = 2.5;
            tx = 0;
            ty = 0;
            applyTransform(true);
          }
          gesture = null;
          return;
        }
        lastTap = now;
        startX = event.touches[0].clientX;
        startY = event.touches[0].clientY;
        startTx = tx;
        startTy = ty;
        gesture = scale > 1 ? "pan" : null;
      }
    },
    { passive: true },
  );

  stage.addEventListener(
    "touchmove",
    (event) => {
      if (event.touches.length === 2 && gesture === "pinch") {
        event.preventDefault();
        const dist = touchDistance(event.touches);
        scale = Math.min(MAX_SCALE, Math.max(MIN_SCALE, pinchStartScale * (dist / pinchStartDist)));
        if (scale <= 1.01) {
          scale = 1;
          tx = 0;
          ty = 0;
        } else {
          clampPan();
        }
        applyTransform(false);
        return;
      }
      if (event.touches.length !== 1) return;
      const dx = event.touches[0].clientX - startX;
      const dy = event.touches[0].clientY - startY;

      if (gesture === "pan") {
        event.preventDefault();
        tx = startTx + dx;
        ty = startTy + dy;
        clampPan();
        applyTransform(false);
        return;
      }

      if (gesture === null && (Math.abs(dx) > 8 || Math.abs(dy) > 8)) {
        gesture = Math.abs(dx) >= Math.abs(dy) ? "swipe-x" : "swipe-y";
      }

      if (gesture === "swipe-x") {
        event.preventDefault();
        tx = dx;
        applyTransform(false);
      } else if (gesture === "swipe-y" && dy > 0) {
        event.preventDefault();
        dragY = dy;
        applyTransform(false);
      }
    },
    { passive: false },
  );

  stage.addEventListener("touchend", () => {
    if (gesture === "swipe-y") {
      if (dragY >= SWIPE_CLOSE_PX) {
        close();
        return;
      }
      dragY = 0;
      applyTransform(true);
    } else if (gesture === "swipe-x") {
      if (tx <= -SWIPE_NEXT_PX && index < images.length - 1) show(index + 1);
      else if (tx >= SWIPE_NEXT_PX && index > 0) show(index - 1);
      else {
        tx = 0;
        applyTransform(true);
      }
    }
    gesture = null;
  });

  closeBtn.addEventListener("click", close);
  prevBtn?.addEventListener("click", () => {
    if (index > 0) show(index - 1);
  });
  nextBtn?.addEventListener("click", () => {
    if (index < images.length - 1) show(index + 1);
  });
  // 배경 빈 공간을 눌러도 닫힌다.
  stage.addEventListener("click", (event) => {
    if (event.target === stage) close();
  });

  document.documentElement.classList.add("lightbox-open");
  document.body.classList.add("lightbox-open");
  document.body.append(root);
  window.addEventListener("keydown", onKeyDown);
  show(index);
  closeBtn.focus();
  return { close };
}
