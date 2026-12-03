// Actual Next.js application, browser-intercepted synthetic responses only.
// No production credentials, external network calls, or persistent writes.
const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const base = process.env.MOTION_QA_URL || "http://127.0.0.1:3000";
assert.equal(new URL(base).hostname, "127.0.0.1", "Only local QA is permitted");
const out = path.resolve("motion-qa-artifacts");
fs.mkdirSync(out, { recursive: true });
const results = [];
const viewports = { phone: { width: 375, height: 667 }, tablet: { width: 768, height: 1024 }, desktop: { width: 1440, height: 900 } };
const routes = ["/", "/verify", "/report", "/how-it-works", "/privacy", "/terms", "/motion-qa-404", "/maintenance", "/admin/forgot-password", "/admin/reset-link-sent", "/admin/reset-password"];
const members = ["Alpha", "Beta"].map((name, i) => ({
  id: "fixture-member-" + i, uid: "FIXTURE-" + i, first_name: "Synthetic", last_name: name,
  parish: "Fixture Parish", ministries: ["Ministry of Lectors and Commentators"], status: "Renewed",
  service_year: 2026, expiration_date: "2099-01-01",
  member_ministries: [{ id: "fixture-assignment-" + i, member_id: "fixture-member-" + i, ministry: "Ministry of Lectors and Commentators", status: "Renewed", expiration_date: "2099-01-01" }]
}));
const headers = { "access-control-allow-origin": "*", "access-control-allow-headers": "*", "access-control-allow-methods": "GET,POST,OPTIONS", "content-type": "application/json" };
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
async function eventually(fn, message, timeout = 10000) {
  const deadline = Date.now() + timeout;
  do { if (await fn()) return; await pause(100); } while (Date.now() < deadline);
  assert.fail(message);
}

