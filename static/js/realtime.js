// 실시간 쪽지·알림 SSE 클라이언트 (fetch 스트림 + Authorization: Bearer 헤더 인증).
// 토큰을 URL 쿼리에 넣지 않아 서버 로그 노출을 막고, 연결이 끊어지면 지수 백오프로 자동 재연결한다.
import { getToken } from "./token.js";

const listeners = new Set();
let controller = null;
let reconnectTimer = null;
let retryDelayMs = 2000;
let running = false;

const MAX_RETRY_MS = 30000;

function clearReconnect() {
  if (reconnectTimer !== null) {
    window.clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }
}

function scheduleReconnect() {
  clearReconnect();
  if (!running || listeners.size === 0 || !getToken() || document.hidden) return;
  const delay = retryDelayMs;
  retryDelayMs = Math.min(MAX_RETRY_MS, retryDelayMs * 2);
  reconnectTimer = window.setTimeout(() => {
    reconnectTimer = null;
    connect();
  }, delay);
}

function dispatchEvent(payload) {
  for (const listener of listeners) {
    try {
      listener(payload);
    } catch {
      // 개별 리스너 오류가 스트림 수신을 멈추지 않게 한다.
    }
  }
}

async function connect() {
  if (!running || listeners.size === 0 || controller !== null) return;
  const token = getToken();
  if (!token || document.hidden) return;

  const ctrl = new AbortController();
  controller = ctrl;
  try {
    const res = await fetch("/events/stream", {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "text/event-stream",
      },
      signal: ctrl.signal,
    });
    if (res.status === 401) {
      stopRealtime();
      return;
    }
    if (!res.ok || !res.body) {
      controller = null;
      scheduleReconnect();
      return;
    }

    retryDelayMs = 2000;
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";

    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      const chunks = buffer.split("\n\n");
      buffer = chunks.pop() ?? "";
      for (const chunk of chunks) {
        for (const line of chunk.split("\n")) {
          if (!line.startsWith("data:")) continue;
          const raw = line.slice(5).trim();
          if (!raw) continue;
          try {
            const parsed = JSON.parse(raw);
            if (parsed && typeof parsed.type === "string") {
              dispatchEvent(parsed);
            }
          } catch {
            // ping 또는 비JSON 라인은 무시한다.
          }
        }
      }
    }
  } catch {
    // 네트워크 단절 또는 Abort는 아래에서 재연결 여부만 결정한다.
  } finally {
    if (controller === ctrl) controller = null;
    if (running && !ctrl.signal.aborted) scheduleReconnect();
  }
}

function onVisibilityChange() {
  if (!running) return;
  if (document.hidden) {
    clearReconnect();
    if (controller) {
      controller.abort();
      controller = null;
    }
  } else {
    retryDelayMs = 2000;
    connect();
  }
}

/** 실시간 SSE 이벤트를 구독한다. 반환된 함수를 부르면 구독을 해제한다. */
export function subscribeRealtime(listener) {
  listeners.add(listener);
  if (!running) {
    running = true;
    document.addEventListener("visibilitychange", onVisibilityChange);
    window.addEventListener("pagehide", stopRealtime);
  }
  connect();
  return () => {
    listeners.delete(listener);
    if (listeners.size === 0) stopRealtime();
  };
}

/** SSE 연결과 재연결 타이머를 모두 정리한다(로그아웃·페이지 이탈 시). */
export function stopRealtime() {
  running = false;
  clearReconnect();
  document.removeEventListener("visibilitychange", onVisibilityChange);
  window.removeEventListener("pagehide", stopRealtime);
  if (controller) {
    controller.abort();
    controller = null;
  }
}
