// 학교·학과 검색형 자동완성 확인: 내 정보 학교 행(검색·저장·7일 제한), 글쓰기 기본값·수정·해제·안내,
// 상세 표시, 홈 필터(주소 유지·새로고침 복원·활성 필터 수), 영어·중국어 375px 넘침.
// 사용: WIDTH=375 tools/ui-check/run.sh school-check
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { api, readSeed, sleep, startBrowser } from "./lib.mjs";

const OUT = process.argv[2];
const W = Number(process.env.WIDTH ?? 375);
const seed = readSeed(OUT);
const results = [];
const check = (name, ok, detail = "") => results.push(`${ok ? "PASS" : "FAIL"}  [${W}] ${name}${detail ? `  (${detail})` : ""}`);

const b = await startBrowser(OUT, { width: W });
const { evaluate, waitUntil, goto, screenshot } = b;
const SCHOOL = "울산과학대학교";
const noHScroll = () => evaluate(`document.documentElement.scrollWidth <= ${W}`);
const settled = "!document.documentElement.hasAttribute('data-i18n-pending')";

async function searchAndSelect(inputId, listId, query, exactText) {
  await evaluate(`(() => {
    const inp = document.getElementById(${JSON.stringify(inputId)});
    inp.value = ${JSON.stringify(query)};
    inp.dispatchEvent(new Event('input', { bubbles: true }));
  })()`);
  await waitUntil(`!document.getElementById(${JSON.stringify(listId)}).hidden && document.querySelectorAll('#${listId} .autocomplete__option').length > 0`, 4000);
  return evaluate(`(() => {
    const opts = [...document.querySelectorAll('#${listId} .autocomplete__option')];
    const target = opts.find((o) => o.textContent === ${JSON.stringify(exactText)}) || opts[0];
    const h = target ? target.getBoundingClientRect().height : 0;
    if (target) target.click();
    return { count: opts.length, height: h, text: target?.textContent ?? "" };
  })()`);
}

