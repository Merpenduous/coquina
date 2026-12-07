// Import a file, pure part (node --test loads it): turns the app importer's ImportedRecipe (coquina-app
// packages/core/src/importer/file/importModel.ts) into the fields of a new recipe in the person's box (model.js
// newRecipeFields, the app's Recipe shape), and spots recipes already in the box.
import { newRecipeFields, parseIngredient } from './model.js';
import { markFound } from './optional_ingredients.js';

const clean = (s) => String(s || '').trim();

/** The new recipe's fields for one imported recipe. Photos inside the file stay behind (the website keeps none). */
export function fieldsFromImported(r, now) {
  const fields = newRecipeFields({
    title: clean(r.title) || 'Untitled recipe',
    description: clean(r.description),
    servings: r.servings, prepMinutes: r.prepMinutes, cookMinutes: r.cookMinutes, totalMinutes: r.totalMinutes,
    yieldText: r.yieldText || null,
    photo: /^https?:\/\//i.test(r.photoLink || '') ? r.photoLink : null,
    sourceUrl: /^https?:\/\//i.test(r.sourceUrl || '') ? r.sourceUrl : null,
    sourceName: r.sourceName || null,
    // Lines that say they are optional go to the Optional section (2026-12-07, the app's file import).
    ingredients: markFound((r.ingredients || []).filter((l) => clean(l.text)).map((l) => parseIngredient(clean(l.text), l.section || null))),
    steps: (r.steps || []).filter((l) => clean(l.text)).map((l) => ({
      text: clean(l.text), section: l.section || null, ingredientRefs: [], detail: null, highlights: [],
    })),
    notes: clean(r.notes),
    tags: [...new Set((r.tags || []).map(clean).filter(Boolean))].slice(0, 50),
  }, now);
  if (Number.isInteger(r.rating) && r.rating >= 1 && r.rating <= 5) fields.rating = r.rating;
  if (r.favorite === true) fields.favorite = true;
  return fields;
}

const key = (t) => clean(t).toLowerCase().replace(/\s+/g, ' ');

/** Imported recipes whose title is already in the box (case and spacing ignored): a Set of their keys. */
export function alreadyInBox(imported, boxRecipes) {
  const have = new Set([...boxRecipes].map((r) => key(r.title)));
  return new Set(imported.filter((r) => have.has(key(r.title))).map((r) => r.key));
}
