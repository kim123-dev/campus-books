// 공용 실시간 번역 도우미. 홈 목록 카드·게시글 상세·1:1 채팅 화면이 함께 쓴다.
// - 서버에 DEEPL_API_KEY가 없으면(/translate/status -> enabled: false) 조용히 비활성화한다.
// - 영어(en)·중국어(zh-CN)가 선택되어 있으면 게시글과 채팅을 자동으로 실시간 번역한다.
// - 페이지 안에서도 메모리 캐시로 같은 문장의 중복 요청을 막는다.
import { getTranslateStatus, translateTexts } from "./api.js";
import { LANG } from "./i18n.js";

const MAX_BATCH_SIZE = 30;
const pageCache = new Map();
let statusPromise = null;

/** 현재 화면 언어가 한국어가 아닌(영어·중국어) 자동 번역 대상인지. */
export function isAutoTranslateLang(lang = LANG) {
  return lang === "en" || lang === "zh-CN";
}

/** 서버에서 실시간 번역 기능이 켜져 있는지 한 번만 조회해 기억한다. */
export function isTranslateEnabled() {
  if (!statusPromise) {
    statusPromise = getTranslateStatus()
      .then((res) => Boolean(res?.enabled))
      .catch(() => false);
  }
  return statusPromise;
}

/** DeepL이 판별한 원문 언어("KO", "EN", "ZH" 등)가 대상 언어와 같은지 비교한다. */
export function isSameLanguage(detectedSourceLang, targetLang = LANG) {
  if (!detectedSourceLang) return false;
  const src = String(detectedSourceLang).toUpperCase();
  if (targetLang === "ko") return src === "KO";
  if (targetLang === "en") return src === "EN" || src.startsWith("EN-");
  if (targetLang === "zh-CN") return src === "ZH" || src.startsWith("ZH-");
  return false;
}

function cacheKey(lang, text) {
  return `${lang}\u0000${text}`;
}

/**
 * 여러 문장을 대상 언어로 배치 번역한다.
 * 반환: [{ text, detected_source_lang, sameLang }]
 */
export async function translateBatch(texts, targetLang = LANG) {
  if (!Array.isArray(texts) || texts.length === 0) return [];
  const enabled = await isTranslateEnabled();
  if (!enabled) return null;

  const missing = [];
  const seenMissing = new Set();
  for (const raw of texts) {
    const trimmed = String(raw ?? "").trim();
    if (!trimmed) continue;
    const key = cacheKey(targetLang, trimmed);
    if (!pageCache.has(key) && !seenMissing.has(trimmed)) {
      seenMissing.add(trimmed);
      missing.push(trimmed);
    }
  }

  for (let i = 0; i < missing.length; i += MAX_BATCH_SIZE) {
    const chunk = missing.slice(i, i + MAX_BATCH_SIZE);
    const res = await translateTexts(chunk, targetLang);
    const items = res?.translations ?? [];
    for (let j = 0; j < chunk.length; j += 1) {
      const item = items[j];
      if (!item) continue;
      const detected = item.detected_source_lang ?? null;
      pageCache.set(cacheKey(targetLang, chunk[j]), {
        text: item.text ?? chunk[j],
        detected_source_lang: detected,
        sameLang: isSameLanguage(detected, targetLang),
      });
    }
  }

  return texts.map((raw) => {
    const trimmed = String(raw ?? "").trim();
    if (!trimmed) return { text: "", detected_source_lang: null, sameLang: true };
    const hit = pageCache.get(cacheKey(targetLang, trimmed));
    return hit ?? { text: trimmed, detected_source_lang: null, sameLang: false };
  });
}

/**
 * 영어·중국어 화면에서 목록 카드의 제목 등 DOM 요소들을 한 번의 배치 요청으로 자동 번역한다.
 * 번역 실패 시 원문을 그대로 두어 목록 표시를 방해하지 않는다.
 */
export async function autoTranslateElements(root, selector = ".post-card__title", targetLang = LANG) {
  if (!root || !isAutoTranslateLang(targetLang)) return;
  const nodes = [...root.querySelectorAll(selector)];
  if (nodes.length === 0) return;
  const originals = nodes.map((node) => {
    if (!node.dataset.originalText) node.dataset.originalText = node.textContent ?? "";
    return node.dataset.originalText;
  });
  try {
    const results = await translateBatch(originals, targetLang);
    if (!results) return;
    nodes.forEach((node, idx) => {
      if (!node.isConnected) return;
      const item = results[idx];
      if (item && item.text && !item.sameLang) {
        node.textContent = item.text;
        node.dataset.translated = "1";
      }
    });
  } catch {
    // 자동 번역은 보조 기능이므로 실패해도 원문 카드를 그대로 유지한다.
  }
}
