// "I made this": the pantry's herbs, spices, blends, basics and oils drain by the amount the recipe used, by the app's
// own rule (coquina-app packages/core/src/pantry/draw.ts PantryDraw, which the app's PantryRepository.drawDown runs).
// Loaded as its own chunk the first time someone presses the button.
import { PantryDraw } from '@coquina/core-src/pantry/draw';
import { ingredientFromJson } from '@coquina/core-src/model/models';
import { asPantryItem } from './pantry_core.js';
import { usedIngredients } from './optional_ingredients.js';

/** The recipe's ingredients as the core reads them; a line it can't read is left out (it draws nothing). */
function ingredientsOf(r) {
  const out = [];
  for (const i of usedIngredients(r?.ingredients)) { // an optional one switched off draws nothing (2026-12-07)
    try {
      out.push(ingredientFromJson(i));
    } catch {
      // an ingredient an older or newer app wrote that the core can't read
    }
  }
  return out;
}

/**
 * What making [r] once takes from the pantry [docs] (id -> synced pantry doc): the core's PantryUse list
 * [{before, after}] (PantryItems; after has one more use since restock and updatedAt [now]). The app draws at the
 * recipe's own servings (factor 1), whatever the page is scaled to.
 */
export function pantryUses(r, docs, now) {
  const items = [...docs.values()].filter((d) => d.name).map(asPantryItem);
  return PantryDraw.draw({ ingredients: ingredientsOf(r) }, items, now, 1.0);
}
