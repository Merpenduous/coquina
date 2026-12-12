// Family (Todd, 2026-11-27 15:45Z "Invite to family"): people keep their own accounts and recipe boxes and share one
// meal plan, one grocery list and a meal wishes list under families/{fid}/. Flat on purpose (Todd: "everyone can do it
// all"): no roles and no owner-only actions; any member invites, renames, removes a member; anyone leaves.
// One exception (Todd, 2026-11-30 "family owner can turn advanced features on or off by person"): the family's OWNER
// (familyOwner below: the creator, or after they leave the longest-standing member) may switch advanced features off
// for any other member (families/{fid}.advancedOffUids, written only here by setMemberAdvanced; aiRequest refuses a
// member listed there). So the owner can't be removed by anyone but themselves.
//
// Every MEMBERSHIP change happens here, with the Admin SDK, so the rules stay simple and a person is in at most one
// family (familyMembers/{uid} is the single record of which):
//   createFamily({name})   -> {familyId}
//   familyInvite({})       -> {code, expiresAt, link}           any member; familyInvites/{code}, 14 days
//   joinFamily({code})     -> {familyId, name, alreadyMember}
//   leaveFamily({uid?})    -> {left, familyDeleted}             no uid = yourself; a uid = remove that member
//   familyStatus({})       -> {familyId, entitled}              recomputes families/{fid}.entitled
//   switchFamily({familyId}) -> {familyId}                       app 1.0.41: which family is CURRENT (null = just me)
//   setMemberAdvanced({familyId?, uid, on}) -> {uid, on}          owner only: advanced features on/off for one member
//   familyInviteTo({toUid, familyId?}) -> {ok}                    owner only: an invite inside the invitee's app
//
// Family switcher (Todd OK'd 2026-11-28 12:58Z): a person may be in several families (at most MAX_FAMILIES_PER_PERSON).
// familyMembers/{uid} = {familyId: the CURRENT one (absent = "Just me"), familyIds: [every family], joinedAt}. The
// current family is per ACCOUNT: it follows the person's own phones, never another member's. Older apps read only
// familyId and never send `keep`, so for them nothing changes: create/join still refuse while already in a family.
// Entitlement (Todd on the card, 15:47Z): "one pack covers the family" = the family's shared data syncs when ANY member
// has ever bought a pack or is on the family allowlist. Advanced-feature actions stay per person (aiRequest, untouched).
// The switch is FAMILY_SYNC_POLICY below (and FamilySync.policy in the app).
// AI economics review (Todd 2026-12-02, "your recommendations"): no longer for ever. The family syncs for
// FAMILY_SYNC.months after its LAST pack purchase (any member's), with families that already synced grandfathered
// (lib/familySync.js); familyStatus writes families/{fid}.syncUntil next to entitled. Starting a family still needs a
// pack ever bought (memberEntitled, unchanged).
//
// Friend Group (Todd, 2026-12-01: "functionally a family group, but no one can limit or use each other's advanced
// features"; then "Friend Group doesn't share meal plan or grocery list (only recipe box)"): a families/{fid} doc with
// kind 'friends' (no kind = a family). It shares the family recipe box (each member's list + the group's own box) and
// nothing else: no plan, grocery list or meal wishes, so it is never anyone's CURRENT family. It is kept in its own
// list, familyMembers/{uid}.friendGroupIds (at most MAX_FRIEND_GROUPS), so familyIds, familyId and the app's family
// switcher only ever name real families, and joining one never asks you to leave your family. Nobody limits anyone:
// setMemberAdvanced is refused there, and its advancedOffUids / advancedOff never turn anyone off.
'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, PATHS, WEB_ORIGINS, FAMILY_SYNC } = require('./config');
const familySync = require('./lib/familySync');
const { nameOfToken } = require('./lib/personName');
const { normalizeCode, INVITE_ALPHABET, INVITE_LENGTH } = require('./groups');

/** People in one family: config.js FAMILY_SYNC.maxMembers (20), one value a later review can retune. */
const MAX_FAMILY = FAMILY_SYNC.maxMembers;
const MAX_FAMILIES_PER_PERSON = 5;
const INVITE_DAYS = 14;
const DAY_MS = 24 * 60 * 60 * 1000;
// Todd (18:36Z): invite links point at the web app; the old recipe-14bb2.web.app/family/ links still open the app.
// Todd, 2026-12-03: the site moved to coquina.cooking. coquina.classical.coffee/family/CODE links already sent 301 there
// (web/src/worker.js) and the app still reads them (core FamilyLinks.LEGACY_LINK_BASES).
const LINK_BASE = 'https://coquina.cooking/family/';
// 'boxes' (2026-12-01): each member's family recipe box list (familyBox.js). 'pantry' (2026-12-01): the family pantry.
// 'notify' (familyNotify.js): a member's waiting "added to the list" burst. The last one out deletes ALL of them
// (deleteFamilyData deletes everything under the family, so a collection added later can't be missed); this list is
// what the tests check against firestore.rules and the functions that write under families/{fid}.
const DATA_COLLECTIONS = ['plan', 'grocery', 'pantry', 'mealWishes', 'recipes', 'boxes', 'familyBox', 'familyBoxIndex', 'familyBoxPending', 'notify'];

