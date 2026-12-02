// One place switcher for Recipes, Plan and Pantry (Todd, 2026-12-02), the app's core library/places.ts on the website.
import test from 'node:test';
import assert from 'node:assert/strict';
import { placeList, placeShown } from '../src/place_list.js';

const all = {
  family: true, familyName: 'Clarks', familyShares: true, familyAway: false,
  friends: [{ id: 'bk', name: 'Book Club' }], classes: [{ id: 'g1', name: 'Knife Skills' }],
};

test("each page lists the places that have that thing, in the Recipes order", () => {
  assert.deepEqual(placeList('recipes', all).map((p) => p.key), ['me', 'family', 'friends:bk', 'g1']);
  assert.deepEqual(placeList('recipes', all).map((p) => p.label), ['Me', 'Clarks', 'Book Club', 'Knife Skills']);
  assert.deepEqual(placeList('plan', all).map((p) => p.key), ['me', 'family']);
  assert.deepEqual(placeList('pantry', all).map((p) => p.key), ['me', 'family']);
  // A family that doesn't share (no pack) has a recipe box but no shared plan or pantry.
  assert.deepEqual(placeList('plan', { ...all, familyShares: false }).map((p) => p.key), ['me']);
  assert.deepEqual(placeList('recipes', { ...all, familyShares: false }).map((p) => p.key), ['me', 'family', 'friends:bk', 'g1']);
  // Still in a family that isn't current: offered everywhere.
  const away = { ...all, family: false, familyShares: false, familyAway: true, friends: [], classes: [] };
  assert.deepEqual(placeList('plan', away).map((p) => p.key), ['me', 'family']);
});

test('a page without the choice shows Me with a quiet note (the app\'s words); the choice stays', () => {
  assert.deepEqual(placeShown('plan', 'friends:bk', all), { place: placeList('plan', all)[0], note: 'Book Club has no shared plan. Showing yours.' });
  assert.equal(placeShown('pantry', 'g1', all).note, 'Knife Skills has no shared pantry. Showing yours.');
  assert.equal(placeShown('plan', 'family', all).place.key, 'family');
  assert.equal(placeShown('pantry', 'family', { ...all, familyShares: false }).note, "The family's pantry is shared once a pack turns family sharing on. Showing yours.");
  assert.equal(placeShown('plan', 'friends:zz', all).note, null);
  assert.equal(placeShown('plan', 'me', all).note, null);
});

test("the List (Todd 2026-12-02: the same pill button as the others) lists the plan's places, with the app's words", () => {
  assert.deepEqual(placeList('list', all).map((p) => p.key), ['me', 'family']);
  assert.deepEqual(placeList('list', { ...all, familyShares: false }).map((p) => p.key), ['me']);
  assert.equal(placeShown('list', 'family', all).place.key, 'family');
  assert.equal(placeShown('list', 'friends:bk', all).note, 'Book Club has no shared list. Showing yours.');
  assert.equal(placeShown('list', 'family', { ...all, familyShares: false }).note, "The family's list is shared once a pack turns family sharing on. Showing yours.");
});
