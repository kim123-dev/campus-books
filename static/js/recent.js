// 최근 검색어·최근 본 교재 브라우저 저장소 관리 (localStorage 기반, 서버 부담 없음).
// 사생활 보호 모드 등에서 localStorage 접근이 막혀도 예외를 삼켜 화면이 멈추지 않게 한다.

const RECENT_SEARCHES_KEY = "campus-books.recent-searches";
const RECENT_POSTS_KEY = "campus-books.recent-posts";
const MAX_RECENT_SEARCHES = 8;
const MAX_RECENT_POSTS = 10;

function readJson(key, fallback) {
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) return fallback;
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed : fallback;
  } catch {
    return fallback;
  }
}

function writeJson(key, value) {
  try {
    window.localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // 저장 공간 부족·사생활 보호 모드에서는 조용히 건너뛴다.
  }
}

/** 최근 검색어 목록(최신순, 최대 8개). */
export function getRecentSearches() {
  return readJson(RECENT_SEARCHES_KEY, [])
    .filter((item) => typeof item === "string" && item.trim() !== "")
    .slice(0, MAX_RECENT_SEARCHES);
}

/** 검색어를 최근 목록 맨 앞에 추가한다(대소문자 무시 중복 제거). */
export function addRecentSearch(query) {
  const cleaned = typeof query === "string" ? query.trim() : "";
  if (!cleaned) return getRecentSearches();
  const lower = cleaned.toLowerCase();
  const next = [cleaned, ...getRecentSearches().filter((item) => item.toLowerCase() !== lower)].slice(
    0,
    MAX_RECENT_SEARCHES,
  );
  writeJson(RECENT_SEARCHES_KEY, next);
  return next;
}

/** 최근 검색어 하나를 삭제한다. */
export function removeRecentSearch(query) {
  const lower = typeof query === "string" ? query.trim().toLowerCase() : "";
  const next = getRecentSearches().filter((item) => item.toLowerCase() !== lower);
  writeJson(RECENT_SEARCHES_KEY, next);
  return next;
}

/** 최근 검색어를 모두 비운다. */
export function clearRecentSearches() {
  writeJson(RECENT_SEARCHES_KEY, []);
  return [];
}

/** 최근 본 교재 목록(최신순, 최대 10개). */
export function getRecentPosts() {
  return readJson(RECENT_POSTS_KEY, [])
    .filter(
      (item) =>
        item &&
        typeof item === "object" &&
        Number.isInteger(item.id) &&
        item.id > 0 &&
        typeof item.title === "string" &&
        typeof item.price === "number",
    )
    .slice(0, MAX_RECENT_POSTS);
}

/** 상세 화면을 연 교재를 최근 본 목록 맨 앞에 기록한다. */
export function addRecentPost(post) {
  if (!post || !Number.isInteger(post.id) || post.id <= 0) return getRecentPosts();
  const firstImage = Array.isArray(post.images) && post.images.length > 0 ? post.images[0] : null;
  const thumb = firstImage?.thumbnail_url ?? firstImage?.url ?? post.thumbnail_url ?? null;
  const entry = {
    id: post.id,
    title: String(post.title ?? ""),
    price: Number(post.price ?? 0),
    thumb: typeof thumb === "string" ? thumb : null,
  };
  const next = [entry, ...getRecentPosts().filter((item) => item.id !== entry.id)].slice(0, MAX_RECENT_POSTS);
  writeJson(RECENT_POSTS_KEY, next);
  return next;
}

/** 최근 본 교재 목록을 모두 비운다. */
export function clearRecentPosts() {
  writeJson(RECENT_POSTS_KEY, []);
  return [];
}
