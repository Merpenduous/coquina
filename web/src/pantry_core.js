// The Pantry page's logic is the phone app's own (coquina-app packages/core/src/pantry, resolved by build.mjs like
// Import a file): grouping and search, the herb and spice starter, and WhatCanIMake for the recipe box's "Have
// everything" filter (the Pantry page's own "You can make" panel went, Todd 2026-12-01). Loaded as its own chunk the
// first time the Pantry page opens.
import { SpiceStarter, rackExtras } from '@coquina/core-src/pantry/logic';
import { WhatCanIMake } from '@coquina/core-src/pantry/whatCanIMake';
import { pantryItem, topFraction, levelOfFraction } from '@coquina/core-src/model/models';
import { PantryPackage } from '@coquina/core-src/pantry/package';
// Clean up pantry (Todd 2026-12-02: "can you clean up my pantry and split out brand into the field"): the app's plan,
// preview words and writes, so the website splits names, moves shelves and merges exactly as the phone does. The brand
// list is the app's (brand.ts KNOWN_BRANDS). It replaced Fix categories, as in the app.
import { planPantryCleanUp, pantryCleanUpWrites, pantryCleanUpCount, pantryCleanUpEditKey, pantryCleanUpMergeKey, PantryCleanUpWords } from '@coquina/core-src/pantry/pantryCleanUp';
import { pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS } from '@coquina/core-src/pantry/pantryScreen';
import { reconcileContainers, textField } from './pantry_containers.js';

export * from './pantry_containers.js';
export * from './pantry_cleanup.js';
export * from './pantry_move.js';
export { PantryPackage, pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS, SpiceStarter, rackExtras, WhatCanIMake, topFraction, levelOfFraction };
export { planPantryCleanUp, pantryCleanUpWrites, pantryCleanUpCount, pantryCleanUpEditKey, pantryCleanUpMergeKey, PantryCleanUpWords };

// The five-bar gauge, the same as the app's (coquina-app models.ts pantryBars / barsFraction and pantryScreen.ts
// PANTRY_AMOUNTS). Written out here because coquina-core.ref predates them; use the core's once the ref moves past.
// Bars come from the amount left (fraction); level stays FULL / HALF / LOW / OUT for older phones. Old values read
// proportionally: Full 1.0 = 5, Half 0.66 = 3, Low 0.33 = 2, Out = 0. Setting bars stores fifths (5-4 Full, 3-2 Half,
// 1 Low, 0 Out).
export const PANTRY_BARS = 5;
const clamp3 = (v) => (Number.isFinite(v) ? Math.round(Math.min(1, Math.max(0, v)) * 1000) / 1000 : 1);

/** Bars lit: 0 only when out, otherwise at least 1. A fraction outside its level's bucket loses to the level. */
export function pantryBars(p) {
  if (p.level === 'OUT') return 0;
  const f = clamp3(p.fraction);
  const amount = levelOfFraction(f) === p.level ? f : topFraction(p.level);
  return Math.min(PANTRY_BARS, Math.max(1, Math.round(amount * PANTRY_BARS)));
}

/** The amount a number of bars stands for: 5 = 1.0, 4 = 0.8 ... 0 = 0.0. */
export const barsFraction = (bars) => clamp3(Math.min(PANTRY_BARS, Math.max(0, Math.round(bars))) / PANTRY_BARS);

/** The amounts the Add form offers, fullest first (bars, label). */
export const PANTRY_AMOUNTS = [[5, 'Full'], [4, 'Mostly full'], [3, 'Half'], [2, 'Under half'], [1, 'Low'], [0, 'Out']];
export const pantryAmountLabel = (bars) => PANTRY_AMOUNTS.find(([b]) => b === bars)?.[1] ?? `${bars} of ${PANTRY_BARS}`;

