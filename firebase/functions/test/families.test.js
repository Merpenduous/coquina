// Family (2026-11-27): the pure decisions in families.js.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('../families');

const DAY = 24 * 60 * 60 * 1000;
const fam = (...uids) => ({ members: Object.fromEntries(uids.map((u) => [u, { name: u }])), memberUids: uids });

test('cleanName trims and squeezes; empty or long is refused', () => {
  assert.equal(F.cleanName('  Our   kitchen '), 'Our kitchen');
  assert.equal(F.cleanName('   '), null);
  assert.equal(F.cleanName('x'.repeat(61)), null);
  assert.equal(F.cleanName(7), null);
});

test('makeCode draws 8 characters from the invite alphabet, evenly (top bytes rejected)', () => {
  const { randomBytes } = require('node:crypto');
  for (let i = 0; i < 200; i++) assert.match(F.makeCode(randomBytes), /^[A-HJKMNP-Z2-9]{8}$/);
  // All bytes >= 248 are skipped: a source that gives only those first must still end with a full code.
  let calls = 0;
  const rigged = (n) => (calls++ === 0 ? Buffer.alloc(n, 250) : Buffer.alloc(n, 0));
  assert.equal(F.makeCode(rigged), 'AAAAAAAA');
});

test('decideFamilyJoin: valid, already a member, expired, unknown, in another family, full', () => {
  const now = 1000 * DAY;
  const invite = { familyId: 'f1', expiresAt: now + DAY };
  assert.deepEqual(F.decideFamilyJoin({ invite, family: fam('a'), membership: null, uid: 'b', now }), { ok: true, alreadyMember: false });
  assert.deepEqual(F.decideFamilyJoin({ invite, family: fam('a', 'b'), membership: { familyId: 'f1' }, uid: 'b', now }), { ok: true, alreadyMember: true });
  assert.equal(F.decideFamilyJoin({ invite: { ...invite, expiresAt: now }, family: fam('a'), uid: 'b', now }).code, 'failed-precondition');
  assert.equal(F.decideFamilyJoin({ invite: null, family: null, uid: 'b', now }).code, 'not-found');
  assert.equal(F.decideFamilyJoin({ invite, family: null, uid: 'b', now }).code, 'not-found');
  const other = F.decideFamilyJoin({ invite, family: fam('a'), membership: { familyId: 'f9' }, uid: 'b', now });
  assert.equal(other.code, 'failed-precondition');
  assert.match(other.message, /already in a family/);
  const full = fam(...Array.from({ length: F.MAX_FAMILY }, (_, i) => `u${i}`));
  assert.equal(F.decideFamilyJoin({ invite, family: full, uid: 'b', now }).code, 'resource-exhausted');
});

// 2026-12-12: someone the owner removed got straight back in with any code still good.
test('decideFamilyJoin: a removed person needs an invite the owner made after the removal', () => {
  const now = 1000 * DAY;
  const family = { ...fam('a', 'c'), removedAt: { b: now - DAY } };
  const old = { familyId: 'f1', expiresAt: now + DAY, createdBy: 'a', createdAt: now - 2 * DAY };
  const refused = F.decideFamilyJoin({ invite: old, family, membership: null, uid: 'b', now });
  assert.equal(refused.code, 'permission-denied');
  assert.equal(refused.message, 'The owner removed you. Ask them for a new invite.');
  // a new code from another member, or one with no record of who made it and when, does not let them back
  assert.equal(F.decideFamilyJoin({ invite: { ...old, createdBy: 'c', createdAt: now }, family, uid: 'b', now }).ok, false);
  assert.equal(F.decideFamilyJoin({ invite: { familyId: 'f1', expiresAt: now + DAY }, family, uid: 'b', now }).ok, false);
  // the owner's new invite does
  assert.deepEqual(F.decideFamilyJoin({ invite: { ...old, createdAt: now }, family, membership: null, uid: 'b', now }), { ok: true, alreadyMember: false });
  // nobody else is held back, and a family from before this has no list at all
  assert.equal(F.decideFamilyJoin({ invite: old, family, membership: null, uid: 'd', now }).ok, true);
  assert.equal(F.removedAtOf(fam('a'), 'b'), null);
  assert.equal(F.removedAtOf(family, 'b'), now - DAY);
  assert.equal(F.mayComeBack({ invite: old, family: fam('a'), uid: 'b' }), true);
});

