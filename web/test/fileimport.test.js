// Import a file: the app importer's recipes become the app's Recipe fields, and box duplicates are spotted.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fieldsFromImported, alreadyInBox } from '../src/fileimport_map.js';

const imported = {
  key: 'Recipe 1', format: 'PAPRIKA', title: ' Pancakes ', description: 'Fluffy', servings: 4, prepMinutes: 5,
  cookMinutes: 10, totalMinutes: null, yieldText: '12 pancakes', rating: 4, favorite: true, tags: ['Breakfast', 'Breakfast', ' '],
  notes: 'Use buttermilk', sourceName: 'Grandma', sourceUrl: 'https://example.com/p', photoLink: 'javascript:alert(1)',
  ingredients: [{ text: '1 cup flour', section: null }, { text: '2 eggs', section: 'Batter' }, { text: ' ', section: null }],
  steps: [{ text: 'Mix.', section: null }, { text: 'Cook.', section: 'Griddle' }], photos: [],
};

test('maps every field the app expects', () => {
  const f = fieldsFromImported(imported, 1000);
  assert.equal(f.title, 'Pancakes');
  assert.equal(f.servings, 4);
  assert.equal(f.rating, 4);
  assert.equal(f.favorite, true);
  assert.deepEqual(f.tags, ['Breakfast']);
  assert.equal(f.photo, null, 'only http(s) picture links');
  assert.equal(f.sourceUrl, 'https://example.com/p');
  assert.equal(f.ingredients.length, 2);
  assert.equal(f.ingredients[1].section, 'Batter');
  assert.deepEqual(f.steps.map((s) => [s.text, s.section]), [['Mix.', null], ['Cook.', 'Griddle']]);
  assert.equal(f.isDeleted, false);
  assert.equal(f.createdAt, 1000);
});

test('an untitled or unrated recipe still imports', () => {
  const f = fieldsFromImported({ title: '', ingredients: [], steps: [], rating: 9 }, 1);
  assert.equal(f.title, 'Untitled recipe');
  assert.equal(f.rating, null);
  assert.equal(f.favorite, false);
});

test('titles already in the box are spotted, ignoring case and spaces', () => {
  const d = alreadyInBox([{ key: 'a', title: 'Pancakes' }, { key: 'b', title: 'Soup' }], [{ title: '  pancakes ' }]);
  assert.deepEqual([...d], ['a']);
});
