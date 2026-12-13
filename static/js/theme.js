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

const SVG_NS = "http://www.w3.org/2000/svg";

/** Lucide 스타일의 깔끔한 20px 선형 SVG 해·달 아이콘을 만든다(DOM API로 안전하게 생성). */
function createThemeSvg(isDark) {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("class", "theme-toggle__icon");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("width", "20");
  svg.setAttribute("height", "20");
  svg.setAttribute("fill", "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", "2");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");

  if (isDark) {
    const circle = document.createElementNS(SVG_NS, "circle");
    circle.setAttribute("cx", "12");
    circle.setAttribute("cy", "12");
    circle.setAttribute("r", "4");
    svg.append(circle);
    for (const [x1, y1, x2, y2] of [
      ["12", "2", "12", "4"],
      ["12", "20", "12", "22"],
      ["4.93", "4.93", "6.34", "6.34"],
      ["17.66", "17.66", "19.07", "19.07"],
      ["2", "12", "4", "12"],
      ["20", "12", "22", "12"],
      ["6.34", "17.66", "4.93", "19.07"],
      ["19.07", "4.93", "17.66", "6.34"],
    ]) {
      const line = document.createElementNS(SVG_NS, "line");
      line.setAttribute("x1", x1);
      line.setAttribute("y1", y1);
      line.setAttribute("x2", x2);
      line.setAttribute("y2", y2);
      svg.append(line);
    }
  } else {
    const path = document.createElementNS(SVG_NS, "path");
    path.setAttribute("d", "M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z");
    svg.append(path);
  }
  return svg;
}

/** 헤더 오른쪽 원터치 라이트/다크 전환 버튼. */
export function themeToggleButton() {
  const button = el("button", {
    type: "button",
    className: "theme-toggle",
    attrs: { id: "theme-toggle" },
  });
  const sync = () => {
    const isDark = getEffectiveTheme() === "dark";
    button.replaceChildren(createThemeSvg(isDark));
    const label = isDark ? t("theme.toggle_to_light") : t("theme.toggle_to_dark");
    button.setAttribute("aria-label", label);
    button.setAttribute("title", label);
    button.setAttribute("aria-pressed", String(isDark));
  };
  sync();
  onThemeChange(sync);
  button.addEventListener("click", () => {
    button.classList.remove("is-spinning");
    // 리플로우로 연속 클릭 시에도 회전 애니메이션을 매번 재생한다.
    void button.offsetWidth;
    button.classList.add("is-spinning");
    toggleTheme();
  });
  return button;
}