// Todd (2026-12-01, server #63): only the family's owner removes people; anyone may leave; nobody removes the owner.
test('decideLeave: only the owner removes a member; anyone leaves; the owner is never removed; the last one out', () => {
  const refused = F.decideLeave({ family: fam('a', 'b', 'c'), uid: 'b', target: 'c' });
  assert.equal(refused.code, 'permission-denied');
  assert.equal(refused.message, "Only the family's owner can remove someone.");
  assert.deepEqual(F.decideLeave({ family: fam('a', 'b', 'c'), uid: 'a', target: 'c' }), { ok: true, lastOne: false });
  assert.deepEqual(F.decideLeave({ family: fam('a', 'b', 'c'), uid: 'b', target: 'b' }), { ok: true, lastOne: false });
  assert.deepEqual(F.decideLeave({ family: fam('a', 'b'), uid: 'a', target: 'b' }), { ok: true, lastOne: false });
  assert.equal(F.decideLeave({ family: fam('a', 'b'), uid: 'b', target: 'a' }).code, 'permission-denied');
  assert.deepEqual(F.decideLeave({ family: fam('a', 'b'), uid: 'a', target: 'a' }), { ok: true, lastOne: false });
  assert.deepEqual(F.decideLeave({ family: fam('a'), uid: 'a', target: 'a' }), { ok: true, lastOne: true });
  assert.equal(F.decideLeave({ family: fam('a'), uid: 'z', target: 'a' }).code, 'not-found');
  assert.equal(F.decideLeave({ family: fam('a'), uid: 'a', target: 'z' }).code, 'not-found');
});

test('entitlement: any member with a pack ever bought or on the allowlist; the policy switch', () => {
  assert.equal(F.memberEntitled({ uid: 'a', actions: { bought: 100, used: 0, balance: 100 } }), true);
  assert.equal(F.memberEntitled({ uid: 'a', actions: { bought: 0, used: 5, balance: 0 } }), true);
  assert.equal(F.memberEntitled({ uid: 'a', actions: null }), false);
  assert.equal(F.memberEntitled({ uid: 'a', allowlist: { uids: ['a'] } }), true);
  assert.equal(F.memberEntitled({ uid: 'a', email: 'A@x.com', emailVerified: true, allowlist: { emails: ['a@x.com'] } }), true);
  assert.equal(F.memberEntitled({ uid: 'a', email: 'a@x.com', emailVerified: false, allowlist: { emails: ['a@x.com'] } }), false);
  assert.equal(F.familyEntitled([false, true, false]), true);
  assert.equal(F.familyEntitled([false, false]), false);
  assert.equal(F.familyEntitled([false], 'always'), true);
  assert.equal(F.FAMILY_SYNC_POLICY, 'anyMemberEntitled');
});

// App 1.0.41: the family switcher (several families per person; the current one per account; "Just me").
test('familiesOf reads old records (familyId only) and new ones (familyIds), without repeats', () => {
  const f = require('../families');
  assert.deepEqual(f.familiesOf(null), []);
  assert.deepEqual(f.familiesOf({ familyId: 'a' }), ['a']);
  assert.deepEqual(f.familiesOf({ familyId: 'b', familyIds: ['a', 'b'] }), ['a', 'b']);
  assert.deepEqual(f.familiesOf({ familyIds: ['a'] }), ['a'], 'just me: no current one');
});

test('leaving: the current family moves to another one; just me stays just me; the last one removes the record', () => {
  const f = require('../families');
  assert.deepEqual(f.afterLeaving({ familyId: 'a', familyIds: ['a', 'b'] }, 'a'), { familyIds: ['b'], familyId: 'b', friendGroupIds: [] });
  assert.deepEqual(f.afterLeaving({ familyId: 'a', familyIds: ['a', 'b'] }, 'b'), { familyIds: ['a'], familyId: 'a', friendGroupIds: [] });
  assert.deepEqual(f.afterLeaving({ familyIds: ['a', 'b'] }, 'a'), { familyIds: ['b'], familyId: null, friendGroupIds: [] });
  assert.equal(f.afterLeaving({ familyId: 'a' }, 'a'), null);
});

test('joining another family needs keep (older apps never send it), and at most 5 families', () => {
  const f = require('../families');
  const now = Date.now();
  const invite = { familyId: 'b', expiresAt: now + 1000 };
  const family = { members: { ann: {} } };
  const one = { familyId: 'a', familyIds: ['a'] };
  assert.equal(f.decideFamilyJoin({ invite, family, membership: one, uid: 'bob', now }).ok, false);
  assert.deepEqual(f.decideFamilyJoin({ invite, family, membership: one, uid: 'bob', now, keep: true }),
    { ok: true, alreadyMember: false });
  const five = { familyIds: ['a', 'c', 'd', 'e', 'g'] };
  assert.equal(f.decideFamilyJoin({ invite, family, membership: five, uid: 'bob', now, keep: true }).code,
    'resource-exhausted');
});

test('switching: only to one of your families you are still in, or to just me; pickFamily never names a stranger', () => {
  const f = require('../families');
  const m = { familyId: 'a', familyIds: ['a', 'b'] };
  assert.equal(f.decideSwitch(m, { memberUids: ['bob'] }, 'bob', 'b').ok, true);
  assert.equal(f.decideSwitch(m, { memberUids: ['ann'] }, 'bob', 'b').ok, false, 'removed meanwhile');
  assert.equal(f.decideSwitch(m, { memberUids: ['bob'] }, 'bob', 'zz').ok, false);
  assert.equal(f.decideSwitch(m, null, 'bob', null).ok, true);
  assert.equal(f.pickFamily(m, 'b'), 'b');
  assert.equal(f.pickFamily(m, 'zz'), null);
  assert.equal(f.pickFamily(m, undefined), 'a');
  assert.equal(f.pickFamily({ familyIds: ['a'] }, undefined), null, 'just me');
});

