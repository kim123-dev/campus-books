// 비밀번호 재설정 화면 (로그인하지 않은 상태)
// 1단계 이메일 → 그 계정의 질문, 2단계 답 확인(또는 이메일 6자리 인증 코드) → 10분짜리 확인증, 3단계 새 비밀번호.
// 가입하지 않은 이메일에도 서버가 그럴듯한 질문과 같은 실패 응답을 주므로, 화면도 계정이 있는지 따로 알려주지 않는다.
import {
  getResetMethods,
  getResetQuestion,
  resetPassword,
  sendResetEmailCode,
  verifyResetAnswer,
  verifyResetEmailCode,
} from "../api.js";
import { LOGIN_PAGE, authPageUrl, renderHeader } from "../auth.js";
import { t } from "../i18n.js";
import { clearFormErrors, showFormErrors, withContextMessage } from "../ui.js";

const questionForm = document.getElementById("question-form");
const questionError = document.getElementById("question-error");
const verifyForm = document.getElementById("verify-form");
const verifyError = document.getElementById("verify-error");
const verifyButton = document.getElementById("verify-button");
const verifyOk = document.getElementById("verify-ok");
const answerInput = document.getElementById("answer");
const emailResetAlt = document.getElementById("email-reset-alt");
const switchToEmailButton = document.getElementById("switch-to-email");
const emailVerifyForm = document.getElementById("email-verify-form");
const emailResetAddress = document.getElementById("email-reset-address");
const emailSentStatus = document.getElementById("email-sent-status");
const emailCodeInput = document.getElementById("email-code");
const emailVerifyOk = document.getElementById("email-verify-ok");
const emailVerifyError = document.getElementById("email-verify-error");
const emailVerifyButton = document.getElementById("email-verify-button");
const emailAltActions = document.getElementById("email-alt-actions");
const resendEmailButton = document.getElementById("resend-email-code");
const switchToQuestionButton = document.getElementById("switch-to-question");
const resetForm = document.getElementById("reset-form");
const resetError = document.getElementById("reset-error");

let email = "";
// 답 또는 이메일 코드가 맞았을 때 서버가 준 일회용 확인증. 화면 안에만 두고 저장하지 않는다.
let resetToken = null;
// 현재 2단계 인증 수단: "question" 또는 "email"
let verifyMode = "question";
let emailResetAvailable = false;
let resendTimerId = null;
let resendSecondsLeft = 0;

// 로그인 화면으로 돌아가도 next가 유지되게 한다.
document.getElementById("login-link").href = authPageUrl(LOGIN_PAGE);
renderHeader(document.getElementById("site-header"));

// 서버에 Brevo 이메일 설정이 되어 있으면 질문 화면 아래에 이메일 인증 전환 버튼을 노출한다.
getResetMethods()
  .then((methods) => {
    emailResetAvailable = Boolean(methods?.email_code);
    if (emailResetAvailable && resetToken === null) {
      emailResetAlt.hidden = false;
    }
  })
  .catch(() => {
    emailResetAvailable = false;
  });

// ---------- 1단계: 이메일 → 질문 ----------

questionForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  clearFormErrors(questionForm, questionError);
  const submit = questionForm.querySelector("[type=submit]");
  submit.disabled = true;
  try {
    // 서버도 소문자로 맞춘다. 2단계에 보여줄 때도 같은 모양으로 보여준다.
    const value = questionForm.elements.email.value.trim().toLowerCase();
    const { question } = await getResetQuestion(value);
    email = value;
    showVerifyStep(question);
  } catch (error) {
    // 422(이메일 형식)는 칸 아래에, 429(요청 횟수 초과)는 공통 영역에 보여준다.
    showFormErrors(questionForm, questionError, error);
  } finally {
    submit.disabled = false;
  }
});

function showVerifyStep(question) {
  verifyMode = "question";
  document.getElementById("reset-email").textContent = email;
  document.getElementById("reset-question").textContent = question;
  questionForm.hidden = true;
  emailVerifyForm.hidden = true;
  verifyForm.hidden = false;
  emailResetAlt.hidden = !emailResetAvailable;
  answerInput.focus();
}

