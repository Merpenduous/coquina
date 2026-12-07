// Pure helpers for Coquina's synced documents (no Firebase imports, so node --test can load this file).
//
// The documents are the app's own: users/{uid}/recipes|plan|grocery/{id}, written by the phone's sync
// (lib/services/sync/firestore_field_sync.dart in the Flutter app). Every field carries a stamp in `_ts`
// (epoch millis), deletes are `isDeleted: true` with their own stamp, and a document created on the phone holds
// every field of the model, defaults included (SyncMappers.*Fields, encodeDefaults = true, without "id").
// The shapes below follow lib/domain/model/models.dart; keep them in step with it.

import { stampAfter } from './sync_clock.js';

export const TS = '_ts';
export const DELETED = 'isDeleted';

/** MealSlot wire names (lib/domain/model/meal_slot.dart), in the app's order. */
export const SLOTS = [
  { wire: 'BREAKFAST', label: 'Breakfast', short: 'B', course: 'BREAKFAST' },
  { wire: 'LUNCH', label: 'Lunch', short: 'L', course: 'LUNCH' },
  { wire: 'DINNER', label: 'Dinner', short: 'D', course: 'DINNER' },
  { wire: 'SNACK', label: 'Snack', short: 'S', course: 'SNACKS' },
];

/** Grocery aisles (AisleCategory) in walking order. */
export const AISLES = [
  ['PRODUCE', 'Produce'], ['BAKERY', 'Bakery'], ['MEAT_SEAFOOD', 'Meat & seafood'], ['DAIRY_EGGS', 'Dairy & eggs'],
  ['BAKING', 'Baking'], ['SPICES', 'Spices'], ['CANNED_JARRED', 'Canned & jarred'],
  ['PASTA_GRAINS', 'Pasta, rice & grains'], ['CONDIMENTS', 'Oils & condiments'], ['SNACKS', 'Snacks'],
  ['FROZEN', 'Frozen'], ['BEVERAGES', 'Beverages'], ['OTHER', 'Other'],
];
export const AISLE_LABEL = Object.fromEntries(AISLES);
export const AISLE_ORDER = Object.fromEntries(AISLES.map(([w], i) => [w, i]));

/** java.time.LocalDate.toEpochDay() for a calendar date (local y/m/d, no time zone involved). */
export function epochDayOf(y, m, d) {
  return Math.floor(Date.UTC(y, m - 1, d) / 86400000);
}

/** epochDay -> {y, m, d}. */
export function dateOfEpochDay(day) {
  const t = new Date(day * 86400000);
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate() };
}

/** Today in the viewer's own time zone, as an epochDay (the phone uses LocalDate.now() the same way). */
export function todayEpochDay(now = new Date()) {
  return epochDayOf(now.getFullYear(), now.getMonth() + 1, now.getDate());
}

