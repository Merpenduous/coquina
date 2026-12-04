// Groups: the callable joinGroup (Groups agent). Exported from index.js.
//
//   joinGroup({code}) -> {groupId, name, alreadyMember}
//
// The ONLY way to become a member of a group: the rules never let a client add itself to groups/{g}.members.
// The code must name an unexpired invites/{code} AND still be the group's current inviteCode (so a replaced code
// stops working at once, even if its invite doc lingers). Errors (fixed wording on the app side, by code):
//   unauthenticated      not signed in
//   invalid-argument     not 8 characters from the invite alphabet
//   not-found            no such invite, or the group is gone / uses a newer code
//   failed-precondition  the invite has expired
//   resource-exhausted   the group is full
//   permission-denied    the owner removed this person (groups/{g}.removedUids). A removed member stays out even
//                        with a fresh code; leaving on your own does NOT add you, so a leaver can rejoin. There is
//                        no "allow back" in the app yet: the owner (or Todd in the console) deletes the uid from
//                        removedUids to re-admit someone.
'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { nameOfToken } = require('./lib/personName');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');

/** Same alphabet as the app's InviteCodes: no 0/O or 1/I/L. */
const INVITE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const INVITE_LENGTH = 8;
const MAX_MEMBERS = 50;
const CODE_RE = new RegExp(`^[${INVITE_ALPHABET}]{${INVITE_LENGTH}}$`);

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';

/** "abcd-2345", " ABCD 2345 " -> "ABCD2345"; null when it can't be a code. */
function normalizeCode(input) {
  if (typeof input !== 'string') return null;
  const code = input.trim().toUpperCase().replace(/[\s-]/g, '');
  return CODE_RE.test(code) ? code : null;
}

function toMillis(v) {
  if (v == null) return null;
  if (typeof v === 'number') return v;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  return null;
}

/**
 * Pure decision: what joining with this invite means right now.
 * Returns {ok:true, alreadyMember} or {ok:false, code: <HttpsError code>, message}.
 */
function decideJoin({ code, invite, group, uid, now }) {
  if (!invite) return { ok: false, code: 'not-found', message: "That invite code isn't valid." };
  const expiresAt = toMillis(invite.expiresAt);
  if (expiresAt == null || expiresAt <= now) {
    return { ok: false, code: 'failed-precondition', message: 'That invite has expired.' };
  }
  if (!group || group.inviteCode !== code || invite.groupId == null) {
    return { ok: false, code: 'not-found', message: "That invite code isn't valid." };
  }
  const members = group.members || {};
  if (Object.prototype.hasOwnProperty.call(members, uid)) return { ok: true, alreadyMember: true };
  if (Array.isArray(group.removedUids) && group.removedUids.includes(uid)) {
    return { ok: false, code: 'permission-denied', message: 'The group owner removed you from this group.' };
  }
  if (Object.keys(members).length >= MAX_MEMBERS) {
    return { ok: false, code: 'resource-exhausted', message: 'That group is full.' };
  }
  return { ok: true, alreadyMember: false };
}

/** The member entry written for the joiner (never trusts names sent by the client). */
function memberEntry(auth) {
  const token = auth.token || {};
  return {
    // First name from the sign-in, or "A Coquina cook": never any part of the email (lib/personName.js, the app's rule).
    name: nameOfToken(token),
    photoUrl: typeof token.picture === 'string' ? token.picture : null,
    role: 'member',
    joinedAt: FieldValue.serverTimestamp(),
  };
}

// 2026-11-26: App Check OFF, as for aiRequest / deleteAccount (AI_ENFORCE_APP_CHECK in config.js): GrapheneOS phones
// never pass Play Integrity, so joining with an invite failed there. Sign-in and a valid, unexpired invite are still
// required.
// Todd (18:36Z): the web app joins groups too, so its origins are allowed (CORS).
const joinGroup = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS },
  async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in to join a group.');
  const uid = request.auth.uid;
  const code = normalizeCode((request.data || {}).code);
  if (!code) throw new HttpsError('invalid-argument', "That code doesn't look right.");

  const db = getFirestore();
  const inviteRef = db.collection('invites').doc(code);
  const result = await db.runTransaction(async (tx) => {
    const inviteSnap = await tx.get(inviteRef);
    const invite = inviteSnap.exists ? inviteSnap.data() : null;
    const groupRef = invite && typeof invite.groupId === 'string' ? db.collection('groups').doc(invite.groupId) : null;
    const groupSnap = groupRef ? await tx.get(groupRef) : null;
    const group = groupSnap && groupSnap.exists ? groupSnap.data() : null;

    const decision = decideJoin({ code, invite, group, uid, now: Date.now() });
    if (!decision.ok) return decision;
    if (!decision.alreadyMember) {
      tx.update(groupRef, {
        [`members.${uid}`]: memberEntry(request.auth),
        memberUids: FieldValue.arrayUnion(uid),
      });
    }
    return { ...decision, groupId: groupRef.id, name: group.name };
  });

  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { groupId: result.groupId, name: result.name, alreadyMember: result.alreadyMember };
});

