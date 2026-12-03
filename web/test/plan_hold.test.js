// The Plan's hold menu (Todd, 2026-12-02): the same cases as the app's core test/plan/entryMenu.test.ts, and, once
// coquina-core.ref has the app's plan/entryMenu.ts, the same words from it.
import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { holdChoices, holdWeekday, removedText, movedText, holdTitle } from '../src/plan_hold.js';
import { coreDir, bundle } from './core.js';

// 20424 = Tuesday, Dec 2 2025.
const TUE = 20424;

test('the menu: Open recipe only for a meal with a recipe, then Move to another day, then Remove', () => {
  assert.deepEqual(holdChoices({ recipeId: 'r1' }).map(([, l]) => l), ['Open recipe', 'Move to another day', 'Remove']);
  assert.deepEqual(holdChoices({ recipeId: null }).map(([a]) => a), ['move', 'remove']);
  assert.deepEqual(holdChoices({}).map(([a]) => a), ['move', 'remove']);
});

test('the words: Removed Tuesday dinner, Moved to Thursday lunch; no meal set reads as dinner', () => {
  assert.equal(holdWeekday(0), 'Thursday');
  assert.equal(holdWeekday(-1), 'Wednesday');
  assert.equal(removedText(TUE, 'DINNER'), 'Removed Tuesday dinner');
  assert.equal(removedText(TUE + 5, 'BREAKFAST'), 'Removed Sunday breakfast');
  assert.equal(removedText(TUE, null), 'Removed Tuesday dinner');
  assert.equal(movedText(TUE + 2, 'LUNCH'), 'Moved to Thursday lunch');
  assert.equal(holdTitle(TUE, 'DINNER', 'Chicken soup'), 'Tuesday dinner: Chicken soup');
});

const appMenu = coreDir && existsSync(join(coreDir, 'src', 'plan', 'entryMenu.ts'));
test("the same words as the app's core PlanEntryMenu", { skip: appMenu ? false : "coquina-core.ref has no plan/entryMenu.ts yet" }, async () => {
  const m = await bundle("export { PlanEntryMenu } from '@coquina/core-src/plan/entryMenu';");
  const { PlanEntryMenu } = m;
  for (const [day, slot] of [[TUE, 'DINNER'], [TUE + 3, 'LUNCH'], [TUE - 1, 'SNACK'], [TUE + 5, 'BREAKFAST']]) {
    assert.equal(removedText(day, slot), PlanEntryMenu.removedText({ epochDay: day, course: slot }));
    assert.equal(movedText(day, slot), PlanEntryMenu.movedText(day, slot));
    assert.equal(holdTitle(day, slot, 'Soup'), PlanEntryMenu.title({ epochDay: day, course: slot, title: 'Soup' }));
  }
  for (const recipeId of ['r1', null]) {
    assert.deepEqual(holdChoices({ recipeId }), PlanEntryMenu.choices({ recipeId }).map((c) => [c.action, c.label]));
  }
});
