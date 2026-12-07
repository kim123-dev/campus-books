// 공용 ISBN 바코드 스캐너 창. 글쓰기·홈 검색·찾는 교재 알림 화면이 함께 쓴다.
// - 카메라: BarcodeDetector가 있으면 그것으로, 없으면(아이폰 Safari 등) 순수 JS EAN-13 디코더로 읽는다.
// - 사진으로 스캔: 카메라가 없거나 초점이 안 맞는 노트북 웹캠에서도, 찍어 둔 바코드 사진 한 장으로 읽는다.
// 외부 CDN·라이브러리 없이 동작하고, 화면은 el()로만 만든다(HTML 문자열 직접 삽입 금지).
import { CENTER_ROWS, DENSE_ROWS, decodeIsbnFromCanvas, toIsbn } from "./barcode-ean13.js";
import { t } from "./i18n.js";
import { el } from "./ui.js";

// 프레임 검사 간격(ms). 너무 짧으면 저사양 휴대폰이 버벅인다.
const SCAN_INTERVAL_MS = 150;
// 사진 파일을 읽을 때 시도하는 가로 크기. 큰 사진의 작은 바코드와 가까이 찍은 큰 바코드를 모두 잡으려고 여러 번 본다.
const FILE_WIDTHS = [1600, 1000, 640];

/**
 * 바코드로 찾은 교재명을 검색어·알림 키워드로 줄인다. "자료구조(개정3판)"처럼 괄호 속 판차·부제는 글마다 다르게 적으므로 빼고 찾는다.
 * 괄호를 빼면 비는 제목이면 원래 제목을 그대로 쓴다. (검색창 maxlength 100)
 */
export function searchTermFromBookTitle(title) {
  const raw = String(title || "").trim();
  const stripped = raw.replace(/\s*[([（［][^)\]）］]*[)\]）］]\s*/g, " ").replace(/\s+/g, " ").trim();
  return (stripped || raw).slice(0, 100);
}

function createNativeDetector() {
  if (typeof window.BarcodeDetector !== "function") return null;
  try {
    return new window.BarcodeDetector({ formats: ["ean_13"] });
  } catch {
    return null;
  }
}

/** BarcodeDetector 결과 중 책 ISBN인 첫 값. 없으면 null. */
async function detectNative(detector, source) {
  if (!detector) return null;
  try {
    const codes = await detector.detect(source);
    for (const item of codes) {
      const isbn = toIsbn(item?.rawValue);
      if (isbn) return isbn;
    }
  } catch {
    // 지원하지 않는 입력이거나 일시 오류면 JS 디코더로 넘어간다.
  }
  return null;
}

/** 사진 파일을 그릴 수 있는 이미지로 연다. EXIF 회전(세로 사진)을 반영한다. */
async function loadImage(file) {
  if (typeof window.createImageBitmap === "function") {
    try {
      return await window.createImageBitmap(file, { imageOrientation: "from-image" });
    } catch {
      // 일부 브라우저는 옵션을 모르면 실패한다. 아래 <img> 방식으로 다시 연다.
    }
  }
  const url = URL.createObjectURL(file);
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    return img;
  } finally {
    URL.revokeObjectURL(url);
  }
}

/** 이미지를 width 너비로 줄여(rotate=true면 90도 돌려) 캔버스에 그린다. */
function drawScaled(image, width, rotate) {
  const srcW = image.width;
  const srcH = image.height;
  const scale = Math.min(1, width / (rotate ? srcH : srcW));
  const w = Math.max(1, Math.round(srcW * scale));
  const h = Math.max(1, Math.round(srcH * scale));
  const canvas = document.createElement("canvas");
  canvas.width = rotate ? h : w;
  canvas.height = rotate ? w : h;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  if (rotate) {
    ctx.translate(canvas.width, 0);
    ctx.rotate(Math.PI / 2);
  }
  ctx.drawImage(image, 0, 0, w, h);
  return canvas;
}

/**
 * 바코드 사진 파일에서 ISBN을 읽는다. 못 읽으면 null, 열 수 없는 사진이면 예외.
 * 크기를 바꿔 가며, 세로로 찍힌 바코드도 잡도록 90도 돌려서도 본다.
 */
export async function decodeIsbnFromImageFile(file) {
  const image = await loadImage(file);
  const detector = createNativeDetector();
  try {
    const nativeHit = await detectNative(detector, image);
    if (nativeHit) return nativeHit;
    for (const rotate of [false, true]) {
      for (const width of FILE_WIDTHS) {
        const canvas = drawScaled(image, width, rotate);
        const code = decodeIsbnFromCanvas(canvas, { rows: DENSE_ROWS });
        if (code) return code;
      }
    }
    return null;
  } finally {
    image.close?.();
  }
}

/**
 * 스캐너 창을 연다. 읽은 ISBN 문자열로, 닫으면 null로 끝나는 Promise를 돌려준다.
 * 카메라를 못 쓰면 창 안에 안내를 띄우고 "사진으로 스캔"만 남긴다.
 */
