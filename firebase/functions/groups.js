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

const { onCall, HttpsError } = require('firebase-functions/v2/https');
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
  const email = typeof token.email === 'string' ? token.email : '';
  const name = (typeof token.name === 'string' && token.name.trim()) || email.split('@')[0] || 'Member';
  return {
    name: name.slice(0, 60),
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

module.exports = { joinGroup, normalizeCode, decideJoin, INVITE_ALPHABET, INVITE_LENGTH, MAX_MEMBERS };