/** 'anyMemberEntitled' (Todd's choice) or 'always' (every family syncs). One switch, mirrored in the app. */
const FAMILY_SYNC_POLICY = 'anyMemberEntitled';

/** families/{fid}.kind for a Friend Group; anything else (or none) is a family. */
const FRIENDS = 'friends';
const MAX_FRIEND_GROUPS = 5;
const isFriends = (family) => !!family && family.kind === FRIENDS;
/** The kind a createFamily call asked for: 'friends' or null (a family). */
const askedKind = (data) => (data && data.kind === FRIENDS ? FRIENDS : null);

/** Every friend group a membership record names (familyMembers/{uid}.friendGroupIds). */
function friendGroupsOf(membership) {
  const ids = membership && Array.isArray(membership.friendGroupIds) ? membership.friendGroupIds : [];
  return ids.filter((id, i) => typeof id === 'string' && id && ids.indexOf(id) === i);
}

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
// Todd (17:40Z): the web app calls these too, so its two origins are allowed (CORS); nothing else is.
const callOpts = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS };

function toMillis(v) {
  if (v == null) return null;
  if (typeof v === 'number') return v;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  return null;
}

/** Every family a membership record names (the current one included; an older record has only familyId). */
function familiesOf(membership) {
  const out = [];
  const ids = membership && Array.isArray(membership.familyIds) ? membership.familyIds : [];
  for (const id of ids) if (typeof id === 'string' && id && !out.includes(id)) out.push(id);
  const cur = membership && membership.familyId;
  if (typeof cur === 'string' && cur && !out.includes(cur)) out.push(cur);
  return out;
}

/** Pure: the membership record after [fid] is left: the current family moves to another one (or the record goes). */
function afterLeaving(membership, fid) {
  const rest = familiesOf(membership).filter((id) => id !== fid);
  const friends = friendGroupsOf(membership).filter((id) => id !== fid);
  if (rest.length === 0 && friends.length === 0) return null;
  const cur = membership && membership.familyId;
  const justMe = !(typeof cur === 'string' && cur) || rest.length === 0;
  return { familyIds: rest, familyId: justMe ? null : (cur === fid ? rest[0] : cur), friendGroupIds: friends };
}

/** "  Our kitchen " -> "Our kitchen"; null when empty or too long. */
function cleanName(input) {
  if (typeof input !== 'string') return null;
  const name = input.replace(/\s+/g, ' ').trim();
  return name.length >= 1 && name.length <= 60 ? name : null;
}

/** A fresh invite code from [randomBytes] (crypto): 8 characters from the invite alphabet. */
function makeCode(randomBytes) {
  const bytes = randomBytes(INVITE_LENGTH * 2);
  let out = '';
  for (let i = 0; out.length < INVITE_LENGTH && i < bytes.length; i++) {
    const b = bytes[i];
    // 31 letters: reject the top of the byte range so every character is equally likely.
    if (b < 248) out += INVITE_ALPHABET[b % INVITE_ALPHABET.length];
  }
  return out.length === INVITE_LENGTH ? out : makeCode(randomBytes);
}

/** Pure: may [uid] join with this invite? {ok, alreadyMember} or {ok:false, code, message}. */
function decideFamilyJoin({ invite, family, membership, uid, now, keep = false }) {
  if (!invite || typeof invite.familyId !== 'string') {
    return { ok: false, code: 'not-found', message: "That invite code isn't valid." };
  }
  const expiresAt = toMillis(invite.expiresAt);
  if (expiresAt == null || expiresAt <= now) {
    return { ok: false, code: 'failed-precondition', message: 'That invite has expired.' };
  }
  if (!family) return { ok: false, code: 'not-found', message: "That invite code isn't valid." };
  const members = family.members || {};
  if (Object.prototype.hasOwnProperty.call(members, uid)) return { ok: true, alreadyMember: true };
  if (!mayComeBack({ invite, family, uid })) {
    return { ok: false, code: 'permission-denied', message: REMOVED_MESSAGE };
  }
  if (isFriends(family)) {
    // A friend group sits beside your family and any other friend groups: nothing to leave first.
    if (friendGroupsOf(membership).filter((id) => id !== invite.familyId).length >= MAX_FRIEND_GROUPS) {
      return { ok: false, code: 'resource-exhausted', message: `You can be in up to ${MAX_FRIEND_GROUPS} friend groups.` };
    }
    if (Object.keys(members).length >= MAX_FAMILY) {
      return { ok: false, code: 'resource-exhausted', message: 'That friend group is full.' };
    }
    return { ok: true, alreadyMember: false };
  }
  const mine = familiesOf(membership).filter((id) => id !== invite.familyId);
  if (mine.length > 0 && !keep) {
    return { ok: false, code: 'failed-precondition', message: "You're already in a family. Leave it first." };
  }
  if (mine.length >= MAX_FAMILIES_PER_PERSON) {
    return { ok: false, code: 'resource-exhausted', message: `You can be in up to ${MAX_FAMILIES_PER_PERSON} families.` };
  }
  if (Object.keys(members).length >= MAX_FAMILY) {
    return { ok: false, code: 'resource-exhausted', message: 'That family is full.' };
  }
  return { ok: true, alreadyMember: false };
}

