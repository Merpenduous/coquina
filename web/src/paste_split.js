// "Paste the whole recipe" on the website (Todd, 2026-12-02: the web + mirrors the app's + menu): the phone app's own
// splitter (coquina-app packages/core add/recipeEditor.ts splitPaste, resolved by build.mjs at coquina-core.ref), in a
// chunk that loads only when someone pastes. No AI: the same rules as the app's "Paste it all".
import { splitPaste } from '@coquina/core-src/add/recipeEditor';
import { ingredientsToText } from './model.js';

/** The pasted text as a draft for the Add form ({title, ingredients: [line], steps: [{text, section}], ...}), or
 *  {error} in plain words. */
export function splitPasted(text) {
  const r = splitPaste(String(text || ''));
  if (!r || r.error || !r.recipe) return { error: r?.error || "We couldn't split that up. Fill in the form below instead." };
  const x = r.recipe;
  return {
    title: x.title || '', description: x.description || '', servings: x.servings ?? null,
    prepMinutes: x.prepMinutes ?? null, cookMinutes: x.cookMinutes ?? null, totalMinutes: x.totalMinutes ?? null,
    courses: [...(x.courses || [])], tags: [...(x.tags || [])],
    ingredients: ingredientsToText(x.ingredients || []).split('\n').filter((l) => l.trim()),
    steps: (x.steps || []).map((s) => ({ text: s.text, section: s.section || null })),
  };
}
