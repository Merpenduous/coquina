// Standalone family box (2026-12-01): the pure decisions in familyRecipes.js.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../familyRecipes');

test('fingerprint: same recipe from two people matches; same name with other ingredients does not', () => {
  const a = { title: 'Mac and Cheese', ingredients: [{ raw: '8 oz macaroni', name: 'macaroni' }, { raw: '2 cups cheddar', name: 'Cheddar' }] };
  const b = { title: '  mac and  cheese ', ingredients: [{ raw: '2 cups cheddar', name: 'cheddar' }, { raw: '8 oz macaroni', name: 'macaroni' }] };
  const c = { title: 'Mac and Cheese', ingredients: [{ raw: 'shells', name: 'shells' }, { raw: 'gruyere', name: 'gruyere' }] };
  assert.equal(R.idOf(R.fingerprintOf(a)), R.idOf(R.fingerprintOf(b)));
  assert.notEqual(R.idOf(R.fingerprintOf(a)), R.idOf(R.fingerprintOf(c)));
  assert.match(R.idOf('x'), /^[0-9a-f]{24}$/);
});

test('fingerprint: a source web address wins over ingredients (an edited copy of the same page still matches)', () => {
  const a = { title: 'Soup', sourceUrl: 'https://www.example.com/soup/?utm=1', ingredients: [{ name: 'onion' }] };
  const b = { title: 'soup', sourceUrl: 'http://example.com/soup', ingredients: [{ name: 'leek' }] };
  assert.equal(R.fingerprintOf(a), R.fingerprintOf(b));
});

test("cleanFields drops the adder's own marks and phone-only photos; refuses untitled or huge", () => {
  const f = R.cleanFields({ id: 'x', title: ' Soup ', favorite: true, rating: 5, notes: 'mine', photoRef: 'p', photo: '/phone/a.jpg', steps: [] });
  assert.deepEqual(f, { title: 'Soup', steps: [] });
  assert.equal(R.cleanFields({ title: ' ' }), null);
  assert.equal(R.cleanFields({ title: 'x', big: 'y'.repeat(90 * 1024) }), null);
  assert.equal(R.cleanFields(null), null);
});

test('entryOf and chunk', () => {
  assert.deepEqual(R.entryOf('a', { title: 'Soup', prepMinutes: 5, cookMinutes: 10, servings: 2, tags: ['easy'] }, 'u', true),
    { i: 'a', t: 'Soup', by: 'u', tg: ['easy'], m: 15, s: 2, ph: true });
  // v 2: ingredient names (deduplicated, at most 20) and when it was added
  assert.deepEqual(R.entryOf('b', { title: 'Stew', ingredients: [{ raw: '2 Onions', name: 'Onion' }, '1 cup rice', { name: 'onion' }] }, 'u', false, 1234.5),
    { i: 'b', t: 'Stew', by: 'u', g: ['onion', 'cup rice'], a: 1234 });
  // v 3: courses and ease, for the Course and Ease filter chips
  assert.deepEqual(R.entryOf('d', { title: 'Wrap', courses: ['LUNCH', 'LUNCH', 'BRUNCH'], easeRating: 4 }, 'u', false),
    { i: 'd', t: 'Wrap', by: 'u', c: ['LUNCH'], e: 4 });
  assert.equal(R.entryOf('p', { title: 'Soup', protein: 'Chicken' }, 'u', false).p, 'Chicken');
  // a diet tag added after a long import tag list still reaches the index (Lifestyle filter)
  const manyTags = [...Array.from({ length: 12 }, (_, k) => `site tag ${k}`), 'Gluten-free'];
  assert.ok(R.entryOf('e', { title: 'Bread', tags: manyTags }, 'u', false).tg.includes('Gluten-free'));
  const lots = Array.from({ length: 30 }, (_, k) => ({ name: `thing ${String.fromCharCode(97 + (k % 26))}${k}` }));
  assert.equal(R.entryOf('c', { title: 'Lots', ingredients: lots }, 'u', false).g.length, 30);
  const many = Array.from({ length: R.INDEX_PART + 1 }, (_, k) => ({ i: String(k).padStart(5, '0') }));
  assert.deepEqual(R.chunk(many).map((p) => p.length), [R.INDEX_PART, 1]);
});

test('decideEdit: the same people as remove, with its own sentence', () => {
  const family = { memberUids: ['a', 'b', 'c'] };
  assert.deepEqual(R.decideEdit({ family, uid: 'b', addedBy: 'b', ownerUid: 'a' }), { ok: true });
  assert.deepEqual(R.decideEdit({ family, uid: 'a', addedBy: 'b', ownerUid: 'a' }), { ok: true });
  assert.match(R.decideEdit({ family, uid: 'c', addedBy: 'b', ownerUid: 'a' }).message, /can change it/);
  assert.match(R.decideEdit({ family, uid: 'z', addedBy: 'b', ownerUid: 'a' }).message, /not in that family/);
});