/** Pure: may [uid] take [target] out of the family? {ok, lastOne} or {ok:false, code, message}. */
function decideLeave({ family, uid, target }) {
  const members = (family && family.members) || {};
  if (!family || !Object.prototype.hasOwnProperty.call(members, uid)) {
    return { ok: false, code: 'not-found', message: "You're not in that family." };
  }
  if (!Object.prototype.hasOwnProperty.call(members, target)) {
    return { ok: false, code: 'not-found', message: "That person isn't in the family." };
  }
  if (target !== uid && target === familyOwner(family)) {
    return { ok: false, code: 'permission-denied', message: "The family's owner can't be removed. They can leave themselves." };
  }
  // Todd (2026-12-01): "only the family owner should be able to remove people from the family". Anyone may leave.
  if (target !== uid && uid !== familyOwner(family)) {
    return { ok: false, code: 'permission-denied', message: "Only the family's owner can remove someone." };
  }
  return { ok: true, lastOne: Object.keys(members).length <= 1 };
}

const REMOVED_MESSAGE = 'The owner removed you. Ask them for a new invite.';

/** Pure: when the owner removed [uid] from [family] (families/{fid}.removedAt.{uid}), epoch ms, or null if never. */
function removedAtOf(family, uid) {
  const map = family && family.removedAt;
  if (!map || typeof map !== 'object' || !Object.prototype.hasOwnProperty.call(map, uid)) return null;
  return toMillis(map[uid]);
}

/**
 * Pure (2026-12-12): may [uid] join [family] with [invite]? Someone the owner removed used to get straight back in
 * with any code still good (codes last 14 days, work many times and any member can make one), reading the family's
 * plan, list, pantry and box again. Now only an invite the OWNER made AFTER the removal lets them back; a person who
 * left by themselves was never barred. Older families have no removedAt: nobody is barred.
 */
function mayComeBack({ invite, family, uid }) {
  const removedAt = removedAtOf(family, uid);
  if (removedAt == null) return true;
  const made = toMillis(invite && invite.createdAt);
  return invite.createdBy === familyOwner(family) && made != null && made > removedAt;
}

/**
 * Pure (Todd, 2026-11-30): the family's owner uid, or null when it has no members. `ownerUid` when set and still a
 * member, else the creator (`createdBy`) while they are a member, else the member who joined first (ties: uid order).
 */
function familyOwner(family) {
  const members = (family && family.members) || {};
  const uids = Object.keys(members);
  if (uids.length === 0) return null;
  for (const k of ['ownerUid', 'createdBy']) {
    const v = family[k];
    if (typeof v === 'string' && uids.includes(v)) return v;
  }
  const joined = (u) => {
    const ms = toMillis(members[u] && members[u].joinedAt);
    return ms == null ? Number.MAX_SAFE_INTEGER : ms;
  };
  return uids.sort((a, b) => joined(a) - joined(b) || (a < b ? -1 : a > b ? 1 : 0))[0];
}

/**
 * Pure (Todd, 2026-12-01: "if a family owner leaves a family, assign to the next longest standing member"): the owner
 * once [leaving] is out. When the owner leaves, the member who joined earliest of those left (ties: uid order);
 * otherwise the current owner. Null when nobody is left. Stored as ownerUid so the rules can check it.
 */
function ownerAfterLeaving(family, leaving) {
  const members = { ...((family && family.members) || {}) };
  const wasOwner = familyOwner(family) === leaving;
  delete members[leaving];
  if (Object.keys(members).length === 0) return null;
  if (!wasOwner) return familyOwner({ ...family, members });
  return familyOwner({ members });
}

/** Pure: the members the owner switched advanced features off for (families/{fid}.advancedOffUids). */
function advancedOffUids(family) {
  const v = family && family.advancedOffUids;
  return Array.isArray(v) ? v.filter((u) => typeof u === 'string' && u) : [];
}

