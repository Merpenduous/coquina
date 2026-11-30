// The Pantry page's logic is the phone app's own (coquina-app packages/core/src/pantry, resolved by build.mjs like
// Import a file): grouping and search, the herb and spice starter, and "You can make". Loaded as its own chunk the first
// time the Pantry page opens.
import { pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS, missingLine } from '@coquina/core-src/pantry/pantryScreen';
import { SpiceStarter, rackExtras } from '@coquina/core-src/pantry/logic';
import { WhatCanIMake } from '@coquina/core-src/pantry/whatCanIMake';
import { pantryItem, topFraction } from '@coquina/core-src/model/models';

export { pantryView, PANTRY_CATEGORY_LABELS, PANTRY_LEVEL_LABELS, missingLine, SpiceStarter, rackExtras, WhatCanIMake, topFraction };

/** A synced pantry doc as the app's PantryItem (missing fields take the app's defaults). */
export function asPantryItem(d) {
  return pantryItem(d.id, String(d.name || ''), {
    category: d.category || 'OTHER', level: d.level || 'FULL', note: d.note ?? null,
    usesSinceRestock: Number.isInteger(d.usesSinceRestock) ? d.usesSinceRestock : 0,
    updatedAt: Number(d.updatedAt) || 0,
    fraction: typeof d.fraction === 'number' ? d.fraction : undefined,
  });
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

/** A new pantry item from the Add form (category guessed the app's way when none is picked). */
export function makePantryItem(id, name, category, level, now) {
  const clean = String(name || '').trim();
  if (!clean) return null;
  return pantryItem(id, clean, { category: category || SpiceStarter.categoryOf(clean), level, updatedAt: now });
}
