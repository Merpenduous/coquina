// Pure Pantry logic with no core in it (node --test loads this file; pantry_core.js re-exports it): several containers
// of one thing, the A-Z order and the card's brand line.
//
// Several containers.
// Todd (2026-12-01): "add something that allows for multiple copies of something, with bars for each item. (say I have
// two containers of pepper, etc)". The same rules as the app's (coquina-app packages/core/src/pantry/containers.ts,
// in the core since coquina-app#147, which coquina-core.ref now includes). Written out here in plain JS so node --test
// can check them; keep them in step with containers.ts (or import the core's and test through the build).
//
// A bars item keeps the amount left in each container in an optional synced `containers` list (0..1 each) once it has
// two or more; one container is stored exactly as before (no `containers`). `level` and `fraction` always hold the
// OVERALL amount, so older phones and every "do I have it" check read it right: Out only when none are left; Low when
// the bars across all containers add up to one container's Low (one bar); the fraction is those bars in fifths, at most
// full. When an older phone changed level / fraction without knowing the containers, that change goes into them
// (reconcileContainers): out = all used up; less = drawn from the container in use (the emptiest); more = added to it.
const PANTRY_BARS = 5;
const clamp3 = (v) => (Number.isFinite(v) ? Math.round(Math.min(1, Math.max(0, v)) * 1000) / 1000 : 1);
const barsFraction = (bars) => clamp3(Math.min(PANTRY_BARS, Math.max(0, Math.round(bars))) / PANTRY_BARS);
/** The app's levelOfFraction (models.ts). */
const levelOfFraction = (f) => (f > 2 / 3 ? 'FULL' : f > 1 / 3 ? 'HALF' : f > 0 ? 'LOW' : 'OUT');

export const MAX_CONTAINERS = 20;
const LOW_BARS = 1;

/** Bars lit for one container's amount: 0 only when empty, otherwise at least 1. */
export function containerBars(amount) {
  const a = clamp3(amount);
  if (a <= 0) return 0;
  return Math.min(PANTRY_BARS, Math.max(1, Math.round(a * PANTRY_BARS)));
}

/** Each amount clamped to 0..1 (3 places), empty ones dropped, at most MAX_CONTAINERS. */
export const normalizeAmounts = (amounts) => amounts.map(clamp3).filter((a) => a > 0).slice(0, MAX_CONTAINERS);

/** The amount in each container: the stored list, or the one container of a bars item (none when it is out). */
export function amountsOf(p) {
  if (p.count !== null && p.count !== undefined) return [];
  if (p.containers) return normalizeAmounts(p.containers);
  return p.level === 'OUT' ? [] : normalizeAmounts([p.fraction]);
}

const overallBars = (n) => n.reduce((s, a) => s + containerBars(a), 0);

export function overallFraction(amounts) {
  const n = normalizeAmounts(amounts);
  if (n.length === 0) return 0;
  if (n.length === 1) return n[0];
  return barsFraction(Math.min(PANTRY_BARS, overallBars(n)));
}

export function overallLevel(amounts) {
  const n = normalizeAmounts(amounts);
  if (n.length === 0) return 'OUT';
  if (n.length === 1) return levelOfFraction(n[0]);
  return overallBars(n) <= LOW_BARS ? 'LOW' : levelOfFraction(overallFraction(n));
}

/** The item with these containers: level and fraction follow; none left is Out; one is an ordinary bars item. */
export function withContainers(p, amounts) {
  const n = normalizeAmounts(amounts);
  if (n.length === 0) return { ...p, count: null, containers: null, level: 'OUT', fraction: 0 };
  if (n.length === 1) return { ...p, count: null, containers: null, level: levelOfFraction(n[0]), fraction: n[0] };
  return { ...p, count: null, containers: n, level: overallLevel(n), fraction: overallFraction(n) };
}

/** The container in use: the emptiest (the first of equals); -1 when there is none. */
export function inUseIndex(amounts) {
  let at = -1;
  for (let i = 0; i < amounts.length; i++) if (at < 0 || amounts[i] < amounts[at]) at = i;
  return at;
}

/** "Add another container": a new full one. */
export const addContainer = (p) => withContainers(p, [...amountsOf(p), 1]);

/** "Used up": container i goes; the last one going makes the item Out. */
export function usedUpContainer(p, i) {
  const a = amountsOf(p);
  if (i < 0 || i >= a.length) return p;
  return withContainers(p, [...a.slice(0, i), ...a.slice(i + 1)]);
}

/** Bars set on container i (none = used up). An item that is out has one empty container to set. */
export function setContainerBars(p, i, bars) {
  const a = amountsOf(p);
  if (a.length === 0 && i === 0) return withContainers(p, [barsFraction(bars)]);
  if (i < 0 || i >= a.length) return p;
  if (Math.round(bars) <= 0) return usedUpContainer(p, i);
  a[i] = barsFraction(bars);
  return withContainers(p, a);
}

/** Takes `take` from the containers, the one in use first; an emptied one goes and the rest comes from the next. */
export function drainAmounts(amounts, take) {
  let a = normalizeAmounts(amounts);
  let left = Number.isFinite(take) && take > 0 ? Math.round(take * 1000) / 1000 : 0;
  while (left > 0 && a.length > 0) {
    const i = inUseIndex(a);
    const has = a[i];
    if (has > left) {
      a[i] = clamp3(has - left);
      left = 0;
    } else {
      left = Math.round((left - has) * 1000) / 1000;
      a = [...a.slice(0, i), ...a.slice(i + 1)];
    }
  }
  return normalizeAmounts(a);
}

