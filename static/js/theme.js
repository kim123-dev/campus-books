// 화면 테마 관리 (system / light / dark). localStorage에 저장하고 <html data-theme>를 갱신한다.
import { t } from "./i18n.js";
import { el } from "./ui.js";

const THEME_KEY = "campus-books.theme";
const VALID_THEMES = new Set(["system", "light", "dark"]);
const media = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;
const changeListeners = new Set();

export function getThemePreference() {
  try {
    const stored = localStorage.getItem(THEME_KEY);
    return VALID_THEMES.has(stored) ? stored : "system";
  } catch {
    return "system";
  }
}

export function getEffectiveTheme(pref = getThemePreference()) {
  if (pref === "dark" || pref === "light") return pref;
  return media && media.matches ? "dark" : "light";
}

export function applyTheme(pref = getThemePreference()) {
  const effective = getEffectiveTheme(pref);
  document.documentElement.setAttribute("data-theme", effective);
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute("content", effective === "dark" ? "#111318" : "#5b3fd6");
  for (const listener of changeListeners) {
    try {
      listener(pref, effective);
    } catch {
      // 개별 리스너 오류가 테마 전환을 막지 않게 한다.
    }
  }
  return effective;
}

export function setThemePreference(pref) {
  const next = VALID_THEMES.has(pref) ? pref : "system";
  try {
    localStorage.setItem(THEME_KEY, next);
  } catch {
    // 저장소가 막혀도 이번 화면에는 즉시 반영한다.
  }
  return applyTheme(next);
}

export function toggleTheme() {
  const next = getEffectiveTheme() === "dark" ? "light" : "dark";
  return setThemePreference(next);
}

export function onThemeChange(listener) {
  changeListeners.add(listener);
  return () => changeListeners.delete(listener);
}

if (media && typeof media.addEventListener === "function") {
  media.addEventListener("change", () => {
    if (getThemePreference() === "system") applyTheme("system");
  });
}

// 초기 로드 시 theme-color 메타 태그까지 맞춘다.
applyTheme();

/** 헤더 오른쪽 원터치 라이트/다크 전환 버튼. */
export function themeToggleButton() {
  const button = el("button", {
    type: "button",
    className: "theme-toggle",
    attrs: { id: "theme-toggle" },
  });
  const sync = () => {
    const isDark = getEffectiveTheme() === "dark";
    button.textContent = isDark ? "☀" : "☾";
    const label = isDark ? t("theme.toggle_to_light") : t("theme.toggle_to_dark");
    button.setAttribute("aria-label", label);
    button.setAttribute("title", label);
    button.setAttribute("aria-pressed", String(isDark));
  };
  sync();
  onThemeChange(sync);
  button.addEventListener("click", () => toggleTheme());
  return button;
}
