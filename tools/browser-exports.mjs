// Run in the disposable Chromium context created by test-browser.mjs --exports.
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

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
  assert.ok(await button("Save checkpoint").isDisabled());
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
  const verify = async (totals, stores, tx) => {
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
  };
  await verify(totals, stores, tx);
  console.log("Downloaded visits, refunds, outlet totals and brand totals reconciled in webR");
  const paths = await download("exposures.csv");
  for (const channel of ["email_offer", "brand_display", "paid_social", "paid_search"]) {
    assert.ok(paths.some((row) => row.includes(channel)));
  }
  assert.ok(paths.some((row) => row.endsWith(",0,,")));
  assert.ok(paths.some((row) => /,1,\d+,\d+$/.test(row)));
  assert.deepEqual(await download("exposures.csv"), paths);
  const [state] = await Promise.all([page.waitForEvent("download"), button("Save checkpoint").click()]);
  await page.click("#tab-btn-setup");
  await page.locator(".series-controls summary").click();
  await page.getByLabel("Select checkpoint").setInputFiles(await state.path());
  await page.click('[data-section="macro"]');
  await page.locator(".area-row .linkish").first().click();
  const income = page.getByLabel("Average weekly income before segment adjustment ($)", { exact: true });
  const changeIncome = async (amount, ref) => {
    await income.fill(amount);
    await income.dispatchEvent("change");
    assert.equal(await page.evaluate(() => JSON.parse(window.fashion.world.text()).macro.areas[0].budget), ref);
  };
  await changeIncome("0", 50);
  await changeIncome("10000", 5000);
  await changeIncome("1000", 650);
  assert.equal(await page.getByLabel("Middle income starts at ($/week)", { exact: true }).inputValue(), "600");
  console.log("Area income limits and weekly conversion round-trip in world JSON");
  await page.click('[data-section="shoppers"]');
  const cap = page.getByLabel("Wallet cap (pay periods)", { exact: true }).first();
  await cap.fill("4");
  await cap.dispatchEvent("change");
  assert.equal(await page.evaluate(() => window.fashion.world.draft.segments[0].wallet_periods), 4);
  await page.click('[data-section="season"]');
  await page.getByLabel("Launch duration (weeks)", { exact: true }).first().fill("1");
  await page.getByLabel("Launch duration (weeks)", { exact: true }).first().dispatchEvent("change");
  await button("Continue from checkpoint").click();
  await page.waitForFunction(() => window.fashion.header.series_day === 8);
  await page.click("#btn-exports");
  const nextCalendar = await download("calendar.csv");
  assert.ok(!nextCalendar.some((row) => /season_launch|,"drop",|,"offer",/.test(row)));
  await page.selectOption("#speed", "day");
  await page.click("#btn-run");
  await page.waitForFunction(() => window.fashion.seasonOver, null, { timeout: 120000 });
  assert.equal(await page.evaluate(() => window.fashion.header.series_day), 14);
  const after = await download("transactions.csv");
  const saleDay = after[0].replaceAll('"', "").split(",").indexOf("sale_day");
  assert.ok(after.slice(1).some((line) => line.includes("refund") && Number(line.split(",")[saleDay]) <= 0));
  await verify(await download("Export daily results (CSV)"), await download("stores.csv"), after);
  assert.ok(!(await download("exposures.csv")).some((line) => line.includes("email_offer")));
  console.log("Checkpoint restored with a new cap, days 8–14 reconciled, prior sales refunded without repeat sends");
  // Optional because the default browser suite needs no native R installation.
  if (process.argv.includes("--native-checkpoints")) {
    const dir = await mkdtemp(join(tmpdir(), "fm-transfer-"));
    try {
      const plan = join(dir, "plan.json");
      const run = join(dir, "native");
      await writeFile(plan, await page.evaluate(() => window.fashion.world.text()));
      await promisify(execFile)(fileURLToPath(new URL("../bin/fm", import.meta.url)),
        ["run", plan, "--resume", await state.path(), "--out", run, "--customers"]);
      const manifest = JSON.parse(await readFile(join(run, "manifest.json"), "utf8"));
      assert.equal(manifest.series_offset, 7);
      assert.equal(manifest.elapsed_days, 14);
      await page.click("#tab-btn-setup");
      await page.getByLabel("Select checkpoint").setInputFiles(join(run, "checkpoint.fmstate"));
      await button("Continue from checkpoint").click();
      await page.waitForFunction(() => window.fashion.header.series_day === 15);
      await page.click("#btn-exports");
      console.log("webR checkpoint resumed in native R and transferred back to Chromium at day 15");
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }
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