/** 'YYYY-MM-DD' <-> epochDay, for <input type="date">. */
export function isoOfEpochDay(day) {
  const { y, m, d } = dateOfEpochDay(day);
  return `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
}
export function epochDayOfIso(iso) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso || '');
  return m ? epochDayOf(+m[1], +m[2], +m[3]) : null;
}

/** 0 = Sunday .. 6 = Saturday (1970-01-01 was a Thursday). */
export function weekdayOf(day) {
  return (((day + 4) % 7) + 7) % 7;
}

/** Kotlin Ids.newId(): a random v4 UUID in lower-case 8-4-4-4-12 form. */
export function newId(cryptoObj = globalThis.crypto) {
  return cryptoObj.randomUUID();
}

/** A live (not deleted) document? `isDeleted` is read like kotlinx booleanOrNull, so "true" in any case counts. */
export function isLive(data) {
  const f = data?.[DELETED];
  return !(f === true || (typeof f === 'string' && f.toLowerCase() === 'true'));
}

/**
 * The write for a set of field changes on a document whose server copy is [remote] (null = no document yet).
 * Each changed field is stamped max(now, its server stamp + 1) (sync_clock.js stampAfter, the app's rule too), so what
 * the person just did on the web is the newest write of that field even when a phone's clock runs ahead; the app's
 * per-field merge then keeps it everywhere. now is the sync clock's tick (server-corrected, never repeats).
 * Returns null when nothing would change. The result is for `set(ref, result, {merge: true})`, which merges `_ts`
 * key by key exactly as the phone's push does.
 */
export function stampedWrite(remote, fields, now) {
  const rts = (remote && remote[TS]) || {};
  const write = {};
  const ts = {};
  for (const [k, v] of Object.entries(fields)) {
    if (k === TS || k === 'id') continue;
    if (remote && k in remote && sameValue(remote[k], v)) continue;
    write[k] = v;
    ts[k] = stampAfter(now, Number(rts[k] ?? 0));
  }
  // A deleted document that gets an edit is revived by the app's merge (FieldMerge._revive); say so explicitly.
  if (remote && !isLive(remote) && !(DELETED in write) && Object.keys(write).length) {
    write[DELETED] = false;
    ts[DELETED] = Math.max(...Object.values(ts));
  }
  if (!Object.keys(write).length) return null;
  return { ...write, [TS]: ts };
}

function sameValue(a, b) {
  return JSON.stringify(a ?? null) === JSON.stringify(b ?? null);
}

// ------------------------------------------------------------------ deletes keep no content (privacy, 2026-12-02)
// A delete clears the document down to a tombstone (the shape in firebase/functions/lib/tombstones.js, which the
// nightly cleanup and the phones share): isDeleted true, `_ts`, `_m`, id, and every other field null, except the
// fields an app build needs to read the document at all (an empty title / name / key) and a few that are not content.

/** Per collection: fields kept as they are, and required fields given an empty value (tombstones.js SPECS). */
export const TOMBSTONE_SPECS = {
  recipes: { keep: ['photoRef'], blank: { title: '' } },
  pantry: { keep: [], blank: { name: '' } },
  plan: { keep: ['epochDay', 'kind'], blank: { title: '' } },
  grocery: { keep: [], blank: { key: '', name: '' } },
  mealWishes: { keep: [], blank: {} },
};
const TOMBSTONE_KEEP = [DELETED, TS, '_m', 'id'];

/** The tombstone spec for {path} = `users/{uid}/{segment}` or `families/{fid}/{segment}`, or null where a delete
 * stays a bare isDeleted (a group's shared recipe: the group owner's takedown may only touch isDeleted; the nightly
 * cleanup clears it on the server). */
export function tombstoneSpecFor(path) {
  const m = /^(users|families)\/[^/]+\/([A-Za-z]+)$/.exec(path || '');
  if (!m) return null;
  const ok = m[1] === 'users' ? ['recipes', 'pantry', 'plan', 'grocery'] : ['plan', 'grocery', 'pantry', 'mealWishes'];
  return ok.includes(m[2]) ? TOMBSTONE_SPECS[m[2]] : null;
}

/** The content a delete clears from [remote] (what an Undo puts back): every field but the kept ones. */
export function contentOf(remote, spec) {
  const out = {};
  for (const [k, v] of Object.entries(remote || {})) {
    if (TOMBSTONE_KEEP.includes(k) || (spec && spec.keep.includes(k))) continue;
    out[k] = v;
  }
  return out;
}

/**
 * The write that deletes [remote] (null = no document yet), for `set(ref, result, {merge: true})`: isDeleted true and
 * every content field cleared, ALL stamped with one stamp later than every stamp on the document. One stamp matters:
 * the app's merge revives a deleted document when any field is newer than the delete, so a cleared field must never
 * be stamped after isDeleted; and later than every stamp means the delete is the newest write (a phone whose clock
 * runs ahead can't revive it). Null when the document is already a clean tombstone.
 */
export function tombstoneWrite(remote, spec, now) {
  const rts = (remote && remote[TS]) || {};
  let at = now;
  for (const v of Object.values(rts)) {
    const n = Number(v);
    if (Number.isFinite(n) && n + 1 > at) at = n + 1;
  }
  const write = {};
  for (const [k, v] of Object.entries(contentOf(remote, spec))) {
    const want = spec && Object.prototype.hasOwnProperty.call(spec.blank, k) ? spec.blank[k] : null;
    if (v === want && remote && !isLive(remote)) continue;
    write[k] = want;
  }
  if (remote && !isLive(remote) && !Object.keys(write).length) return null;
  write[DELETED] = true;
  return { ...write, [TS]: Object.fromEntries(Object.keys(write).map((k) => [k, at])) };
}

/** Every field of a new plan entry (PlanEntry.toJson(encodeDefaults: true) minus id, plus isDeleted). */
export function newPlanFields({ epochDay, kind = 'RECIPE', title, recipeId = null, servings = null, note = null,
  makesExtra = false, course = null }) {
  if (!Number.isInteger(epochDay)) throw new Error('epochDay must be an integer');
  if (!['RECIPE', 'LEFTOVERS', 'NOTE'].includes(kind)) throw new Error('bad kind');
  if (course != null && !SLOTS.some((s) => s.wire === course)) throw new Error('bad course');
  return { epochDay, kind, title: String(title), recipeId, servings, note, makesExtra, course, [DELETED]: false };
}

// The grocery list's own logic (the merge key, the aisle, reading "2 lb chicken", a new line's fields) is the app's,
// in src/grocery_core.js (coquina-app packages/core through coquina-core.ref).

/** The slot a plan entry shows in: its own course, else the recipe's first course, else dinner (PlanCourses.slotOf). */
export function slotOf(entry, recipe) {
  if (entry.course && SLOTS.some((s) => s.wire === entry.course)) return entry.course;
  const courses = recipe?.courses || [];
  for (const s of SLOTS) if (courses.includes(s.course)) return s.wire;
  return 'DINNER';
}

/** Grocery item -> the list it shows on: its store, or '' for All. */
export function listOf(item) {
  return item.store ? String(item.store) : '';
}

/** Amount + unit text for a grocery or ingredient line. */
export function amountText(amount, unit, unitText) {
  if (!amount || amount.min == null) return '';
  const n = (x) => {
    const r = Math.round(x * 100) / 100;
    const whole = Math.trunc(r);
    const frac = r - whole;
    const fr = [[0.25, '¼'], [0.5, '½'], [0.75, '¾'], [1 / 3, '⅓'], [2 / 3, '⅔']].find(([v]) => Math.abs(frac - v) < 0.02);
    if (fr) return (whole ? whole : '') + fr[1];
    return String(r);
  };
  const a = amount.max != null && amount.max !== amount.min ? `${n(amount.min)}–${n(amount.max)}` : n(amount.min);
  const many = (amount.max ?? amount.min) > 1;
  const u = unitText || unitLabel(unit, many);
  return u ? `${a} ${u}` : a;
}

const UNIT_LABELS = { TSP: 'tsp', TBSP: 'tbsp', CUP: ['cup', 'cups'], FL_OZ: 'fl oz', PINT: ['pint', 'pints'],
  QUART: ['quart', 'quarts'], GALLON: ['gallon', 'gallons'], ML: 'ml', L: 'l', OZ: 'oz', LB: ['lb', 'lb'], G: 'g', KG: 'kg',
  INCH: ['inch', 'inches'], CM: 'cm' };

export function unitLabel(unit, many) {
  const l = UNIT_LABELS[unit];
  if (!l) return unit ? String(unit).toLowerCase() : '';
  return Array.isArray(l) ? l[many ? 1 : 0] : l;
}

/** Minutes -> "1 hr 15 min". */
export function minutesText(m) {
  if (m == null || m <= 0) return '';
  const h = Math.floor(m / 60);
  const r = m % 60;
  return h ? (r ? `${h} hr ${r} min` : `${h} hr`) : `${r} min`;
}

/**
 * The person's average time to make it, in whole minutes (at least 1), from the cooks the app timed (makeSecondsTotal
 * over makeTimedCount, written by the app's Cook mode), or null before the first timed cook. The app's MakeTime.
 */
export function averageMakeMinutes(r) {
  const total = Number(r.makeSecondsTotal) || 0;
  const count = Number(r.makeTimedCount) || 0;
  if (count <= 0 || total <= 0) return null;
  return Math.max(1, Math.round(total / count / 60));
}

/** Minutes typed in a box, whole and up to 12 hours, or null for blank or not a number (the app's MakeTime.parseMinutes). */
export function parseMakeMinutes(s) {
  const n = Number.parseInt(String(s ?? '').trim(), 10);
  return Number.isFinite(n) && n > 0 ? Math.min(720, n) : null;
}

/**
 * Todd (2026-12-06): "edit the part where it tells how long". The fields that set your time by hand (the app's
 * MakeTime.setAverage): the average becomes [minutes], kept with as many cooks behind it as before (at least one), so
 * later timed cooks blend in at the same weight. null clears it.
 */
export function makeAverageFields(r, minutes) {
  if (minutes == null || !(minutes > 0)) return { makeSecondsTotal: 0, makeTimedCount: 0 };
  const count = Math.max(1, Math.trunc(Number(r.makeTimedCount) || 0));
  return { makeSecondsTotal: Math.min(720, Math.round(minutes)) * 60 * count, makeTimedCount: count };
}

/** One more timed cook of [minutes] (after "I made this", the app's MakeTime.add). */
export function addMakeFields(r, minutes) {
  return {
    makeSecondsTotal: Math.max(0, Number(r.makeSecondsTotal) || 0) + Math.min(720, Math.round(minutes)) * 60,
    makeTimedCount: Math.max(0, Math.trunc(Number(r.makeTimedCount) || 0)) + 1,
  };
}

export function totalMinutes(r) {
  if (r.totalMinutes != null) return r.totalMinutes;
  if (r.prepMinutes == null && r.cookMinutes == null) return null;
  return (r.prepMinutes || 0) + (r.cookMinutes || 0);
}

/** The recipes planned between two epochDays (inclusive), in day and slot order, each once, with its days. */
export function cookbookRecipes(plan, recipes, fromDay, toDay) {
  const order = Object.fromEntries(SLOTS.map((s, i) => [s.wire, i]));
  const entries = plan
    .filter((e) => e.kind === 'RECIPE' && e.recipeId && e.epochDay >= fromDay && e.epochDay <= toDay)
    .filter((e) => recipes.has(e.recipeId))
    .sort((a, b) => a.epochDay - b.epochDay
      || order[slotOf(a, recipes.get(a.recipeId))] - order[slotOf(b, recipes.get(b.recipeId))]
      || a.title.localeCompare(b.title));
  const seen = new Map();
  for (const e of entries) {
    const r = recipes.get(e.recipeId);
    if (!seen.has(r.id)) seen.set(r.id, { recipe: r, days: [] });
    const slot = slotOf(e, r);
    const days = seen.get(r.id).days;
    if (!days.some((d) => d.epochDay === e.epochDay && d.slot === slot)) days.push({ epochDay: e.epochDay, slot });
  }
  return [...seen.values()];
}

/** A group's cookbook (Todd, 2026-12-01: groups make cookbooks too): every recipe in a shared box, or the ones with
 *  [tag] (case ignored), in title order, each as {recipe, days: []} like cookbookRecipes. */
export function boxCookbook(recipes, tag = '') {
  const want = String(tag || '').trim().toLowerCase();
  return [...recipes]
    .filter((r) => r && (!want || (Array.isArray(r.tags) ? r.tags : []).some((t) => String(t).trim().toLowerCase() === want)))
    .sort((a, b) => String(a.title || '').toLowerCase().localeCompare(String(b.title || '').toLowerCase()) || String(a.id).localeCompare(String(b.id)))
    .map((recipe) => ({ recipe, days: [] }));
}

/** The distinct tags in a shared box, as first written, A to Z (for "Only recipes tagged"). */
export function boxTags(recipes) {
  const by = new Map();
  for (const r of recipes) {
    for (const t of Array.isArray(r?.tags) ? r.tags : []) {
      const v = String(t).trim();
      if (v && !by.has(v.toLowerCase())) by.set(v.toLowerCase(), v);
    }
  }
  return [...by.values()].sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
}

/** A Friend Group's or Cooking Class's cookbook title when none is typed: "Life Together Cookbook". */
export function groupCookbookTitle(name) {
  const n = String(name || '').trim().replace(/\s+/g, ' ');
  if (!n) return 'Our Cookbook';
  return (/cookbook$/i.test(n) ? n : `${n} Cookbook`).slice(0, 60);
}

// ------------------------------------------------------------------ recipes written on the web

const UNIT_MAP = {
  tsp: 'TSP', teaspoon: 'TSP', teaspoons: 'TSP', t: 'TSP',
  tbsp: 'TBSP', tbs: 'TBSP', tablespoon: 'TBSP', tablespoons: 'TBSP', T: 'TBSP',
  cup: 'CUP', cups: 'CUP', c: 'CUP',
  'fl oz': 'FL_OZ', floz: 'FL_OZ', pint: 'PINT', pints: 'PINT', pt: 'PINT', quart: 'QUART', quarts: 'QUART', qt: 'QUART',
  gallon: 'GALLON', gallons: 'GALLON', gal: 'GALLON', ml: 'ML', milliliter: 'ML', milliliters: 'ML', l: 'L', liter: 'L',
  liters: 'L', litre: 'L', oz: 'OZ', ounce: 'OZ', ounces: 'OZ', lb: 'LB', lbs: 'LB', pound: 'LB', pounds: 'LB',
  g: 'G', gram: 'G', grams: 'G', kg: 'KG', kilogram: 'KG', kilograms: 'KG', inch: 'INCH', inches: 'INCH', cm: 'CM',
};
const VULGAR = { '½': 0.5, '¼': 0.25, '¾': 0.75, '⅓': 1 / 3, '⅔': 2 / 3, '⅛': 0.125, '⅜': 0.375, '⅝': 0.625, '⅞': 0.875 };

function num(s) {
  s = s.trim();
  const v = /^(\d+)?\s*([½¼¾⅓⅔⅛⅜⅝⅞])$/.exec(s);
  if (v) return (+v[1] || 0) + VULGAR[v[2]];
  const mixed = /^(\d+)\s+(\d+)\/(\d+)$/.exec(s);
  if (mixed) return +mixed[1] + mixed[2] / mixed[3];
  const frac = /^(\d+)\/(\d+)$/.exec(s);
  if (frac) return frac[1] / frac[2];
  return /^\d+(\.\d+)?$/.test(s) ? +s : NaN;
}

/** One ingredient line -> the app's Ingredient shape (every field, as encodeDefaults writes it). */
export function parseIngredient(raw, section = null) {
  const line = String(raw).trim().replace(/\s+/g, ' ');
  const Q = '(?:\\d+\\s+\\d+\\/\\d+|\\d+\\/\\d+|\\d*\\s*[½¼¾⅓⅔⅛⅜⅝⅞]|\\d+(?:\\.\\d+)?)';
  const m = new RegExp(`^(${Q})(?:\\s*(?:-|–|to)\\s*(${Q}))?\\s*(.*)$`).exec(line);
  let amount = null;
  let unit = null;
  let unitText = null;
  let rest = line;
  if (m && m[3] !== undefined) {
    const min = num(m[1]);
    const max = m[2] ? num(m[2]) : null;
    if (Number.isFinite(min) && min > 0) {
      amount = { min: Math.round(min * 1000) / 1000, max: Number.isFinite(max) ? Math.round(max * 1000) / 1000 : null };
      rest = m[3];
      const two = /^(fl\.?\s*oz)\.?\s+(.*)$/i.exec(rest);
      const one = /^([A-Za-z]+)\.?\s+(.*)$/.exec(rest);
      if (two) { unit = 'FL_OZ'; rest = two[2]; }
      else if (one && (UNIT_MAP[one[1]] || UNIT_MAP[one[1].toLowerCase()]) && !(one[1] === 'T' && false)) {
        unit = UNIT_MAP[one[1]] || UNIT_MAP[one[1].toLowerCase()];
        rest = one[2];
      } else if (one && /^(cans?|cloves?|pinch(es)?|dash(es)?|sticks?|slices?|bunch(es)?|heads?|packages?|pkg|jars?|bags?|sprigs?|handfuls?)$/i.test(one[1])) {
        unitText = one[1].toLowerCase();
        rest = one[2];
      }
    }
  }
  let note = null;
  const comma = rest.indexOf(',');
  let name = rest;
  if (comma > 0) { name = rest.slice(0, comma).trim(); note = rest.slice(comma + 1).trim() || null; }
  return { raw: line, amount, unit, unitText, name: name || line, note, section: section || null };
}

/** Text lines -> ingredients; a line ending in ':' (or "## x") starts a section. */
export function ingredientsFromText(text) {
  const out = [];
  let section = null;
  for (const l of String(text).split(/\r?\n/)) {
    const t = l.trim().replace(/^[-*•]\s*/, '');
    if (!t) continue;
    const head = /^(?:#+\s*)?(.+?):$/.exec(t) || /^#+\s*(.+)$/.exec(t);
    if (head && !/\d/.test(head[1].slice(0, 2))) { section = head[1].trim(); continue; }
    out.push(parseIngredient(t, section));
  }
  return out;
}

export function stepsFromText(text) {
  const out = [];
  let section = null;
  for (const l of String(text).split(/\r?\n/)) {
    const t = l.trim();
    if (!t) continue;
    const head = /^#+\s*(.+)$/.exec(t) || (/^(.{1,40}):$/.exec(t));
    if (head) { section = head[1].trim(); continue; }
    out.push({ text: t.replace(/^(\d+[.)]|step\s*\d+[:.)]?)\s*/i, ''), section, ingredientRefs: [], detail: null, highlights: [] });
  }
  return out;
}

/** Ingredients back to editable text, with section headings. */
export function ingredientsToText(list) {
  const lines = [];
  let section;
  for (const i of list || []) {
    if ((i.section || null) !== (section ?? null)) { section = i.section || null; if (section) lines.push(`${section}:`); }
    lines.push(i.raw || i.name || '');
  }
  return lines.join('\n');
}

export function stepsToText(list) {
  const lines = [];
  let section;
  for (const s of list || []) {
    if ((s.section || null) !== (section ?? null)) { section = s.section || null; if (section) lines.push(`## ${section}`); }
    lines.push(s.text || '');
  }
  return lines.join('\n');
}

