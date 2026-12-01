// Pure tests (no emulator) for in-app invites, 2026-12-01: familyInviteTo's decision (families.js) and inviteByEmail's
// decisions (invites.js). The point of inviteByEmail is that nothing the caller sees depends on the person asked about.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');

const { decideFamilyInviteTo, MAX_FAMILY } = require('../functions/families');
const { normalizeEmail, decideGroupSender, decideFamilySender, shouldDeliver } = require('../functions/invites');

const NOW = 1_800_000_000_000;
const fam = (over = {}) => ({ name: 'Clarks', createdBy: 'ann', ownerUid: 'ann', members: { ann: {}, bob: {} }, ...over });

describe('decideFamilyInviteTo (pure)', () => {
  it('the owner may invite someone they already share a group or family with', () => {
    assert.deepEqual(decideFamilyInviteTo({ family: fam(), uid: 'ann', toUid: 'cat', knows: true }), { ok: true });
  });
  it('refuses: not in it, not the owner, already in, a stranger, full', () => {
    const code = (o) => decideFamilyInviteTo({ family: fam(), uid: 'ann', toUid: 'cat', knows: true, ...o }).code;
    assert.equal(code({ family: null }), 'not-found');
    assert.equal(code({ uid: 'zed' }), 'not-found');
    assert.equal(code({ uid: 'bob' }), 'permission-denied');
    assert.equal(code({ toUid: 'bob' }), 'already-exists');
    assert.equal(code({ knows: false }), 'permission-denied');
    const members = Object.fromEntries(Array.from({ length: MAX_FAMILY }, (_, i) => [i === 0 ? 'ann' : `m${i}`, {}]));
    assert.equal(code({ family: fam({ members }) }), 'resource-exhausted');
  });
  it('an older family without ownerUid: its creator is the owner', () => {
    assert.equal(decideFamilyInviteTo({ family: fam({ ownerUid: undefined }), uid: 'ann', toUid: 'cat', knows: true }).ok, true);
    assert.equal(decideFamilyInviteTo({ family: fam({ ownerUid: undefined }), uid: 'bob', toUid: 'cat', knows: true }).ok, false);
  });
});

describe('inviteByEmail (pure)', () => {
  it('normalizeEmail', () => {
    assert.equal(normalizeEmail(' Ann@Example.COM '), 'ann@example.com');
    for (const bad of ['', 'ann', 'ann@', '@x.com', 'a b@x.com', 'ann@x', null, 7, `${'a'.repeat(250)}@x.com`]) {
      assert.equal(normalizeEmail(bad), null, String(bad));
    }
  });

  const group = (over = {}) => ({ name: 'Supper', inviteCode: 'ABCD2345', memberUids: ['mem', 'own'], ...over });
  const invite = { groupId: 'g1', expiresAt: NOW + 1000 };
  it('decideGroupSender looks only at the caller and the group', () => {
    const d = (o) => decideGroupSender({ group: group(), uid: 'mem', invite, code: 'ABCD2345', now: NOW, ...o });
    assert.deepEqual(d({}), { ok: true });
    assert.equal(d({ group: null }).code, 'not-found');
    assert.equal(d({ uid: 'zed' }).code, 'permission-denied');
    assert.equal(d({ invite: { ...invite, expiresAt: NOW - 1 } }).code, 'failed-precondition');
    assert.equal(d({ code: 'QRST6789' }).code, 'failed-precondition');
    assert.equal(d({ group: group({ memberUids: Array.from({ length: 50 }, (_, i) => (i ? `m${i}` : 'mem')) }) }).code, 'resource-exhausted');
  });
  it('decideFamilySender: owner only', () => {
    assert.deepEqual(decideFamilySender({ family: fam(), uid: 'ann' }), { ok: true });
    assert.equal(decideFamilySender({ family: fam(), uid: 'bob' }).code, 'permission-denied');
    assert.equal(decideFamilySender({ family: fam(), uid: 'zed' }).code, 'not-found');
  });
  it('shouldDeliver: only to a verified, enabled account that is not you, not in, not removed', () => {
    const t = (o = {}) => ({ uid: 'cat', emailVerified: true, disabled: false, ...o });
    const base = { uid: 'mem', memberUids: ['mem'], removedUids: ['eve'] };
    assert.equal(shouldDeliver({ ...base, target: t() }), true);
    assert.equal(shouldDeliver({ ...base, target: null }), false);
    assert.equal(shouldDeliver({ ...base, target: t({ emailVerified: false }) }), false);
    assert.equal(shouldDeliver({ ...base, target: t({ disabled: true }) }), false);
    assert.equal(shouldDeliver({ ...base, target: t({ uid: 'mem' }) }), false);
    assert.equal(shouldDeliver({ ...base, target: t({ uid: 'eve' }) }), false);
    assert.equal(shouldDeliver({ ...base, memberUids: ['mem', 'cat'], target: t() }), false);
  });
});
