// Pure tests for functions/groups.js (no emulator): code normalising and the join decision.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');

// groups.js requires firebase-functions / firebase-admin at load time but touches Firestore only inside the handler.
const { normalizeCode, decideJoin, decideInvite, INVITE_ALPHABET, INVITE_LENGTH, MAX_MEMBERS } = require('../functions/groups');

const NOW = 1_800_000_000_000;
const invite = (over = {}) => ({ groupId: 'g1', createdBy: 'own', expiresAt: NOW + 1000, ...over });
const group = (over = {}) => ({ name: 'Fam', inviteCode: 'ABCD2345', members: { own: { role: 'owner' } }, ...over });

describe('groups.js (pure)', () => {
  it('alphabet matches the app: 31 characters, no look-alikes', () => {
    assert.equal(INVITE_ALPHABET.length, 31);
    for (const c of '01ILO') assert.ok(!INVITE_ALPHABET.includes(c), c);
    assert.equal(INVITE_LENGTH, 8);
  });

  it('normalizeCode', () => {
    assert.equal(normalizeCode('abcd-2345'), 'ABCD2345');
    assert.equal(normalizeCode('  ABCD 2345 '), 'ABCD2345');
    for (const bad of ['', 'ABCD234', 'ABCD23456', 'ABCD234O', 'ABCD2341', null, undefined, 42, {}]) {
      assert.equal(normalizeCode(bad), null, String(bad));
    }
  });

  it('decideJoin', () => {
    const base = { code: 'ABCD2345', uid: 'new', now: NOW };
    assert.deepEqual(decideJoin({ ...base, invite: invite(), group: group() }), { ok: true, alreadyMember: false });
    assert.deepEqual(decideJoin({ ...base, uid: 'own', invite: invite(), group: group() }), { ok: true, alreadyMember: true });
    assert.equal(decideJoin({ ...base, invite: null, group: group() }).code, 'not-found');
    assert.equal(decideJoin({ ...base, invite: invite({ expiresAt: NOW }), group: group() }).code, 'failed-precondition');
    assert.equal(decideJoin({ ...base, invite: invite({ expiresAt: undefined }), group: group() }).code, 'failed-precondition');
    assert.equal(decideJoin({ ...base, invite: invite({ expiresAt: { toMillis: () => NOW + 5 } }), group: group() }).ok, true);
    assert.equal(decideJoin({ ...base, invite: invite(), group: null }).code, 'not-found');
    assert.equal(decideJoin({ ...base, invite: invite(), group: group({ inviteCode: 'QRST6789' }) }).code, 'not-found');
    const full = {};
    for (let i = 0; i < MAX_MEMBERS; i++) full[`u${i}`] = { role: 'member' };
    assert.equal(decideJoin({ ...base, invite: invite(), group: group({ members: full }) }).code, 'resource-exhausted');
    assert.equal(decideJoin({ ...base, invite: invite(), group: group({ removedUids: ['new'] }) }).code, 'permission-denied');
    assert.equal(decideJoin({ ...base, invite: invite(), group: group({ removedUids: ['other'] }) }).ok, true);
  });
});

// App 1.0.43: in-app invites (inviteToGroup).
describe('decideInvite (pure)', () => {
  const g = (over = {}) => ({ name: 'Fam', inviteCode: 'ABCD2345', memberUids: ['own', 'ann'], ...over });
  const base = { uid: 'ann', toUid: 'bob', knows: true, invite: invite(), code: 'ABCD2345', now: NOW };

  it('a member may invite someone they share a group or family with', () => {
    assert.deepEqual(decideInvite({ ...base, group: g() }), { ok: true });
  });
  it('refuses: no group, not a member, already in, removed, a stranger, full, no working code', () => {
    assert.equal(decideInvite({ ...base, group: null }).code, 'not-found');
    assert.equal(decideInvite({ ...base, group: g({ memberUids: ['own'] }) }).code, 'permission-denied');
    assert.equal(decideInvite({ ...base, group: g({ memberUids: ['own', 'ann', 'bob'] }) }).code, 'already-exists');
    assert.equal(decideInvite({ ...base, group: g({ removedUids: ['bob'] }) }).code, 'permission-denied');
    assert.equal(decideInvite({ ...base, knows: false, group: g() }).code, 'permission-denied');
    const full = Array.from({ length: MAX_MEMBERS }, (_, i) => (i === 0 ? 'ann' : `m${i}`));
    assert.equal(decideInvite({ ...base, group: g({ memberUids: full }) }).code, 'resource-exhausted');
    assert.equal(decideInvite({ ...base, invite: invite({ expiresAt: NOW - 1 }), group: g() }).code, 'failed-precondition');
    assert.equal(decideInvite({ ...base, invite: null, group: g() }).code, 'failed-precondition');
    assert.equal(decideInvite({ ...base, code: 'ZZZZ2345', group: g() }).code, 'failed-precondition');
  });
});