test('decideRemove: the adder or the owner', () => {
  const family = { memberUids: ['a', 'b', 'c'] };
  assert.deepEqual(R.decideRemove({ family, uid: 'b', addedBy: 'b', ownerUid: 'a' }), { ok: true });
  assert.deepEqual(R.decideRemove({ family, uid: 'a', addedBy: 'b', ownerUid: 'a' }), { ok: true });
  assert.equal(R.decideRemove({ family, uid: 'c', addedBy: 'b', ownerUid: 'a' }).code, 'permission-denied');
  assert.equal(R.decideRemove({ family, uid: 'z', addedBy: 'z', ownerUid: 'a' }).code, 'permission-denied');
});

test('visiblePending: the owner sees all, a member only their own', () => {
  const rows = [{ id: '1', submittedBy: 'a' }, { id: '2', submittedBy: 'b' }];
  assert.deepEqual(R.visiblePending(rows, 'b', false).map((r) => r.id), ['2']);
  assert.deepEqual(R.visiblePending(rows, 'z', true).map((r) => r.id), ['1', '2']);
});

test('pendingReadable: the owner reads every waiting recipe, a member only their own', () => {
  assert.equal(R.pendingReadable({ uid: 'a', ownerUid: 'a', submittedBy: 'b' }), true);
  assert.equal(R.pendingReadable({ uid: 'b', ownerUid: 'a', submittedBy: 'b' }), true);
  assert.equal(R.pendingReadable({ uid: 'c', ownerUid: 'a', submittedBy: 'b' }), false);
  assert.equal(R.pendingReadable({ uid: '', ownerUid: '', submittedBy: '' }), false);
  assert.equal(R.pendingReadable({ uid: 'c', ownerUid: null, submittedBy: undefined }), false);
});

test('pendingReply: says it is the waiting copy, with who sent it and whether it is a change', () => {
  const fields = { title: 'Soup', steps: [{ text: 'Cook' }] };
  assert.deepEqual(R.pendingReply({ fields, submittedBy: 'b', submittedByName: 'Bee', submittedAt: 5, edit: true, fp: 'x', photoPath: 'p' }), {
    pending: true, recipe: fields, edit: true, submittedBy: 'b', submittedByName: 'Bee', submittedAt: 5, addedBy: 'b', addedByName: 'Bee',
  });
  assert.deepEqual(R.pendingReply({ fields, tidy: { cleanup: 5 } }).tidy, { cleanup: 5 });
  assert.equal('tidy' in R.pendingReply({ fields, tidy: { nonsense: 5 } }), false);
  assert.deepEqual(R.pendingReply({ fields }), {
    pending: true, recipe: fields, edit: false, submittedBy: null, submittedByName: 'Member', submittedAt: 0, addedBy: null, addedByName: 'Member',
  });
});

test('pendingTileOf: minutes and servings for the tile, as an index entry has them', () => {
  assert.deepEqual(R.pendingTileOf({ title: 'Soup', totalMinutes: 45, servings: 4 }), { m: 45, s: 4 });
  assert.deepEqual(R.pendingTileOf({ title: 'Soup', prepMinutes: 10, cookMinutes: 20 }), { m: 30 });
  assert.deepEqual(R.pendingTileOf({ title: 'Soup' }), {});
  assert.deepEqual(R.pendingTileOf(null), {});
});

test('jpegBytes: a JPEG under 512 KB; anything else is refused', () => {
  const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(100)]);
  assert.equal(R.jpegBytes(jpg.toString('base64')).length, 104);
  assert.equal(R.jpegBytes(Buffer.from('not a jpeg at all').toString('base64')), null);
  assert.equal(R.jpegBytes(Buffer.concat([jpg, Buffer.alloc(600 * 1024)]).toString('base64')), null);
  assert.equal(R.jpegBytes(null), null);
});

test('familyBoxPhotos: only box ids, no repeats, at most 12; only https website photos', () => {
  const id = (n) => n.toString(16).padStart(24, '0');
  const asked = [id(1), id(1), 'nope', 5, ...Array.from({ length: 20 }, (_, i) => id(i + 2))];
  const got = R.photoIdsOf({ ids: asked });
  assert.equal(got.length, R.PHOTOS_MAX);
  assert.equal(got[0], id(1));
  assert.equal(new Set(got).size, got.length);
  assert.deepEqual(R.photoIdsOf({}), []);
  assert.equal(R.webPhotoOf('https://example.com/a.jpg'), 'https://example.com/a.jpg');
  assert.equal(R.webPhotoOf('http://example.com/a.jpg'), null);
  assert.equal(R.webPhotoOf('file:///x.jpg'), null);
  assert.equal(R.webPhotoOf(null), null);
});