/** Pure: may [uid] switch advanced features [on]/off for [target] in [family]? {ok:true} or {ok:false, code, message}. */
function decideMemberAdvanced({ family, uid, target, on }) {
  const members = (family && family.members) || {};
  if (!family || !Object.prototype.hasOwnProperty.call(members, uid)) {
    return { ok: false, code: 'not-found', message: "You're not in that family." };
  }
  if (typeof on !== 'boolean' || typeof target !== 'string' || !target) {
    return { ok: false, code: 'invalid-argument', message: 'Say who, and on or off.' };
  }
  if (!Object.prototype.hasOwnProperty.call(members, target)) {
    return { ok: false, code: 'not-found', message: "That person isn't in the family." };
  }
  if (isFriends(family)) {
    return { ok: false, code: 'failed-precondition', message: 'In a friend group, everyone keeps their own advanced features.' };
  }
  if (familyOwner(family) !== uid) {
    return { ok: false, code: 'permission-denied', message: "Only the family's owner can do that." };
  }
  if (target === uid) {
    return { ok: false, code: 'invalid-argument', message: 'Use your own Advanced features switch for yourself.' };
  }
  return { ok: true };
}

/** Pure: is [uid] switched off by the owner of any of [families] (family docs, nulls allowed)? */
function ownerSwitchedOff(uid, families) {
  return families.some((f) => f && !isFriends(f) && Object.prototype.hasOwnProperty.call(f.members || {}, uid)
    && advancedOffUids(f).includes(uid) && familyOwner(f) !== uid);
}

/** aiRequest's check: has a family owner switched advanced features off for [uid]? */
async function advancedOffByOwner(uid) {
  const mine = await memberRef(uid).get();
  const ids = familiesOf(mine.exists ? mine.data() : null);
  if (ids.length === 0) return false;
  const snaps = await Promise.all(ids.map((id) => familyRef(id).get()));
  return ownerSwitchedOff(uid, snaps.map((s) => (s.exists ? s.data() : null)));
}

/** Pure: one member's entitlement from their ledger and the allowlist (same test as the app's CloudSyncGate). */
function memberEntitled({ uid, email, emailVerified, actions, allowlist }) {
  const n = (k) => (actions && typeof actions[k] === 'number' ? actions[k] : 0);
  if (n('bought') > 0 || n('used') > 0 || n('balance') > 0) return true;
  if (allowlist) {
    const uids = Array.isArray(allowlist.uids) ? allowlist.uids : [];
    if (uids.includes(uid)) return true;
    const emails = Array.isArray(allowlist.emails) ? allowlist.emails.map((e) => String(e).trim().toLowerCase()) : [];
    if (email && emailVerified === true && emails.includes(String(email).trim().toLowerCase())) return true;
  }
  return false;
}

/** Pure: does the family sync, given each member's entitlement? */
function familyEntitled(memberFlags, policy = FAMILY_SYNC_POLICY) {
  if (policy === 'always') return true;
  return memberFlags.some(Boolean);
}

/** The member entry (never trusts names sent by the client), like groups.memberEntry without a role. */
function memberEntry(auth) {
  const token = auth.token || {};
  return {
    // First name from the sign-in, or "A Coquina cook": never any part of the email (lib/personName.js, the app's rule).
    name: nameOfToken(token),
    photoUrl: typeof token.picture === 'string' ? token.picture : null,
    joinedAt: FieldValue.serverTimestamp(),
  };
}

function requireUid(request) {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  return request.auth.uid;
}

const db = () => getFirestore();
const memberRef = (uid) => db().collection('familyMembers').doc(uid);
const familyRef = (fid) => db().collection('families').doc(fid);

/** Todd's Rule A (2026-11-28 04:52Z): Family is an advanced feature: STARTING one needs a pack ever bought (or the family
 *  allowlist). Anyone may join a family that exists; the family syncs while any member is entitled. */
const NEEDS_PACK_TO_START = 'Starting a family comes with any Advanced features pack.';

async function callerEntitled(request) {
  const uid = request.auth.uid;
  const token = request.auth.token || {};
  const [actions, allow] = await Promise.all([
    db().doc(`users/${uid}/entitlements/actions`).get(),
    db().doc(PATHS.familyAllowlist).get(),
  ]);
  return memberEntitled({
    uid, email: token.email, emailVerified: token.email_verified,
    actions: actions.exists ? actions.data() : null, allowlist: allow.exists ? allow.data() : null,
  });
}