export function openIsbnScanner() {
  return new Promise((resolve) => {
    const previousFocus = document.activeElement;
    const detector = createNativeDetector();
    const canvas = document.createElement("canvas");
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    let stream = null;
    let frameId = null;
    let closed = false;
    let torchOn = false;
    let busy = false;

    const video = el("video", { className: "scan-modal__video", playsInline: true, muted: true, attrs: { playsinline: "", muted: "" } });
    const guide = el("div", { className: "scan-modal__guide", attrs: { "aria-hidden": "true" } });
    const frame = el("div", { className: "scan-modal__frame", hidden: true }, video, guide);
    const status = el("p", { className: "scan-modal__status", text: t("scan.starting"), attrs: { role: "status", "aria-live": "polite" } });

    const fileInput = el("input", { type: "file", accept: "image/*", className: "visually-hidden", id: `scan-file-${Date.now()}` });
    const fileButton = el("label", { className: "button", htmlFor: fileInput.id, text: t("scan.from_photo") });
    const torchButton = el("button", { type: "button", className: "button", text: t("scan.torch_on"), hidden: true });
    const cancelButton = el("button", { type: "button", className: "button", text: t("common.cancel") });

    const title = el("h2", { className: "scan-modal__title", id: `scan-title-${Date.now()}`, text: t("scan.title") });
    const panel = el(
      "div",
      { className: "scan-modal__panel", attrs: { role: "dialog", "aria-modal": "true", "aria-labelledby": title.id } },
      title,
      frame,
      el("p", { className: "scan-modal__hint", text: t("scan.hint") }),
      status,
      el("div", { className: "scan-modal__actions" }, fileInput, fileButton, torchButton, cancelButton),
    );
    const overlay = el("div", { className: "scan-modal" }, panel);

    const setStatus = (text, isError = false) => {
      status.textContent = text;
      status.classList.toggle("scan-modal__status--error", isError);
    };

    const stopCamera = () => {
      if (frameId !== null) {
        window.cancelAnimationFrame(frameId);
        frameId = null;
      }
      if (stream) {
        for (const track of stream.getTracks()) track.stop();
        stream = null;
      }
      video.srcObject = null;
    };

    const close = (result) => {
      if (closed) return;
      closed = true;
      stopCamera();
      document.removeEventListener("keydown", onKeydown);
      window.removeEventListener("pagehide", onPageHide);
      overlay.remove();
      document.body.classList.remove("scan-modal-open");
      if (previousFocus && typeof previousFocus.focus === "function") previousFocus.focus();
      resolve(result);
    };

    function onKeydown(event) {
      if (event.key === "Escape") close(null);
    }
    function onPageHide() {
      close(null);
    }

    const tick = async (ts, lastAt) => {
      if (closed || !stream) return;
      let nextLast = lastAt;
      if (!busy && ts - lastAt >= SCAN_INTERVAL_MS && video.readyState >= 2 && video.videoWidth > 0) {
        nextLast = ts;
        busy = true;
        let found = await detectNative(detector, video);
        // 아이폰 Safari 등 BarcodeDetector 미지원 브라우저는 순수 JS EAN-13 디코더로 읽는다.
        if (!found && ctx && !closed) {
          const targetW = Math.min(960, video.videoWidth);
          const targetH = Math.round((video.videoHeight / video.videoWidth) * targetW);
          if (canvas.width !== targetW || canvas.height !== targetH) {
            canvas.width = targetW;
            canvas.height = targetH;
          }
          ctx.drawImage(video, 0, 0, targetW, targetH);
          found = decodeIsbnFromCanvas(canvas, { rows: CENTER_ROWS });
        }
        busy = false;
        if (found) {
          navigator.vibrate?.(60);
          close(found);
          return;
        }
      }
      frameId = window.requestAnimationFrame((nextTs) => tick(nextTs, nextLast));
    };

    const setupTorch = (track) => {
      const caps = typeof track.getCapabilities === "function" ? track.getCapabilities() : {};
      // 연속 자동 초점을 지원하면 켠다. (책을 가까이 댈 때 흐려지는 문제 완화)
      if (Array.isArray(caps.focusMode) && caps.focusMode.includes("continuous")) {
        track.applyConstraints({ advanced: [{ focusMode: "continuous" }] }).catch(() => {});
      }
      if (!caps.torch) return;
      torchButton.hidden = false;
      torchButton.addEventListener("click", async () => {
        try {
          await track.applyConstraints({ advanced: [{ torch: !torchOn }] });
          torchOn = !torchOn;
          torchButton.textContent = torchOn ? t("scan.torch_off") : t("scan.torch_on");
          torchButton.setAttribute("aria-pressed", String(torchOn));
        } catch {
          torchButton.hidden = true;
        }
      });
    };

    const startCamera = async () => {
      if (!navigator.mediaDevices?.getUserMedia) {
        setStatus(t("scan.camera_unavailable"), true);
        return;
      }
      try {
        stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: "environment" }, width: { ideal: 1280 } },
          audio: false,
        });
        if (closed) {
          stopCamera();
          return;
        }
        video.srcObject = stream;
        await video.play();
        frame.hidden = false;
        setStatus(t("scan.scanning"));
        const [track] = stream.getVideoTracks();
        if (track) setupTorch(track);
        frameId = window.requestAnimationFrame((ts) => tick(ts, 0));
      } catch {
        stopCamera();
        setStatus(t("scan.camera_unavailable"), true);
      }
    };

    fileInput.addEventListener("change", async () => {
      const [file] = fileInput.files || [];
      fileInput.value = "";
      if (!file) return;
      setStatus(t("scan.reading_photo"));
      fileButton.classList.add("is-busy");
      try {
        const code = await decodeIsbnFromImageFile(file);
        if (closed) return;
        if (code) {
          close(code);
          return;
        }
        setStatus(t("scan.photo_not_found"), true);
      } catch {
        if (!closed) setStatus(t("scan.photo_unreadable"), true);
      } finally {
        fileButton.classList.remove("is-busy");
      }
    });
    cancelButton.addEventListener("click", () => close(null));
    // 바깥(어두운 배경)을 누르면 닫는다. 창 안을 누른 것은 무시한다.
    overlay.addEventListener("click", (event) => {
      if (event.target === overlay) close(null);
    });
    document.addEventListener("keydown", onKeydown);
    window.addEventListener("pagehide", onPageHide);

    document.body.append(overlay);
    document.body.classList.add("scan-modal-open");
    cancelButton.focus();
    startCamera();
  });
}
