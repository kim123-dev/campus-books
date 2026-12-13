/**
 * 당근 스타일 내 동네 설정·GPS 인증·동네 검색 공용 모듈.
 * innerHTML을 쓰지 않고 el()과 textContent만 사용한다.
 */
import { deleteMyLocation, getMyLocation, reverseGeocode, saveMyLocation, searchLocations } from "./api.js";
import { el } from "./ui.js";

const STORAGE_KEY = "campus-books.location";
const RADIUS_KEY = "campus-books.radius_km";

/** 브라우저에 저장된 내 동네({region_name, lat, lng, verified})를 읽는다. */
export function loadSavedLocation() {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    if (
      parsed &&
      typeof parsed.region_name === "string" &&
      typeof parsed.lat === "number" &&
      typeof parsed.lng === "number"
    ) {
      return parsed;
    }
  } catch {
    // 저장소 접근 불가 시 무시
  }
  return null;
}

/** 내 동네를 브라우저 localStorage에 저장하거나(null이면) 지운다. */
export function storeSavedLocation(loc) {
  try {
    if (!loc) {
      window.localStorage.removeItem(STORAGE_KEY);
    } else {
      window.localStorage.setItem(
        STORAGE_KEY,
        JSON.stringify({
          region_name: loc.region_name,
          lat: Number(loc.lat),
          lng: Number(loc.lng),
          verified: Boolean(loc.verified),
        }),
      );
    }
  } catch {
    // 사생활 보호 모드 등 무시
  }
}

export function loadSavedRadius() {
  try {
    const raw = window.localStorage.getItem(RADIUS_KEY);
    const num = Number(raw);
    return [2, 5, 10].includes(num) ? num : null;
  } catch {
    return null;
  }
}

export function storeSavedRadius(radiusKm) {
  try {
    if (!radiusKm) window.localStorage.removeItem(RADIUS_KEY);
    else window.localStorage.setItem(RADIUS_KEY, String(radiusKm));
  } catch {
    // 무시
  }
}

/** 로그인 상태면 서버(/users/me/location)와 동기화해 최신 동네를 돌려준다. */
export async function syncUserLocation(loggedIn) {
  const local = loadSavedLocation();
  if (!loggedIn) return local;
  try {
    const server = await getMyLocation();
    if (server && server.region_name) {
      storeSavedLocation(server);
      return server;
    }
    return local;
  } catch {
    return local;
  }
}

/** 브라우저 Geolocation API로 현재 좌표를 받아 온다. */
export function requestBrowserPosition() {
  return new Promise((resolve, reject) => {
    if (!navigator.geolocation) {
      reject(new Error("이 브라우저는 위치(GPS) 기능을 지원하지 않습니다."));
      return;
    }
    navigator.geolocation.getCurrentPosition(
      (pos) => resolve({ lat: pos.coords.latitude, lng: pos.coords.longitude }),
      (err) => {
        if (err?.code === 1) {
          reject(new Error("위치 권한이 거부되었습니다. 브라우저 설정에서 위치 권한을 허용해 주세요."));
        } else if (err?.code === 3) {
          reject(new Error("위치 확인 시간이 초과되었습니다. 다시 시도하거나 동네 이름으로 검색해 주세요."));
        } else {
          reject(new Error("현재 위치를 가져오지 못했습니다. 동네 이름으로 검색해 보세요."));
        }
      },
      { enableHighAccuracy: false, timeout: 10000, maximumAge: 60000 },
    );
  });
}

/** 거리(km)를 보기 좋게 포맷한다 (예: 0.3km -> 300m, 2.4km -> 2.4km). */
export function formatDistanceKm(km) {
  if (typeof km !== "number" || Number.isNaN(km)) return "";
  if (km < 1) {
    const meters = Math.max(50, Math.round((km * 1000) / 50) * 50);
    return `${meters}m`;
  }
  return `${km.toFixed(1)}km`;
}

/**
 * GPS 동네 인증 + 동네 검색 모달을 연다.
 * @param {{ current?: object | null, loggedIn?: boolean, title?: string, onSelect: (loc: object) => void, onClear?: () => void }} opts
 */
