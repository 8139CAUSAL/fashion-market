// Calendar suggestions use action days, not the shaded lifetime of a markdown.
// The engine still validates the complete draft before installation.
export const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
export const weekdayOf = (day) => WEEKDAYS[(day - 1) % 7];

export function entryDays(e) {
  const out = [];
  for (let day = e.from; day <= e.to; day++) {
    if (!e.weekdays?.length || e.weekdays.includes(weekdayOf(day))) out.push(day);
  }
  return out;
}

const covers = (e, p) => e.on === "range" || e.items.includes(e.on === "categories" ? p.category : p.id);
const intersects = (a, b) => a.some((id) => b.includes(id));
const actions = (e, days) => entryDays({ ...e, from: Math.max(1, e.from), to: Math.min(days, e.to) });

export function reservedDays(list, range, entry, days) {
  const products = range.filter((p) => covers(entry, p));
  const busy = new Map();
  for (const other of list) {
    if (other === entry || !products.some((p) => covers(other, p))) continue;
    if (entry.tiers && (!intersects(entry.tiers, other.tiers) ||
      (entry.areas.length && other.areas.length && !intersects(entry.areas, other.areas)))) continue;
    for (const day of actions(other, days)) {
      if (!busy.has(day)) busy.set(day, other.name);
    }
  }
  return busy;
}

// Prefer a full week for a promotion, or the longest free interval if shorter.
// For a repeating order, keep a weekly schedule when one is available.
export function newSlot(kind, list, days) {
  const busy = new Set(list.flatMap((e) => actions(e, days)));
  if (kind === "promotion") {
    let start = 0, length = 0, best = 0;
    for (let day = 1; day <= days && best < 7; day++) {
      length = busy.has(day) ? 0 : length + 1;
      if (length > best) { start = day - length + 1; best = length; }
    }
    return best ? { from: start, to: start + best - 1 } : null;
  }
  if (kind === "replenishment") {
    const taken = new Set([...busy].map(weekdayOf));
    const wd = ["Mon", "Thu", "Tue", "Wed", "Fri", "Sat", "Sun"].find((w) => !taken.has(w));
    if (wd) return { from: 1, to: days, weekdays: [wd] };
  }
  const preferred = kind === "markdown" ? Math.max(1, days - 13) : 1;
  return freeSlot({ from: preferred, to: preferred, weekdays: [] }, busy, days);
}

// Preserve duration and weekdays when suggesting a repair. Never move
// an existing entry unless the user accepts the proposed dates.
export function freeSlot(entry, busy, days) {
  const span = entry.to - entry.from;
  if (span < 0 || span >= days) return null;
  const candidates = Array.from({ length: days - span }, (_, i) => i + 1);
  // Prefer the same weekday, so a suggested markdown keeps the usual
  // weekly cadence. Fall back to another day for one-off entries.
  const distance = (day) => Math.abs(day - entry.from) + ((day - entry.from) % 7 ? days : 0);
  candidates.sort((a, b) => distance(a) - distance(b));
  for (const from of candidates) {
    if (entry.weekdays?.length && (from - entry.from) % 7) continue;
    const slot = { from, to: from + span };
    const acts = entryDays({ ...slot, weekdays: entry.weekdays ?? [] });
    if (acts.length && acts.every((day) => !busy.has(day))) return slot;
  }
  return null;
}
