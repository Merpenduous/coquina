// Todd (2026-12-02): "pulls into or from your own box should pull flags and everything as-is (keep original, keep
// changes)". Every copy between boxes on the website, in every direction, is the recipe exactly as it stands: every
// field and edit, the original steps beside the simplified ones, and its Tidy up flags (with their times). Only anyone's
// own marks stay theirs; a copy into My box takes the copier's own. Twin of coquina-app copyAsIs.test.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { copiedFields, recipeForFamily, cleanTidy, pulledSource, groupMarkKey, familyMarkKey } from '../src/family_box.js';
import { recipeSnapshot, recipeFromSnapshot, snapshotWhole, withCopyAt, snapshotCopy } from '../src/model.js';

const NOW = 1_700_000_000_000;
const FLAGS = { cleanup: NOW - 3000, organize: NOW - 2000, simplify: NOW - 1000 };

/** A recipe doc of the person's own (the phone's sync format) after Tidy up and hand edits, with private marks. */
const tidied = () => ({
  id: 'own1', title: 'Chicken Noodle Soup', description: 'Edited by hand after Clean up.',
  ingredients: [{ raw: '2 cups chicken stock', amount: { min: 2, max: null }, unit: 'CUP', unitText: 'cups', name: 'chicken stock', note: null, section: null }],
  steps: [{ text: 'Bring the stock to a boil.', section: null }, { text: 'Add the noodles.', section: null }, { text: 'Simmer for 8 minutes.', section: null }, { text: 'Season and serve.', section: null }],
  simplifiedSteps: [{ text: 'Boil the stock.', section: null }, { text: 'Add noodles; simmer 8 minutes and serve.', section: null }],
  tags: ['soup', 'quick'], courses: ['LUNCH', 'DINNER'], protein: 'Chicken', servings: 4, yieldText: '4 bowls',
  prepMinutes: 5, cookMinutes: 15, totalMinutes: 20, sourceUrl: 'https://example.com/soup', sourceName: 'Example',
  photo: 'https://example.com/soup.jpg', photoRef: 'users/ann/recipes/own1/abc.jpg',
  favorite: true, rating: 5, easeRating: 4, notes: 'My private note.', cookedCount: 7, boxId: 'my-box',
  createdAt: 1, updatedAt: 2, isDeleted: false, _ts: { title: 2 }, tidy: FLAGS,
});

/** What every copy must carry unchanged. */
const CONTENT = ['title', 'description', 'ingredients', 'steps', 'simplifiedSteps', 'tags', 'courses', 'protein', 'servings',
  'yieldText', 'prepMinutes', 'cookMinutes', 'totalMinutes', 'sourceUrl', 'sourceName', 'photo'];
const content = (r) => Object.fromEntries(CONTENT.map((k) => [k, r[k]]));

/** The family box as the server keeps it (familyRecipes.js cleanFields): no marks in the fields, flags beside. */
const PRIVATE = ['id', '_ts', '_m', 'isDeleted', 'photoRef', 'favorite', 'rating', 'easeRating', 'cookedCount', 'makeSecondsTotal', 'makeTimedCount', 'boxId', 'notes', 'tidy'];
const intoBox = (sent) => ({ fields: Object.fromEntries(Object.entries(sent.fields).filter(([k]) => !PRIVATE.includes(k))), tidy: sent.tidy || null });

test('Me -> Family box: the add sends the recipe as it stands with its flags beside the fields', () => {
  const sent = recipeForFamily(tidied());
  assert.deepEqual(sent.tidy, FLAGS);
  assert.equal('tidy' in sent.fields, false);
  assert.deepEqual(content(sent.fields), content(tidied()));
  assert.deepEqual(content(intoBox(sent).fields), content(tidied()));
});

test('Family box -> Me (Copy to > My box, Copy all): exact, with the flags and only the copier\'s own marks', () => {
  const box = intoBox(recipeForFamily(tidied()));
  const bobs = { rating: 3, easeRating: 2, favorite: true, notes: 'Bob says more salt.' };
  const f = copiedFields(box.fields, NOW, { tidy: box.tidy, marks: bobs });
  assert.deepEqual(content(f), content(tidied()));
  assert.deepEqual(f.tidy, FLAGS);
  assert.deepEqual([f.rating, f.easeRating, f.favorite, f.notes], [3, 2, true, 'Bob says more salt.']);
  assert.deepEqual([f.boxId, f.photoRef, f.cookedCount, f.createdAt, f.isDeleted], ['my-box', null, 0, NOW, false]);
  // No marks of his own: none (the adder's never travel).
  const plain = copiedFields(box.fields, NOW, { tidy: box.tidy });
  assert.deepEqual([plain.rating, plain.favorite, plain.notes, 'easeRating' in plain], [null, false, '', false]);
  assert.deepEqual(plain.tidy, FLAGS);
  // A recipe without flags gets none (no empty `tidy`).
  assert.equal('tidy' in copiedFields({ title: 'Toast' }, NOW), false);
});