function resetToEmailStep() {
  stopResendCountdown();
  resetToken = null;
  verifyMode = "question";
  verifyForm.reset();
  emailVerifyForm.reset();
  resetForm.reset();
  clearFormErrors(verifyForm, verifyError);
  clearFormErrors(emailVerifyForm, emailVerifyError);
  clearFormErrors(resetForm, resetError);
  emailSentStatus.hidden = true;
  emailSentStatus.textContent = "";
  setQuestionVerified(false);
  setEmailVerified(false);
  verifyForm.hidden = true;
  emailVerifyForm.hidden = true;
  questionForm.hidden = false;
  questionForm.elements.email.focus();
}

// 이메일을 잘못 넣었을 때 처음(1단계)으로 돌아간다. 받은 확인증도 버린다.
document.getElementById("change-email").addEventListener("click", resetToEmailStep);
document.getElementById("email-change-email").addEventListener("click", resetToEmailStep);

// ---------- 2단계: 본인 확인 질문 답 확인 ----------

verifyForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (resetToken !== null) return;
  clearFormErrors(verifyForm, verifyError);
  if (answerInput.value.trim() === "") {
    showFormErrors(verifyForm, verifyError, { fieldErrors: { answer: t("reset.answer_required") } });
    return;
  }

  verifyButton.disabled = true;
  verifyButton.textContent = t("reset.verifying");
  try {
    const { reset_token: token } = await verifyResetAnswer({ email, answer: answerInput.value });
    resetToken = token;
    verifyMode = "question";
    setQuestionVerified(true);
    resetForm.elements.new_password.focus();
  } catch (error) {
    // 틀린 답(400, 남은 시도 횟수 포함)과 잠김(429, 남은 시간)은 답 칸 바로 아래에 보여준다.
    // 다른 언어 화면에서는 이 상황에 맞는 번역 문장 아래에 서버 원문(남은 횟수·시간이 들어 있음)을 붙인다.
    const context = { 400: "reset.wrong_answer", 429: "reset.too_many" }[error.status];
    if (context) {
      const { message, original } = withContextMessage(error, context);
      showFormErrors(verifyForm, verifyError, { fieldErrors: { answer: message }, fieldOriginals: { answer: original } });
    } else {
      showFormErrors(verifyForm, verifyError, error);
    }
    verifyButton.disabled = false;
    verifyButton.textContent = t("reset.verify");
  }
});

// 확인되면 답 칸을 잠그고 새 비밀번호 칸을 보여준다. 틀린 동안에는 새 비밀번호 칸이 보이지 않는다.
function setQuestionVerified(verified) {
  answerInput.readOnly = verified;
  verifyOk.hidden = !verified;
  verifyButton.hidden = verified;
  verifyButton.disabled = false;
  verifyButton.textContent = t("reset.verify");
  emailResetAlt.hidden = verified || !emailResetAvailable;
  resetForm.hidden = !verified;
}

// ---------- 2단계(대체): 이메일 6자리 인증 코드 ----------

function stopResendCountdown() {
  if (resendTimerId !== null) {
    window.clearInterval(resendTimerId);
    resendTimerId = null;
  }
  resendSecondsLeft = 0;
  resendEmailButton.disabled = false;
  resendEmailButton.textContent = t("reset.email_resend");
}

function startResendCountdown(seconds) {
  stopResendCountdown();
  resendSecondsLeft = Math.max(1, Math.ceil(seconds));
  const render = () => {
    if (resendSecondsLeft <= 0) {
      stopResendCountdown();
      return;
    }
    resendEmailButton.disabled = true;
    resendEmailButton.textContent = t("reset.email_resend_wait", { seconds: resendSecondsLeft });
  };
  render();
  resendTimerId = window.setInterval(() => {
    resendSecondsLeft -= 1;
    render();
  }, 1000);
}

async function requestEmailCode() {
  clearFormErrors(emailVerifyForm, emailVerifyError);
  resendEmailButton.disabled = true;
  resendEmailButton.textContent = t("reset.email_sending");
  try {
    const res = await sendResetEmailCode(email);
    emailSentStatus.textContent = t("reset.email_sent");
    emailSentStatus.hidden = false;
    startResendCountdown(res.cooldown_seconds || 60);
    emailCodeInput.focus();
  } catch (error) {
    if (error.status === 429 && error.retryAfter) {
      startResendCountdown(error.retryAfter);
    } else {
      stopResendCountdown();
    }
    showFormErrors(emailVerifyForm, emailVerifyError, error);
  }
}

