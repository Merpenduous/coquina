// The Plan's hold menu (Todd, 2026-12-02, "put all in"), the app's words and order (coquina-app packages/core
// src/plan/entryMenu.ts, PlanEntryMenu): Open recipe (not for a meal planned by name only), Move to another day,
// Remove, and the Undo line's "Removed Tuesday dinner" / "Moved to Thursday lunch". Kept here until coquina-core.ref
// points at an app commit that has entryMenu.ts; test/plan_hold.test.js holds the same cases as the app's test.
const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const SLOT_LABEL = { BREAKFAST: 'Breakfast', LUNCH: 'Lunch', DINNER: 'Dinner', SNACK: 'Snack' };

/** "Tuesday" for an epoch day (1970-01-01 was a Thursday). */
export const holdWeekday = (epochDay) => WEEKDAYS[(((epochDay + 4) % 7) + 7) % 7];

const meal = (slot) => (SLOT_LABEL[slot] || 'Dinner').toLowerCase();

/** The menu's rows, in order: [action, label]. Open recipe only when the meal names a recipe. */
export function holdChoices(entry) {
  return [
    ...(entry.recipeId ? [['open', 'Open recipe']] : []),
    ['move', 'Move to another day'],
    ['remove', 'Remove'],
  ];
}

/** "Removed Tuesday dinner" ([slot]: the meal as the plan shows it). */
export const removedText = (epochDay, slot) => `Removed ${holdWeekday(epochDay)} ${meal(slot)}`;
/** "Moved to Thursday lunch". */
export const movedText = (epochDay, slot) => `Moved to ${holdWeekday(epochDay)} ${meal(slot)}`;
/** The menu's name: "Tuesday dinner: Chicken soup". */
export const holdTitle = (epochDay, slot, title) => `${holdWeekday(epochDay)} ${meal(slot)}: ${title}`;
