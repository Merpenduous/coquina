// The recipe box's "Have everything" filter. Todd (2026-12-01): "in recipes, add a filter at the top for recipes where
// you have everything you need to make it". The rule is the app's own (WhatCanIMake with nothing short, the old "You can
// make" Ready to cook list; pantry_core.js, a chunk loaded the first time the filter is turned on). This file is the
// part with no core in it.

import { isOptional } from './optional_ingredients.js';

/** [r] for matching: an optional ingredient (2026-12-07), on or off, never makes a recipe short of something. */
export function withoutOptional(r) {
  const ings = Array.isArray(r?.ingredients) ? r.ingredients : [];
  return ings.some(isOptional) ? { ...r, ingredients: ings.filter((i) => !isOptional(i)) } : r;
}

/** The pantry items worth matching against: documents with a name. */
export function pantryDocs(pantryMap) {
  return [...pantryMap.values()].filter((d) => d && d.name);
}

/** Offered only with something in the pantry and with Pantry not hidden in Experience. */
export function haveEverythingOffered(pantryMap, hidden) {
  return !hidden.has('pantry') && pantryDocs(pantryMap).length > 0;
}

/** The recipes whose id is in [ready], in their order. */
export function onlyReady(list, ready) {
  return list.filter((r) => ready.has(r.id));
}

/**
 * Works out the ids of the recipes the pantry fully covers, apart from drawing the box (a 1000-recipe box froze an old
 * app version): [loadCore] gives pantry_core.js, then the matching runs in its own task. [onReady] runs with the ids
 * unless a newer [start] has begun since (latest wins).
 */
export function readyRunner(loadCore) {
  let run = 0;
  return {
    start(recipes, pantryMap, onReady) {
      const mine = ++run;
      loadCore().then((core) => {
        if (mine !== run) return;
        setTimeout(() => {
          if (mine !== run) return;
          const items = pantryDocs(pantryMap).map(core.asPantryItem);
          const ids = new Set(core.WhatCanIMake.of(recipes.map(withoutOptional), items, 0).map((m) => m.recipe.id));
          if (mine === run) onReady(ids);
        }, 0);
      }).catch(() => { if (mine === run) onReady(new Set()); });
    },
    stop() { run++; },
  };
}
