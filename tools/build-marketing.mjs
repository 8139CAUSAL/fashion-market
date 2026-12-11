// Gives the bundled worlds their version 12 marketing by channel, as an end
// user would in the world builder: the market's channels, each segment's
// response to each channel, and each brand's base spend and flights.
//
//   node tools/build-marketing.mjs
//
// Reads a version 11 or 12 world and writes it at version 12. For version
// 11, it uses the same conversion as model/world.R's upgrade_v11(): each
// brand's old reach is announced with what it became, using the three
// channels below, every segment responding to each at 1, and each brand's
// flat cost (reach x $450 a day) as channel spend split 7 : 6 : 5, with no
// flights. Then:
//
//   worlds/default.world.json   each segment's own response to each
//                               channel, and Ours' two flights: a spring
//                               push on Paid Social in Old Town and
//                               Eastfield, and mid-season awareness on
//                               Brand & Display at weekends, building up
//   worlds/strip_mall.world.json   nothing more: every response stays at 1
//
// Running it twice gives the same file: the upgrade acts only on a
// version 11 world, and the default world's settings are written, not
// added to.

import { readFileSync, writeFileSync } from "node:fs";
import { worldText } from "../js/fashion/world-store.js";

const at = (p) => new URL(`../${p}`, import.meta.url);

// The channels a version 11 world is given (model/world.R, V11_CHANNELS),
// and what its reach cost a day at full reach (V11_AD_COST).
const V11_CHANNELS = [
  { id: "brand_display", name: "Brand & Display", colour: "#4a3aa7", half_sat: 100, slope: 1, decay: 0.7, shop: 0.01, appeal: 0.5, online_lean: 0 },
  { id: "paid_social", name: "Paid Social", colour: "#eb6834", half_sat: 80, slope: 1, decay: 0.4, shop: 0.04, appeal: 0.25, online_lean: 0.2 },
  { id: "paid_search", name: "Paid Search", colour: "#1baf7a", half_sat: 60, slope: 1, decay: 0.1, shop: 0, appeal: 0.3, online_lean: 0.6 },
];
const V11_AD_COST = 450;

const cents = (x) => Math.round(x * 100) / 100;
const money = (x) => `$${x.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

// `x` with `key: value` put right after its key `after` (at the end if it
// has no such key).
function insertAfter(x, after, key, value) {
  const out = {};
  for (const [k, v] of Object.entries(x)) { out[k] = v; if (k === after) out[key] = value; }
  if (!(after in x)) out[key] = value;
  return out;
}

// The version 11 -> 12 upgrade (model/world.R, upgrade_v11). Returns the
// world and its notes, a line each.
export function upgradeV11(W) {
  if (W.version !== 11) return { W, notes: [] };
  const notes = [];
  const ids = V11_CHANNELS.map((c) => c.id);
  W = { ...W, version: 12 };
  if (W.marketing_channels === undefined) W = insertAfter(W, "categories", "marketing_channels", V11_CHANNELS.map((c) => ({ ...c })));
  if (Array.isArray(W.segments)) W.segments = W.segments.map((s) => {
    if (!s || typeof s !== "object" || Array.isArray(s) || s.marketing_response !== undefined) return s;
    return insertAfter(s, "offer_response", "marketing_response", Object.fromEntries(ids.map((k) => [k, 1])));
  });
  if (Array.isArray(W.brands)) W.brands = W.brands.map((b) => {
    if (!b || typeof b !== "object" || Array.isArray(b) || !b.levers || typeof b.levers !== "object" || Array.isArray(b.levers)) return b;
    const ad = b.levers.ad;
    if (!(typeof ad === "number" && Number.isFinite(ad) && ad >= 0 && ad <= 1) || b.marketing !== undefined) return b;
    const cost = ad * V11_AD_COST;
    const display = cents((cost * 7) / 18); const social = cents((cost * 6) / 18);
    const base = { [ids[0]]: display, [ids[1]]: social, [ids[2]]: cents(cost - display - social) };
    const levers = { ...b.levers }; delete levers.ad;
    const out = insertAfter({ ...b, levers }, "calendar", "marketing", { daily_base: base, flights: [] });
    const who = typeof b.name === "string" && b.name.trim() ? b.name : b.id;
    const [n0, n1, n2] = V11_CHANNELS.map((c) => c.name);
    notes.push(`${who}: marketing reach ${Number((100 * ad).toFixed(2))}% (${money(cost)} a day) became ${n0} ${money(base[ids[0]])}, ${n1} ${money(base[ids[1]])} and ${n2} ${money(base[ids[2]])} a day.`);
    return out;
  });
  notes.push("Every segment responds to each channel at 1: see Shoppers.");
  return { W, notes };
}

// ---- The default world -------------------------------------------------------------------------

// Each segment's response to each channel.
const RESPONSES = {
  value_seekers: { brand_display: 0.8, paid_social: 1, paid_search: 1.1 },
  trend_followers: { brand_display: 1.2, paid_social: 1.6, paid_search: 1 },
  quality_loyalists: { brand_display: 1.1, paid_social: 0.5, paid_search: 0.8 },
  convenience: { brand_display: 0.9, paid_social: 1, paid_search: 1.4 },
};

// Ours' flights.
const OURS_FLIGHTS = [
  { id: "spring_social_push", name: "Spring social push", channel: "paid_social", from: 15, to: 28,
    weekdays: [], areas: ["old_town", "eastfield"], mode: "add", amount: 90, shape: "solid", ramp_days: 1 },
  { id: "midseason_awareness", name: "Mid-season awareness", channel: "brand_display", from: 36, to: 56,
    weekdays: ["Fri", "Sat", "Sun"], areas: [], mode: "mult", amount: 2, shape: "ramp", ramp_days: 5 },
];

function defaultWorld(W) {
  for (const s of W.segments) {
    if (!RESPONSES[s.id]) throw new Error(`the default world has a segment ${s.id} this script has no responses for`);
    s.marketing_response = { ...RESPONSES[s.id] };
  }
  const ours = W.brands.find((b) => b.id === "ours");
  if (!ours) throw new Error("the default world has no brand ours");
  ours.marketing.flights = OURS_FLIGHTS.map((f) => ({ ...f, weekdays: [...f.weekdays], areas: [...f.areas] }));
  return W;
}

for (const [file, build] of [["worlds/default.world.json", defaultWorld], ["worlds/strip_mall.world.json", (W) => W]]) {
  const read = JSON.parse(readFileSync(at(file), "utf8"));
  if (read.version !== 11 && read.version !== 12) throw new Error(`${file} is version ${read.version}: this script reads version 11 or 12`);
  const { W, notes } = upgradeV11(read);
  for (const n of notes) console.log(`${file}: converted: ${n}`);
  writeFileSync(at(file), worldText(build(W)));
  console.log(`wrote ${file}`);
}