export function openLocationModal({
  current = null,
  loggedIn = false,
  title = "내 동네 설정",
  onSelect,
  onClear = null,
}) {
  const existing = document.getElementById("location-modal-backdrop");
  if (existing) existing.remove();

  const statusEl = el("p", { className: "location-modal__status", attrs: { role: "status", "aria-live": "polite" } });
  statusEl.hidden = true;
  const errorEl = el("p", { className: "form-error", attrs: { role: "alert" } });
  errorEl.hidden = true;
  const resultsEl = el("ul", { className: "location-modal__results" });

  function showStatus(msg) {
    errorEl.hidden = true;
    statusEl.textContent = msg;
    statusEl.hidden = !msg;
  }

  function showError(msg) {
    statusEl.hidden = true;
    errorEl.textContent = msg;
    errorEl.hidden = !msg;
  }

  function close() {
    document.removeEventListener("keydown", onKeyDown);
    backdrop.remove();
  }

  function onKeyDown(e) {
    if (e.key === "Escape") close();
  }

  async function commitLocation(loc) {
    showStatus("동네를 저장하는 중…");
    let saved = loc;
    if (loggedIn) {
      try {
        saved = await saveMyLocation({
          region_name: loc.region_name,
          lat: loc.lat,
          lng: loc.lng,
          verified: Boolean(loc.verified),
        });
      } catch (err) {
        showError(err?.message || "동네 저장에 실패했습니다.");
        return;
      }
    }
    storeSavedLocation(saved);
    close();
    onSelect(saved);
  }

  const gpsBtn = el("button", {
    className: "button button--primary location-modal__gps",
    text: "📍 현재 위치로 동네 인증하기 (GPS)",
    attrs: { type: "button" },
  });
  gpsBtn.addEventListener("click", async () => {
    gpsBtn.disabled = true;
    showStatus("현재 위치를 확인하는 중…");
    try {
      const { lat, lng } = await requestBrowserPosition();
      showStatus("동네 이름을 불러오는 중…");
      const rev = await reverseGeocode(lat, lng);
      await commitLocation({
        region_name: rev.region_name,
        lat: rev.lat,
        lng: rev.lng,
        verified: true,
      });
    } catch (err) {
      showError(err?.message || "현재 위치를 확인하지 못했습니다.");
    } finally {
      gpsBtn.disabled = false;
    }
  });

  const searchInput = el("input", {
    className: "location-modal__input",
    attrs: {
      type: "text",
      placeholder: "동네 이름 검색 (예: 신림동, 강남구, 장전동)",
      maxlength: "60",
      autocomplete: "off",
    },
  });
  const searchBtn = el("button", {
    className: "button",
    text: "검색",
    attrs: { type: "submit" },
  });
  const searchForm = el("form", { className: "location-modal__search" }, searchInput, searchBtn);
  searchForm.addEventListener("submit", async (e) => {
    e.preventDefault();
    const q = searchInput.value.trim();
    if (!q) return;
    searchBtn.disabled = true;
    resultsEl.replaceChildren();
    showStatus("동네를 검색하는 중…");
    try {
      const { items } = await searchLocations(q);
      showStatus("");
      if (!items || items.length === 0) {
        showError("일치하는 동네를 찾지 못했습니다. 구·동 이름으로 다시 검색해 보세요.");
        return;
      }
      for (const item of items) {
        const pickBtn = el("button", {
          className: "location-modal__item-btn",
          text: `📍 ${item.region_name}`,
          attrs: { type: "button" },
        });
        pickBtn.addEventListener("click", () => {
          commitLocation({
            region_name: item.region_name,
            lat: item.lat,
            lng: item.lng,
            verified: false,
          });
        });
        resultsEl.append(el("li", {}, pickBtn));
      }
    } catch (err) {
      showError(err?.message || "동네 검색에 실패했습니다.");
    } finally {
      searchBtn.disabled = false;
    }
  });

  const closeBtn = el("button", {
    className: "location-modal__close",
    text: "×",
    attrs: { type: "button", "aria-label": "닫기" },
  });
  closeBtn.addEventListener("click", close);

  const footerChildren = [];
  if (current && onClear) {
    const clearBtn = el("button", {
      className: "link-button location-modal__clear",
      text: "설정된 동네 해제",
      attrs: { type: "button" },
    });
    clearBtn.addEventListener("click", async () => {
      if (loggedIn) {
        try {
          await deleteMyLocation();
        } catch {
          // 해제 실패해도 로컬은 비운다
        }
      }
      storeSavedLocation(null);
      storeSavedRadius(null);
      close();
      onClear();
    });
    footerChildren.push(clearBtn);
  }

  const dialog = el(
    "div",
    { className: "location-modal", attrs: { role: "dialog", "aria-modal": "true", "aria-label": title } },
    el("div", { className: "location-modal__head" }, el("h2", { className: "location-modal__title", text: title }), closeBtn),
    current
      ? el("p", {
          className: "location-modal__current",
          text: current.verified
            ? `현재 동네: ${current.region_name} (GPS 인증됨 ✓)`
            : `현재 동네: ${current.region_name}`,
        })
      : null,
    gpsBtn,
    el("p", { className: "location-modal__or", text: "또는 동네 이름으로 직접 선택" }),
    searchForm,
    statusEl,
    errorEl,
    resultsEl,
    footerChildren.length ? el("div", { className: "location-modal__foot" }, ...footerChildren) : null,
  );

  const backdrop = el("div", { className: "location-modal__backdrop", attrs: { id: "location-modal-backdrop" } }, dialog);
  backdrop.addEventListener("click", (e) => {
    if (e.target === backdrop) close();
  });

  document.addEventListener("keydown", onKeyDown);
  document.body.append(backdrop);
  searchInput.focus();
}