const createFamily = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  if (FAMILY_SYNC_POLICY !== 'always' && !(await callerEntitled(request))) {
    throw new HttpsError('failed-precondition', askedKind(request.data)
      ? 'Starting a friend group comes with any Advanced features pack.' : NEEDS_PACK_TO_START);
  }
  const kind = askedKind(request.data);
  const name = cleanName((request.data || {}).name) || (kind ? 'Our friends' : 'Our family');
  const keep = (request.data || {}).keep === true;
  const ref = db().collection('families').doc();
  if (kind === FRIENDS) {
    await db().runTransaction(async (tx) => {
      const mine = await tx.get(memberRef(uid));
      const friends = friendGroupsOf(mine.exists ? mine.data() : null);
      if (friends.length >= MAX_FRIEND_GROUPS) {
        throw new HttpsError('resource-exhausted', `You can be in up to ${MAX_FRIEND_GROUPS} friend groups.`);
      }
      tx.set(ref, {
        name, kind: FRIENDS, createdBy: uid, createdAt: FieldValue.serverTimestamp(),
        members: { [uid]: memberEntry(request.auth) }, memberUids: [uid], ownerUid: uid,
      });
      // Only the friend list changes: the person's family and current family stay as they are.
      tx.set(memberRef(uid), { friendGroupIds: [...friends, ref.id] }, { merge: true });
    });
    return { familyId: ref.id, kind: FRIENDS };
  }
  await db().runTransaction(async (tx) => {
    const mine = await tx.get(memberRef(uid));
    const already = familiesOf(mine.exists ? mine.data() : null);
    if (already.length > 0 && !keep) {
      throw new HttpsError('failed-precondition', "You're already in a family. Leave it first.");
    }
    if (already.length >= MAX_FAMILIES_PER_PERSON) {
      throw new HttpsError('resource-exhausted', `You can be in up to ${MAX_FAMILIES_PER_PERSON} families.`);
    }
    tx.set(ref, {
      name,
      createdBy: uid,
      createdAt: FieldValue.serverTimestamp(),
      members: { [uid]: memberEntry(request.auth) },
      memberUids: [uid],
      ownerUid: uid,
      entitled: false,
    });
    tx.set(memberRef(uid), { familyId: ref.id, familyIds: [...already, ref.id], joinedAt: FieldValue.serverTimestamp() },
      { merge: true });
  });
  return { familyId: ref.id, kind: 'family' };
});

const familyInvite = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const mine = await memberRef(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, (request.data || {}).familyId);
  if (!fid) throw new HttpsError('failed-precondition', "You're not in a family yet.");
  const family = await familyRef(fid).get();
  if (!family.exists || !(uid in (family.data().members || {}))) {
    throw new HttpsError('failed-precondition', "You're not in a family yet.");
  }
  const { code, expiresAt } = await newFamilyCode(fid, uid);
  return { code, expiresAt, link: LINK_BASE + code };
});

/** A fresh familyInvites/{code} for [fid], good for INVITE_DAYS. {code, expiresAt}. */
async function newFamilyCode(fid, uid) {
  const { randomBytes } = require('node:crypto');
  const expiresAt = Date.now() + INVITE_DAYS * DAY_MS;
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = makeCode(randomBytes);
    try {
      await db().collection('familyInvites').doc(code).create({
        familyId: fid, createdBy: uid, createdAt: FieldValue.serverTimestamp(),
        expiresAt: new Date(expiresAt),
      });
      return { code, expiresAt };
    } catch (e) {
      if (e && (e.code === 6 || e.code === 'already-exists')) continue; // taken: draw again
      throw e;
    }
  }
  throw new HttpsError('unavailable', 'Could not make an invite. Try again.');
}

// ---------------------------------------------------------------------------------------------------------------
// In-app family invites (2026-12-01; tester feedback "Friend invite should come through the app").
//
//   familyInviteTo({toUid, familyId?}) -> {ok: true}
//
// Only the family's OWNER invites from inside the app (Todd 2026-12-01: the owner runs who is in the family), and only
// someone they already share a group or a family with (no directory; inviteByEmail in invites.js covers everyone else
// without revealing who has an account). The server mints a fresh family code and writes
// familyInvitesTo/{toUid}_{fid} = {toUid, familyId, familyName, fromUid, fromName, code, createdAt}; only the invitee
// reads or deletes it (firestore.rules), and they join through joinFamily with that code, so every joinFamily rule
// (expiry, five families, full family) still applies. Older apps never read these docs.
const MAX_INVITES_PER_FAMILY = 50;

/** Pure: may [uid] invite [toUid] into [family] from inside the app? {ok:true} or {ok:false, code, message}. */
function decideFamilyInviteTo({ family, uid, toUid, knows }) {
  const members = (family && family.members) || {};
  if (!family || !Object.prototype.hasOwnProperty.call(members, uid)) {
    return { ok: false, code: 'not-found', message: "You're not in that family." };
  }
  if (familyOwner(family) !== uid) {
    return { ok: false, code: 'permission-denied', message: "Only the family's owner can invite people." };
  }
  if (Object.prototype.hasOwnProperty.call(members, toUid)) {
    return { ok: false, code: 'already-exists', message: "They're already in the family." };
  }
  if (!knows) {
    return { ok: false, code: 'permission-denied', message: 'You can invite people you already share a group or family with.' };
  }
  if (Object.keys(members).length >= MAX_FAMILY) return { ok: false, code: 'resource-exhausted', message: 'The family is full.' };
  return { ok: true };
}

