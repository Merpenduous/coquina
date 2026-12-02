// 2026-12-02 parity audit, Recipes list and Groups: a Cooking Class box rates and orders as the app's (your vote as the
// stars, newest shared first), sharing your own recipe into a class writes what the app's GroupDocs.shareFields writes,
// My box's Add to… / Move to… targets and words match the app's select bar, and Recipe box on startup opens the box
// the app's setting would.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { classShareFields, classTile, notYetShared, mergeTidy } from '../src/class_share.js';
import { sendTargets, sendSummary, photoOnlyHere, moveQuestion } from '../src/box_send.js';
import { startHref, startKey, placeHref, startBoxOptions, startBoxShown } from '../src/start_box.js';
import { sortBy } from '../src/filters.js';

// ------------------------------------------------------------------------------------------------ class box

test('a class tile takes your vote as its stars, never the sharer\'s rating', () => {
  const doc = { id: 'r1', title: 'Soup', rating: 5, ownerUid: 'ann', sharedAt: 100 };
  assert.equal(classTile(doc, null, null).rating, null);
  assert.equal(classTile(doc, { rating: 4, favorite: true }, 2).rating, 2);
  assert.equal(classTile(doc, { favorite: true }, 3).favorite, true);
  assert.equal(classTile(doc, null, 9).rating, null);
  assert.equal(classTile(doc, null, 3)._doc, doc);
});

test('Rating, best first in a class box sorts by your votes', () => {
  const docs = [
    { id: 'a', title: 'A', rating: 5, sharedAt: 1 },
    { id: 'b', title: 'B', rating: 1, sharedAt: 2 },
    { id: 'c', title: 'C', rating: 3, sharedAt: 3 },
  ];
  const votes = new Map([['b', 5], ['c', 2]]);
  const tiles = docs.map((d) => classTile(d, null, votes.get(d.id)));
  assert.deepEqual(sortBy(tiles, 'stars').map((t) => t.id), ['b', 'c', 'a']);
});

test('Recently changed in a class box is newest shared first, whatever was edited last', () => {
  const docs = [
    { id: 'old', title: 'Old', sharedAt: 10, updatedAt: 999 },
    { id: 'new', title: 'New', sharedAt: 50, updatedAt: 1 },
    { id: 'mid', title: 'Mid', sharedAt: 30, updatedAt: 500 },
  ];
  assert.deepEqual(sortBy(docs.map((d) => classTile(d, null, null)), 'recent').map((t) => t.id), ['new', 'mid', 'old']);
});

test('sharing a recipe of yours into a class: no marks, no private photo, the sharer and when', () => {
  const r = {
    id: 'r9', title: 'Pie', favorite: true, rating: 4, notes: 'mine', cookedCount: 7, photo: 'file:///phone/p.jpg', photoRef: 'users/me/p.jpg',
    _ts: { title: 1 }, _m: 5, isDeleted: false, tags: ['Dessert'], steps: [{ text: 'Bake' }], easeRating: 2, tidy: { cleanup: 50 },
  };
  const f = classShareFields(r, { ownerUid: 'me', ownerName: 'Me', now: 123, existingTidy: { cleanup: 80, organize: 10 } });
  assert.equal(f.title, 'Pie');
  assert.deepEqual(f.tags, ['Dessert']);
  assert.deepEqual(f.steps, [{ text: 'Bake' }]);
  assert.equal(f.favorite, false);
  assert.equal(f.rating, null);
  assert.equal(f.notes, '');
  assert.equal(f.cookedCount, 0);
  assert.equal(f.photo, null);
  assert.equal('photoRef' in f, false);
  assert.equal('_ts' in f, false);
  assert.equal('_m' in f, false);
  assert.equal('id' in f, false);
  assert.equal(f.ownerUid, 'me');
  assert.equal(f.ownerName, 'Me');
  assert.equal(f.sharedAt, 123);
  assert.equal(f.isDeleted, false);
  assert.deepEqual(f.tidy, { cleanup: 80, organize: 10 });
  assert.equal(classShareFields({ title: 'x', photo: 'https://a.b/c.jpg' }, { ownerUid: 'me', now: 1 }).photo, 'https://a.b/c.jpg');
  assert.equal('tidy' in classShareFields({ title: 'x' }, { ownerUid: 'me', now: 1, existingTidy: { cleanup: 5 } }), false);
});

test('flags only add up', () => {
  assert.deepEqual(mergeTidy({ cleanup: 5 }, { cleanup: 3, simplify: 9 }), { cleanup: 5, simplify: 9 });
  assert.equal(mergeTidy(null, null), null);
});

test('Share recipes lists yours the class has not got, A to Z', () => {
  const mine = [{ id: '2', title: 'Beta' }, { id: '1', title: 'Alpha' }, { id: '3', title: 'Gamma' }];
  assert.deepEqual(notYetShared(mine, [{ id: '3' }]).map((r) => r.id), ['1', '2']);
});