/**
 * Edited ingredient text -> the ingredient list, keeping each unchanged line's original object (so amounts the app
 * parsed itself stay exactly as they were) and parsing only new or changed lines.
 */
export function mergeIngredients(oldList, text) {
  const pool = new Map();
  for (const i of oldList || []) {
    const k = `${i.section || ''}\u0000${(i.raw || '').trim()}`;
    if (!pool.has(k)) pool.set(k, []);
    pool.get(k).push(i);
  }
  return ingredientsFromText(text).map((n) => {
    const same = pool.get(`${n.section || ''}\u0000${n.raw}`);
    return same && same.length ? same.shift() : n;
  });
}

export function mergeSteps(oldList, text) {
  const pool = new Map();
  for (const s of oldList || []) {
    const k = `${s.section || ''}\u0000${(s.text || '').trim()}`;
    if (!pool.has(k)) pool.set(k, []);
    pool.get(k).push(s);
  }
  return stepsFromText(text).map((n) => {
    const same = pool.get(`${n.section || ''}\u0000${n.text}`);
    return same && same.length ? same.shift() : n;
  });
}

/** Every field of a new recipe (Recipe.toJson(encodeDefaults: true) minus id; easeRating only when set). */
export function newRecipeFields(src, now) {
  const title = String(src.title || '').trim().slice(0, 200);
  if (!title) throw new Error('title');
  const int = (v) => (Number.isInteger(v) && v > 0 ? v : null);
  return {
    title, description: String(src.description || ''), photo: src.photo || null, photoRef: null,
    prepMinutes: int(src.prepMinutes), cookMinutes: int(src.cookMinutes), totalMinutes: int(src.totalMinutes),
    servings: int(src.servings), yieldText: src.yieldText || null, sourceUrl: src.sourceUrl || null,
    sourceName: src.sourceName || null, ingredients: src.ingredients || [], steps: src.steps || [], simplifiedSteps: null,
    tags: src.tags || [], courses: (src.courses || []).filter((c) => ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].includes(c)),
    favorite: false, rating: null, notes: String(src.notes || ''), boxId: 'my-box', cookedCount: 0,
    createdAt: now, updatedAt: now, [DELETED]: false,
  };
}

