// Optional ingredients (Todd, 2026-12-07): the website's twin of the app's core OptionalIngredients.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { looksOptional, markFound, isOn, setOn, withOptional, splitIngredients, splitLines, usedIngredients } from '../src/optional_ingredients.js';
import { parseIngredient } from '../src/model.js';
import { shareTextOf } from '../src/recipe_page.js';
import { withoutOptional } from '../src/have_everything.js';
import { coreTest, bundle } from './core.js';

const m = await bundle("export { recipeOf } from './src/grocery_core.js';");

test('the same words as the app mark a line optional; "to taste" and "for serving" do not', () => {
  const yes = ['Cilantro, for garnish', '1 jalapeño (optional)', 'Sour cream, if desired', '1 tbsp capers, if using'];
  const no = ['Salt to taste', '8 tortillas, for serving', '1 lb beef'];
  for (const raw of yes) assert.equal(looksOptional(parseIngredient(raw)), true, raw);
  for (const raw of no) assert.equal(looksOptional(parseIngredient(raw)), false, raw);
  assert.equal(looksOptional(parseIngredient('Sprinkles', 'Optional toppings')), true);
});

test('markFound, switching and leaving the section', () => {
  const list = markFound(['1 lb beef', 'Cilantro, for garnish'].map((l) => parseIngredient(l)));
  assert.equal('optional' in list[0], false);
  assert.equal(list[1].optional, true);
  const off = setOn(list, 1, false);
  assert.equal(isOn(off[1]), false);
  assert.equal(setOn(off, 0, false)[0], off[0]); // a main ingredient can't be off
  const back = withOptional(off[1], false);
  assert.equal('optional' in back || 'off' in back, false);
  assert.deepEqual(usedIngredients(off).map((i) => i.name), ['beef']);
  assert.deepEqual(splitIngredients(off).optional.map((x) => x.index), [1]);
});

test('the Add form starts optional lines in their own box; an optional heading is dropped', () => {
  const s = splitLines(['1 lb beef', 'Cilantro, for garnish', 'For the sauce:', '1 cup tomatoes', 'Optional:', 'Hot sauce']);
  assert.deepEqual(s.main, ['1 lb beef', 'For the sauce:', '1 cup tomatoes']);
  assert.deepEqual(s.optional, ['Cilantro, for garnish', 'Hot sauce']);
});

coreTest('the grocery list leaves out what is switched off', () => {
  const ings = setOn(markFound(['1 lb beef', 'Cilantro, for garnish', 'Sour cream, if desired'].map((l) => parseIngredient(l))), 1, false);
  assert.deepEqual(m.recipeOf({ id: 'r1', title: 'Tacos', ingredients: ings }).ingredients.map((i) => i.raw), ['1 lb beef', 'Sour cream, if desired']);
});

test('share text and Have everything', () => {
  const ings = setOn(markFound(['1 lb beef', 'Cilantro, for garnish', 'Sour cream, if desired'].map((l) => parseIngredient(l))), 1, false);
  const r = { id: 'r1', title: 'Tacos', ingredients: ings, steps: [] };
  assert.equal(shareTextOf(r), 'Tacos\n\nIngredients\n- 1 lb beef\n\nOptional\n- Cilantro, for garnish\n- Sour cream, if desired');
  assert.deepEqual(withoutOptional(r).ingredients.map((i) => i.raw), ['1 lb beef']);
  const plain = { id: 'r2', title: 'Toast', ingredients: [parseIngredient('1 slice bread')] };
  assert.equal(withoutOptional(plain), plain);
});
