// Pure tests for the Friend Group kind (functions/families.js, no emulator): a families/{fid} doc with kind 'friends'
// that shares only the recipe box. It lives in familyMembers/{uid}.friendGroupIds, is never the current family, sits
// beside a family without asking anyone to leave it, and nobody can switch off anyone's advanced features in it.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');

const {
  isFriends, askedKind, friendGroupsOf, ownerSwitchedOff, decideMemberAdvanced, decideFamilyJoin, afterLeaving,
  pickFamily, decideSwitch, familiesOf, FRIENDS, MAX_FRIEND_GROUPS,
} = require('../functions/families');
const { fromBoxOf } = require('../functions/familyRecipes');

const NOW = 1_800_000_000_000;
const members = { own: { joinedAt: 1 }, bob: { joinedAt: 2 } };
const family = (over = {}) => ({ name: 'Clarks', ownerUid: 'own', members, memberUids: ['own', 'bob'], ...over });
const friends = (over = {}) => family({ name: 'Life Together', kind: FRIENDS, ...over });
const invite = { familyId: 'lt', expiresAt: NOW + 1000 };

describe('friend group (pure)', () => {
  it('fromBox: only a well-formed {familyId, id} counts', () => {
    assert.deepEqual(fromBoxOf({ familyId: 'f1', id: 'eae7765f0c0eea6ed121485a' }), { familyId: 'f1', id: 'eae7765f0c0eea6ed121485a' });
    assert.equal(fromBoxOf({ familyId: 'f/1', id: 'eae7765f0c0eea6ed121485a' }), null);
    assert.equal(fromBoxOf({ familyId: 'f1', id: '../x' }), null);
    assert.equal(fromBoxOf(null), null);
  });

  it('only kind "friends" is a friend group; anything else is a family', () => {
    assert.equal(isFriends(friends()), true);
    assert.equal(isFriends(family()), false);
    assert.equal(isFriends(family({ kind: 'family' })), false);
    assert.equal(isFriends(null), false);
    assert.equal(askedKind({ kind: 'friends' }), 'friends');
    assert.equal(askedKind({ kind: 'class' }), null);
    assert.equal(askedKind(undefined), null);
  });

  it('friend groups are their own list and never count as families', () => {
    const m = { familyId: 'clarks', familyIds: ['clarks'], friendGroupIds: ['lt', 'lt', '', 7] };
    assert.deepEqual(friendGroupsOf(m), ['lt']);
    assert.deepEqual(familiesOf(m), ['clarks']);
    assert.deepEqual(friendGroupsOf(null), []);
  });

  it("an owner's off switch never reaches a friend", () => {
    assert.equal(ownerSwitchedOff('bob', [family({ advancedOffUids: ['bob'] })]), true, 'families keep the switch');
    assert.equal(ownerSwitchedOff('bob', [friends({ advancedOffUids: ['bob'] })]), false);
    assert.equal(ownerSwitchedOff('bob', [friends({ advancedOffUids: ['bob'] }), family({ advancedOffUids: ['bob'] })]), true);
  });

  it('setMemberAdvanced is refused in a friend group, even for its owner', () => {
    const d = decideMemberAdvanced({ family: friends(), uid: 'own', target: 'bob', on: false });
    assert.equal(d.ok, false);
    assert.equal(d.code, 'failed-precondition');
    assert.equal(decideMemberAdvanced({ family: family(), uid: 'own', target: 'bob', on: false }).ok, true);
  });

  it('joining a friend group keeps your family; joining a second family still asks', () => {
    const membership = { familyId: 'clarks', familyIds: ['clarks'] };
    assert.deepEqual(decideFamilyJoin({ invite, family: friends({ members: { own: {} } }), membership, uid: 'cat', now: NOW }),
      { ok: true, alreadyMember: false });
    const fam = decideFamilyJoin({ invite, family: family({ members: { own: {} } }), membership, uid: 'cat', now: NOW });
    assert.equal(fam.ok, false);
    assert.match(fam.message, /already in a family/);
  });

  it('friend groups have their own limit; five families do not block one', () => {
    const lots = Array.from({ length: MAX_FRIEND_GROUPS }, (_, i) => `g${i}`);
    const full = decideFamilyJoin({ invite, family: friends({ members: { own: {} } }), membership: { friendGroupIds: lots }, uid: 'cat', now: NOW });
    assert.equal(full.code, 'resource-exhausted');
    const fams = decideFamilyJoin({ invite, family: friends({ members: { own: {} } }), membership: { familyId: 'a', familyIds: ['a', 'b', 'c', 'd', 'e'] }, uid: 'cat', now: NOW });
    assert.equal(fams.ok, true);
    const expired = decideFamilyJoin({ invite: { ...invite, expiresAt: NOW - 1 }, family: friends(), membership: null, uid: 'cat', now: NOW });
    assert.equal(expired.ok, false);
  });

  it('leaving: a friend group never becomes current, and the record stays while anything is left', () => {
    const m = { familyId: 'clarks', familyIds: ['clarks'], friendGroupIds: ['lt'] };
    assert.deepEqual(afterLeaving(m, 'clarks'), { familyIds: [], familyId: null, friendGroupIds: ['lt'] });
    assert.deepEqual(afterLeaving(m, 'lt'), { familyIds: ['clarks'], familyId: 'clarks', friendGroupIds: [] });
    assert.equal(afterLeaving({ friendGroupIds: ['lt'] }, 'lt'), null);
    assert.equal(afterLeaving({ familyId: 'clarks', familyIds: ['clarks'] }, 'clarks'), null);
  });

  it('a call names a friend group to use it; it is never picked by default and never switched to', () => {
    const m = { familyId: 'clarks', familyIds: ['clarks'], friendGroupIds: ['lt'] };
    assert.equal(pickFamily(m, 'lt'), 'lt');
    assert.equal(pickFamily(m, undefined), 'clarks');
    assert.equal(pickFamily({ friendGroupIds: ['lt'] }, undefined), null);
    assert.equal(pickFamily(m, 'nope'), null);
    const sw = decideSwitch(m, friends(), 'own', 'lt');
    assert.equal(sw.ok, false);
    assert.match(sw.message, /friend group/);
  });
});