switchToEmailButton.addEventListener("click", () => {
  if (!emailResetAvailable || resetToken !== null) return;
  verifyMode = "email";
  emailResetAddress.textContent = email;
  clearFormErrors(verifyForm, verifyError);
  clearFormErrors(emailVerifyForm, emailVerifyError);
  emailVerifyForm.reset();
  setEmailVerified(false);
  verifyForm.hidden = true;
  emailVerifyForm.hidden = false;
  requestEmailCode();
});

resendEmailButton.addEventListener("click", () => {
  if (resetToken !== null || resendSecondsLeft > 0) return;
  requestEmailCode();
});

switchToQuestionButton.addEventListener("click", () => {
  if (resetToken !== null) return;
  stopResendCountdown();
  verifyMode = "question";
  clearFormErrors(emailVerifyForm, emailVerifyError);
  emailVerifyForm.hidden = true;
  verifyForm.hidden = false;
  answerInput.focus();
});

emailVerifyForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (resetToken !== null) return;
  clearFormErrors(emailVerifyForm, emailVerifyError);
  const code = emailCodeInput.value.trim().replace(/\s+/g, "");
  if (!/^\d{6}$/.test(code)) {
    showFormErrors(emailVerifyForm, emailVerifyError, { fieldErrors: { code: t("reset.email_code_required") } });
    emailCodeInput.focus();
    return;
  }

  emailVerifyButton.disabled = true;
  emailVerifyButton.textContent = t("reset.verifying");
  try {
    const { reset_token: token } = await verifyResetEmailCode({ email, code });
    resetToken = token;
    verifyMode = "email";
    stopResendCountdown();
    setEmailVerified(true);
    resetForm.elements.new_password.focus();
  } catch (error) {
    const context = { 400: "reset.wrong_code", 429: "reset.too_many" }[error.status];
    if (context) {
      const { message, original } = withContextMessage(error, context);
      showFormErrors(emailVerifyForm, emailVerifyError, { fieldErrors: { code: message }, fieldOriginals: { code: original } });
    } else {
      showFormErrors(emailVerifyForm, emailVerifyError, error);
    }
    emailVerifyButton.disabled = false;
    emailVerifyButton.textContent = t("reset.verify");
  }
});

function setEmailVerified(verified) {
  emailCodeInput.readOnly = verified;
  emailVerifyOk.hidden = !verified;
  emailVerifyButton.hidden = verified;
  emailVerifyButton.disabled = false;
  emailVerifyButton.textContent = t("reset.verify");
  emailAltActions.hidden = verified;
  resetForm.hidden = !verified;
}

// ---------- 3단계: 새 비밀번호 ----------

resetForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  clearFormErrors(resetForm, resetError);
  const { new_password: password, new_password_confirm: confirm } = resetForm.elements;

  // 비밀번호 확인은 서버 API에 없는 항목이라 브라우저에서만 검사한다.
  if (password.value !== confirm.value) {
    showFormErrors(resetForm, resetError, { fieldErrors: { new_password_confirm: t("reset.password_mismatch") } });
    confirm.focus();
    return;
  }

  const submit = resetForm.querySelector("[type=submit]");
  submit.disabled = true;
  submit.textContent = t("reset.submitting");
  try {
    await resetPassword({ reset_token: resetToken, new_password: password.value });
    window.location.assign(authPageUrl(LOGIN_PAGE, { reset: "1" }));
  } catch (error) {
    // 확인증이 만료(10분)됐으면(400) 공통 영역에 안내하고 현재 수단에서 다시 확인하게 한다. 422는 해당 칸 아래에.
    if (error.status === 400) {
      resetToken = null;
      if (verifyMode === "email") {
        setEmailVerified(false);
        emailCodeInput.focus();
      } else {
        setQuestionVerified(false);
        answerInput.focus();
      }
    }
    const activeForm = verifyMode === "email" ? emailVerifyForm : verifyForm;
    const activeError = verifyMode === "email" ? emailVerifyError : verifyError;
    const shown = error.status === 400 ? withContextMessage(error, "reset.expired") : error;
    showFormErrors(resetForm.hidden ? activeForm : resetForm, resetForm.hidden ? activeError : resetError, shown);
    submit.disabled = false;
    submit.textContent = t("reset.submit");
  }
});
