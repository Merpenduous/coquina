// Which recipes the meal plan page offers (Todd, 2026-12-08: "meal plan search didn't know I was in family recipes").
import test from 'node:test';
import assert from 'node:assert/strict';
import { planSideRecipes, isBoxTile, quickAddPool } from '../src/plan_recipes.js';
import { tileRecipe } from '../src/family_box.js';
import { filterRecipes, emptyQuery } from '../src/filters.js';

const mine = [
  { id: 'a', title: 'Spaghetti Carbonara', ingredients: [] },
  { id: 'b', title: 'Grilled Cheese', ingredients: [] },
];
const tile = (key, t, g = []) => tileRecipe({ key, entry: { t, g, a: 1 } });
const family = [tile('f1', "Grandma's Pot Roast", ['chuck roast', 'carrots']), tile('a', 'Spaghetti Carbonara')];
const ids = (rs) => rs.map((r) => r.id);

test('your own plan: the Recipes list is My box only, as before', () => {
  assert.deepEqual(ids(planSideRecipes(mine, family, false)), ['a', 'b']);
});

test("the family's plan: My box, then the family box, a recipe in both listed once (My box's)", () => {
  const all = planSideRecipes(mine, family, true);
  assert.deepEqual(ids(all), ['a', 'b', 'f1']);
  assert.equal(isBoxTile(all[0]), false);
  assert.equal(isBoxTile(all[2]), true);
  // The box still loading: My box alone, nothing breaks.
  assert.deepEqual(ids(planSideRecipes(mine, [], true)), ['a', 'b']);
});

test("the bug: a family box recipe is found by the plan's search on the family's plan", () => {
  const q = (text) => ({ ...emptyQuery(), text });
  assert.deepEqual(ids(filterRecipes(planSideRecipes(mine, family, false), q('pot roast'))), []);
  assert.deepEqual(ids(filterRecipes(planSideRecipes(mine, family, true), q('pot roast'))), ['f1']);
  assert.deepEqual(ids(filterRecipes(planSideRecipes(mine, family, true), q('grandmas'))), ['f1']);
  assert.deepEqual(ids(filterRecipes(planSideRecipes(mine, family, true), q('carrots'))), ['f1']);
});

test("quick add's recipes: My box, then the family box's titles on the family's plan only", () => {
  const titles = [{ id: 'f1', title: "Grandma's Pot Roast" }, { id: 'f2' }];
  assert.deepEqual(quickAddPool(mine, titles, false), [
    { id: 'a', title: 'Spaghetti Carbonara', from: 'mine' }, { id: 'b', title: 'Grilled Cheese', from: 'mine' },
  ]);
  assert.deepEqual(quickAddPool(mine, titles, true).slice(2), [
    { id: 'f1', title: "Grandma's Pot Roast", from: 'family' }, { id: 'f2', title: '', from: 'family' },
  ]);
});
