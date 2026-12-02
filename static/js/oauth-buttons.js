// 로그인·회원가입 화면 공통 소셜 로그인(카카오·구글) 버튼.
// 서버(/auth/oauth/providers)에서 환경 변수가 설정된 제공자만 받아와 그린다. innerHTML은 쓰지 않는다.
import { request } from "./api.js";
import { t } from "./i18n.js";
import { el } from "./ui.js";

const SVG_NS = "http://www.w3.org/2000/svg";

const PROVIDER_META = {
  kakao: { labelKey: "auth.oauth_kakao", className: "oauth-btn oauth-btn--kakao" },
  google: { labelKey: "auth.oauth_google", className: "oauth-btn oauth-btn--google" },
};

function svgEl(tag, attrs = {}) {
  const node = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, String(v));
  return node;
}

/** 카카오 말풍선 · 구글 4색 G 공식 스타일 인라인 SVG 아이콘 */
function createProviderIcon(provider) {
  if (provider === "kakao") {
    const svg = svgEl("svg", { class: "oauth-btn__icon", viewBox: "0 0 24 24", width: 20, height: 20, "aria-hidden": "true", focusable: "false" });
    svg.append(
      svgEl("path", {
        fill: "#191919",
        d: "M12 3C6.48 3 2 6.48 2 10.77c0 2.75 1.82 5.17 4.56 6.54l-1.16 4.24c-.1.36.31.65.62.44l5.02-3.34c.31.03.63.05.96.05 5.52 0 10-3.48 10-7.93C22 6.48 17.52 3 12 3z",
      }),
    );
    return svg;
  }
  if (provider === "google") {
    const svg = svgEl("svg", { class: "oauth-btn__icon", viewBox: "0 0 24 24", width: 20, height: 20, "aria-hidden": "true", focusable: "false" });
    svg.append(
      svgEl("path", { fill: "#4285F4", d: "M23.49 12.27c0-.79-.07-1.54-.19-2.27H12v4.51h6.47c-.29 1.48-1.14 2.73-2.4 3.58v3h3.86c2.26-2.09 3.56-5.17 3.56-8.82z" }),
      svgEl("path", { fill: "#34A853", d: "M12 24c3.24 0 5.95-1.08 7.93-2.91l-3.86-3c-1.08.72-2.45 1.16-4.07 1.16-3.13 0-5.78-2.11-6.73-4.96H1.29v3.09C3.26 21.3 7.31 24 12 24z" }),
      svgEl("path", { fill: "#FBBC05", d: "M5.27 14.29A7.12 7.12 0 0 1 4.9 12c0-.8.14-1.57.37-2.29V6.62H1.29A11.96 11.96 0 0 0 0 12c0 1.94.46 3.77 1.29 5.38l3.98-3.09z" }),
      svgEl("path", { fill: "#EA4335", d: "M12 4.75c1.77 0 3.35.61 4.6 1.8l3.42-3.42C17.95 1.19 15.24 0 12 0 7.31 0 3.26 2.7 1.29 6.62l3.98 3.09c.95-2.85 3.6-4.96 6.73-4.96z" }),
    );
    return svg;
  }
  return null;
}

/**
 * 활성화된 소셜 로그인 버튼을 section 안에 그린다.
 * 활성 제공자가 없으면 section을 숨긴 채로 둔다.
 */
export async function renderOAuthButtons(section, nextPath, { showDivider = true } = {}) {
  if (!section) return false;
  let providers = [];
  try {
    const res = await request("/auth/oauth/providers");
    providers = Array.isArray(res?.providers) ? res.providers : [];
  } catch {
    return false;
  }
  const links = [];
  for (const provider of providers) {
    const meta = PROVIDER_META[provider];
    if (!meta) continue;
    const params = new URLSearchParams();
    if (nextPath) params.set("next", nextPath);
    const href = `/auth/oauth/${encodeURIComponent(provider)}/start${params.toString() ? `?${params}` : ""}`;
    links.push(
      el(
        "a",
        {
          className: meta.className,
          href,
          attrs: { "data-oauth-provider": provider },
        },
        createProviderIcon(provider),
        el("span", { text: t(meta.labelKey) }),
      ),
    );
  }
  if (links.length === 0) return false;
  const list = el("div", { className: "oauth-buttons" }, ...links);
  if (showDivider) {
    const divider = el("p", { className: "oauth-divider" }, el("span", { text: t("auth.oauth_or") }));
    section.replaceChildren(divider, list);
  } else {
    section.replaceChildren(list);
  }
  section.hidden = false;
  return true;
}