// Counted items (cans, boxes, bottles), the same as the app's (coquina-app models.ts withCount / levelOfCount and
// draw.ts reconciled): an optional `count`; level and fraction follow it (0 Out, 1 Low, 2 or more Full); when an older
// phone changed the level without the count, the level wins (Out 0, Low or Half 1, Full at least 2).
export const MAX_COUNT = 999;
export const levelOfCount = (n) => (n <= 0 ? 'OUT' : n === 1 ? 'LOW' : 'FULL');
const clampCount = (n) => (Number.isFinite(n) ? Math.min(MAX_COUNT, Math.max(0, Math.round(n))) : 0);

/** The fields that set a counted item to n (count, level, fraction). */
export function countFields(n) {
  const count = clampCount(n);
  const level = levelOfCount(count);
  return { count, level, fraction: topFraction(level) };
}

function reconcileCount(count, level) {
  let n = clampCount(count);
  if (levelOfCount(n) !== level) n = level === 'OUT' ? 0 : level === 'FULL' ? Math.max(2, n) : 1;
  return n;
}

/** A synced pantry doc as the app's PantryItem (missing fields take the app's defaults), with its count (null = bars). */
export function asPantryItem(d) {
  // brand and quantity (2026-12-01) are read here: the pinned core's pantryItem doesn't know them yet.
  const extra = { brand: textField(d.brand), quantity: textField(d.quantity) };
  const p0 = pantryItem(d.id, String(d.name || ''), {
    category: d.category || 'OTHER', level: d.level || 'FULL', note: d.note ?? null,
    usesSinceRestock: Number.isInteger(d.usesSinceRestock) ? d.usesSinceRestock : 0,
    updatedAt: Number(d.updatedAt) || 0,
    fraction: typeof d.fraction === 'number' ? d.fraction : undefined,
  });
  const p = { ...p0, ...extra };
  if (typeof d.count !== 'number') {
    // As the app's reconciled(): a fraction outside its level's bucket loses to the level (as pantryBars reads it), then
    // any containers follow (an older phone's change goes into them).
    const f = clamp3(p.fraction);
    const fraction = levelOfFraction(f) === p.level ? f : topFraction(p.level);
    const containers = containersOf(d.containers);
    return containers ? reconcileContainers({ ...p, count: null, containers, fraction }) : { ...p, count: null, containers: null, fraction };
  }
  const count = reconcileCount(d.count, p.level);
  const level = levelOfCount(count);
  return { ...p, count, level, fraction: topFraction(level), containers: null };
}

/** The synced `containers` (2026-12-01), read leniently: anything but a list of numbers is one container (null). */
function containersOf(v) {
  return Array.isArray(v) && v.length > 0 && v.every((x) => typeof x === 'number' && Number.isFinite(x)) ? v : null;
}

/** Every field of a new pantry doc: the app's sync form (PantryItem.toJson(encodeDefaults: true)) minus id, plus
 *  isDeleted. Written out here rather than through pantryItemToJson, whose fraction is a KDouble wrapper for exact
 *  kotlinx text, not a plain number Firestore can store. */
export function newPantryFields(p) {
  const f = {
    name: p.name, category: p.category, level: p.level, note: p.note, usesSinceRestock: p.usesSinceRestock,
    updatedAt: p.updatedAt, fraction: p.fraction, isDeleted: false,
  };
  // Written only when set, as the phone's pantryItemToJson (2026-12-01).
  if (p.brand) f.brand = p.brand;
  if (p.quantity) f.quantity = p.quantity;
  return f;
}

/** A new pantry item from the Add form (category guessed the app's way when none is picked), with that many bars. */
export function makePantryItem(id, name, category, bars, now) {
  const clean = String(name || '').trim();
  if (!clean) return null;
  const fraction = barsFraction(bars);
  return pantryItem(id, clean, { category: category || SpiceStarter.categoryOf(clean), level: levelOfFraction(fraction), fraction, updatedAt: now });
}

/** "Count it": one each for several containers, one if there is any, none if it is out. */
export const countedFields = (p) => countFields(p.level === 'OUT' ? 0 : (p.containers?.length ?? 0) > 1 ? p.containers.length : 1);

