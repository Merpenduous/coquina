// Designate owner (2026-12-02): the pure decisions in owners.js (transferGroupOwner).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const O = require('../owners');

const fam = (owner, ...uids) => ({ ownerUid: owner, members: Object.fromEntries(uids.map((u) => [u, { name: u }])), memberUids: uids });
const cls = (owner, ...uids) => ({
  ownerUid: owner, memberUids: uids,
  members: Object.fromEntries(uids.map((u) => [u, { name: u, role: u === owner ? 'owner' : 'member' }])),
});
const pairs = (list) => Object.fromEntries(list.map(([p, v]) => [p.toString(), v]));

test('decideTransfer: the owner hands a family, friend group or class to another member', () => {
  assert.deepEqual(O.decideTransfer({ collection: 'families', doc: fam('a', 'a', 'b'), uid: 'a', to: 'b' }), { ok: true, already: false });
  assert.deepEqual(O.decideTransfer({ collection: 'families', doc: { ...fam('a', 'a', 'b'), kind: 'friends' }, uid: 'a', to: 'b' }), { ok: true, already: false });
  assert.deepEqual(O.decideTransfer({ collection: 'groups', doc: cls('a', 'a', 'b'), uid: 'a', to: 'b' }), { ok: true, already: false });
});

test('decideTransfer: an older family without ownerUid is its creator\'s', () => {
  const d = { createdBy: 'a', members: { a: {}, b: {} }, memberUids: ['a', 'b'] };
  assert.equal(O.decideTransfer({ collection: 'families', doc: d, uid: 'a', to: 'b' }).ok, true);
  assert.equal(O.decideTransfer({ collection: 'families', doc: d, uid: 'b', to: 'a' }).code, 'permission-denied');
});

test('decideTransfer refuses: no group, not a member, not the owner, yourself, target not a member', () => {
  const f = fam('a', 'a', 'b');
  assert.equal(O.decideTransfer({ collection: 'families', doc: null, uid: 'a', to: 'b' }).code, 'not-found');
  assert.equal(O.decideTransfer({ collection: 'families', doc: f, uid: 'z', to: 'b' }).code, 'not-found');
  assert.equal(O.decideTransfer({ collection: 'families', doc: f, uid: 'b', to: 'b' }).code, 'permission-denied');
  assert.equal(O.decideTransfer({ collection: 'families', doc: f, uid: 'b', to: 'a' }).code, 'permission-denied');
  assert.equal(O.decideTransfer({ collection: 'families', doc: f, uid: 'a', to: 'a' }).code, 'failed-precondition');
  assert.equal(O.decideTransfer({ collection: 'families', doc: f, uid: 'a', to: 'z' }).code, 'not-found');
  // in the members map but not memberUids (or the other way round) is not a member
  assert.equal(O.decideTransfer({ collection: 'families', doc: { ...f, memberUids: ['a'] }, uid: 'a', to: 'b' }).code, 'not-found');
  assert.equal(O.decideTransfer({ collection: 'groups', doc: cls('a', 'a', 'b'), uid: 'b', to: 'a' }).code, 'permission-denied');
  assert.match(O.decideTransfer({ collection: 'groups', doc: cls('a', 'a'), uid: 'a', to: 'z' }).message, /isn't in the group/);
});

test('decideTransfer: a retry after it worked answers already (only for that caller and that new owner)', () => {
  const done = { ...fam('b', 'a', 'b', 'c'), lastOwnerTransfer: { from: 'a', to: 'b' } };
  assert.deepEqual(O.decideTransfer({ collection: 'families', doc: done, uid: 'a', to: 'b' }), { ok: true, already: true });
  assert.equal(O.decideTransfer({ collection: 'families', doc: done, uid: 'a', to: 'c' }).code, 'permission-denied');
  assert.equal(O.decideTransfer({ collection: 'families', doc: done, uid: 'c', to: 'b' }).code, 'permission-denied');
});

test('transferWrites: families move ownerUid (and take the new owner off advancedOffUids); classes move both roles', () => {
  const f = { ...fam('a', 'a', 'b', 'c'), advancedOffUids: ['b', 'c'] };
  const w = pairs(O.transferWrites({ collection: 'families', doc: f, from: 'a', to: 'b', at: 7 }));
  assert.deepEqual(w, { ownerUid: 'b', lastOwnerTransfer: { from: 'a', to: 'b', at: 7 }, advancedOffUids: ['c'] });
  const w2 = pairs(O.transferWrites({ collection: 'families', doc: fam('a', 'a', 'b'), from: 'a', to: 'b', at: 7 }));
  assert.deepEqual(Object.keys(w2), ['ownerUid', 'lastOwnerTransfer']);
  const g = pairs(O.transferWrites({ collection: 'groups', doc: cls('a', 'a', 'b'), from: 'a', to: 'b', at: 7 }));
  assert.deepEqual(g, { ownerUid: 'b', lastOwnerTransfer: { from: 'a', to: 'b', at: 7 }, 'members.b.role': 'owner', 'members.a.role': 'member' });
});

test('kindOf and KINDS', () => {
  assert.equal(O.kindOf('families', {}), 'family');
  assert.equal(O.kindOf('families', { kind: 'friends' }), 'friends');
  assert.equal(O.kindOf('groups', {}), 'class');
  assert.equal(O.KINDS.friends, 'families');
  assert.equal(O.KINDS.class, 'groups');
});
