import { test } from 'node:test';
import assert from 'node:assert/strict';
import { haveEverythingOffered, onlyReady, pantryDocs, readyRunner } from '../src/have_everything.js';

const pantry = (...names) => new Map(names.map((n, i) => [String(i), { id: String(i), name: n }]));

test('offered only with a named pantry item and Pantry not hidden', () => {
  assert.equal(haveEverythingOffered(pantry('Flour'), new Set()), true);
  assert.equal(haveEverythingOffered(pantry(), new Set()), false);
  assert.equal(haveEverythingOffered(new Map([['1', { id: '1', name: '' }]]), new Set()), false);
  assert.equal(haveEverythingOffered(pantry('Flour'), new Set(['pantry'])), false);
  assert.equal(pantryDocs(pantry('Flour', 'Eggs')).length, 2);
});

test('onlyReady keeps the recipes in the set, in order', () => {
  const list = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
  assert.deepEqual(onlyReady(list, new Set(['c', 'a'])).map((r) => r.id), ['a', 'c']);
});

test('the runner answers with the core matching and drops an older run', async () => {
  const core = {
    asPantryItem: (d) => d,
    WhatCanIMake: { of: (recipes, items, max) => { assert.equal(max, 0); return recipes.filter((r) => items.length > 1 || r.id === 'a').map((recipe) => ({ recipe })); } },
  };
  const run = readyRunner(() => Promise.resolve(core));
  const seen = [];
  run.start([{ id: 'a' }, { id: 'b' }], pantry('Flour'), (ids) => seen.push(['first', [...ids]]));
  run.start([{ id: 'a' }, { id: 'b' }], pantry('Flour', 'Eggs'), (ids) => seen.push(['second', [...ids]]));
  await new Promise((r) => setTimeout(r, 20));
  assert.deepEqual(seen, [['second', ['a', 'b']]]);
});
