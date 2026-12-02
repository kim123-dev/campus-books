// 로그인·회원가입 화면 공통 소셜 로그인(카카오·구글) 버튼.
// 서버(/auth/oauth/providers)에서 환경 변수가 설정된 제공자만 받아와 그린다. innerHTML은 쓰지 않는다.
import { request } from "./api.js";
import { t } from "./i18n.js";
import { el } from "./ui.js";

const PROVIDER_META = {
  kakao: { labelKey: "auth.oauth_kakao", className: "oauth-btn oauth-btn--kakao" },
  google: { labelKey: "auth.oauth_google", className: "oauth-btn oauth-btn--google" },
};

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
      el("a", {
        className: meta.className,
        href,
        text: t(meta.labelKey),
        attrs: { "data-oauth-provider": provider },
      }),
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