// ---------------------------------------------------------------------------------------------------------------
// In-app invites (app 1.0.43; feedback rn6tEHKwllnbVmHG5yrd "Friend invite should come through the app").
//
//   inviteToGroup({groupId, toUid}) -> {ok: true}
//
// A member invites someone they ALREADY share a group or a family with (no lookup by email, no directory). The server
// writes groupInvites/{toUid}_{groupId} = {toUid, groupId, groupName, fromUid, fromName, code, createdAt}; only the
// invitee can read or delete it (firestore.rules), and they join with the code through joinGroup as before, so every
// joinGroup rule (expiry, removed members, full group) still applies. Older apps never see these docs.
//   unauthenticated / invalid-argument / not-found (no such group)
//   permission-denied    not a member, or you share no group or family with them, or the owner removed them
//   already-exists       they are already in the group
//   failed-precondition  the group has no working invite code (the owner makes a new one)
//   resource-exhausted   the group is full
const MAX_INVITES_PER_GROUP = 50;

/** Pure: may [uid] invite [toUid] to [group] now? {ok:true} or {ok:false, code, message}. */
function decideInvite({ group, uid, toUid, knows, invite, code, now }) {
  if (!group) return { ok: false, code: 'not-found', message: "That group isn't there any more." };
  const memberUids = Array.isArray(group.memberUids) ? group.memberUids : [];
  if (!memberUids.includes(uid)) return { ok: false, code: 'permission-denied', message: "You're not in that group." };
  if (memberUids.includes(toUid)) return { ok: false, code: 'already-exists', message: "They're already in the group." };
  if (Array.isArray(group.removedUids) && group.removedUids.includes(toUid)) {
    return { ok: false, code: 'permission-denied', message: 'The group owner removed them from this group.' };
  }
  if (!knows) {
    return { ok: false, code: 'permission-denied', message: 'You can invite people you already share a group or family with.' };
  }
  if (memberUids.length >= MAX_MEMBERS) return { ok: false, code: 'resource-exhausted', message: 'That group is full.' };
  const expiresAt = invite ? toMillis(invite.expiresAt) : null;
  if (!code || group.inviteCode !== code || !invite || invite.groupId == null || expiresAt == null || expiresAt <= now) {
    return { ok: false, code: 'failed-precondition', message: 'The group needs a new invite code first (group owner: New code).' };
  }
  return { ok: true };
}

/** Does [uid] share a group or a family with [toUid]? */
async function sharesWith(db, uid, toUid) {
  const [groups, families] = await Promise.all([
    db.collection('groups').where('memberUids', 'array-contains', uid).get(),
    db.collection('families').where('memberUids', 'array-contains', uid).get(),
  ]);
  const has = (d) => Array.isArray(d.get('memberUids')) && d.get('memberUids').includes(toUid);
  return groups.docs.some(has) || families.docs.some(has);
}

const inviteToGroup = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS },
  async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in to invite someone.');
  const uid = request.auth.uid;
  const data = request.data || {};
  const groupId = typeof data.groupId === 'string' ? data.groupId : '';
  const toUid = typeof data.toUid === 'string' ? data.toUid : '';
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(groupId) || !/^[A-Za-z0-9_-]{1,128}$/.test(toUid) || toUid === uid) {
    throw new HttpsError('invalid-argument', "That invite doesn't look right.");
  }
  const db = getFirestore();
  const groupSnap = await db.collection('groups').doc(groupId).get();
  const group = groupSnap.exists ? groupSnap.data() : null;
  const code = group && typeof group.inviteCode === 'string' ? group.inviteCode : null;
  const inviteSnap = code ? await db.collection('invites').doc(code).get() : null;
  const invite = inviteSnap && inviteSnap.exists ? inviteSnap.data() : null;
  const knows = group ? await sharesWith(db, uid, toUid) : false;
  const decision = decideInvite({ group, uid, toUid, knows, invite, code, now: Date.now() });
  if (!decision.ok) throw new HttpsError(decision.code, decision.message);
  await deliverGroupInvite({ db, groupId, group, code, uid, auth: request.auth, toUid });
  return { ok: true };
});

/** Writes groupInvites/{toUid}_{groupId} (an older invite to them is replaced). Throws when too many are waiting. */
async function deliverGroupInvite({ db, groupId, group, code, uid, auth, toUid }) {
  const pending = await db.collection('groupInvites').where('groupId', '==', groupId).count().get();
  if (pending.data().count >= MAX_INVITES_PER_GROUP) {
    throw new HttpsError('resource-exhausted', 'This group has a lot of invites waiting already.');
  }
  await db.collection('groupInvites').doc(`${toUid}_${groupId}`).set({
    toUid,
    groupId,
    groupName: String(group.name || 'A group').slice(0, 60),
    fromUid: uid,
    fromName: memberEntry(auth).name,
    code,
    createdAt: FieldValue.serverTimestamp(),
  });
}

module.exports = { joinGroup, inviteToGroup, normalizeCode, decideJoin, decideInvite, sharesWith, deliverGroupInvite,
  toMillis, INVITE_ALPHABET, INVITE_LENGTH, MAX_MEMBERS };