/** Writes the pending invite for [toUid] (a new code each time; an older invite to them is replaced). */
async function deliverFamilyInvite({ fid, family, uid, auth, toUid }) {
  const pending = await db().collection('familyInvitesTo').where('familyId', '==', fid).count().get();
  if (pending.data().count >= MAX_INVITES_PER_FAMILY) {
    throw new HttpsError('resource-exhausted', 'This family has a lot of invites waiting already.');
  }
  const { code } = await newFamilyCode(fid, uid);
  await db().collection('familyInvitesTo').doc(`${toUid}_${fid}`).set({
    toUid,
    familyId: fid,
    familyName: String(family.name || 'A family').slice(0, 60),
    ...(isFriends(family) ? { kind: FRIENDS } : {}), // 2026-12-01: the invite says friend group, not family
    fromUid: uid,
    fromName: memberEntry(auth).name,
    code,
    createdAt: FieldValue.serverTimestamp(),
  });
}

const familyInviteTo = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const data = request.data || {};
  const toUid = typeof data.toUid === 'string' ? data.toUid : '';
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(toUid) || toUid === uid) {
    throw new HttpsError('invalid-argument', "That invite doesn't look right.");
  }
  const mine = await memberRef(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, data.familyId);
  if (!fid) throw new HttpsError('not-found', "You're not in a family.");
  const famSnap = await familyRef(fid).get();
  const family = famSnap.exists ? famSnap.data() : null;
  const knows = family ? await require('./groups').sharesWith(db(), uid, toUid) : false;
  const decision = decideFamilyInviteTo({ family, uid, toUid, knows });
  if (!decision.ok) throw new HttpsError(decision.code, decision.message);
  await deliverFamilyInvite({ fid, family, uid, auth: request.auth, toUid });
  return { ok: true };
});

const joinFamily = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const code = normalizeCode((request.data || {}).code);
  const keep = (request.data || {}).keep === true;
  if (!code) throw new HttpsError('invalid-argument', "That code doesn't look right.");
  const result = await db().runTransaction(async (tx) => {
    const inviteSnap = await tx.get(db().collection('familyInvites').doc(code));
    const invite = inviteSnap.exists ? inviteSnap.data() : null;
    const ref = invite && typeof invite.familyId === 'string' ? familyRef(invite.familyId) : null;
    const famSnap = ref ? await tx.get(ref) : null;
    const mineSnap = await tx.get(memberRef(uid));
    const decision = decideFamilyJoin({
      invite, family: famSnap && famSnap.exists ? famSnap.data() : null,
      membership: mineSnap.exists ? mineSnap.data() : null, uid, now: Date.now(), keep,
    });
    if (!decision.ok) return decision;
    const friends = isFriends(famSnap.data());
    if (!decision.alreadyMember) {
      tx.update(ref, { [`members.${uid}`]: memberEntry(request.auth), memberUids: FieldValue.arrayUnion(uid),
        // back in on the owner's new invite: no longer barred
        ...(removedAtOf(famSnap.data(), uid) != null ? { [`removedAt.${uid}`]: FieldValue.delete() } : {}) });
      const membership = mineSnap.exists ? mineSnap.data() : null;
      if (friends) {
        // Only the friend list changes: the person's family and current family stay as they are.
        const others = friendGroupsOf(membership).filter((id) => id !== ref.id);
        tx.set(memberRef(uid), { friendGroupIds: [...others, ref.id] }, { merge: true });
      } else {
        const others = familiesOf(membership).filter((id) => id !== ref.id);
        tx.set(memberRef(uid), { familyId: ref.id, familyIds: [...others, ref.id], joinedAt: FieldValue.serverTimestamp() },
          { merge: true });
      }
    }
    return { ...decision, familyId: ref.id, name: famSnap.data().name, kind: friends ? FRIENDS : 'family' };
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { familyId: result.familyId, name: result.name, alreadyMember: result.alreadyMember, kind: result.kind };
});

/**
 * Deletes the shared data of a family nobody is in any more: everything under families/{fid}, every subcollection and
 * whatever is nested in them (recursiveDelete), so nothing is left behind as the family grows new collections. Used by
 * leaveFamily and deleteAccount (the last member out). Refuses while the family document still exists: it is deleted
 * first, in the same transaction that takes the last member off.
 */
async function deleteFamilyData(fid) {
  if (typeof fid !== 'string' || !fid) throw new Error('family id required');
  const ref = familyRef(fid);
  if ((await ref.get()).exists) throw new Error('family still exists');
  await db().recursiveDelete(ref);
}