try {
  const schools = (await api("GET", "/schools?q=울산과학대학교&limit=10")).body.items;
  const ulsan = schools.find((s) => s.name === SCHOOL);
  check("API: 정제 학교(울산과학대학교)가 시드됨", Boolean(ulsan), JSON.stringify(schools));
  const schoolId = ulsan.id;

  await goto("/static/index.html");
  await evaluate(`localStorage.setItem("campus-books.token", ${JSON.stringify(seed.buyer_token)})`);

  // ---------- 글쓰기(내 학교 없음): 초기 목록 닫힘, 학교 비우면 안내 ----------
  await goto("/static/post-form.html", "!document.getElementById('form-card').hidden");
  const noteOf = () => evaluate(`(() => { const n = document.getElementById('school-note'); return n.hidden ? null : { text: n.textContent }; })()`);
  const initHidden = await evaluate("document.getElementById('school-list').hidden && document.getElementById('school_id').value === ''");
  check("글쓰기(내 학교 없음): 초기 목록 닫힘 + 안내 표시", initHidden && (await noteOf())?.text === "학교 없이 올리면 학교별 목록에 안 보여요");

  const picked = await searchAndSelect("school-search", "school-list", "울산과", SCHOOL);
  check("글쓰기: '울산과' 검색 → 선택(44px 이상) 시 안내 사라짐", picked.count <= 10 && picked.height >= 44 && (await noteOf()) === null, JSON.stringify(picked));
  await evaluate("document.getElementById('school-clear').click()");
  check("글쓰기: 지우기(×) 누르면 안내 다시 표시", (await noteOf()) !== null);
  await screenshot(`school-form-note-${W}.png`);

  await evaluate(`(() => { const f = document.getElementById('post-form'); f.title.value = '학교 없는 글'; f.book_title.value = '학교 없는 교재'; f.condition.value = 'GOOD'; f.price.value = '1000'; f.requestSubmit(); })()`);
  check("글쓰기: 학교 없이도 등록됨", await waitUntil("location.pathname === '/static/post.html' && !document.getElementById('post-detail').hidden", 10000));
  const noSchoolPostId = Number(await evaluate("new URLSearchParams(location.search).get('id')"));

  // ---------- 내 정보: 학교 행 (검색형 자동완성 + 7일 제한) ----------
  await goto("/static/me.html", "!document.getElementById('account').hidden && document.getElementById('school-current').textContent !== ''");
  check("내 정보: 학교 행, 처음엔 '선택 안 함'", (await evaluate("document.getElementById('school-toggle').textContent.replace(/\\s+/g, ' ').trim()")) === "학교 선택 안 함");
  await evaluate("document.getElementById('school-toggle').click()");
  await sleep(100);
  const mePicked = await searchAndSelect("school-search", "school-list", "울산과", SCHOOL);
  await waitUntil(`document.getElementById('school-current').textContent === ${JSON.stringify(SCHOOL)}`);
  const after = await evaluate(`({ notice: document.getElementById('account-notice').textContent, panelHidden: document.getElementById('school-panel').hidden,
    hint: document.getElementById('school-hint').textContent, locked: document.getElementById('school-search').disabled })`);
  check("내 정보: 검색 선택 → 저장, 7일 제한 잠김", mePicked.height >= 44 && after.notice === "학교를 저장했어요." && after.panelHidden && after.locked, JSON.stringify(after));
  check("내 정보: 가로 스크롤 없음", await noHScroll());

  // ---------- 글쓰기: 내 학교가 기본값 + 학과 선택 ----------
  await goto("/static/post-form.html", "!document.getElementById('form-card').hidden");
  const formState = await evaluate(`({ id: document.getElementById('school_id').value, text: document.getElementById('school-search').value, deptDisabled: document.getElementById('department-search').disabled })`);
  check("글쓰기: 내 학교가 미리 선택되고 학과 입력 활성화", formState.id === String(schoolId) && formState.text === SCHOOL && !formState.deptDisabled, JSON.stringify(formState));
  await evaluate(`(() => { const f = document.getElementById('post-form'); f.title.value = '학교 확인용 글'; f.book_title.value = '학교 교재'; f.condition.value = 'GOOD'; f.price.value = '3000'; f.requestSubmit(); })()`);
  await waitUntil("location.pathname === '/static/post.html' && !document.getElementById('post-detail').hidden", 10000);
  const postId = Number(await evaluate("new URLSearchParams(location.search).get('id')"));
  const infoOf = () => evaluate("[...document.querySelectorAll('.post-detail__info dt')].map((dt) => dt.textContent + '=' + dt.nextElementSibling.textContent)");
  check("상세: 학교 표시", (await infoOf()).includes(`학교=${SCHOOL}`), (await infoOf()).join(" / "));

  // 수정: 학교가 선택된 채로 열리고, 지우기 후 저장하면 해제
  await goto(`/static/post-form.html?id=${postId}`, "!document.getElementById('form-card').hidden && document.getElementById('title').value !== ''");
  check("수정: 글의 학교가 선택된 채로 열림", (await evaluate("document.getElementById('school_id').value")) === String(schoolId));
  await evaluate("document.getElementById('school-clear').click(); document.getElementById('post-form').requestSubmit()");
  await waitUntil("location.pathname === '/static/post.html' && !document.getElementById('post-detail').hidden", 10000);
  check("수정: 지우기 후 저장하면 학교 해제", !(await infoOf()).some((s) => s.startsWith("학교=")) && (await api("GET", `/posts/${postId}`)).body.school === null);
  await api("PATCH", `/posts/${postId}`, seed.buyer_token, { school_id: schoolId });

  // 수정: 학교 없는 글을 열면 내 학교가 미리 선택됨
  await goto(`/static/post-form.html?id=${noSchoolPostId}`, "!document.getElementById('form-card').hidden && document.getElementById('title').value !== ''");
  check("수정: 학교 없는 글은 내 학교가 미리 선택됨", (await evaluate("document.getElementById('school_id').value")) === String(schoolId));

  // ---------- 홈: 학교 필터 + 새로고침 유지 ----------
  await goto("/static/index.html", "!document.getElementById('result-summary').textContent.includes('불러오는 중')");
  await evaluate("document.getElementById('filter-toggle').click()");
  await searchAndSelect("school-search", "school-list", "울산과", SCHOOL);
  await evaluate("document.getElementById('filter-form').requestSubmit()");
  await waitUntil(`new URLSearchParams(location.search).get('school_id') === '${schoolId}' && !document.getElementById('result-summary').textContent.includes('불러오는 중') && document.querySelectorAll('.post-card').length > 0`);
  const expected = (await api("GET", `/posts?school_id=${schoolId}`)).body.total;
  await goto(`/static/index.html?school_id=${schoolId}`, `document.getElementById('school-search').value === ${JSON.stringify(SCHOOL)} && document.querySelectorAll('.post-card').length > 0`);
  check("홈: 새로고침해도 학교 이름·필터 결과 유지", (await evaluate("document.querySelectorAll('.post-card').length")) === expected);
  check("홈: 가로 스크롤 없음", await noHScroll());

  // ---------- 영어·중국어: 번역·넘침 ----------
  for (const lang of ["en", "zh-CN"]) {
    const en = lang === "en";
    await goto(`/static/post-form.html?lang=${lang}`, `${settled} && !document.getElementById('form-card').hidden`);
    const formCheck = await evaluate(`({ label: document.querySelector('label[for=school-search]').textContent, wide: document.documentElement.scrollWidth > ${W} })`);
    await goto(`/static/index.html?lang=${lang}&school_id=${schoolId}`, `${settled} && document.querySelectorAll('.post-card').length > 0`);
    await evaluate("document.getElementById('filter-toggle').click()");
    const homeCheck = await evaluate(`({ label: document.querySelector('label[for=school-search]').textContent, wide: document.documentElement.scrollWidth > ${W} })`);
    check(
      `${lang}: 글쓰기·홈 필터 번역, 375px 넘침 없음`,
      formCheck.label === (en ? "School (optional)" : "学校（选填）") && homeCheck.label === (en ? "School" : "学校") && !formCheck.wide && !homeCheck.wide,
      JSON.stringify({ formCheck, homeCheck }),
    );
  }
  check("JS 예외 없음", b.exceptions.length === 0, b.exceptions.join(" / "));
} catch (error) {
  results.push(`ERROR  ${error.stack}`);
} finally {
  writeFileSync(join(OUT, "school-check.txt"), results.join("\n"));
  console.log(results.join("\n"));
  b.close();
}