/** Scales an amount for a different number of servings. */
export function scaleAmount(amount, factor) {
  if (!amount || amount.min == null || factor === 1) return amount;
  return { min: amount.min * factor, max: amount.max != null ? amount.max * factor : null };
}

// ------------------------------------------------------------------ family (shared plan, meal wishes)

/**
 * The recipe snapshot shared with a family (families/{fid}/recipes/{recipeId}, keyed by the sharer's box id; plan
 * entries and meal wishes point at it by recipeId), so every member can open and cook it though boxes are personal: {title, ingredients: [line], steps: [text],
 * photoUrl?, servings?, sourceUrl?, prepMinutes?, cookMinutes?, totalMinutes?} (absent rather than null).
 */
export function recipeSnapshot(r, photoUrl = null) {
  const s = {
    title: String(r.title || 'Untitled'),
    ingredients: (r.ingredients || []).map((i) => i.raw || i.name || '').filter(Boolean),
    steps: (r.steps || []).map((x) => x.text || '').filter(Boolean),
  };
  const url = photoUrl || (typeof r.photo === 'string' && /^https:\/\//i.test(r.photo) ? r.photo : null);
  if (url && /^https:\/\//i.test(url)) s.photoUrl = url;
  for (const k of ['servings', 'prepMinutes', 'cookMinutes', 'totalMinutes']) if (Number.isInteger(r[k]) && r[k] > 0) s[k] = r[k];
  if (r.sourceUrl) s.sourceUrl = r.sourceUrl;
  s.copy = snapshotCopy(r);
  return s;
}

// The whole recipe in a family snapshot (Todd, 2026-12-02: a copy carries "flags and everything as-is"; twin of the
// app's FamilyRecipes.copyOf / whole): one JSON text {at, fields, tidy?}, every recipe field but anyone's own marks,
// and its Tidy up flags, so the app's Save a copy keeps the recipe exactly. One string, so a merge write by an app that
// doesn't know it can't leave half of an old one behind; it counts only while `at` is the snapshot's sharedAt
// (firebase.js shareRecipe sets both), so a later share without it (an older app) makes it stale.
const NOT_IN_COPY = ['id', '_ts', '_m', 'isDeleted', 'photoRef', 'favorite', 'rating', 'easeRating', 'cookedCount',
  'makeSecondsTotal', 'makeTimedCount', 'boxId', 'notes', 'tidy', 'snapshot'];
const TIDY_KEYS = ['cleanup', 'organize', 'simplify', 'simplify_aggressive', 'simplify_further'];

export function snapshotCopy(r, at = 0) {
  const fields = {};
  for (const [k, v] of Object.entries(r || {})) if (!NOT_IN_COPY.includes(k) && !k.startsWith('_') && v !== undefined) fields[k] = v;
  if (typeof fields.photo === 'string' && !/^https?:\/\//.test(fields.photo)) fields.photo = null;
  const out = { at, fields };
  const t = r && r.tidy && typeof r.tidy === 'object' ? r.tidy : null;
  const tidy = t ? Object.fromEntries(TIDY_KEYS.filter((k) => Number.isFinite(t[k]) && t[k] > 0).map((k) => [k, Math.trunc(t[k])])) : {};
  if (Object.keys(tidy).length) out.tidy = tidy;
  return JSON.stringify(out);
}

/** The copy text stamped with the snapshot's sharedAt (null when it isn't one). */
export function withCopyAt(text, at) {
  try {
    const c = JSON.parse(text);
    return c && typeof c === 'object' ? JSON.stringify({ ...c, at }) : null;
  } catch {
    return null;
  }
}

/** A snapshot's whole copy {fields, tidy}, when it has a current one; else null. */
export function snapshotWhole(snap) {
  if (!snap || typeof snap.copy !== 'string') return null;
  try {
    const c = JSON.parse(snap.copy);
    if (!c || c.at !== snap.sharedAt || !c.fields || typeof c.fields !== 'object' || Array.isArray(c.fields)) return null;
    return { fields: c.fields, tidy: c.tidy && typeof c.tidy === 'object' ? c.tidy : null };
  } catch {
    return null;
  }
}

/** A snapshot back into a recipe-shaped object the screens can show (read-only; id = the original recipe id). */
export function recipeFromSnapshot(snap, id = null) {
  if (!snap || typeof snap !== 'object') return null;
  // The whole recipe when the snapshot carries a current copy (2026-12-02), as the app shows it.
  const whole = snapshotWhole(snap);
  if (whole && typeof whole.fields.title === 'string' && whole.fields.title.trim()) {
    const f = whole.fields;
    return {
      description: '', photo: null, servings: null, prepMinutes: null, cookMinutes: null, totalMinutes: null, sourceUrl: null,
      ingredients: [], steps: [], courses: [], tags: [], ...f, id, snapshot: true, notes: '',
      ...(whole.tidy ? { tidy: whole.tidy } : {}),
    };
  }
  return {
    id, snapshot: true, title: snap.title || 'Untitled', description: '', photo: snap.photoUrl || null,
    servings: snap.servings ?? null, prepMinutes: snap.prepMinutes ?? null, cookMinutes: snap.cookMinutes ?? null,
    totalMinutes: snap.totalMinutes ?? null, sourceUrl: snap.sourceUrl || null,
    ingredients: (snap.ingredients || []).map((t) => parseIngredient(String(t))),
    steps: (snap.steps || []).map((t) => ({ text: String(t), section: null })), courses: [], tags: [], notes: '',
  };
}

/** Every field of a new meal wish (families/{fid}/mealWishes). */
export function newWishFields({ recipeId, title, uid, name, now }) {
  return {
    recipeId: recipeId || null, title: String(title || 'Untitled'), wishedBy: uid, wishedByName: name || 'Someone',
    wishedAt: now, plannedFor: null, planEntryId: null, [DELETED]: false,
  };
}

/** Text for an invite code typed any way ("abcd 2345", "ABCD-2345") -> "ABCD2345", or null. */
export function normalizeInviteCode(s) {
  const c = String(s || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  return /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{8}$/.test(c) ? c : null;
}

/** The code box as the person types (Todd 2026-12-01, same as the app's formatCodeInput): capitals, the hyphen put in
 *  after four characters, at most 8 characters. A pasted link is left alone. */
export function formatCodeInput(s) {
  const t = String(s || '');
  if (/[/:.]/.test(t)) return t;
  const raw = t.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);
  return raw.length > 4 ? `${raw.slice(0, 4)}-${raw.slice(4)}` : raw;
}

// ------------------------------------------------------------------ in-app invites (2026-12-01)

/** Same test as the server's inviteByEmail (functions/invites.js). */
export function looksLikeEmail(s) {
  const e = String(s || '').trim();
  return e.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e);
}

/** What the page says after an invite by email, whether or not that person has an account (the server never says). */
export const emailInviteSent = (email) =>
  `If ${email} uses Coquina, they'll see your invite in the app. To be sure it reaches them, send the link too.`;

/**
 * People you could invite from inside Coquina: members of [groups] (groups/{g} docs) and of [family] (a families doc),
 * minus [exclude] (already in) and [me]. [{uid, name}], by name.
 */
export function invitablePeople(groups, family, exclude, me) {
  const people = new Map();
  const addFrom = (members) => {
    for (const [id, m] of Object.entries(members || {})) if (!people.has(id)) people.set(id, (m && m.name) || 'Member');
  };
  for (const g of groups || []) addFrom(g.members);
  if (family) addFrom(family.members);
  for (const id of [...people.keys()]) if (id === me || (exclude || []).includes(id)) people.delete(id);
  return [...people].map(([uid, name]) => ({ uid, name })).sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
}

// ------------------------------------------------------------------ meal trains (groups/{g}/mealTrains, app 1.0.33)

/** Bit 0 = Monday .. bit 6 = Sunday (MealTrainLogic.maskBit). weekdayOf gives 0 = Sunday. */
export function maskBitOfDay(day) {
  const wd = weekdayOf(day); // 0 Sun .. 6 Sat
  return 1 << ((wd + 6) % 7);
}

/** The days a train needs meals: every day in range on a weekday in the mask (at most 120). */
export function trainDays(startDay, endDay, mask) {
  const out = [];
  for (let d = startDay; d <= endDay && out.length < 120; d++) if (mask & maskBitOfDay(d)) out.push(d);
  return out;
}

/** Every field of a new train doc (MealTrainRepository._enqueueTrain's public half). */
export function newTrainFields({ groupId, organizerUid, recipientName, householdSize = null, allergies = null, startEpochDay,
  endEpochDay, daysNeededMask = 127, takeoutOk = true, now }) {
  return {
    groupId, organizerUid, recipientName: String(recipientName).trim(), householdSize, allergies: allergies || null,
    startEpochDay, endEpochDay, daysNeededMask, takeoutOk, createdAt: now, updatedAt: now, [DELETED]: false,
  };
}

/** A new, open sign-up day (id `${trainId}-${epochDay}`, as the app makes them). */
export function newSlotFields(trainId, epochDay, now) {
  return {
    trainId, epochDay, volunteerUid: null, volunteerName: null, dishTitle: null, recipeId: null, takeout: false,
    note: null, updatedAt: now, [DELETED]: false,
  };
}

export const slotId = (trainId, epochDay) => `${trainId}-${epochDay}`;

/** Security review (1.0.38): a recipe's source as a web link (http or https with a host), or null for anything else. */
export function webLink(url) {
  if (typeof url !== 'string' || !url.trim()) return null;
  try {
    const u = new URL(url.trim());
    return (u.protocol === 'http:' || u.protocol === 'https:') && u.hostname ? u : null;
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------- advanced features (Todd, 2026-11-30)
// The website's Account page shows the same "actions left" as the app's Settings > Your actions, from the same
// server call (getQuota), and the Advanced features switches, which now follow the account:
// users/{uid}/settings/advanced {enabled, off, updatedAt}. The app (coquina-app) reads and writes the same doc.

/** The features that switch off one by one: the app's ADVANCED_FEATURES (packages/core/src/cloud/advancedFeature.ts). */
export const ADVANCED_FEATURES = [
  { name: 'cleanUp', label: 'Tidy up: fix the text', note: 'Fixes spelling, capitals and messy lines.' },
  { name: 'organize', label: 'Tidy up: courses and tags', note: 'Suggests courses, tags and cuisine.' },
  { name: 'simplify', label: 'Make it simpler', note: 'Fewer, shorter steps on a recipe.' },
  { name: 'adapt', label: 'Adapt to my preferences', note: 'Swaps ingredients for what you eat, as a new copy.' },
  { name: 'snap', label: 'Read a photo', note: 'Reads a handwritten card or a cookbook page from a photo.' },
  { name: 'voice', label: 'Natural reading voice', note: "Cook mode reads in a natural voice instead of the phone's." },
];

/** "cleanUp,snap" -> Set (unknown names ignored), as AdvancedFeatures.parse. */
export function parseAdvancedOff(stored) {
  const out = new Set();
  for (const n of String(stored || '').split(',')) {
    const f = ADVANCED_FEATURES.find((x) => x.name === n.trim());
    if (f) out.add(f.name);
  }
  return out;
}

/** Set -> "cleanUp,snap" in declaration order, as AdvancedFeatures.encode. */
export function encodeAdvancedOff(off) {
  return ADVANCED_FEATURES.filter((f) => off.has(f.name)).map((f) => f.name).join(',');
}

/** The account's switches from users/{uid}/settings/advanced (missing = everything on, the app's default). */
export function advancedSettings(doc) {
  return { enabled: !(doc && doc.enabled === false), off: parseAdvancedOff(doc && doc.off) };
}

/**
 * The app's balanceLine (apps/mobile/src/ui/screens/PacksScreen.tsx) for a getQuota answer: [quota] null while
 * checking, [failed] true when the call failed.
 */
export function actionsLine(quota, failed = false) {
  if (failed) return "Couldn't check just now";
  if (!quota) return 'Checking…';
  // Never "unlimited" (AI economics review, 2026-12-02): the app's PackWords.family. 2026-12-03: a family account that
  // bought a pack (App Review's sandbox purchase on the reviewer account) sees those actions kept (PackWords.familyBought).
  if (quota.plus === true && String(quota.source || '').toLowerCase() === 'family') {
    const bought = Math.max(0, (Number(quota.balance) || 0) - Math.max(0, Number(quota.starterBalance) || 0));
    if (bought <= 0) return 'Covered by your family';
    return `Covered by your family · ${bought.toLocaleString('en-US')} ${bought === 1 ? 'bought action' : 'bought actions'} saved for later`;
  }
  if (quota.balance == null) return 'Not on sale yet';
  const n = Math.max(0, Number(quota.balance) || 0);
  return n === 1 ? '1 action left' : `${n} actions left`;
}

// ---------------------------------------------------------------- one-time starter actions (2026-12-02)
// AI economics review (Todd: "your recommendations"): every person gets STARTER_ACTIONS free actions once, after a
// verified sign-in (server functions/lib/starter.js). Mirrors the app's core billing/packs.ts STARTER_ACTIONS and
// StarterWords word for word; switch to the core's once web/coquina-core.ref includes them.

/** Only for words shown before the server has answered; getQuota's starterBalance is what counts. */
export const STARTER_ACTIONS = 10;
export const STARTER_OFFER = `Every person gets ${STARTER_ACTIONS} free actions to try, once, after signing in.`;
const STARTER_FEATURES = [
  // Simplify #10 (2026-12-07, as the app): fewer names.
  [['tidy', 'tidybatch', 'organize', 'filecollections'], 'Tidy up'], [['simplify', 'standardize'], 'Make it simpler'],
  [['compare'], 'Compare'], [['adapt'], 'Adapt'], [['scan'], 'Read a photo'],
];
const andList = (xs) => (xs.length <= 1 ? (xs[0] ?? '') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`);

/** The feature names getQuota's starterKinds cover, in the app's order. */
export function starterFeatures(kinds) {
  const ks = Array.isArray(kinds) ? kinds : [];
  return STARTER_FEATURES.filter(([k]) => k.some((x) => ks.includes(x))).map(([, label]) => label);
}

/** Under "Your actions": which are free starter actions and what they cover (the app's StarterWords.line); null if none. */
export function starterLine(quota) {
  const n = Math.max(0, Math.floor(Number(quota && quota.starterBalance) || 0));
  if (!quota || n <= 0) return null;
  // This month's free allowance for everyone is used up: they rest until getQuota's date, nothing is lost.
  if (typeof quota.starterPausedUntil === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(quota.starterPausedUntil)) {
    const [, m, d] = quota.starterPausedUntil.split('-').map(Number);
    const when = `${['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
      'November', 'December'][m - 1]} ${d}`;
    return `${n === 1 ? 'Your free action is' : `Your ${n} free actions are`} resting until ${when}: this month's free allowance is used up. They don't expire.`;
  }
  const what = starterFeatures(quota.starterKinds);
  const all = (Number(quota.balance) || 0) <= n;
  const head = all ? (n === 1 ? 'This is a free action to try' : 'These are free actions to try')
    : `Of these, ${n === 1 ? '1 is a free action to try' : `${n} are free actions to try`}`;
  return what.length ? `${head}, for ${andList(what)}. Other features need a pack.` : `${head}.`;
}

// ---------------------------------------------------------------- family sync window (2026-12-02)
// AI economics review (Todd: "your recommendations"): a family syncs for FAMILY_SYNC_MONTHS after the family's last pack
// purchase, by anyone in it (server functions/lib/familySync.js writes families/{fid}.syncUntil next to entitled). The
// app's core family.ts FAMILY_SYNC / FamilySyncStatus says the same words; switch to it once web/coquina-core.ref has it.
export const FAMILY_SYNC_MONTHS = 12;
export const FAMILY_SYNC_REMIND_DAYS = 30;
const MONTH_NAMES = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December'];
const DAY_MS = 24 * 60 * 60 * 1000;

/** families/{fid}.syncUntil as epoch ms (a Firestore Timestamp, {seconds}, or a number), or null. */
export function syncUntilMs(family) {
  const v = family && family.syncUntil;
  if (v == null) return null;
  if (typeof v === 'number') return v;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v.seconds === 'number') return v.seconds * 1000;
  return null;
}

/** "March 3, 2028" (UTC, the day the server's date falls on). */
export function syncDate(ms) {
  const d = new Date(ms);
  return `${MONTH_NAMES[d.getUTCMonth()]} ${d.getUTCDate()}, ${d.getUTCFullYear()}`;
}

/** Does the family share its plan and list now: entitled, and its window (if it has one) not over. */
export function familySyncsNow(family, nowMs = Date.now()) {
  if (!family || family.entitled !== true) return false;
  const until = syncUntilMs(family);
  return until == null || until > nowMs;
}

/**
 * The family screen's sync line: {kind, text}. kind: 'none' (no end date: say nothing new), 'on', 'remind' (within
 * FAMILY_SYNC_REMIND_DAYS), 'paused' (the window is over) or 'never' (nobody has bought a pack yet).
 */
export function familySyncNote(family, nowMs = Date.now()) {
  const until = syncUntilMs(family);
  if (familySyncsNow(family, nowMs)) {
    if (until == null) return { kind: 'none', text: null };
    if (until - nowMs <= FAMILY_SYNC_REMIND_DAYS * DAY_MS) {
      return { kind: 'remind', text: `Family sync pauses on ${syncDate(until)}. Nothing will be deleted. Any pack purchase by anyone in the family keeps it on for another ${FAMILY_SYNC_MONTHS} months.` };
    }
    return { kind: 'on', text: `Sync on until ${syncDate(until)}. Any pack purchase by anyone in the family extends it.` };
  }
  if (until != null) {
    return { kind: 'paused', text: `Family sync paused on ${syncDate(until)}. Nothing was deleted: the family's plan and list are kept, and everyone has their own meanwhile. Any pack purchase by anyone in the family turns it back on.` };
  }
  return { kind: 'never', text: `Your family shares one plan and one grocery list for ${FAMILY_SYNC_MONTHS} months after anyone in it buys a feature pack. Until then, everyone keeps their own.` };
}

const joinedMs = (m) => {
  const j = m && m.joinedAt;
  if (j == null) return Number.MAX_SAFE_INTEGER;
  if (typeof j === 'number') return j;
  if (typeof j.toMillis === 'function') return j.toMillis();
  if (typeof j.seconds === 'number') return j.seconds * 1000;
  return Number.MAX_SAFE_INTEGER;
};

/** The family's owner (server families.js familyOwner): ownerUid, else the creator, else who joined first. */
export function familyOwner(family) {
  const members = (family && family.members) || {};
  const uids = Object.keys(members);
  if (uids.length === 0) return null;
  for (const k of ['ownerUid', 'createdBy']) {
    const v = family[k];
    if (typeof v === 'string' && uids.includes(v)) return v;
  }
  return uids.sort((a, b) => joinedMs(members[a]) - joinedMs(members[b]) || (a < b ? -1 : a > b ? 1 : 0))[0];
}

/** Has the owner of [family] switched advanced features off for [uid]? */
export function ownerTurnedOff(family, uid) {
  const list = family && Array.isArray(family.advancedOffUids) ? family.advancedOffUids : [];
  return !!uid && list.includes(uid) && Object.prototype.hasOwnProperty.call(family.members || {}, uid)
    && familyOwner(family) !== uid;
}