const leaveFamily = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const asked = (request.data || {}).uid;
  const target = typeof asked === 'string' && asked ? asked : uid;
  const mine = await memberRef(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, (request.data || {}).familyId);
  if (!fid) throw new HttpsError('not-found', "You're not in a family.");
  const result = await db().runTransaction(async (tx) => {
    const famSnap = await tx.get(familyRef(fid));
    const targetSnap = await tx.get(memberRef(target));
    const decision = decideLeave({ family: famSnap.exists ? famSnap.data() : null, uid, target });
    if (!decision.ok) return decision;
    if (decision.lastOne) {
      tx.delete(familyRef(fid));
    } else {
      tx.update(familyRef(fid), { [`members.${target}`]: FieldValue.delete(), memberUids: FieldValue.arrayRemove(target),
        advancedOffUids: FieldValue.arrayRemove(target), ownerUid: ownerAfterLeaving(famSnap.data(), target),
        // Removed by the owner (not leaving by themselves): joinFamily keeps them out until the owner invites again.
        ...(target !== uid && /^[A-Za-z0-9_-]{1,128}$/.test(target) ? { [`removedAt.${target}`]: FieldValue.serverTimestamp() } : {}) });
    }
    // app 1.0.41: the target keeps their other families; their current one moves on if it was this one.
    const next = afterLeaving(targetSnap.exists ? targetSnap.data() : null, fid);
    if (!next) {
      tx.delete(memberRef(target));
    } else {
      tx.set(memberRef(target), { familyIds: next.familyIds, friendGroupIds: next.friendGroupIds,
        familyId: next.familyId == null ? FieldValue.delete() : next.familyId }, { merge: true });
    }
    return decision;
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  if (result.lastOne) await deleteFamilyData(fid).catch((e) => console.error('family data cleanup failed', e && e.code));
  if (result.lastOne) await require('./familyRecipes').deleteFamilyBoxPhotos(fid);
  // 2026-12-01: their recipe list leaves the family box with them.
  else await require('./familyBox').deleteBoxOf(fid, target).catch((e) => console.error('family box cleanup failed', e && e.code));
  return { left: true, familyDeleted: result.lastOne };
});

/**
 * Recomputes whether family [fid] syncs and until when, from every member's ledger (lastPurchaseAt, or the grandfathered
 * pack on record) and the allowlist, and writes families/{fid} {entitled, syncUntil, entitledCheckedAt} when it moved.
 * {familyId, entitled, syncUntil: epoch ms | null, kind?}. Also called by the RevenueCat webhook after a purchase or a
 * refund, so every member sees the new date at once.
 */
async function refreshFamilySync(fid, famSnap = null, nowMs = Date.now()) {
  const snap = famSnap || await familyRef(fid).get();
  if (!snap.exists) return { familyId: null, entitled: false, syncUntil: null };
  // A friend group shares no plan and no pack, so there is nothing to recompute.
  if (isFriends(snap.data())) return { familyId: fid, entitled: false, syncUntil: null, kind: FRIENDS };
  const uids = Array.isArray(snap.data().memberUids) ? snap.data().memberUids : [];
  const allowSnap = await db().doc(PATHS.familyAllowlist).get();
  const allowlist = allowSnap.exists ? allowSnap.data() : null;
  const { getAuth } = require('firebase-admin/auth');
  const untils = await Promise.all(uids.map(async (m) => {
    const actions = await db().doc(`users/${m}/entitlements/actions`).get();
    let email = null;
    let emailVerified = false;
    if (allowlist && Array.isArray(allowlist.emails) && allowlist.emails.length) {
      try {
        const u = await getAuth().getUser(m);
        email = u.email || null;
        emailVerified = u.emailVerified === true;
      } catch (e) { /* deleted account: not entitled by email */ }
    }
    const allowlisted = memberEntitled({ uid: m, email, emailVerified, actions: null, allowlist });
    return familySync.memberUntil({ actions: actions.exists ? actions.data() : null, allowlisted });
  }));
  const until = FAMILY_SYNC_POLICY === 'always' ? Infinity : familySync.familyUntil(untils);
  const { entitled, syncUntilMs } = familySync.familyFields(until, nowMs);
  const d = snap.data();
  const was = familySync.toMillis(d.syncUntil);
  if (d.entitled !== entitled || was !== syncUntilMs || !d.entitledCheckedAt) {
    const { Timestamp } = require('firebase-admin/firestore');
    await familyRef(fid).update({ entitled, syncUntil: syncUntilMs == null ? null : Timestamp.fromMillis(syncUntilMs),
      entitledCheckedAt: FieldValue.serverTimestamp() });
  }
  return { familyId: fid, entitled, syncUntil: syncUntilMs };
}

