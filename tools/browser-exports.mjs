// Run in the disposable Chromium context created by test-browser.mjs --exports.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

export async function testExports(page) {
  const button = (name) => page.getByRole("button", { name, exact: true });
  const editor = page.locator(".entry-editor:visible");
  const calendar = () => page.evaluate(() => window.fashion.world.draft.brands[0].calendar);
  const download = async (label) => {
    const [file] = await Promise.all([page.waitForEvent("download"), button(label).click()]);
    if (label.endsWith(".csv")) assert.equal(file.suggestedFilename(), label);
    return (await readFile(await file.path(), "utf8")).trimEnd().split("\n");
  };
  await page.click("#btn-exports");
  assert.ok(await button("stores.csv").isDisabled());
  assert.ok(await button("exposures.csv").isDisabled());
  assert.ok((await download("calendar.csv")).length > 1);
  await button("Ad settings").click();
  await button("Household ads").click();
  await page.click('[data-section="range"]');
  await button("Add markdown").click();
  assert.equal((await calendar()).markdowns.at(-1).from, 71);
  await button("Add promotion").click();
  await button("Products").click();
  assert.ok(await button("Apply selection").isDisabled());
  await button("Cancel").click();
  assert.equal((await calendar()).promotions[0].on, "range");
  for (const scope of ["Products", "Categories", "Products"]) {
    await button(scope).click();
    const check = page.locator("dialog input").first();
    if (!(await check.isChecked())) await check.check();
    await button("Apply selection").click();
    assert.equal((await calendar()).promotions[0].items.length, 1);
  }
  await button("Products").click(); // reselecting the active scope must preserve the selection
  await editor.locator(".product-checks input").first().click();
  assert.equal((await calendar()).promotions[0].items.length, 1);
  const product = await page.evaluate(() => window.fashion.world.draft.brands[0].range[0]);
  await button(`Remove ${product.name}`).click();
  assert.deepEqual((await calendar()).promotions[0].items, [product.id]);
  assert.equal(await page.evaluate(() => window.fashion.world.draft.brands[0].range[0].id), product.id);
  await page.locator(".banner").filter({ hasText: "needs a selection" }).click();
  await button("Add replenishment").click();
  assert.deepEqual((await calendar()).replenishment[1].weekdays, ["Thu"]);
  await button("Products").click();
  await page.locator("dialog input").first().check();
  await button("Apply selection").click();
  console.log("Calendar defaults, cancellation and required selections passed");

  // Reopen a saved draft with the three previously reported problems.
  await page.evaluate(() => {
    const w = window.fashion.world.draft;
    const c = w.brands[0].calendar;
    c.promotions[0].items = [];
    c.replenishment[1].items = [];
    c.markdowns[3].from = c.markdowns[3].to = 78;
    localStorage.setItem("fashion.world.draft", JSON.stringify(w));
  });
  await page.reload();
  await page.waitForFunction(() => window.fashion?.ready, null, { timeout: 120000 });
  await page.click("#btn-setup");
  await page.waitForSelector(".problems-panel .problem");
  assert.equal(await page.locator(".problems-panel .problem").count(), 3);
  await page.locator(".problems-panel .problem").first().click();
  await editor.locator(".product-checks input").first().check();
  await page.locator(".range-problems .problem").filter({ hasText: "markdowns[4]" }).click();
  await button("Move to day 71").click();
  await page.locator(".range-problems .problem").filter({ hasText: "replenishment[2]" }).click();
  await editor.locator(".product-checks input").first().check();
  await page.waitForSelector(".range-problems .ok-line");
  assert.equal((await calendar()).markdowns[2].from, 78);
  console.log("Saved draft repaired with the original final markdown intact");

  // Use a small complete season to verify both channel modes, closed days,
  // repeat downloads, failed Setup and that another Setup resets every file.
  await page.evaluate(async () => {
    const app = window.fashion;
    app.world.edit((w) => {
      w.macro.households = 500;
      w.season_days = 7;
      w.demand_events = [];
      for (const b of w.brands) {
        for (const p of b.range) p.day = 1;
        b.marketing.flights = [];
        b.calendar.markdowns = [];
        for (const e of b.calendar.replenishment) e.to = 7;
        b.calendar.offers = b.calendar.offers.slice(0, 1);
        for (const o of b.calendar.offers) { o.from = 1; o.to = 4; }
      }
    });
    await app.setupSeason();
    await app.setSpeed("day");
  });
  await page.click("#btn-exports");
  await page.click("#btn-step");
  await page.waitForFunction(() => window.fashion.header.days_done === 1);
  const day = await download("stores.csv");
  assert.equal(day.length, 24);
  assert.ok(await button("exposures.csv").isDisabled());
  await page.evaluate(async () => {
    const app = window.fashion;
    const e = app.world.draft.brands[0].calendar.promotions[0];
    const original = e.items;
    app.world.edit(() => { e.items = []; });
    await app.setupSeason();
    app.world.edit(() => { e.items = original; });
  });
  await page.click("#btn-exports");
  assert.deepEqual(await download("stores.csv"), day);
  await page.click("#btn-run");
  await page.waitForFunction(() => window.fashion.seasonOver, null, { timeout: 120000 });
  const totals = await download("Export daily results (CSV)");
  assert.equal(totals.length, 36);
  assert.equal(totals[0].split(",").length, 35);
  const stores = await download("stores.csv");
  assert.equal(stores.length, 162);
  const tx = await download("transactions.csv");
  assert.ok(tx.some((row) => row.includes("purchase")));
  assert.ok(tx.some((row) => row.includes("refund")));
  // Reconcile the actual downloads in the same webR session. This also
  // tests CSV parsing at fractional cents without crossing R runtimes.
  const reconcile = await readFile(new URL("fm-reconcile.R", import.meta.url), "utf8");
  const assignments = [["export", totals], ["stores", stores], ["transactions", tx]].map(([name, lines]) =>
    `writeLines(${JSON.stringify(lines.join("\n"))}, file.path(dir, "${name}.csv"))`);
  const code = `local({
    ${reconcile}
    dir <- tempfile()
    dir.create(dir)
    on.exit(unlink(dir, recursive=TRUE))
    ${assignments.join("\n")}
    check_exports(dir)
    TRUE
  })`;
  await page.evaluate((code) => window.fashion.client.request("EVAL", { code }), code);
  console.log("Downloaded visits, refunds, outlet totals and brand totals reconciled in webR");
  const paths = await download("exposures.csv");
  for (const channel of ["email_offer", "brand_display", "paid_social", "paid_search"]) {
    assert.ok(paths.some((row) => row.includes(channel)));
  }
  assert.ok(paths.some((row) => row.endsWith(",0,,")));
  assert.ok(paths.some((row) => /,1,\d+,\d+$/.test(row)));
  assert.deepEqual(await download("exposures.csv"), paths);
  await button("Ad settings").click();
  await button("Shared pressure").click();
  await page.evaluate(() => window.fashion.setupSeason());
  await page.click("#btn-exports");
  assert.ok(await button("transactions.csv").isDisabled());
  await page.selectOption("#speed", "day");
  await page.click("#btn-run");
  await page.waitForFunction(() => window.fashion.seasonOver, null, { timeout: 120000 });
  const emails = await download("exposures.csv");
  assert.ok(emails.length > 1 && emails.slice(1).every((row) => row.includes("email_offer")));
  console.log("All five downloads, day boundaries, both ad modes and Setup isolation passed");
}