(async () => {
  const browser = await chromium.launch({ headless: true });
  try {
    for (const [device, viewport] of Object.entries(viewports)) {
      for (const reducedMotion of ["no-preference", "reduce"]) {
        const context = await browser.newContext({ viewport, reducedMotion, serviceWorkers: "block" });
        const state = { maintenance: false, report: "error" };
        await context.route("**/*", async route => {
          const req = route.request(), url = new URL(req.url());
          const json = (data, status = 200) => route.fulfill({ status, headers, body: JSON.stringify(data) });
          if (req.method() === "OPTIONS") return route.fulfill({ status: 204, headers });
          if (url.hostname === "ci.invalid.supabase.co") {
            if (url.pathname.includes("/rest/v1/system_settings")) {
              const key = url.searchParams.get("key");
              return json({ value: key === "eq.public_maintenance"
                ? { enabled: state.maintenance, message: "Synthetic maintenance fixture", expected_back: null }
                : { enabled: true, text: "Synthetic announcement for motion QA", expires_at: null } });
            }
            if (url.pathname.includes("/rest/v1/signatories")) return json([]);
            return json({}, 400);
          }
          if (url.origin !== new URL(base).origin) return route.abort();
          if (url.pathname === "/api/verify/certificate-design") return json({}, 503);
          if (url.pathname === "/api/verify" && req.method() === "POST") {
            const q = req.postDataJSON().query;
            await pause(300);
            return q === "error" ? json({ error: "Synthetic lookup error" }, 503)
              : json({ results: q === "empty" ? [] : members, searchedByUid: false });
          }
          if (url.pathname === "/api/report" && req.method() === "POST") {
            await pause(300);
            return state.report === "error" ? json({ error: "Synthetic report error" }, 503)
              : json({ ok: true, reference: "QA-ONLY-001", submittedAt: "2026-12-03T00:00:00Z" });
          }
          if (!["GET", "HEAD"].includes(req.method())) return route.abort();
          return route.continue();
        });
        const page = await context.newPage();
        const prefix = device + "-" + reducedMotion;
        const capture = name => page.screenshot({ path: path.join(out, prefix + "-" + name + ".png") });
        const run = async (name, fn) => {
          try { await fn(); results.push({ device, reducedMotion, name, result: "PASS" }); }
          catch (error) {
            results.push({ device, reducedMotion, name, result: "FAIL", error: String(error) });
            await capture("FAIL-" + name.replace(/[^a-z0-9]+/gi, "-")).catch(() => {});
          }
        };
        const visit = async route => {
          await page.goto(base + route, { waitUntil: "domcontentloaded" });
          await page.locator(route.startsWith("/admin") ? "h1" : "main").first().waitFor({ state: "visible", timeout: 15000 });
          await page.evaluate(() => document.fonts.ready);
        };
        for (const route of routes) {
          await run("route " + route, async () => {
            await visit(route);
            const root = page.locator(".public-page-motion");
            assert.equal(await root.count(), route.startsWith("/admin") ? 0 : 1);
            if (!route.startsWith("/admin")) {
              await eventually(() => root.evaluate(e => getComputedStyle(e).opacity === "1"), "route settles fully visible");
              assert.equal(await root.evaluate(e => getComputedStyle(e).transform), "none");
              if (reducedMotion === "reduce") assert.equal(await root.evaluate(e => getComputedStyle(e).animationName), "none");
              const hidden = await page.locator("main article, main > section, footer").evaluateAll(els => els.filter(e => getComputedStyle(e).opacity === "0").length);
              assert.equal(hidden, 0, "content must never remain hidden");
            }
            await capture("route-" + (route === "/" ? "home" : route.replace(/\//g, "_")));
          });
        }
        await run("maintenance enabled", async () => {
          state.maintenance = true;
          try {
            await visit("/");
            await page.getByText("Synthetic maintenance fixture", { exact: true }).waitFor();
            await page.getByRole("button", { name: "Try again" }).waitFor();
            await capture("maintenance-enabled");
          } finally { state.maintenance = false; }
        });
        await run("route pending, fixed element, anchor/download/external exclusions", async () => {
          await visit("/privacy");
          await eventually(() => page.locator(".public-page-motion").evaluate(e => getComputedStyle(e).opacity === "1"), "settled");
          const fixed = await page.evaluate(() => {
            const root = document.querySelector(".public-page-motion");
            const el = document.createElement("div");
            el.style.cssText = "position:fixed;bottom:0;left:0;width:10px;height:10px";
            root.append(el);
            window.scrollTo(0, 400);
            const bottom = el.getBoundingClientRect().bottom;
            el.remove();
            return { bottom, height: innerHeight };
          });
          assert.ok(Math.abs(fixed.bottom - fixed.height) < 1, "fixed child must remain viewport-relative");
          for (const [href, download, expected] of [["#test", false, false], ["/terms", true, false], ["https://example.invalid/", false, false], ["/terms", false, reducedMotion !== "reduce"]]) {
            const pending = await page.evaluate(({ href, download }) => {
              const el = document.createElement("a");
              el.href = href; if (download) el.download = "fixture";
              el.addEventListener("click", e => e.preventDefault());
              document.querySelector(".public-page-motion").append(el);
              el.click(); el.remove();
              return document.documentElement.hasAttribute("data-route-pending");
            }, { href, download });
            assert.equal(pending, expected, href);
            if (expected) {
              await eventually(() => page.locator(".public-page-motion").evaluate(e => Math.abs(Number(getComputedStyle(e).opacity) - 0.96) < 0.001), "pending state must visibly apply", 800);
              await eventually(() => page.evaluate(() => !document.documentElement.hasAttribute("data-route-pending")), "pending clears");
            }
          }
        });
        await run("internal navigation and browser history", async () => {
          await visit("/privacy");
          const link = page.getByRole("link", { name: "Terms & Conditions", exact: true });
          await link.scrollIntoViewIfNeeded();
          const scroll = await page.evaluate(() => scrollY);
          assert.ok(scroll > 0);
          await link.click();
          await page.waitForURL("**/terms");
          await page.goBack();
          await page.waitForURL("**/privacy");
          await eventually(() => page.evaluate(y => Math.abs(scrollY - y) < 150, scroll), "back restores scroll position");
          await page.goForward();
          await page.waitForURL("**/terms");
          assert.equal(await page.locator(".public-page-motion").count(), 1);
        });
        await run("marquee and mobile navigation", async () => {
          await visit("/");
          const track = page.locator(".registry-marquee-track");
          await track.waitFor();
          if (reducedMotion === "reduce") assert.equal(await track.evaluate(e => getComputedStyle(e).animationName), "none");
          else {
            await page.getByRole("button", { name: "Pause announcement" }).click();
            assert.equal(await track.evaluate(e => getComputedStyle(e).animationPlayState), "paused");
            await page.getByRole("button", { name: "Resume announcement" }).click();
            assert.equal(await track.evaluate(e => getComputedStyle(e).animationPlayState), "running");
          }
          if (viewport.width < 768) {
            const menu = page.getByRole("button", { name: "Open navigation menu" });
            await menu.click();
            await page.getByRole("navigation", { name: "Mobile navigation" }).waitFor();
            await page.getByRole("button", { name: "Close navigation menu" }).click();
            assert.equal(await page.getByRole("navigation", { name: "Mobile navigation" }).count(), 0);
          }
          await page.getByRole("button", { name: "Dismiss announcement" }).click();
          assert.equal(await track.count(), 0);
        });
        await run("verification dynamic results, carousel, modal keyboard", async () => {
          await visit("/verify");
          const input = page.getByPlaceholder("Name or Registry ID");
          const submit = page.locator("main form button[type=submit]");
          for (const [query, message] of [["empty", "No result for"], ["error", "Synthetic lookup error"], ["fixture", "2 results for"]]) {
            await input.fill(query);
            await submit.click();
            await page.getByText(message, { exact: false }).first().waitFor();
          }
          const next = page.getByRole("button", { name: "Next matching minister" });
          await next.click();
          await page.getByText("2 of 2", { exact: true }).waitFor();
          // Preference change after mount must also take effect.
          await page.emulateMedia({ reducedMotion: "reduce" });
          const prev = page.getByRole("button", { name: "Previous matching minister" });
          await prev.click();
          await page.getByText("1 of 2", { exact: true }).waitFor();
          await page.emulateMedia({ reducedMotion });
          const opener = page.getByRole("button", { name: "View record" });
          await opener.focus();
          await page.keyboard.press("Enter");
          const dialog = page.getByRole("dialog");
          await dialog.waitFor();
          await eventually(() => dialog.evaluate(e => e.contains(document.activeElement)), "initial focus inside dialog");
          for (const key of ["Tab", "Tab", "Shift+Tab", "Shift+Tab"]) {
            await page.keyboard.press(key);
            assert.ok(await dialog.evaluate(e => e.contains(document.activeElement)), "focus must stay inside modal");
          }
          await capture("record-modal");
          await page.keyboard.press("Escape");
          await dialog.waitFor({ state: "hidden" });
          await eventually(() => opener.evaluate(e => e === document.activeElement), "return focus to opener");
        });
        await run("report validation, error, success", async () => {
          await visit("/report");
          const send = page.getByRole("button", { name: "Submit inquiry or concern" });
          await send.click();
          await page.getByRole("alert").first().waitFor();
          await page.locator("#details").fill("Synthetic QA concern, never persisted.");
          await page.locator("#reporterName").fill("Synthetic QA");
          await page.locator("#reporterEmail").fill("qa@example.invalid");
          await send.click();
          await page.getByText("Synthetic report error", { exact: true }).waitFor();
          state.report = "success";
          try {
            await send.click();
            await page.getByText("QA-ONLY-001", { exact: true }).waitFor();
            await capture("report-success");
          } finally { state.report = "error"; }
        });
        await context.close();
      }
    }
  } finally {
    await browser.close();
    fs.writeFileSync(path.join(out, "results.json"), JSON.stringify(results, null, 2));
    console.log(JSON.stringify(results, null, 2));
  }
  assert.ok(results.length > 0 && results.every(r => r.result === "PASS"), "One or more browser cases failed");
})().catch(error => { console.error(error); process.exitCode = 1; });