test('Family box -> another box (Copy to): as it stands, flags beside, and where it came from', () => {
  const box = intoBox(recipeForFamily(tidied()));
  const sent = recipeForFamily({ ...copiedFields(box.fields, NOW, { tidy: box.tidy }), _fromBox: { familyId: 'f1', id: 'a'.repeat(24) } });
  assert.deepEqual(sent.tidy, FLAGS);
  assert.deepEqual(sent.fromBox, { familyId: 'f1', id: 'a'.repeat(24) });
  assert.equal('_fromBox' in sent.fields, false);
  assert.deepEqual(content(intoBox(sent).fields), content(tidied()));
});

test('Cooking Class -> Me, -> another class, -> the family box: the class copy as it stands with its own flags', () => {
  // A class's copy: the sharer's recipe fields (no marks) with ownerUid / sharedAt and the `tidy` field.
  const classDoc = { ...copiedFields(tidied(), NOW), id: 'own1', ownerUid: 'ann', ownerName: 'Ann', sharedAt: NOW };
  assert.deepEqual(classDoc.tidy, FLAGS);
  const mine = copiedFields(classDoc, NOW, { marks: { rating: 4, easeRating: 5, favorite: false, notes: 'Kids loved it.' } });
  assert.deepEqual(content(mine), content(tidied()));
  assert.deepEqual(mine.tidy, FLAGS);
  assert.deepEqual([mine.rating, mine.easeRating, mine.notes], [4, 5, 'Kids loved it.']);
  assert.equal('ownerUid' in mine, false);
  // To another class (copy_to.js copyToGroup) and to the family box: the flags it has there come along.
  const other = copiedFields(classDoc, NOW);
  assert.deepEqual([content(other), other.tidy], [content(tidied()), FLAGS]);
  const sent = recipeForFamily(copiedFields(classDoc, NOW));
  assert.deepEqual([content(sent.fields), sent.tidy], [content(tidied()), FLAGS]);
  assert.equal(groupMarkKey('g1', 'own1'), 'g_g1_own1');
  assert.equal(familyMarkKey('f1', 'x'), 'f_f1_x');
});

test('the family plan\'s snapshot carries the whole recipe and its flags, for Save a copy in the app', () => {
  const s = recipeSnapshot(tidied());
  const sharedAt = NOW + 9;
  const stored = { ...s, copy: withCopyAt(s.copy, sharedAt), sharedBy: 'ann', sharedAt };
  const whole = snapshotWhole(stored);
  assert.deepEqual(content(whole.fields), content(tidied()));
  assert.deepEqual(whole.tidy, FLAGS);
  for (const k of ['notes', 'rating', 'favorite', 'easeRating', 'cookedCount', 'photoRef', '_ts', 'tidy']) assert.equal(k in whole.fields, false, k);
  const shown = recipeFromSnapshot(stored, 'own1');
  assert.deepEqual(content(shown), content(tidied()));
  assert.deepEqual([shown.id, shown.snapshot, shown.notes], ['own1', true, '']);
  // Shared again by an app that doesn't know `copy` (merge: new sharedAt, old copy text left): the copy is stale.
  const stale = { ...stored, title: 'Renamed soup', sharedAt: sharedAt + 1 };
  assert.equal(snapshotWhole(stale), null);
  assert.equal(recipeFromSnapshot(stale, 'own1').title, 'Renamed soup');
  assert.equal(JSON.parse(snapshotCopy({ title: 'x', photo: 'file:///p.jpg' })).fields.photo, null);
});

test('cleanTidy reads flags the way the app does; pulledSource still leaves marks behind', () => {
  assert.deepEqual(cleanTidy({ cleanup: 5.7, organize: true, junk: 3, simplify: -1 }), { cleanup: 5, organize: 1 });
  assert.equal(cleanTidy({}), null);
  assert.equal(cleanTidy([1]), null);
  assert.equal(pulledSource(tidied()).notes, '');
});
