// The Setup tab's "Marketing": for the brand chosen, what it spends on
// each of the market's channels (its base, dollars a day, every day) and
// its flights, which change that spend on the days they run: each adds
// dollars a day or multiplies the day's spend, in its areas, on its
// weekdays, solid or building up. Flights are drawn on a calendar, a row
// per channel in the channel's colour, and edited in a panel beside it
// that says in a line what the flight does.
//
// Under them, the preview: the model works out the brand's spend, day by
// day and channel by channel, and the pressure it puts on the average
// household, exactly as Setup will (model/marketing.R,
// marketing_preview_file). Nothing here works out spend or pressure: the
// page only draws what the model sends.
//
// The channels themselves, and how each segment responds to each, are
// set under Shoppers. The plan changes the world and waits for Setup; the
// model checks it as it's edited (the same check Setup runs), and the
// problems show here, red on the calendar.

import { el, fill, fmt, card, select, textField, checkbox, segmented } from "./ui.js";
import { newId, newName } from "./world-store.js";
import { drawCalendar } from "./calendar-chart.js";
import { BarChart, LineChart } from "./charts.js";
import { flightText, entryDays, weekdayOf, possessive, WEEKDAYS } from "./entry-text.js";

// A number typed in, written to the draft exactly as typed: never moved
// into its range. The model's check says when it's out of range, at its
// path, and Setup waits until it's fixed. Text that isn't a number isn't
// written: the field says so, and shows again what the draft holds.
// `scale` shows a share as a percentage (100: 0.7 is typed as 70).
export function exactField({ label, value, step = "any", hint, onChange, hideLabel = false, scale = 1 }) {
  const shown = (v) => (Number.isFinite(v) ? String(Math.round(v * scale * 1e9) / 1e9) : "");
  const input = el("input", { type: "number", value: shown(value), step, inputmode: "decimal", "aria-label": label, title: hint });
  const msg = el("span", { class: "bad field-msg", hidden: true });
  let last = value;
  input.addEventListener("change", () => {
    const raw = input.value.trim(); const v = Number(raw);
    if (!raw || !Number.isFinite(v)) {
      msg.hidden = false;
      msg.textContent = `Not a number, so not set: ${label} is still ${Number.isFinite(last) ? shown(last) : "not set"}.`;
      input.value = shown(last);
      return;
    }
    msg.hidden = true; last = v / scale;
    onChange(v / scale);
  });
  const root = hideLabel ? el("span", { class: "exact-field" }, input, msg) : el("label", { class: "field" }, el("span", { text: label }), input, msg);
  return { root, input };
}

// A setting's range, in words, for a field's hint.
export const rangeText = (spec, scale = 1, unit = "") => `${fmt.num2(spec.min * scale).replace(/\.00$/, "")}${unit} to ${fmt.num2(spec.max * scale).replace(/\.00$/, "")}${unit}`;

export class MarketingEditor {
  constructor(root, app, { goTo } = {}) {
    this.app = app; this.world = app.world; this.root = root; this.goToWorld = goTo;
    this.brand = null; this.selected = null; this.preview = { state: "none" };
    this.checkTimer = 0; this.checkSeq = 0;
  }

  get draft() { return this.world.draft; }
  get b() { return this.draft?.brands.find((x) => x.id === this.brand); }
  get brandIndex() { return this.draft.brands.findIndex((x) => x.id === this.brand); }
  get channels() { return this.draft?.marketing_channels ?? []; }
  get prefix() { return `brands[${this.brandIndex + 1}].marketing`; }

  show() {
    const d = this.draft;
    if (!d || !this.world.schema) return;
    if (!d.brands.some((x) => x.id === this.brand)) this.brand = d.brands.find((x) => d.families.find((f) => f.id === x.family)?.ours)?.id ?? d.brands[0]?.id;
    this.#render();
    this.#schedulePreview(0);
  }

  // Opens on a brand (the Brands section's button).
  openBrand(id) { this.brand = id; this.selected = null; }

  // A problem's place: the brand, and the flight.
  goTo(path) {
    const m = path.match(/^brands\[(\d+)\]/);
    if (m) this.brand = this.draft.brands[Number(m[1]) - 1]?.id ?? this.brand;
    const f = path.match(/\.marketing\.flights\[(\d+)\]/);
    this.selected = f ? Number(f[1]) - 1 : null;
  }

