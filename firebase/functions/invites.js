// Invite by email (2026-12-01; tester feedback "Friend invite should come through the app"). Exported from index.js.
//
//   inviteByEmail({email, groupId})            -> {ok: true}   any member of the group (as inviteToGroup)
//   inviteByEmail({email, family: true, familyId?}) -> {ok: true}   the family's owner only (as familyInviteTo)
//
// For someone you don't already share a group or family with. If a Coquina account with that VERIFIED email exists, the
// invite appears inside their app exactly like inviteToGroup / familyInviteTo's (groupInvites / familyInvitesTo). The
// answer NEVER says whether such an account exists: the same {ok:true} comes back whether the email is unknown, belongs
// to someone already in, someone removed, or yourself, and no error depends on the person asked about. Every error below
// is about the CALLER (not signed in, not a member, not the owner, no working code, too many sends today). Nothing is
// emailed: the app also offers the share link, so a person without Coquina still gets the invite.
//   unauthenticated / invalid-argument (not an email)
//   not-found            no such group, or not in a family
//   permission-denied    not a member of the group / not the family's owner
//   failed-precondition  the group has no working invite code (the owner makes a new one)
//   resource-exhausted   the group or family is full, or MAX_SENDS_PER_DAY reached (counted for every email asked about)
'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');
const groups = require('./groups');
const families = require('./families');

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const MAX_SENDS_PER_DAY = 30;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/** " Ann@Example.com " -> "ann@example.com"; null when it isn't an email. */
function normalizeEmail(input) {
  if (typeof input !== 'string') return null;
  const e = input.trim().toLowerCase();
  return e.length <= 254 && EMAIL_RE.test(e) ? e : null;
}

/** Pure: may [uid] send email invites for [group] at all? Nothing here looks at the person invited. */
function decideGroupSender({ group, uid, invite, code, now }) {
  if (!group) return { ok: false, code: 'not-found', message: "That group isn't there any more." };
  const memberUids = Array.isArray(group.memberUids) ? group.memberUids : [];
  if (!memberUids.includes(uid)) return { ok: false, code: 'permission-denied', message: "You're not in that group." };
  if (memberUids.length >= groups.MAX_MEMBERS) return { ok: false, code: 'resource-exhausted', message: 'That group is full.' };
  const expiresAt = invite ? groups.toMillis(invite.expiresAt) : null;
  if (!code || group.inviteCode !== code || !invite || invite.groupId == null || expiresAt == null || expiresAt <= now) {
    return { ok: false, code: 'failed-precondition', message: 'The group needs a new invite code first (group owner: New code).' };
  }
  return { ok: true };
}

/** Pure: may [uid] send email invites for [family]? Owner only. */
function decideFamilySender({ family, uid }) {
  const members = (family && family.members) || {};
  if (!family || !Object.prototype.hasOwnProperty.call(members, uid)) {
    return { ok: false, code: 'not-found', message: "You're not in that family." };
  }
  if (families.familyOwner(family) !== uid) {
    return { ok: false, code: 'permission-denied', message: "Only the family's owner can invite people." };
  }
  if (Object.keys(members).length >= families.MAX_FAMILY) return { ok: false, code: 'resource-exhausted', message: 'The family is full.' };
  return { ok: true };
}

/** Pure: should the invite actually be delivered to [target] (an auth user or null)? Never shown to the caller. */
function shouldDeliver({ target, uid, memberUids, removedUids }) {
  if (!target || target.emailVerified !== true || target.disabled === true) return false;
  if (target.uid === uid) return false;
  if (Array.isArray(memberUids) && memberUids.includes(target.uid)) return false;
  if (Array.isArray(removedUids) && removedUids.includes(target.uid)) return false;
  return true;
}

/** Counts one send for [uid] today (UTC); throws once MAX_SENDS_PER_DAY is reached. */
async function countSend(db, uid, now) {
  const day = new Date(now).toISOString().slice(0, 10);
  const ref = db.collection('inviteSends').doc(uid);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const d = snap.exists ? snap.data() : {};
    const n = d.day === day && typeof d.n === 'number' ? d.n : 0;
    if (n >= MAX_SENDS_PER_DAY) {
      throw new HttpsError('resource-exhausted', "You've sent a lot of invites today. Try again tomorrow, or share the link.");
    }
    tx.set(ref, { day, n: n + 1, at: FieldValue.serverTimestamp() });
  });
}

async function findUser(email) {
  const { getAuth } = require('firebase-admin/auth');
  try {
    return await getAuth().getUserByEmail(email);
  } catch (e) {
    if (e && e.code === 'auth/user-not-found') return null;
    throw e;
  }
}

const inviteByEmail = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS },
  async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in to invite someone.');
  const uid = request.auth.uid;
  const data = request.data || {};
  const email = normalizeEmail(data.email);
  if (!email) throw new HttpsError('invalid-argument', "That email doesn't look right.");
  const db = getFirestore();
  const now = Date.now();

  if (data.family === true) {
    const mine = await db.collection('familyMembers').doc(uid).get();
    const fid = families.pickFamily(mine.exists ? mine.data() : null, data.familyId);
    if (!fid) throw new HttpsError('not-found', "You're not in a family.");
    const famSnap = await db.collection('families').doc(fid).get();
    const family = famSnap.exists ? famSnap.data() : null;
    const ok = decideFamilySender({ family, uid });
    if (!ok.ok) throw new HttpsError(ok.code, ok.message);
    await countSend(db, uid, now);
    const target = await findUser(email);
    if (shouldDeliver({ target, uid, memberUids: Object.keys(family.members || {}) })) {
      await families.deliverFamilyInvite({ fid, family, uid, auth: request.auth, toUid: target.uid })
        .catch((e) => console.warn('inviteByEmail family not delivered', e && e.code));
    }
    return { ok: true };
  }

  const groupId = typeof data.groupId === 'string' ? data.groupId : '';
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(groupId)) throw new HttpsError('invalid-argument', "That invite doesn't look right.");
  const groupSnap = await db.collection('groups').doc(groupId).get();
  const group = groupSnap.exists ? groupSnap.data() : null;
  const code = group && typeof group.inviteCode === 'string' ? group.inviteCode : null;
  const inviteSnap = code ? await db.collection('invites').doc(code).get() : null;
  const invite = inviteSnap && inviteSnap.exists ? inviteSnap.data() : null;
  const ok = decideGroupSender({ group, uid, invite, code, now });
  if (!ok.ok) throw new HttpsError(ok.code, ok.message);
  await countSend(db, uid, now);
  const target = await findUser(email);
  if (shouldDeliver({ target, uid, memberUids: group.memberUids, removedUids: group.removedUids })) {
    await groups.deliverGroupInvite({ db, groupId, group, code, uid, auth: request.auth, toUid: target.uid })
      .catch((e) => console.warn('inviteByEmail group not delivered', e && e.code));
  }
  return { ok: true };
});

module.exports = { inviteByEmail, normalizeEmail, decideGroupSender, decideFamilySender, shouldDeliver, MAX_SENDS_PER_DAY };