// ------------------------------------------------------------------------------------------------ My box: send

test('Add to reaches the family, friend groups and Cooking Classes; Move only the boxes', () => {
  const b = { family: { name: 'Clarks' }, friends: [{ id: 'f1', name: 'Life Group' }], classes: [{ id: 'g1', name: 'Tuesday class' }] };
  assert.deepEqual(sendTargets(b).map((t) => t.kind), ['family', 'friends', 'class']);
  assert.deepEqual(sendTargets(b, { move: true }).map((t) => t.kind), ['family', 'friends']);
  assert.deepEqual(sendTargets({ friends: [], classes: [] }), []);
  assert.equal(sendTargets(b)[0].short, 'family');
});

test('a photo only on a phone keeps a recipe in My box on a Move', () => {
  assert.equal(photoOnlyHere({ photo: 'file:///x.jpg', photoRef: null }), true);
  assert.equal(photoOnlyHere({ photo: 'file:///x.jpg', photoRef: 'users/u/x.jpg' }), false);
  assert.equal(photoOnlyHere({ photo: 'https://x/y.jpg' }), false);
  assert.equal(photoOnlyHere({ photo: null }), false);
});

test('the words after a send are the app\'s', () => {
  const none = { added: 0, updated: 0, pending: 0, duplicates: [], moved: 0, failed: 0, photoKept: [] };
  assert.equal(sendSummary({ ...none, added: 2 }, false), '2 recipes added to the family box.');
  assert.equal(sendSummary({ ...none, pending: 1 }, true), "1 recipe sent to the family's owner for approval. They leave your box once approved, with your stars, notes and cook history.");
  assert.equal(sendSummary({ ...none, added: 1, moved: 1 }, true, 'Life Group'), '1 recipe added to Life Group. 1 recipe moved out of your box. Your stars, notes and cook history went with it.');
  assert.match(sendSummary({ ...none, duplicates: ['a', 'b', 'c', 'd'] }, true), /so skipped and kept in your box: a, b, c and 1 more\./);
  assert.equal(sendSummary(none, false), 'Nothing to send.');
  assert.equal(moveQuestion(1, { label: 'Clarks', title: 'the family box' }).title, 'Move 1 recipe to Clarks?');
});

// ------------------------------------------------------------------------------------------------ box on startup

test('Recipe box on startup: unset keeps the family default; a choice wins; a box you left opens My box', () => {
  const b = { family: true, friends: [{ id: 'f1' }], classes: [{ id: 'g1' }], loaded: true };
  assert.equal(startHref({ ...b }), '#/familybox');
  assert.equal(startHref({ ...b, family: false }), '#/box');
  assert.equal(startHref({ ...b, stored: '' }), '#/box');
  assert.equal(startHref({ ...b, stored: 'g1' }), '#/grouprecipes/g1');
  assert.equal(startHref({ ...b, stored: 'gone' }), '#/box');
  assert.equal(startHref({ ...b, stored: 'gone', loaded: false }), '#/grouprecipes/gone');
  assert.equal(startHref({ ...b, stored: 'family', family: false }), '#/box');
  // A pill picked this visit wins over the setting.
  assert.equal(startHref({ ...b, stored: 'g1', pick: 'me' }), '#/box');
  assert.equal(startHref({ ...b, stored: '', pick: 'friends:f1' }), '#/friends/f1');
});

test('Recipe box on startup offers Last used (the default), My box, the family box and each Cooking Class', () => {
  const b = { family: true, classes: [{ id: 'g1', name: 'Tuesday' }] };
  assert.deepEqual(startBoxOptions(b).map((o) => o.label), ['Last used', 'My box', 'Family box', 'Tuesday']);
  assert.deepEqual(startBoxOptions({ family: false, classes: [] }).map((o) => o.value), ['last', '']);
  assert.equal(startBoxShown(null, b), 'last');
  assert.equal(startBoxShown('last', b), 'last');
  assert.equal(startBoxShown('', { family: false, classes: [] }), '');
  assert.equal(startBoxShown('g1', b), 'g1');
  assert.equal(startBoxShown('gone', b), 'last');
});

test('Last used (2026-12-02): a new visit opens where you left off; a chosen box still wins', () => {
  const b = { family: true, friends: [{ id: 'f1' }], classes: [{ id: 'g1' }], loaded: true };
  assert.equal(startKey({ ...b, last: 'friends:f1' }), 'friends:f1');
  assert.equal(startKey({ ...b, stored: 'last', last: 'me' }), 'me');
  assert.equal(startKey({ ...b, stored: '', last: 'family' }), 'me');
  assert.equal(startKey({ ...b, stored: 'g1', last: 'family' }), 'g1');
  assert.equal(startKey({ ...b, last: 'gone' }), 'me');
  assert.equal(startKey({ ...b, last: null }), 'family');
  assert.equal(startKey({ ...b, pick: 'g1', last: 'family' }), 'g1');
  assert.equal(placeHref('friends:f1'), '#/friends/f1');
});