/** Every FAMILY [uid] is in gets its sync window recomputed (after their purchase or refund). Never throws. */
async function refreshFamiliesOf(uid) {
  try {
    const mine = await memberRef(uid).get();
    const ids = familiesOf(mine.exists ? mine.data() : null);
    await Promise.all(ids.map((fid) => refreshFamilySync(fid).catch((e) => console.error('family sync refresh failed', e && e.code))));
    return ids.length;
  } catch (e) {
    console.error('family sync refresh failed', (e && e.code) || 'error');
    return 0;
  }
}

const familyStatus = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const mine = await memberRef(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, (request.data || {}).familyId);
  if (!fid) return { familyId: null, entitled: false };
  const famSnap = await familyRef(fid).get();
  if (!famSnap.exists) return { familyId: null, entitled: false };
  // syncUntil (2026-12-02): epoch ms the family's sync ends, null = no end date (allowlist) or never had a pack. Older
  // apps read only `entitled`.
  return refreshFamilySync(fid, famSnap);
});

// Todd (2026-11-30): the owner switches advanced features off (on = false) or back on for one other member.
const setMemberAdvanced = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const data = request.data || {};
  const mine = await memberRef(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, data.familyId);
  if (!fid) throw new HttpsError('not-found', "You're not in a family.");
  const target = data.uid;
  const on = data.on;
  const result = await db().runTransaction(async (tx) => {
    const famSnap = await tx.get(familyRef(fid));
    const decision = decideMemberAdvanced({ family: famSnap.exists ? famSnap.data() : null, uid, target, on });
    if (!decision.ok) return decision;
    tx.update(familyRef(fid), { advancedOffUids: on ? FieldValue.arrayRemove(target) : FieldValue.arrayUnion(target) });
    return decision;
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { uid: target, on };
});

/** The family a call is about: [asked] when it is one of the person's (a friend group counts), else their current
 *  family (null: none). A friend group is never current, so it is used only when named. */
function pickFamily(membership, asked) {
  const mine = [...familiesOf(membership), ...friendGroupsOf(membership)];
  if (typeof asked === 'string' && asked) return mine.includes(asked) ? asked : null;
  const cur = membership && membership.familyId;
  return typeof cur === 'string' && cur ? cur : null;
}

/** Pure: may the current family become [asked] (a family id, or null = "Just me")? */
function decideSwitch(membership, family, uid, asked) {
  if (asked === null) return { ok: true };
  if (typeof asked !== 'string' || !familiesOf(membership).includes(asked)) {
    return { ok: false, code: 'not-found', message: friendGroupsOf(membership).includes(asked)
      ? "A friend group shares recipes only, so it can't be your current family." : "You're not in that family." };
  }
  const uids = family && Array.isArray(family.memberUids) ? family.memberUids : [];
  if (!uids.includes(uid)) return { ok: false, code: 'not-found', message: "You're not in that family any more." };
  return { ok: true };
}

// app 1.0.41: the person's CURRENT family (null = "Just me": their own plan and list). Only their own record changes,
// so only their own phones follow; the other members are untouched.
const switchFamily = onCall(callOpts, async (request) => {
  const uid = requireUid(request);
  const raw = (request.data || {}).familyId;
  const asked = raw === null || raw === undefined || raw === '' ? null : raw;
  const result = await db().runTransaction(async (tx) => {
    const mineSnap = await tx.get(memberRef(uid));
    const membership = mineSnap.exists ? mineSnap.data() : null;
    const famSnap = typeof asked === 'string' ? await tx.get(familyRef(asked)) : null;
    const decision = decideSwitch(membership, famSnap && famSnap.exists ? famSnap.data() : null, uid, asked);
    if (!decision.ok) return decision;
    if (!membership) return { ok: true }; // just me, and in no family: nothing to write
    tx.set(memberRef(uid), { familyIds: familiesOf(membership),
      familyId: asked === null ? FieldValue.delete() : asked }, { merge: true }); // friendGroupIds untouched
    return { ok: true };
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { familyId: asked };
});

module.exports = {
  refreshFamilySync, refreshFamiliesOf,
  createFamily, familyInvite, joinFamily, leaveFamily, familyStatus, switchFamily, setMemberAdvanced, advancedOffByOwner,
  familyInviteTo, decideFamilyInviteTo, deliverFamilyInvite, MAX_INVITES_PER_FAMILY,
  familyOwner, ownerAfterLeaving, removedAtOf, mayComeBack, advancedOffUids, decideMemberAdvanced, ownerSwitchedOff,
  cleanName, makeCode, decideFamilyJoin, decideLeave, memberEntitled, familyEntitled,
  familiesOf, afterLeaving, pickFamily, decideSwitch, isFriends, askedKind, friendGroupsOf, deleteFamilyData, DATA_COLLECTIONS,
  FRIENDS, MAX_FRIEND_GROUPS, MAX_FAMILY, MAX_FAMILIES_PER_PERSON, INVITE_DAYS, FAMILY_SYNC_POLICY, LINK_BASE, NEEDS_PACK_TO_START,
};
