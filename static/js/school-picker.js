// 학교·학과 검색형 자동완성 공통 모듈.
// 2글자 이상 입력 후 250ms 디바운스로 서버에 검색 요청을 보내, 수만 행을 한 번에 내려받지 않게 한다.
// innerHTML은 쓰지 않고 el()과 textContent만 사용한다.
import { el } from "./ui.js";
import { autoTranslateElements, translateBatch } from "./translate.js";

const DEBOUNCE_MS = 250;
const MIN_QUERY_LEN = 2;

/**
 * 검색형 자동완성 컨트롤러를 만든다.
 * @param {object} opts
 * @param {HTMLInputElement} opts.input 검색어 입력창
 * @param {HTMLInputElement} opts.hiddenInput 선택된 id를 담는 hidden input
 * @param {HTMLElement} opts.listEl 후보 목록 컨테이너
 * @param {HTMLButtonElement} opts.clearBtn 선택 해제 버튼
 * @param {(q: string) => Promise<Array<{id: number, name: string}>>} opts.fetchItems 검색 API 호출 함수
 * @param {string} opts.emptyText 검색 결과가 없을 때 보여줄 문구
 * @param {(item: {id: number, name: string}) => void} [opts.onSelect] 항목 선택 시 콜백
 * @param {() => void} [opts.onClear] 선택 해제 시 콜백
 */
export function createAutocomplete({
  input,
  hiddenInput,
  listEl,
  clearBtn,
  fetchItems,
  emptyText,
  onSelect = () => {},
  onClear = () => {},
}) {
  let selected = null;
  let timerId = null;
  let requestSeq = 0;

  function closeList() {
    listEl.hidden = true;
    listEl.replaceChildren();
    input.setAttribute("aria-expanded", "false");
  }

  function syncClearButton() {
    clearBtn.hidden = input.disabled || (selected === null && input.value.trim() === "");
  }

  function selectItem(item, { notify = true } = {}) {
    selected = item ? { id: Number(item.id), name: String(item.name) } : null;
    hiddenInput.value = selected ? String(selected.id) : "";
    input.value = selected ? selected.name : "";
    closeList();
    syncClearButton();
    if (notify) {
      if (selected) onSelect(selected);
      else onClear();
    }
  }

  function clear({ notify = true } = {}) {
    const hadValue = selected !== null || hiddenInput.value !== "" || input.value !== "";
    selected = null;
    hiddenInput.value = "";
    input.value = "";
    closeList();
    syncClearButton();
    if (notify && hadValue) onClear();
  }

  function setDisabled(disabled, placeholder = null) {
    input.disabled = disabled;
    if (placeholder !== null) input.placeholder = placeholder;
    if (disabled) clear({ notify: false });
    syncClearButton();
  }

  function renderOptions(items) {
    if (items.length === 0) {
      listEl.replaceChildren(el("p", { className: "autocomplete__empty", text: emptyText }));
    } else {
      const buttons = items.map((item) => {
        const btn = el("button", {
          type: "button",
          className: "autocomplete__option",
          text: item.name,
          attrs: { role: "option" },
        });
        // mousedown에서 preventDefault해 클릭 전에 blur로 목록이 닫히지 않게 한다.
        btn.addEventListener("mousedown", (e) => e.preventDefault());
        btn.addEventListener("click", () =>
          selectItem({ id: item.id, name: btn.textContent || item.name }, { notify: true }),
        );
        return btn;
      });
      listEl.replaceChildren(...buttons);
      autoTranslateElements(listEl, ".autocomplete__option");
    }
    listEl.hidden = false;
    input.setAttribute("aria-expanded", "true");
  }

  async function runSearch(query) {
    const seq = ++requestSeq;
    try {
      let items = await fetchItems(query);
      if (seq !== requestSeq || input.disabled) return;
      // 영어·중국어 등 비한글 검색어로 결과가 없으면 한국어로 번역해 학교·학과를 재검색한다.
      if (items.length === 0 && !/[가-힣]/.test(query)) {
        const translated = await translateBatch([query], "ko").catch(() => null);
        if (seq !== requestSeq || input.disabled) return;
        const ko = (translated?.[0]?.text ?? "").trim();
        const candidates = [...new Set([ko, ko.replace(/\s+/g, ""), ko.split(/\s+/)[0] ?? ""])]
          .filter((c) => c.length >= MIN_QUERY_LEN && c !== query);
        for (const candidate of candidates) {
          items = await fetchItems(candidate);
          if (seq !== requestSeq || input.disabled) return;
          if (items.length > 0) break;
        }
      }
      renderOptions(items);
    } catch {
      if (seq !== requestSeq) return;
      closeList();
    }
  }

  input.addEventListener("input", () => {
    const value = input.value.trim();
    // 선택한 이름과 다른 글자를 입력하면 기존 선택 id를 비워 잘못된 id가 저장되지 않게 한다.
    if (selected !== null && value !== selected.name) {
      selected = null;
      hiddenInput.value = "";
      onClear();
    }
    syncClearButton();

    if (timerId !== null) window.clearTimeout(timerId);
    if (value.length < MIN_QUERY_LEN) {
      requestSeq++;
      closeList();
      return;
    }
    timerId = window.setTimeout(() => runSearch(value), DEBOUNCE_MS);
  });

  input.addEventListener("keydown", (event) => {
    if (event.key === "Escape") closeList();
  });

  clearBtn.addEventListener("click", () => {
    clear({ notify: true });
    input.focus();
  });

  document.addEventListener("click", (event) => {
    if (!input.closest(".autocomplete")?.contains(event.target)) closeList();
  });

  syncClearButton();
  return {
    getSelected: () => selected,
    select: selectItem,
    clear,
    setDisabled,
    closeList,
  };
}
