// Playwright WebKit(iPhone 375px 에뮬레이션) 첫 접속 확인.
// 캐시 없는 첫 접속에서 아무것도 누르지 않아도 3초 안에 목록·헤더·하단 탭 바가 뜨고,
// 글쓰기·쪽지·내 정보 화면도 콘솔 오류 없이 첫 화면이 열리는지 검사한다.
// 실행: tools/ui-check/run.sh webkit-check (또는 UI_CHECK_BASE=https://... node tools/ui-check/webkit-check.mjs <OUT>)
import { writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";
import { BASE, ROOT, api, loginApi, readSeed, uploadPhoto } from "./lib.mjs";

const require = createRequire(join(ROOT, "package.json"));
const { webkit, devices } = require("playwright");

const OUT = process.argv[2] ?? join(ROOT, "tools", "ui-check", "out");
const results = [];
const record = (ok, name, detail = "") => {
  const line = `${ok ? "PASS" : "FAIL"} ${name}${detail ? ` — ${detail}` : ""}`;
  results.push(line);
  console.log(line);
};

const iphone = { ...devices["iPhone 13 mini"], viewport: { width: 375, height: 812 } };
const browser = await webkit.launch({ headless: true });

try {
  // 1) 홈: 캐시 없는 새 컨텍스트, 아무것도 누르지 않고 3초 안에 목록·로고·하단 탭 바 표시 확인
  {
    const context = await browser.newContext({ ...iphone, locale: "ko-KR" });
    const page = await context.newPage();
    const errors = [];
    const pending = new Set();
    page.on("pageerror", (err) => errors.push(String(err)));
    page.on("console", (msg) => {
      if (msg.type() === "error") errors.push(msg.text());
    });
    page.on("request", (req) => pending.add(req.url()));
    page.on("requestfinished", (req) => pending.delete(req.url()));
    page.on("requestfailed", (req) => pending.delete(req.url()));

    const t0 = Date.now();
    await page.goto(`${BASE}/static/index.html`, { waitUntil: "domcontentloaded", timeout: 10000 });
    let loadedWithin3s = true;
    try {
      await page.waitForFunction(
        () =>
          Boolean(document.querySelector(".tab-bar")) &&
          Boolean(document.querySelector(".site-logo__mark")) &&
          document.querySelectorAll("#post-list > li").length > 0 &&
          document.getElementById("result-summary")?.textContent !== "불러오는 중…",
        null,
        { timeout: 3000 },
      );
    } catch {
      loadedWithin3s = false;
    }
    const elapsed = Date.now() - t0;
    const state = await page.evaluate(() => ({
      summary: document.getElementById("result-summary")?.textContent ?? "",
      posts: document.querySelectorAll("#post-list > li").length,
      hasTabBar: Boolean(document.querySelector(".tab-bar")),
      hasLogo: Boolean(document.querySelector(".site-logo__mark")),
      overflow: document.documentElement.scrollWidth > window.innerWidth,
    }));
    await page.screenshot({ path: join(OUT, "webkit-home-375.png") });
    // 맨 아래까지 스크롤해 하단 탭 바 불투명 배경과 마지막 카드 가림 여부를 함께 확인한다.
    const bottomCheck = await page.evaluate(() => {
      window.scrollTo(0, document.documentElement.scrollHeight);
      const tabBar = document.querySelector(".tab-bar");
      const header = document.querySelector(".site-header");
      const items = document.querySelectorAll("#post-list > li");
      const last = items[items.length - 1];
      const bg = tabBar ? getComputedStyle(tabBar).backgroundColor : "";
      const headerBg = header ? getComputedStyle(header).backgroundColor : "";
      const lastBottom = last ? Math.round(last.getBoundingClientRect().bottom) : 0;
      const tabTop = tabBar ? Math.round(tabBar.getBoundingClientRect().top) : 0;
      const metaText = document.querySelector(".post-card__top")?.textContent ?? "";
      return {
        bg,
        headerBg,
        opaque: bg === "rgb(255, 255, 255)" && headerBg === "rgb(255, 255, 255)",
        lastBottom,
        tabTop,
        clearOfTabBar: lastBottom <= tabTop,
        metaText,
      };
    });
    await page.screenshot({ path: join(OUT, "webkit-home-bottom-375.png") });
    record(
      loadedWithin3s && errors.length === 0 && !state.overflow && bottomCheck.opaque && bottomCheck.clearOfTabBar,
      "webkit-home-first-load",
      `${elapsed}ms, posts=${state.posts}, tabBar=${state.hasTabBar}(${bottomCheck.bg}), lastBottom=${bottomCheck.lastBottom}<=tabTop=${bottomCheck.tabTop}, meta="${bottomCheck.metaText}", overflow=${state.overflow}, errors=${errors.length}`,
    );
    await context.close();
  }

  // 2) 로그인 상태에서 글쓰기·쪽지·내 정보 첫 화면도 3초 안에 무클릭으로 뜨는지 확인
  let token = null;
  try {
    const seed = readSeed(OUT);
    token = seed.seller_token ?? (seed.seller?.email ? await loginApi(seed.seller.email, seed.password) : null);
  } catch {
    // 운영 URL 직접 점검 등 seed.json이 없으면 비로그인 상태(로그인 화면 전환 포함)로 확인한다.
  }

  const subPages = [
    {
      name: "post-form",
      path: "/static/post-form.html",
      ready: () =>
        Boolean(document.querySelector(".site-logo__mark")) &&
        (document.body.dataset.tabBar === "off" || Boolean(document.querySelector(".tab-bar"))) &&
        (!document.getElementById("form-card")?.hidden || location.pathname.endsWith("/login.html")),
    },
    {
      name: "conversations",
      path: "/static/conversations.html",
      ready: () =>
        Boolean(document.querySelector(".tab-bar")) &&
        Boolean(document.querySelector(".site-logo__mark")) &&
        ((Boolean(document.getElementById("conversation-list")) &&
          document.getElementById("result-summary")?.textContent !== "불러오는 중…") ||
          location.pathname.endsWith("/login.html")),
    },
    {
      name: "me",
      path: "/static/me.html",
      ready: () =>
        Boolean(document.querySelector(".tab-bar")) &&
        Boolean(document.querySelector(".site-logo__mark")) &&
        ((Boolean(document.getElementById("profile-nickname")) &&
          document.getElementById("profile-nickname").textContent.trim().length > 0) ||
          location.pathname.endsWith("/login.html")),
    },
  ];

  for (const target of subPages) {
    const context = await browser.newContext({ ...iphone, locale: "ko-KR" });
    if (token) {
      await context.addInitScript((tok) => {
        try {
          localStorage.setItem("campus-books.token", tok);
        } catch {}
      }, token);
    }
    const page = await context.newPage();
    const errors = [];
    page.on("pageerror", (err) => errors.push(String(err)));
    page.on("console", (msg) => {
      if (msg.type() === "error") errors.push(msg.text());
    });

    const t0 = Date.now();
    await page.goto(`${BASE}${target.path}`, { waitUntil: "commit", timeout: 10000 });
    let ok = true;
    try {
      await page.waitForFunction(target.ready, null, { timeout: 3000 });
    } catch {
      ok = false;
    }
    const elapsed = Date.now() - t0;
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
    record(ok && errors.length === 0 && !overflow, `webkit-${target.name}-first-load`, `${elapsed}ms, overflow=${overflow}, errors=${errors.length}`);
    await context.close();
  }

  // 3) 로그인 + 내 학교 설정 상태에서 "우리 학교만 보기" 토글 켜기·새로고침 유지·끄기·빈 결과 화면 확인
  if (token) {
    const schoolsResp = await api("GET", "/schools?limit=2", token);
    const schools = schoolsResp.body?.items ?? [];
    if (schools.length > 0) {
      const mySchool = schools[0];
      await api("PUT", "/users/me/school", token, { school_id: mySchool.id });
      const context = await browser.newContext({ ...iphone, locale: "ko-KR" });
      await context.addInitScript((tok) => {
        try {
          localStorage.setItem("campus-books.token", tok);
        } catch {}
      }, token);
      const page = await context.newPage();
      const errors = [];
      page.on("pageerror", (err) => errors.push(String(err)));
      page.on("console", (msg) => {
        if (msg.type() === "error") errors.push(msg.text());
      });

      await page.goto(`${BASE}/static/index.html`, { waitUntil: "domcontentloaded", timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("my-school-bar")?.hidden && document.getElementById("my-school-toggle")?.getAttribute("aria-pressed") === "false",
        null,
        { timeout: 3000 },
      );

      // 토글 켜기 → URL에 school_id 반영 + 활성 칩 표시 + 0건이면 "아직 우리 학교 글이 없어요" + "전체 보기" 버튼
      await page.click("#my-school-toggle");
      await page.waitForFunction(
        (sid) =>
          document.getElementById("my-school-toggle")?.getAttribute("aria-pressed") === "true" &&
          new URLSearchParams(location.search).get("school_id") === String(sid) &&
          !document.getElementById("active-filter-chips")?.hidden &&
          document.getElementById("result-summary")?.textContent !== "불러오는 중…",
        mySchool.id,
        { timeout: 3000 },
      );
      const afterOn = await page.evaluate(() => ({
        summary: document.getElementById("result-summary")?.textContent ?? "",
        emptyBtnVisible: !document.getElementById("my-school-empty-actions")?.hidden,
        posts: document.querySelectorAll("#post-list > li").length,
      }));
      await page.screenshot({ path: join(OUT, "webkit-my-school-on-375.png") });

      // 쿼리 없이 홈으로 새로고침 → localStorage로 토글 ON 유지
      await page.goto(`${BASE}/static/index.html`, { waitUntil: "domcontentloaded", timeout: 10000 });
      await page.waitForFunction(
        (sid) =>
          document.getElementById("my-school-toggle")?.getAttribute("aria-pressed") === "true" &&
          new URLSearchParams(location.search).get("school_id") === String(sid),
        mySchool.id,
        { timeout: 3000 },
      );

      // "전체 보기" 버튼(0건일 때) 또는 칩 ×로 해제 → 토글 OFF + 전체 글 복귀
      if (afterOn.emptyBtnVisible) {
        await page.click("#show-all-schools");
      } else {
        await page.click("#active-filter-chips .active-chip");
      }
      await page.waitForFunction(
        () =>
          document.getElementById("my-school-toggle")?.getAttribute("aria-pressed") === "false" &&
          !new URLSearchParams(location.search).has("school_id") &&
          document.querySelectorAll("#post-list > li").length > 0,
        null,
        { timeout: 3000 },
      );
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
      const emptyOk = afterOn.posts > 0 || (afterOn.summary.includes("아직 우리 학교 글이 없어요") && afterOn.emptyBtnVisible);
      record(
        emptyOk && !overflow && errors.length === 0,
        "webkit-my-school-toggle",
        `school=${mySchool.name}, postsOn=${afterOn.posts}, emptyBtn=${afterOn.emptyBtnVisible}, overflow=${overflow}, errors=${errors.length}`,
      );

      // 4) 가격순 정렬: 낮은 가격순 선택 → URL 유지 + 유료 글 뒤 무료 나눔 배치 확인
      await page.selectOption("#sort-select", "price_asc");
      await page.waitForFunction(
        () =>
          new URLSearchParams(location.search).get("sort") === "price_asc" &&
          document.querySelectorAll("#post-list > li").length >= 3,
        null,
        { timeout: 3000 },
      );
      const pricesAsc = await page.evaluate(() =>
        [...document.querySelectorAll(".post-card__price")].map((el) => el.textContent.trim()),
      );
      const freeLast = pricesAsc[pricesAsc.length - 1] === "무료 나눔";
      await page.reload({ waitUntil: "domcontentloaded" });
      await page.waitForFunction(() => document.getElementById("sort-select")?.value === "price_asc", null, { timeout: 3000 });
      record(freeLast && errors.length === 0, "webkit-price-sort", `pricesAsc=${JSON.stringify(pricesAsc)}`);

      // 5) 글 상세: 공유 버튼 + 사진 확대 뷰어(열기·넘기기·스크롤 잠금·닫기) 확인
      const seed = readSeed(OUT);
      await uploadPhoto(OUT, seed.p1, token, "a.jpg", "image/jpeg");
      await uploadPhoto(OUT, seed.p1, token, "b.png", "image/png");
      // navigator.share 미지원 환경에서 링크 복사 토스트 확인
      await page.addInitScript(() => {
        Object.defineProperty(navigator, "share", { value: undefined, configurable: true });
      });
      await page.goto(`${BASE}/static/post.html?id=${seed.p1}`, { waitUntil: "domcontentloaded", timeout: 10000 });
      await page.waitForFunction(
        () => Boolean(document.getElementById("share-button")) && document.querySelectorAll(".gallery__main").length >= 2,
        null,
        { timeout: 3000 },
      );
      await page.click("#share-button");
      await page.waitForFunction(
        () => {
          const toast = document.getElementById("share-toast");
          return toast && !toast.hidden && toast.textContent.includes("링크를 복사했어요");
        },
        null,
        { timeout: 3000 },
      );
      // 사진 클릭 → 라이트박스 열림 + 뒤 스크롤 잠금 + 다음 사진 넘기기 + 닫기
      await page.click(".gallery__main");
      await page.waitForFunction(
        () =>
          Boolean(document.getElementById("photo-lightbox")) &&
          document.body.classList.contains("lightbox-open") &&
          document.querySelector(".lightbox__counter")?.textContent === "1 / 2",
        null,
        { timeout: 3000 },
      );
      await page.click(".lightbox__nav--next");
      await page.waitForFunction(
        () => document.querySelector(".lightbox__counter")?.textContent === "2 / 2",
        null,
        { timeout: 3000 },
      );
      await page.click("#lightbox-close");
      await page.waitForFunction(
        () => !document.getElementById("photo-lightbox") && !document.body.classList.contains("lightbox-open"),
        null,
        { timeout: 3000 },
      );
      record(errors.length === 0, "webkit-share-and-lightbox", `errors=${errors.length}`);
      await context.close();
    }
  }
} finally {
  await browser.close();
}

writeFileSync(join(OUT, "webkit-check.txt"), results.join("\n") + "\n", "utf8");
if (results.some((line) => line.startsWith("FAIL"))) process.exit(1);
