// 순수 JS EAN-13(ISBN-13) 1D 바코드 디코더.
// 아이폰 Safari처럼 BarcodeDetector API가 없는 브라우저에서 카메라 프레임(<video>)을 읽어
// 책 뒷면의 13자리 ISBN 바코드를 직접 해석한다. (외부 CDN·라이브러리 없음)

const L_PATTERNS = [
  [3, 2, 1, 1],
  [2, 2, 2, 1],
  [2, 1, 2, 2],
  [1, 4, 1, 1],
  [1, 1, 3, 2],
  [1, 2, 3, 1],
  [1, 1, 1, 4],
  [1, 3, 1, 2],
  [1, 2, 1, 3],
  [3, 1, 1, 2],
];

const G_PATTERNS = L_PATTERNS.map((p) => [...p].reverse());

const FIRST_DIGIT_PARITY = {
  LLLLLL: "0",
  LLGLGG: "1",
  LLGGLG: "2",
  LLGGGL: "3",
  LGLLGG: "4",
  LGGLLG: "5",
  LGGGLL: "6",
  LGLGLG: "7",
  LGLGGL: "8",
  LGGLGL: "9",
};

/** EAN-13 체크섬 검사 (13자리 숫자). */
export function isValidEan13(code) {
  if (!/^\d{13}$/.test(code)) return false;
  let sum = 0;
  for (let i = 0; i < 13; i += 1) {
    sum += Number(code[i]) * (i % 2 === 0 ? 1 : 3);
  }
  return sum % 10 === 0;
}

function matchDigit(runs, patterns) {
  const total = runs[0] + runs[1] + runs[2] + runs[3];
  if (total <= 0) return { digit: -1, error: Infinity };
  const unit = total / 7;
  let bestDigit = -1;
  let bestError = Infinity;
  for (let d = 0; d < 10; d += 1) {
    let err = 0;
    let ok = true;
    for (let k = 0; k < 4; k += 1) {
      const diff = Math.abs(runs[k] / unit - patterns[d][k]);
      if (diff > 0.65) {
        ok = false;
        break;
      }
      err += diff;
    }
    if (ok && err < bestError) {
      bestError = err;
      bestDigit = d;
    }
  }
  return { digit: bestDigit, error: bestError };
}

function decodeRunsFromStart(runs, startIdx) {
  // 시작 가드(3) + 왼쪽 6자리(24) + 중앙 가드(5) + 오른쪽 6자리(24) + 끝 가드(3) = 59개 런
  if (startIdx + 59 > runs.length) return null;

  const g0 = runs[startIdx];
  const g1 = runs[startIdx + 1];
  const g2 = runs[startIdx + 2];
  const guardAvg = (g0 + g1 + g2) / 3;
  if (guardAvg <= 0) return null;
  if (
    Math.abs(g0 - guardAvg) > guardAvg * 0.6 ||
    Math.abs(g1 - guardAvg) > guardAvg * 0.6 ||
    Math.abs(g2 - guardAvg) > guardAvg * 0.6
  ) {
    return null;
  }

  let parity = "";
  let leftDigits = "";
  let pos = startIdx + 3;
  for (let i = 0; i < 6; i += 1) {
    const slice = [runs[pos], runs[pos + 1], runs[pos + 2], runs[pos + 3]];
    const lMatch = matchDigit(slice, L_PATTERNS);
    const gMatch = matchDigit(slice, G_PATTERNS);
    if (lMatch.digit === -1 && gMatch.digit === -1) return null;
    if (lMatch.error <= gMatch.error) {
      parity += "L";
      leftDigits += String(lMatch.digit);
    } else {
      parity += "G";
      leftDigits += String(gMatch.digit);
    }
    pos += 4;
  }

  const firstDigit = FIRST_DIGIT_PARITY[parity];
  if (!firstDigit) return null;

  // 중앙 가드 5개(S-B-S-B-S)
  const cAvg = (runs[pos] + runs[pos + 1] + runs[pos + 2] + runs[pos + 3] + runs[pos + 4]) / 5;
  if (cAvg <= 0) return null;
  for (let k = 0; k < 5; k += 1) {
    if (Math.abs(runs[pos + k] - cAvg) > cAvg * 0.7) return null;
  }
  pos += 5;

  let rightDigits = "";
  for (let i = 0; i < 6; i += 1) {
    const slice = [runs[pos], runs[pos + 1], runs[pos + 2], runs[pos + 3]];
    const rMatch = matchDigit(slice, L_PATTERNS);
    if (rMatch.digit === -1) return null;
    rightDigits += String(rMatch.digit);
    pos += 4;
  }

  const candidate = firstDigit + leftDigits + rightDigits;
  return isValidEan13(candidate) ? candidate : null;
}

