// Plan quick add (Todd, 2026-12-02), the app's core plan/quickAdd.ts on the website: double-click a day (or its
// "+ Add") and a search box opens. Typing searches recipe names; the FIRST row is always `Add "<typed text>" to <day>`,
// a meal with no recipe (kind NOTE with that name, as "Add note" was); Breakfast / Lunch / Dinner / Snack pick the meal
// (the one clicked, else Dinner; Snack since bug hunt 2026-12-03, #24, as the app's Add to a day has it). Your own plan searches My box; the family's searches the family box and My box.
// Written out here until coquina-core.ref moves past the app's plan/quickAdd.ts; the cases match its tests.

export const QUICK_ADD_SLOTS = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACK'];
export const QUICK_ADD_MAX_ROWS = 50;

/** The app's SearchText.fold, near enough for names: accents, apostrophes and case dropped, anything else a space. */
export function foldName(s) {
  return String(s || '').normalize('NFD').replace(/\p{M}+/gu, '').replace(/['’]/g, '').toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

const clean = (text) => String(text || '').trim().replace(/\s+/g, ' ');

/** The meal picked at first: the one clicked, else Dinner. */
export const quickAddSlot = (clicked) => (QUICK_ADD_SLOTS.includes(clicked) ? clicked : 'DINNER');

/**
 * The rows for [text] over [recipes] ({id, title, from: 'mine' | 'family'}): {kind: 'name', title} first when something
 * is typed, then {kind: 'recipe', recipe} for names with every typed word (names that start with the text first, then
 * A-Z, My box before the family box for the same name). Nothing typed: the recipes A-Z.
 */
export function quickAddRows(text, recipes, max = QUICK_ADD_MAX_ROWS) {
  const typed = clean(text);
  const folded = foldName(typed);
  const want = folded.split(' ').filter(Boolean);
  const hits = recipes
    .filter((r) => clean(r.title) !== '')
    .map((r) => ({ r, f: foldName(r.title) }))
    .filter(({ f }) => want.every((w) => f.includes(w)))
    .sort((a, b) => Number(folded !== '' && !a.f.startsWith(folded)) - Number(folded !== '' && !b.f.startsWith(folded))
      || a.f.localeCompare(b.f) || (a.r.from === b.r.from ? 0 : a.r.from === 'mine' ? -1 : 1))
    .slice(0, max)
    .map(({ r }) => ({ kind: 'recipe', recipe: r }));
  return typed === '' ? hits : [{ kind: 'name', title: typed }, ...hits];
}

/** The first row's words. */
export const quickAddLabel = (text, day) => `Add "${clean(text)}" to ${day}`;

/** The plan entry's base fields for a meal with no recipe (model.js newPlanFields adds the rest). */
export const nameEntryBase = (epochDay, text, slot) => ({ epochDay, kind: 'NOTE', title: clean(text).slice(0, 200), course: slot });