/** An item with containers as read: an older phone's level / fraction change goes into the containers. */
export function reconcileContainers(p) {
  if (!p.containers) return { ...p, containers: null };
  if (p.count !== null && p.count !== undefined) return { ...p, containers: null };
  const n = normalizeAmounts(p.containers);
  if (p.level === overallLevel(n) && Math.abs(p.fraction - overallFraction(n)) < 0.0005) return withContainers(p, n);
  if (p.level === 'OUT') return withContainers(p, []);
  const was = overallFraction(n);
  const now = clamp3(p.fraction);
  if (now < was) return withContainers(p, drainAmounts(n, was - now));
  const a = [...n];
  const i = inUseIndex(a);
  if (i < 0) return withContainers(p, [now]);
  a[i] = clamp3(a[i] + (now - was));
  return withContainers(p, a);
}

/**
 * The fields to save for an item changed to `next` (from `before`): level and fraction always (one stamp with
 * `containers`, as the app sends them), `containers` when it has or had several (null clears it), `count` cleared
 * when it was counted.
 */
export function containerSaveFields(before, next) {
  const fields = { level: next.level, fraction: next.fraction };
  if (next.containers || before.containers) fields.containers = next.containers ? [...next.containers] : null;
  if (before.count !== null && before.count !== undefined) fields.count = null;
  return fields;
}

/** "Use bars": two or more cans become that many full containers; one is a full container; none is Out. */
export function barsFields(p) {
  const n = p.count ?? 0;
  if (n >= 2) return { count: null, level: 'FULL', fraction: 1, containers: Array.from({ length: Math.min(n, MAX_CONTAINERS) }, () => 1) };
  return { count: null, level: n > 0 ? 'FULL' : 'OUT', fraction: n > 0 ? 1 : 0 };
}

// ------------------------------------------------------------------------------------------ A-Z and the card
// Todd (2026-12-01): "add a 'sort alphabetically' that does product by alphabetically (for help putting everything
// away)". The same key as the app's pantrySortKey: case and accents ignored, and a leading "the".

export function pantrySortKey(name) {
  const folded = String(name || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/\s+/g, ' ').trim();
  return folded.replace(/^the\s+/, '');
}

/** Every item (that matches the search: name or brand, 2026-12-01) in one A-Z list by product name. */
export function pantryAZ(pantry, query) {
  const visible = pantry.filter((p) => pantryMatches(p, query));
  return visible
    .map((p) => [pantrySortKey(p.name), p])
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1].name < b[1].name ? -1 : a[1].name > b[1].name ? 1 : 0))
    .map(([, p]) => p);
}

const packRx = /^\s*(\d+(?:\.\d+)?)\s*([a-zA-Z][a-zA-Z .]*?)\s+pack\b\s*$/i;

/**
 * Todd (2026-12-01): "do brand smaller below it". The card's second line from the stored note, for display only: the
 * scanner keeps the package size first and the brand after it ("8 oz pack · Lawry's"), shown "Lawry's · 8 oz". Any
 * other note text keeps its place ahead of the size. The note itself is never changed.
 */
export function brandLine(note) {
  const parts = String(note || '').split('·').map((s) => s.trim()).filter(Boolean);
  if (!parts.length) return '';
  const m = packRx.exec(parts[0]);
  if (!m) return parts.join(' · ');
  return [...parts.slice(1), `${m[1]} ${m[2].trim()}`].join(' · ');
}

// Brand, size and note as their own fields (Todd 2026-12-01: "Store it properly", "have a field for quantity and another
// for note"). The phone's coquina-app packages/core/src/pantry/brand.ts (coquina-app#150); written out here so node
// --test can check them. Optional synced fields `brand` and `quantity` (the size of one package, "8 oz"); `note` is the
// person's own words. Older docs have neither until the one-time move (the phone's, or firebase/tools/
// migrate-brand-field.js) splits their notes.

/** Search: the name or the brand holds the words typed (case ignored). */
export function pantryMatches(p, query) {
  const needle = String(query || '').trim().toLowerCase();
  if (!needle) return true;
  return String(p.name || '').toLowerCase().includes(needle) || (p.brand != null && String(p.brand).toLowerCase().includes(needle));
}

export const NO_BRAND = 'No brand';

/** The Brand sort: one group per brand, A-Z by brand (case and a leading "the" ignored), items A-Z inside; items
 * without a brand last, under "No brand". Only items matching query (name or brand). [[brand, items], ...]. */
export function pantryByBrand(pantry, query) {
  const groups = new Map();
  const none = [];
  for (const p of pantry) {
    if (!pantryMatches(p, query)) continue;
    const b = typeof p.brand === 'string' ? p.brand.trim() : '';
    if (!b) { none.push(p); continue; }
    const k = pantrySortKey(b);
    if (!groups.has(k)) groups.set(k, [b, []]);
    groups.get(k)[1].push(p);
  }
  const byName = (list) => pantryAZ(list, '');
  const out = [...groups.entries()].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)).map(([, [label, list]]) => [label, byName(list)]);
  if (none.length) out.push([NO_BRAND, byName(none)]);
  return out;
}

/** The card's second line: "Brand · Size" from the fields; an item the move hasn't reached shows its note as before
 * (brandLine). The note itself is in the pencil dialog. */
export function detailLine(p) {
  const fromFields = [p.brand, p.quantity].map((s) => String(s ?? '').trim()).filter(Boolean);
  if (fromFields.length) return fromFields.join(' · ');
  return brandLine(p.note);
}

/** A grocery line's small line under the name: "Brand · note". */
export function groceryDetailLine(g) {
  return [g.brand, g.note].map((s) => String(s ?? '').trim()).filter(Boolean).join(' · ');
}

/** A synced brand / quantity / note, read leniently: a non-blank string, trimmed, or null. */
export function textField(v) {
  if (typeof v !== 'string') return null;
  const t = v.replace(/\s+/g, ' ').trim();
  return t || null;
}