/** 흑백 1차원 스캔라인(0=흰색, 1=검은색)에서 EAN-13 코드를 찾는다. */
export function decodeEan13Scanline(bits) {
  const runs = [];
  const colors = [];
  let curColor = bits[0];
  let curLen = 1;
  for (let i = 1; i < bits.length; i += 1) {
    if (bits[i] === curColor) {
      curLen += 1;
    } else {
      runs.push(curLen);
      colors.push(curColor);
      curColor = bits[i];
      curLen = 1;
    }
  }
  runs.push(curLen);
  colors.push(curColor);

  const tryDirection = (r, c) => {
    for (let i = 0; i <= r.length - 59; i += 1) {
      // 시작 가드는 반드시 검은 막대(1)로 시작한다.
      if (c[i] !== 1) continue;
      const code = decodeRunsFromStart(r, i);
      if (code) return code;
    }
    return null;
  };

  return tryDirection(runs, colors) || tryDirection([...runs].reverse(), [...colors].reverse());
}

/** ISBN-10 체크섬 검사 (마지막 자리는 X 가능). */
export function isValidIsbn10(code) {
  if (!/^\d{9}[\dX]$/.test(code)) return false;
  let sum = 0;
  for (let i = 0; i < 10; i += 1) {
    const value = code[i] === "X" ? 10 : Number(code[i]);
    sum += value * (10 - i);
  }
  return sum % 11 === 0;
}

/**
 * 스캐너가 읽은 값을 책 ISBN으로 정리한다. 책이 아닌 상품 바코드(880… 등)나 체크섬이 틀린 값은 null.
 * BarcodeDetector는 과자·음료 바코드도 읽으므로, 서버에 보내기 전에 여기서 걸러 헛된 조회를 막는다.
 */
export function toIsbn(raw) {
  const cleaned = String(raw ?? "").replace(/[\s-]+/g, "").toUpperCase();
  if (/^\d{13}$/.test(cleaned)) {
    return isValidEan13(cleaned) && (cleaned.startsWith("978") || cleaned.startsWith("979")) ? cleaned : null;
  }
  return isValidIsbn10(cleaned) ? cleaned : null;
}

// 카메라 프레임용: 가이드 선 근처(가운데) 가로줄 몇 개만 본다. (150ms마다 돌므로 가볍게)
export const CENTER_ROWS = [0.5, 0.44, 0.56, 0.38, 0.62, 0.32, 0.68];
// 사진 파일용: 바코드가 사진 어디에 있든 찾도록 위에서 아래까지 촘촘히 본다. (한 번만 돌므로 넉넉히)
export const DENSE_ROWS = Array.from({ length: 31 }, (_, i) => 0.05 + i * 0.03);
// 국소 평균 대비 이 비율보다 어두우면 검은 막대로 본다. 흐린 사진을 위해 두 번째 값으로 한 번 더 본다.
const THRESHOLDS = [0.92, 0.85];

/**
 * Canvas의 RGBA 픽셀에서 여러 가로줄을 샘플링해 ISBN-13(978/979) 바코드를 읽는다.
 * rows는 높이 대비 위치(0~1) 목록. 기본은 카메라용 가운데 줄들.
 */
export function decodeIsbnFromCanvas(canvas, { rows = CENTER_ROWS } = {}) {
  const width = canvas.width;
  const height = canvas.height;
  if (width < 120 || height < 40) return null;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  if (!ctx) return null;

  for (const ratio of rows) {
    const y = Math.floor(height * ratio);
    const data = ctx.getImageData(0, y, width, 1).data;
    const gray = new Uint8Array(width);
    let minVal = 255;
    let maxVal = 0;
    for (let x = 0; x < width; x += 1) {
      const idx = x * 4;
      const lum = (data[idx] * 77 + data[idx + 1] * 150 + data[idx + 2] * 29) >> 8;
      gray[x] = lum;
      if (lum < minVal) minVal = lum;
      if (lum > maxVal) maxVal = lum;
    }
    if (maxVal - minVal < 30) continue;

    // 국소 이동 평균 기반 이진화로 그림자·조명 편차에 강하게 대응한다.
    const win = Math.max(16, Math.floor(width / 12));
    const prefix = new Uint32Array(width + 1);
    for (let x = 0; x < width; x += 1) prefix[x + 1] = prefix[x] + gray[x];
    const bits = new Uint8Array(width);
    for (const threshold of THRESHOLDS) {
      for (let x = 0; x < width; x += 1) {
        const left = Math.max(0, x - win);
        const right = Math.min(width, x + win + 1);
        const localAvg = (prefix[right] - prefix[left]) / (right - left);
        bits[x] = gray[x] < localAvg * threshold ? 1 : 0;
      }
      const code = decodeEan13Scanline(bits);
      if (code && (code.startsWith("978") || code.startsWith("979"))) {
        return code;
      }
    }
  }
  return null;
}