const ts = (ms) => ({ toMillis: () => ms });
const owned = (createdBy, joined, extra = {}) => ({
  createdBy,
  members: Object.fromEntries(Object.entries(joined).map(([u, ms]) => [u, { name: u, joinedAt: ts(ms) }])),
  memberUids: Object.keys(joined),
  ...extra,
});

test('familyOwner: ownerUid, else the creator, else the member who joined first', () => {
  assert.equal(F.familyOwner(owned('a', { a: 1, b: 2 })), 'a');
  assert.equal(F.familyOwner(owned('a', { a: 1, b: 2 }, { ownerUid: 'b' })), 'b');
  assert.equal(F.familyOwner(owned('x', { c: 5, b: 2, d: 9 })), 'b'); // creator left
  assert.equal(F.familyOwner(owned('x', { c: 5, b: 2 }, { ownerUid: 'gone' })), 'b');
  assert.equal(F.familyOwner(fam('b', 'a')), 'a'); // no times: uid order
  assert.equal(F.familyOwner({ members: {} }), null);
  assert.equal(F.familyOwner(null), null);
});

test('decideMemberAdvanced: only the owner, only for another member, on is a boolean', () => {
  const f = owned('a', { a: 1, b: 2 });
  assert.deepEqual(F.decideMemberAdvanced({ family: f, uid: 'a', target: 'b', on: false }), { ok: true });
  assert.deepEqual(F.decideMemberAdvanced({ family: f, uid: 'a', target: 'b', on: true }), { ok: true });
  assert.equal(F.decideMemberAdvanced({ family: f, uid: 'b', target: 'a', on: false }).code, 'permission-denied');
  assert.equal(F.decideMemberAdvanced({ family: f, uid: 'a', target: 'a', on: false }).code, 'invalid-argument');
  assert.equal(F.decideMemberAdvanced({ family: f, uid: 'a', target: 'z', on: false }).code, 'not-found');
  assert.equal(F.decideMemberAdvanced({ family: f, uid: 'z', target: 'b', on: false }).code, 'not-found');
  assert.equal(F.decideMemberAdvanced({ family: f, uid: 'a', target: 'b', on: 'no' }).code, 'invalid-argument');
  assert.equal(F.decideMemberAdvanced({ family: null, uid: 'a', target: 'b', on: false }).code, 'not-found');
});

test('ownerSwitchedOff: listed in any of their families, still a member, never the owner', () => {
  const f = owned('a', { a: 1, b: 2 }, { advancedOffUids: ['b'] });
  assert.equal(F.ownerSwitchedOff('b', [f]), true);
  assert.equal(F.ownerSwitchedOff('b', [null, owned('a', { a: 1, b: 2 }), f]), true);
  assert.equal(F.ownerSwitchedOff('b', [owned('a', { a: 1, b: 2 })]), false);
  assert.equal(F.ownerSwitchedOff('a', [owned('a', { a: 1 }, { advancedOffUids: ['a'] })]), false);
  assert.equal(F.ownerSwitchedOff('b', [owned('a', { a: 1 }, { advancedOffUids: ['b'] })]), false); // left
  assert.equal(F.ownerSwitchedOff('b', []), false);
  assert.deepEqual(F.advancedOffUids({ advancedOffUids: ['b', 3, ''] }), ['b']);
});

// 2026-12-02 (privacy review PR-2): the last member out deletes everything under the family (deleteFamilyData is a
// recursive delete). This list documents what is there; it must name every family subcollection the rules open and
// every one the functions and apps write, so a new collection is a conscious addition.
test('DATA_COLLECTIONS names every family subcollection in firestore.rules and in the functions', () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const rules = fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8');
  const start = rules.indexOf('match /families/{fid} {');
  assert.ok(start > 0);
  // the families block: up to the next top-level section comment
  const block = rules.slice(start, rules.indexOf('// ----', start));
  const named = new Set();
  for (const m of block.matchAll(/match \/([A-Za-z]+)\//g)) if (m[1] !== 'families') named.add(m[1]);
  for (const m of block.matchAll(/collection in \[([^\]]+)\]/g)) for (const n of m[1].match(/'([A-Za-z]+)'/g)) named.add(n.slice(1, -1));
  const code = ['families.js', 'familyBox.js', 'familyRecipes.js', 'familyNotify.js', 'lib/deleteAccount.js']
    .map((f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8')).join('\n');
  for (const m of code.matchAll(/families\/\$\{[a-zA-Z]+\}\/([A-Za-z]+)/g)) named.add(m[1]);
  for (const m of code.matchAll(/const (?:BOX|INDEX|PENDING|BOXES) = '([A-Za-z]+)'/g)) named.add(m[1]);
  assert.ok(named.has('pantry') && named.has('notify') && named.has('familyBoxPending'), [...named].join(','));
  for (const c of named) assert.ok(F.DATA_COLLECTIONS.includes(c), `${c} is missing from DATA_COLLECTIONS`);
});