// Todd (2026-12-01): "tidy up needs to have a flag on every recipe for what's been done. We don't want people
// accidentally re-running 10000 recipes over and over again".
test('cleanTidy keeps only the known tools with sane times', () => {
  const now = 1_800_000_000_000;
  assert.deepEqual(R.cleanTidy({ cleanup: 5.7, organize: now, simplify_further: 9, junk: 3, simplify: -1, simplify_aggressive: 'x' }, now),
    { cleanup: 5, organize: now, simplify_further: 9 });
  assert.equal(R.cleanTidy({ cleanup: now + 2 * 86400000 }, now), null); // from the far future: refused
  assert.equal(R.cleanTidy({}, now), null);
  assert.equal(R.cleanTidy([1], now), null);
  assert.equal(R.cleanTidy(null, now), null);
  assert.deepEqual(R.TIDY_TOOLS, ['cleanup', 'organize', 'simplify', 'simplify_aggressive', 'simplify_further']);
});

test('tidyMarksOf: box ids only, flags of a repeated id together, at most TIDY_MAX', () => {
  const id = 'a'.repeat(24);
  const m = R.tidyMarksOf({ marks: [{ id, tidy: { cleanup: 1 } }, { id, tidy: { organize: 2 } }, { id: 'nope', tidy: { cleanup: 1 } }, { id: 'b'.repeat(24), tidy: {} }] }, 10);
  assert.deepEqual([...m], [[id, { cleanup: 1, organize: 2 }]]);
  assert.equal(R.tidyMarksOf({ marks: [] }), null);
  assert.equal(R.tidyMarksOf({ marks: Array.from({ length: R.TIDY_MAX + 1 }, () => ({ id, tidy: { cleanup: 1 } })) }), null);
  assert.equal(R.tidyMarksOf({}), null);
});

test("cleanFields keeps a recipe's own tidy flags out of the family copy's fields", () => {
  assert.deepEqual(R.cleanFields({ title: 'Soup', tidy: { cleanup: 1 } }), { title: 'Soup' });
});

// Todd (2026-12-02): "pulls into or from your own box should pull flags and everything as-is (keep original, keep
// changes)". A copy into a box keeps every recipe field, the original steps beside the simplified ones included, and
// the box hands its flags out with the recipe.
test('cleanFields keeps the recipe as it stands: the original steps, the simplified ones and every edit', () => {
  const fields = {
    title: 'Soup', description: 'Edited by hand', ingredients: [{ raw: '1 onion', name: 'onion' }],
    steps: [{ text: 'Chop the onion.' }, { text: 'Simmer for 20 minutes.' }], simplifiedSteps: [{ text: 'Chop and simmer.' }],
    tags: ['quick'], courses: ['DINNER'], protein: 'Chicken', servings: 4, yieldText: '4 bowls', sourceUrl: 'https://x.com/soup',
    sourceName: 'X', prepMinutes: 5, cookMinutes: 20, totalMinutes: 25, photo: 'https://x.com/soup.jpg', createdAt: 1, updatedAt: 2,
  };
  assert.deepEqual(R.cleanFields({ ...fields, tidy: { cleanup: 5 }, rating: 5, favorite: true, notes: 'mine' }), fields);
});

test('boxRecipeOut hands out the flags with the recipe (none: no tidy key)', () => {
  const fields = { title: 'Soup', simplifiedSteps: [{ text: 'Go.' }] };
  assert.deepEqual(R.boxRecipeOut({ fields, addedBy: 'u1', addedByName: 'Ann', tidy: { cleanup: 5, organize: 7, junk: 1 } }),
    { recipe: fields, addedBy: 'u1', addedByName: 'Ann', tidy: { cleanup: 5, organize: 7 } });
  assert.deepEqual(R.boxRecipeOut({ fields }), { recipe: fields, addedBy: null, addedByName: null });
});

test('mergeTidy: a tool done in either is done, the later time kept', () => {
  assert.deepEqual(R.mergeTidy({ cleanup: 5 }, { cleanup: 9, organize: 3 }), { cleanup: 9, organize: 3 });
  assert.deepEqual(R.mergeTidy(null, { simplify: 2 }), { simplify: 2 });
  assert.deepEqual(R.mergeTidy({ simplify: 2 }, undefined), { simplify: 2 });
  assert.equal(R.mergeTidy(null, {}), null);
});