  #render() {
    const b = this.b; if (!b) return;
    const d = this.draft; const schema = this.world.schema;
    const brandSel = select({ label: "Brand", value: this.brand, onChange: (v) => { this.brand = v; this.selected = null; this.#render(); this.#schedulePreview(0); },
      options: d.families.filter((f) => d.brands.some((x) => x.family === f.id))
        .map((f) => ({ group: f.name, options: d.brands.filter((x) => x.family === f.id).map((x) => ({ value: x.id, label: x.name })) })) });
    this.problemsBox = el("div", { class: "range-problems" });

    const plan = card(`${possessive(b.name)} marketing`, { sub: "what it spends on each channel, every day, and the flights that change that", right: el("span", { class: "tag", text: "at Setup" }) });
    this.baseBox = el("div");
    const add = el("button", { type: "button", class: "btn small", text: "Add flight",
      disabled: !this.channels.length || b.marketing.flights.length >= schema.limits.flights || null, onclick: () => this.#add() });
    this.gantt = el("div", { class: "calendar-box" });
    this.editorBox = el("div", { class: "entry-editor" });
    plan.body.append(el("h3", { class: "setup-heading", text: "Base spend, every day" }), this.baseBox,
      el("h3", { class: "setup-heading", text: "Flights" }),
      el("div", { class: "row" }, add, this.channels.length ? null : el("span", { class: "note", text: "The market has no marketing channels: add one under Shoppers (Marketing channels)." })),
      el("div", { class: "calendar-layout" }, this.gantt, this.editorBox),
      el("p", { class: "note", text: `The base is spent every day of the season, spread over the areas by where people live. A flight changes one channel's spend on the days it runs, in its areas: it adds dollars a day (spread over its areas the same way), or multiplies the day's spend there (2 doubles it, 0 takes it dark). Adds come first, then multiplies. ${possessive(b.name)} marketing spend on a day is what it spends on every channel, to the cent: that's what its contribution is charged. How strongly each channel reaches households, and each segment's response to it, are set under Shoppers.` }));

    const pv = card("The preview: spend and pressure, day by day", { sub: "worked out by the model from this draft, as Setup will" });
    this.previewStatus = el("div");
    const barBox = el("div"); const lineBox = el("div");
    this.bars = new BarChart(barBox, { height: 200, stacked: true, legend: true, format: fmt.money, tipFormat: fmt.money2, catWidth: 34,
      catFormat: (c, i, tip) => (tip ? this.#dayTitle(c, i) : String(c)), emptyText: "" });
    this.seasonLine = el("p", { class: "note season-totals" });
    this.lines = new LineChart(lineBox, { height: 180, legend: true, yMin: 0, yMax: 1, format: (v) => fmt.pct(v), tipFormat: (v) => fmt.pct(v, 1),
      xFormat: (x) => `day ${x}`, tipTitle: (x) => `Day ${x}, ${weekdayOf(x)}`, emptyText: "" });
    pv.body.append(this.previewStatus, el("h3", { class: "setup-heading", text: "What it spends each day, by channel" }), barBox, this.seasonLine,
      el("h3", { class: "setup-heading", text: "The pressure on the average household, by channel (0 to 100%)" }), lineBox,
      el("p", { class: "note", text: "Pressure is how much of a channel's full effect reaches a household: the day's spend, carried over from the days before by the channel's carry-over, on the channel's response curve. A household feels it times its segment's response to the channel; the average is over every household, by where they live. Where a flight runs only in some areas, its households there feel more than this average." }));

    const delivery = card("Paid ad delivery", { sub: "all brands · takes effect at Setup" });
    const detail = el("p", { class: "note", role: "status" });
    const explain = () => {
      detail.textContent = d.ad_mode === "discrete"
        ? "Each household can receive individual ads based on area spend and segment response. These contacts affect shopping. Exposures include paid ads and offer sends, even for people who never shop."
        : "Households share area and segment pressure. Exposures include offer sends only. Choose Household ads to record individual paid contacts.";
    };
    const mode = segmented({ label: "Paid ad delivery", value: d.ad_mode ?? "pressure",
      options: [{ value: "pressure", label: "Shared pressure" }, { value: "discrete", label: "Household ads" }],
      onChange: (value) => {
        if (value === (d.ad_mode ?? "pressure")) return;
        this.world.edit(() => { d.ad_mode = value; });
        explain();
      } });
    explain();
    delivery.body.append(el("div", { class: "row wrap" }, mode.root, el("span", { class: "note", text: "Download CSVs under Exports. Exposure journeys close at season end." })), detail);
    this.root.replaceChildren(delivery.root, el("div", { class: "filters" }, brandSel.root), this.problemsBox, el("div", { class: "grid range-grid" }, plan.root, pv.root));
    this.#renderBase();
    requestAnimationFrame(() => this.#drawGantt());
    this.#renderEntry();
    this.#showProblems();
    this.#drawPreview();
  }

  #edit(fn, rerender = false) {
    this.world.edit(fn);
    this.#schedulePreview();
    if (rerender) this.#render(); else { this.#drawGantt(); this.#sayTotal(); }
  }

  // ---- Base spend --------------------------------------------------------------------------

  #renderBase() {
    const b = this.b; const F = this.world.schema.fields.marketing.daily_base;
    if (!this.channels.length) { this.baseBox.replaceChildren(el("p", { class: "empty", text: "No channels to spend on." })); return; }
    this.totalLine = el("p", { class: "note" });
    const base = b.marketing.daily_base;
    this.baseProblems = new Map();
    const fields = this.channels.map((ch) => {
      const bad = el("div", { class: "bad" });
      this.baseProblems.set(`${this.prefix}.daily_base.${ch.id}`, bad);
      return el("div", { class: "base-field" }, el("i", { class: "legend-swatch square", vars: { "--c": ch.colour } }),
        exactField({ label: `${ch.name} ($ a day)`, value: base[ch.id], step: F.step, hint: `${F.label}: ${rangeText(F)}`,
          onChange: (v) => this.#edit(() => { base[ch.id] = v; }) }).root, bad);
    });
    this.baseBox.replaceChildren(el("div", { class: "base-grid" }, ...fields), this.totalLine);
    this.#sayTotal();
    this.#sayBaseProblems();
  }

  // The model's problems with the base, each under its channel's field;
  // one with the base as a whole, under them all.
  #sayBaseProblems() {
    if (!this.baseProblems) return;
    const all = this.#problems().filter((p) => p.path.startsWith(`${this.prefix}.daily_base`));
    for (const [path, box] of this.baseProblems) box.textContent = all.filter((p) => p.path === path).map((p) => p.message).join("; ");
    const rest = all.filter((p) => !this.baseProblems.has(p.path));
    this.totalLine.classList.toggle("bad", rest.length > 0);
    if (rest.length) this.totalLine.textContent = rest.map((p) => `${p.path}: ${p.message}`).join("; ");
    else this.#sayTotal();
  }

  // The base's day, in all: what's typed, to the cent.
  #sayTotal() {
    if (!this.totalLine) return;
    const base = this.b.marketing.daily_base;
    const vals = this.channels.map((ch) => base[ch.id]);
    this.totalLine.textContent = vals.every(Number.isFinite)
      ? `A day at base spend: ${fmt.money2(vals.reduce((a, v) => a + Math.round(v * 100), 0) / 100)} in all, before any flight.`
      : "A channel has no base spend set: the model's check names it.";
  }

  // ---- Flights ------------------------------------------------------------------------------

  // A new flight: on the first channel, every day of the first two weeks
  // (or the season, if shorter), everywhere, adding $50 a day.
  #add() {
    const list = this.b.marketing.flights;
    const name = newName(list, "New flight");
    this.#edit(() => {
      list.push({ id: newId(list, name), name, channel: this.channels[0].id, from: 1, to: Math.min(14, this.draft.season_days),
        weekdays: [], areas: [], mode: "add", amount: 50, shape: "solid", ramp_days: 1 });
    });
    this.selected = list.length - 1;
    this.#render();
  }

  // A row per channel, in its colour, its flights as bands with a tick on
  // each day they run. A flight on a channel the market doesn't have gets
  // a row of its own, so it can be found and fixed.
  #drawGantt() {
    const b = this.b; if (!b || !this.gantt) return;
    const d = this.draft; const flights = b.marketing.flights;
    if (!this.channels.length && !flights.length) { this.gantt.replaceChildren(el("p", { class: "empty", text: "No channels, so no flights." })); return; }
    const bad = new Set(this.#problems().map((p) => p.path.match(/\.marketing\.flights\[(\d+)\]/)).filter(Boolean).map((m) => Number(m[1]) - 1));
    const band = (f, i, colour) => (Number.isInteger(f.from) && Number.isInteger(f.to) && f.from <= f.to && f.from >= 1 && f.to <= d.season_days
      ? [{ key: i, name: f.name, from: f.from, to: f.to, colour, bad: bad.has(i), note: flightText(f, d),
        ticks: entryDays(f).map((day) => ({ day, title: `Day ${day}, ${weekdayOf(day)}` })) }] : []);
    const rows = this.channels.map((ch) => ({ label: ch.name, colour: ch.colour,
      bands: flights.flatMap((f, i) => (f.channel === ch.id ? band(f, i, ch.colour) : [])) }));
    const known = new Set(this.channels.map((ch) => ch.id));
    flights.forEach((f, i) => { if (!known.has(f.channel)) rows.push({ label: `"${f.channel}": no such channel`, bands: band(f, i, "var(--critical)") }); });
    drawCalendar(this.gantt, { days: d.season_days, rows, selected: this.selected, onSelect: (k) => { this.selected = k; this.#drawGantt(); this.#renderEntry(); } });
  }

  // The selected flight, in the panel beside the calendar: every one of
  // its settings, and what it does in a line.
  #renderEntry() {
    const b = this.b; const box = this.editorBox; if (!b || !box) return;
    const f = b.marketing.flights[this.selected ?? -1];
    if (!f) { box.replaceChildren(el("p", { class: "empty", text: b.marketing.flights.length ? "Click a flight to edit it, or add one." : `${b.name} runs no flights: its base is spent every day. Add one to change it on some days.` })); return; }
    const d = this.draft; const F = this.world.schema.fields.flight;
    const line = el("p", { class: "entry-line" });
    const say = () => { line.textContent = flightText(f, d); };
    const edit = (fn, panel = false) => { this.#edit(fn); if (panel) this.#renderEntry(); else say(); };
    const day = (k, label) => exactField({ label, value: f[k], step: 1, hint: `a day from 1 to ${d.season_days}`, onChange: (v) => edit(() => { f[k] = v; }) }).root;
    const known = this.channels.some((ch) => ch.id === f.channel);
    const channel = select({ label: "Channel", value: f.channel, onChange: (v) => edit(() => { f.channel = v; }, true),
      options: [...(known ? [] : [{ value: f.channel, label: `"${f.channel}": no such channel` }]), ...this.channels.map((ch) => ({ value: ch.id, label: ch.name }))] });
    const amountSpec = F[f.mode] ?? null;
    const parts = [el("div", { class: "entry-kind", text: "Flight" }),
      textField({ label: "Name", value: f.name, maxLength: 60, onChange: (v) => edit(() => { f.name = v; }) }).root,
      channel.root,
      el("div", { class: "two" }, day("from", "First day"), day("to", "Last day")),
      el("div", { class: "field" }, el("span", { text: "What it does" }), segmented({ label: "What it does", value: f.mode,
        options: [{ value: "add", label: "Adds $ a day" }, { value: "mult", label: "Multiplies" }],
        onChange: (v) => edit(() => { f.mode = v; }, true) }).root),
      amountSpec ? exactField({ label: amountSpec.label, value: f.amount, step: amountSpec.step, hint: `${rangeText(amountSpec)}${f.mode === "mult" ? " (0: goes dark)" : ""}`,
        onChange: (v) => edit(() => { f.amount = v; }) }).root : el("p", { class: "bad", text: `"${f.mode}" isn't a way a flight works: pick one above.` }),
      el("div", { class: "field" }, el("span", { text: "How it starts" }), segmented({ label: "How it starts", value: f.shape,
        options: [{ value: "solid", label: "In full" }, { value: "ramp", label: "Builds up" }],
        onChange: (v) => edit(() => { f.shape = v; }, true) }).root)];
    // Kept when the shape changes, as demand events keep theirs.
    if (f.shape === "ramp") parts.push(exactField({ label: F.ramp_days.label, value: f.ramp_days, step: 1, hint: rangeText(F.ramp_days), onChange: (v) => edit(() => { f.ramp_days = v; }) }).root);
    parts.push(el("h3", { class: "setup-heading", text: "On which weekdays (none ticked: every day)" }),
      el("div", { class: "checks weekdays" }, ...WEEKDAYS.map((w) => checkbox({ label: w, checked: f.weekdays.includes(w), onChange: (v) => edit(() => {
        f.weekdays = WEEKDAYS.filter((x) => (x === w ? v : f.weekdays.includes(x)));
      }) }).root)));
    const areas = d.macro.areas ?? [];
    const every = checkbox({ label: "Everywhere (outside every area too)", checked: !f.areas.length, onChange: (v) => edit(() => { f.areas = v ? [] : areas.slice(0, 1).map((a) => a.id); }, true) });
    parts.push(el("h3", { class: "setup-heading", text: "Where" }), el("div", { class: "checks" }, every.root,
      ...(f.areas.length ? areas.map((a) => checkbox({ label: a.name, checked: f.areas.includes(a.id), onChange: (v) => edit(() => {
        f.areas = areas.map((x) => x.id).filter((id) => (id === a.id ? v : f.areas.includes(id)));
      }) }).root) : [])));
    const del = el("button", { type: "button", class: "btn small danger", text: "Remove flight", onclick: () => {
      const i = this.selected; this.selected = null;
      this.#edit(() => { b.marketing.flights.splice(i, 1); }, true);
    } });
    this.entryProblems = el("div", { class: "entry-problems" });
    say();
    parts.push(line, this.entryProblems, el("div", { class: "row" }, del));
    box.replaceChildren(...parts);
    this.#sayEntryProblems();
  }

  // The model's problems with the selected flight, under its settings.
  #sayEntryProblems() {
    if (!this.entryProblems || this.selected === null) return;
    const at = new RegExp(`^${esc(this.prefix)}\\.flights\\[${this.selected + 1}\\]`);
    const mine = this.#problems().filter((p) => new RegExp(`${at.source}(\\.|\\[|$)`).test(p.path));
    fill(this.entryProblems, ...mine.map((p) => el("div", { class: "bad" }, el("code", { text: p.path.replace(at, "").replace(/^\./, "") || "the flight" }), ` ${p.message}`)));
  }

  // ---- The model's preview, and its check -------------------------------------------------------

  #schedulePreview(ms = 500) {
    clearTimeout(this.checkTimer);
    this.checkTimer = setTimeout(() => this.#requestPreview(), ms);
  }

  async #requestPreview() {
    if (!this.app.ready) { this.#schedulePreview(800); return; }
    if (this.root.closest("[hidden]")) return;           // opened again, it asks again
    const seq = ++this.checkSeq;
    this.preview = { ...this.preview, state: "waiting" };
    this.#sayPreviewState();
    let out;
    try { out = await this.app.client.request("PREVIEW_MARKETING", { text: this.world.text() }); } catch (e) {
      if (seq !== this.checkSeq) return;
      this.preview = { state: "failed", message: e?.message ?? String(e) };
      this.#afterPreview();
      return;
    }
    if (seq !== this.checkSeq) return;
    this.preview = out.problems?.length ? { state: "problems", problems: out.problems } : { state: "ok", problems: [], data: out };
    this.#afterPreview();
  }

  // The model's answer: its problems shown where they are, and its
  // numbers drawn. Fields being typed in aren't redrawn.
  #afterPreview() {
    if (!this.b) return;
    this.#showProblems();
    this.#sayBaseProblems();
    this.#drawGantt();
    this.#sayEntryProblems();
    this.#drawPreview();
  }

  // The model's problems with marketing (the check Setup runs): all of
  // them, from the last preview.
  #allProblems() { return this.preview.problems ?? []; }
  // This brand's.
  #problems() {
    const at = new RegExp(`^${esc(this.prefix)}(\\.|\\[|$)`);
    return this.#allProblems().filter((p) => at.test(p.path));
  }

  #showProblems() {
    const box = this.problemsBox; if (!box) return;
    const mine = this.#problems();
    const go = (p) => { this.goTo(p.path); this.#drawGantt(); this.#renderEntry(); };
    fill(box, mine.length
      ? el("div", { class: "problems" }, el("b", { text: `${mine.length} problem${mine.length === 1 ? "" : "s"} with ${possessive(this.b.name)} marketing: Setup won't start this world until they're fixed` }),
        ...mine.map((p) => el("button", { type: "button", class: "problem", onclick: () => go(p) }, el("code", { text: p.path }), ` ${p.message}`)))
      : this.preview.state === "ok" ? el("div", { class: "ok-line", text: `No problems: the model can run ${possessive(this.b.name)} marketing.` }) : null);
  }

  #sayPreviewState() {
    if (!this.previewStatus) return;
    const p = this.preview;
    if (p.state === "waiting") { fill(this.previewStatus, el("p", { class: "note", text: "The model is working out the preview…" })); return; }
    if (p.state === "failed") { fill(this.previewStatus, el("div", { class: "problems" }, el("b", { text: "The preview couldn't be worked out: the model's request failed." }), el("pre", { text: p.message }))); return; }
    if (p.state === "problems") {
      fill(this.previewStatus, el("div", { class: "problems" },
        el("b", { text: `No preview until the model's marketing check passes: ${p.problems.length} problem${p.problems.length === 1 ? "" : "s"}. Click one to go where it is.` }),
        ...p.problems.map((q) => el("button", { type: "button", class: "problem", onclick: () => this.#goWorld(q) }, el("code", { text: q.path || "file" }), ` ${q.message}`))));
      return;
    }
    fill(this.previewStatus);
  }

  // A problem with this brand's plan stays here; any other goes where the
  // Setup tab keeps it (another brand's, the channels, the map).
  #goWorld(p) {
    if (new RegExp(`^${esc(this.prefix)}(\\.|\\[|$)`).test(p.path)) { this.goTo(p.path); this.#drawGantt(); this.#renderEntry(); return; }
    this.goToWorld?.(p);
  }

  // The model's numbers for this brand, drawn: spend stacked by channel,
  // the day's total in the tooltip, the season's totals, and pressure.
  #drawPreview() {
    this.#sayPreviewState();
    const p = this.preview;
    if (p.state !== "ok") {
      if (p.state !== "waiting") this.#blank("No preview: see above.");
      return;
    }
    const data = p.data;
    const mine = data.brands.find((x) => x.id === this.brand);
    if (!mine) { fill(this.previewStatus, el("p", { class: "bad", text: `The model's preview has no brand "${this.brand}".` })); return; }
    const days = Array.from({ length: data.days }, (_, i) => i + 1);
    this.previewBrand = mine;
    if (!data.channels.length) { this.#blank("No channels: nothing is spent, and no pressure."); this.seasonLine.textContent = "The market has no marketing channels: nothing is spent."; return; }
    this.bars.update({ categories: days, series: data.channels.map((ch, k) => ({ name: ch.name, colour: ch.colour, values: mine.spend[k] })) });
    this.lines.update({ x: days, series: data.channels.map((ch, k) => ({ name: ch.name, colour: ch.colour, values: mine.pressure[k] })) });
    this.seasonLine.replaceChildren(el("b", { text: "The season: " }),
      data.channels.map((ch, k) => `${ch.name} ${fmt.money2(mine.season.channels[k])}`).join(" · "),
      el("b", { text: ` · in all ${fmt.money2(mine.season.all)}` }));
  }

  #blank(text) {
    this.bars.opts.emptyText = text; this.lines.opts.emptyText = text;
    this.bars.update(null); this.lines.update(null); this.seasonLine.textContent = "";
  }

  #dayTitle(c, i) {
    const total = this.previewBrand?.total?.[i];
    return `Day ${c}, ${weekdayOf(c)}: ${fmt.money2(total)} in all`;
  }
}

const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
