// The Pantry page's logic is the phone app's own (coquina-app packages/core/src/pantry, resolved by build.mjs like
// Import a file): grouping and search, the herb and spice starter, and "You can make". Loaded as its own chunk the first
// time the Pantry page opens.
import { pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS, missingLine, proposedCategoryMoves, FixCategoriesWords } from '@coquina/core-src/pantry/pantryScreen';
import { SpiceStarter, rackExtras } from '@coquina/core-src/pantry/logic';
import { WhatCanIMake } from '@coquina/core-src/pantry/whatCanIMake';
import { pantryItem, topFraction, levelOfFraction } from '@coquina/core-src/model/models';

export { pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS, missingLine, proposedCategoryMoves, FixCategoriesWords, SpiceStarter, rackExtras, WhatCanIMake, topFraction, levelOfFraction };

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
  const p = pantryItem(d.id, String(d.name || ''), {
    category: d.category || 'OTHER', level: d.level || 'FULL', note: d.note ?? null,
    usesSinceRestock: Number.isInteger(d.usesSinceRestock) ? d.usesSinceRestock : 0,
    updatedAt: Number(d.updatedAt) || 0,
    fraction: typeof d.fraction === 'number' ? d.fraction : undefined,
  });
  if (typeof d.count !== 'number') return { ...p, count: null };
  const count = reconcileCount(d.count, p.level);
  const level = levelOfCount(count);
  return { ...p, count, level, fraction: topFraction(level) };
}

/** Every field of a new pantry doc: the app's sync form (PantryItem.toJson(encodeDefaults: true)) minus id, plus
 *  isDeleted. Written out here rather than through pantryItemToJson, whose fraction is a KDouble wrapper for exact
 *  kotlinx text, not a plain number Firestore can store. */
export function newPantryFields(p) {
  return {
    name: p.name, category: p.category, level: p.level, note: p.note, usesSinceRestock: p.usesSinceRestock,
    updatedAt: p.updatedAt, fraction: p.fraction, isDeleted: false,
  };
}

/** A new pantry item from the Add form (category guessed the app's way when none is picked), with that many bars. */
export function makePantryItem(id, name, category, bars, now) {
  const clean = String(name || '').trim();
  if (!clean) return null;
  const fraction = barsFraction(bars);
  return pantryItem(id, clean, { category: category || SpiceStarter.categoryOf(clean), level: levelOfFraction(fraction), fraction, updatedAt: now });
}
