// 로그인 화면: 로그인에 성공하면 토큰을 저장하고 원래 보던 화면(next)으로 돌아간다.
import { getMe, login } from "../api.js";
import { RESET_PASSWORD_PAGE, SIGNUP_PAGE, authPageUrl, getNextFromUrl, renderHeader, safeNext } from "../auth.js";
import { t } from "../i18n.js";
import { renderOAuthButtons } from "../oauth-buttons.js";
import { getToken, setToken } from "../token.js";
import { clearFormErrors, showFormErrors, withContextMessage } from "../ui.js";

// OAuth 콜백이 URL 프래그먼트(#oauth_token=...&next=...)로 토큰을 넘겼으면 즉시 저장하고 이동한다.
if (window.location.hash.startsWith("#oauth_token=")) {
  const hashParams = new URLSearchParams(window.location.hash.slice(1));
  const oauthToken = hashParams.get("oauth_token");
  const oauthNext = safeNext(hashParams.get("next"));
  if (oauthToken) {
    setToken(oauthToken);
    history.replaceState(null, "", window.location.pathname + window.location.search);
    window.location.replace(oauthNext);
  }
}

const form = document.getElementById("login-form");
const errorBox = document.getElementById("login-error");
const notice = document.getElementById("login-notice");
const submitButton = form.querySelector('button[type="submit"]');
const next = getNextFromUrl();

// 가입·재설정 화면으로 갔다가 돌아와도 next가 유지되게 한다.
document.getElementById("signup-link").href = authPageUrl(SIGNUP_PAGE);
document.getElementById("reset-link").href = authPageUrl(RESET_PASSWORD_PAGE);

// 가입 직후에는 안내를 보여준다. 이메일은 주소에 개인정보가 남지 않도록 넘겨받지 않는다.
const queryParams = new URLSearchParams(window.location.search);
if (queryParams.get("joined") === "1") {
  notice.textContent = t("login.joined");
  notice.hidden = false;
} else if (queryParams.get("reset") === "1") {
  notice.textContent = t("login.reset_done");
  notice.hidden = false;
} else if (queryParams.get("oauth_error")) {
  const oauthErrorBox = document.getElementById("oauth-error") ?? errorBox;
  oauthErrorBox.textContent = queryParams.get("oauth_error") === "banned" ? t("auth.oauth_banned") : t("auth.oauth_failed");
  oauthErrorBox.hidden = false;
}

const emailToggleWrap = document.getElementById("email-login-toggle-wrap");
const emailToggle = document.getElementById("email-login-toggle");
const emailPanel = document.getElementById("email-login-panel");
const passwordToggle = document.getElementById("password-toggle");
const forceEmailOpen = queryParams.get("joined") === "1" || queryParams.get("reset") === "1";

passwordToggle?.addEventListener("click", () => {
  const input = form.elements.password;
  const showing = input.type === "text";
  input.type = showing ? "password" : "text";
  passwordToggle.setAttribute("aria-pressed", String(!showing));
  passwordToggle.setAttribute("aria-label", showing ? t("login.password_show") : t("login.password_hide"));
});

emailToggle?.addEventListener("click", () => {
  const open = emailPanel.hidden;
  emailPanel.hidden = !open;
  emailToggle.setAttribute("aria-expanded", String(open));
  if (open) form.elements.username?.focus();
});

redirectIfLoggedIn();
renderHeader(document.getElementById("site-header"));
renderOAuthButtons(document.getElementById("oauth-section"), next, { showDivider: false }).then((hasOAuth) => {
  if (!emailPanel) return;
  if (!hasOAuth || !emailToggleWrap || !emailToggle) {
    emailPanel.hidden = false;
    return;
  }
  emailToggleWrap.hidden = false;
  if (!forceEmailOpen) {
    emailPanel.hidden = true;
    emailToggle.setAttribute("aria-expanded", "false");
  } else {
    emailPanel.hidden = false;
    emailToggle.setAttribute("aria-expanded", "true");
  }
});

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  clearFormErrors(form, errorBox);
  setSubmitting(true);

  try {
    const { access_token } = await login(form.elements.username.value.trim(), form.elements.password.value);
    setToken(access_token);
    // replace를 써서, 뒤로 가기를 눌렀을 때 로그인 화면이 다시 나오지 않게 한다.
    window.location.replace(next);
  } catch (error) {
    // 401은 서버 메시지를 공통 영역에, 422는 해당 칸 아래에 보여준다.
    // 다른 언어 화면에서는 401(이메일·비밀번호 틀림)·403(이용 정지)을 이 화면에 맞는 번역 문장 + 원문으로 보여준다.
    const context = { 401: "login.failed", 403: "login.suspended" }[error.status];
    showFormErrors(form, errorBox, context ? withContextMessage(error, context) : error);
    // 다시 입력하기 쉽게 비밀번호만 비운다.
    if (error.status === 401) {
      form.elements.password.value = "";
      form.elements.password.focus();
    }
    setSubmitting(false);
  }
});

// 이미 로그인한 상태로 들어오면 로그인 화면을 보여줄 필요가 없다.
// 토큰이 있어도 만료되었을 수 있으므로 서버에 확인한 뒤에만 이동한다.
async function redirectIfLoggedIn() {
  if (!getToken()) return;
  try {
    await getMe();
    window.location.replace(next);
  } catch {
    // 401이면 api.js가 토큰을 지웠으므로 로그인 화면을 그대로 쓴다.
  }
}

function setSubmitting(isSubmitting) {
  submitButton.disabled = isSubmitting;
  submitButton.textContent = isSubmitting ? t("login.submitting") : t("term.login");
}