// ------------------------------------------------------------------------------------------------ Add to the pantry
// The app's Add dialog (PantryScreens.tsx PantryItemDialog, Todd 2026-12-01: "have a field for quantity and another for
// note"): Brand, Size and Note boxes, the size read by PantryPackage.typed, and a name already in the pantry (the app's
// pantryDuplicateOf: Egg and Eggs are the same thing) warns with "Add anyway" instead of being refused. And the
// "Probably low: ... Add to list?" card (PantryDraw.probablyLow through pantryView). Imported here, at the end, so this
// file's import block stays as it was.
import { editedPantryItem, pantryCategoryLabel } from '@coquina/core-src/pantry/pantryScreen';
import { pantryDuplicateOf } from '@coquina/core-src/grocery/groceryList';

export const PANTRY_ADD_WORDS = {
  title: 'Add to the pantry',
  brand: 'Brand (optional)',
  brandHint: "like Lawry's",
  size: 'Size (optional)',
  sizeHint: 'like 500 g',
  sizeNote: 'Cooking takes what each recipe uses from it.',
  sizeBad: 'Like 500 g, 1 l or 16 oz',
  note: 'Note (optional)',
  add: 'Add',
  addAnyway: 'Add anyway',
};

/** The category a new item gets: the one picked, else the app's guess (the website's "Pick for me"). */
export const addCategory = (name, picked) => picked || SpiceStarter.categoryOf(String(name || '').trim());

/** The Size box: true when something is typed that isn't a size (the app turns the box red and won't add). */
export const sizeBad = (text) => String(text || '').trim() !== '' && PantryPackage.typed(String(text)) === null;

/** "You already have Eggs in Fridge." for a name the pantry already has (any of [items], core PantryItems), else null. */
export function addDuplicateLine(items, name, category) {
  const dup = pantryDuplicateOf(items, String(name || ''), category);
  return dup === null ? null : `You already have ${dup.name} in ${pantryCategoryLabel(dup.category)}.`;
}

/**
 * The new item from the Add dialog, as the app saves it (newPantryItem, then editedPantryItem with the brand, size and
 * note): null when the name is blank or the size can't be read.
 */
export function addedPantryItem(id, { name, category, bars, size = '', brand = '', note = '' }, now) {
  if (sizeBad(size)) return null;
  const fresh = makePantryItem(id, name, category || null, bars, now);
  if (fresh === null) return null;
  const pack = String(size || '').trim() === '' ? null : PantryPackage.typed(String(size));
  return editedPantryItem(fresh, fresh.name, fresh.category, pack, String(brand || ''), String(note || '')) ?? fresh;
}

/**
 * A pasted list in the Add dialog's name box (bug hunt p4, 2026-12-03; the app's newPantryItems): one item per line,
 * each on the shelf its own name says unless a category was picked, at the amount chosen. Brand, size and note are for
 * one item, so they aren't used. Lines already in the pantry (have, core PantryItems; the app's duplicate rule) are
 * left out and counted.
 */
export function addedPantryItems(makeId, lines, { category, bars }, now, have) {
  const items = [];
  let already = 0;
  const seen = new Set();
  for (const line of lines) {
    const c = addCategory(line, category || null);
    const key = String(line).toLowerCase();
    if (seen.has(key) || pantryDuplicateOf(have, line, c) !== null) { already++; continue; }
    seen.add(key);
    const it = makePantryItem(makeId(), line, c, bars, now);
    if (it) items.push(it);
  }
  return { items, already };
}

/** After a pasted list: "Added 2 to the pantry. 1 was already there." (the app's words). */
export const addedManyLine = (n, already) =>
  `Added ${n} to the pantry${already > 0 ? `. ${already} ${already === 1 ? 'was' : 'were'} already there` : ''}.`;

/** Under the name while it holds a pasted list (the app's words). */
export const pastedHint = (n, first) =>
  `${n} items, one per line: ${first}. Each goes on its own shelf unless you pick one; brand, size and note are left out.`;

/** The Probably low card's line: "cumin, flour. Add to list?" (the app lower-cases the names). */
export const probablyLowLine = (low) => `${low.map((it) => it.name.toLowerCase()).join(', ')}. Add to list?`;
