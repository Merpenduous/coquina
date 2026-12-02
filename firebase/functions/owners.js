// Designate owner (Todd, 2026-12-02: "make a 'designate owner' button on the current owner, and it would make another
// person the owner/manager of the group"). One callable for every kind of group that has an owner:
//
//   transferGroupOwner({groupId, newOwnerUid, kind?}) -> {groupId, kind, ownerUid, previousOwnerUid, already}
//
//   Family and Friend Group: families/{fid} (kind 'friends' = a Friend Group). The owner is familyOwner(): `ownerUid`
//     while it names a member, else the creator, else whoever joined first. The owner approves members' recipes
//     (familyRecipes.js), removes people and invites inside Coquina, and (families only) switches advanced features off
//     per member. Everything reads the owner through familyOwner() / the rules' ownerUid, so writing ownerUid moves all
//     of it: the approval queue (familyBoxPending / decideFamilyBoxPending) follows at once.
//   Cooking Class: groups/{g}. The owner is `ownerUid`, and their members entry says role 'owner' (the rules check both;
//     the app reads the role too), so both move, and the old owner's entry becomes role 'member'.
//
// Only the CURRENT owner may call it; the new owner must be a member, and not the caller. One transaction, so two
// owners can't both hand over the same group at once. Idempotent: a retry after it worked answers {already: true}
// (lastOwnerTransfer says this caller just handed it to that person). Audit: lastOwnerTransfer {from, to, at}.
// No rules change: membership docs are written with the Admin SDK here, as in families.js / deleteAccount.
// Packs: families/{fid}.entitled is ANY member's pack (familyStatus), never the owner's, so a handover changes nothing
// about who syncs. A Cooking Class needs a pack only to start one.
//
// Errors (plain-English messages, like the other family callables):
//   unauthenticated, invalid-argument, not-found (no such group / you're not in it / they're not in it),
//   permission-denied (you're not the owner), failed-precondition (they're already the owner, or it's yourself)
'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck');
const { getFirestore, FieldValue, FieldPath } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');
const { familyOwner, isFriends, advancedOffUids } = require('./families');

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const callOpts = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS };

const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
/** The kinds a caller may name: a Family or Friend Group lives in families/, a Cooking Class in groups/. */
const KINDS = { family: 'families', friends: 'families', class: 'groups', group: 'groups' };

const has = (o, k) => !!o && Object.prototype.hasOwnProperty.call(o, k);

/** Pure: the kind of [doc] from the collection it is in: 'family', 'friends' or 'class'. */
function kindOf(collection, doc) {
  if (collection === 'groups') return 'class';
  return isFriends(doc) ? 'friends' : 'family';
}

/** Pure: who owns [doc] now ([collection] 'families' or 'groups'); null when nobody does. */
function currentOwner(collection, doc) {
  if (!doc) return null;
  if (collection === 'families') return familyOwner(doc);
  const o = doc.ownerUid;
  return typeof o === 'string' && has(doc.members, o) ? o : null;
}

/** Pure: is [uid] a member of [doc]? (both the members map and memberUids, as the rules see it). */
function isMemberOf(doc, uid) {
  if (!doc || !has(doc.members, uid)) return false;
  return Array.isArray(doc.memberUids) && doc.memberUids.includes(uid);
}

/**
 * Pure: may [uid] hand [doc] (in [collection]) to [to]? {ok, already?} or {ok:false, code, message}.
 * `already` = the same handover has been done (this caller to [to]): nothing to write.
 */
function decideTransfer({ collection, doc, uid, to }) {
  const word = collection === 'groups' || isFriends(doc) ? 'group' : 'family';
  if (!doc) return { ok: false, code: 'not-found', message: `That ${word} isn't there any more.` };
  const owner = currentOwner(collection, doc);
  const last = doc.lastOwnerTransfer;
  if (owner === to && owner !== uid && last && last.from === uid && last.to === to && isMemberOf(doc, to)) {
    return { ok: true, already: true };
  }
  if (!isMemberOf(doc, uid)) return { ok: false, code: 'not-found', message: `You're not in that ${word}.` };
  if (owner !== uid) return { ok: false, code: 'permission-denied', message: `Only the ${word}'s owner can choose a new owner.` };
  if (to === uid) return { ok: false, code: 'failed-precondition', message: "You're already the owner. Pick someone else." };
  if (!isMemberOf(doc, to)) return { ok: false, code: 'not-found', message: `That person isn't in the ${word}.` };
  if (collection === 'groups' && (doc.members[to] === null || typeof doc.members[to] !== 'object')) {
    return { ok: false, code: 'not-found', message: "That person isn't in the group." };
  }
  return { ok: true, already: false };
}

/**
 * Pure: the update for a handover, as [FieldPath, value] pairs ([at] = the timestamp to stamp). Families: ownerUid,
 * and the new owner comes off advancedOffUids (an owner is never limited; it would come back if they handed it on).
 * Cooking Class: ownerUid and both members' roles.
 */
function transferWrites({ collection, doc, from, to, at }) {
  const out = [
    [new FieldPath('ownerUid'), to],
    [new FieldPath('lastOwnerTransfer'), { from, to, at }],
  ];
  if (collection === 'groups') {
    out.push([new FieldPath('members', to, 'role'), 'owner']);
    if (doc.members[from] && typeof doc.members[from] === 'object') out.push([new FieldPath('members', from, 'role'), 'member']);
  } else if (advancedOffUids(doc).includes(to)) {
    out.push([new FieldPath('advancedOffUids'), advancedOffUids(doc).filter((u) => u !== to)]);
  }
  return out;
}

const db = () => getFirestore();

const transferGroupOwner = onCall(callOpts, async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const uid = request.auth.uid;
  const data = request.data || {};
  const groupId = typeof data.groupId === 'string' ? data.groupId : '';
  const to = typeof data.newOwnerUid === 'string' ? data.newOwnerUid : '';
  const asked = data.kind == null ? null : KINDS[data.kind];
  if (!ID_RE.test(groupId) || !ID_RE.test(to) || asked === undefined) {
    throw new HttpsError('invalid-argument', "That doesn't look right. Pick a member and try again.");
  }
  const result = await db().runTransaction(async (tx) => {
    // A Family / Friend Group id and a Cooking Class id never meet (both are random ids); families first.
    let collection = null;
    let snap = null;
    for (const c of asked ? [asked] : ['families', 'groups']) {
      const s = await tx.get(db().collection(c).doc(groupId));
      if (s.exists) { collection = c; snap = s; break; }
    }
    const doc = snap ? snap.data() : null;
    const decision = decideTransfer({ collection: collection || asked || 'families', doc, uid, to });
    if (!decision.ok) return decision;
    const kind = kindOf(collection, doc);
    if (!decision.already) {
      const pairs = transferWrites({ collection, doc, from: uid, to, at: FieldValue.serverTimestamp() });
      tx.update(snap.ref, ...pairs.flat());
    }
    return { ...decision, kind };
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { groupId, kind: result.kind, ownerUid: to, previousOwnerUid: uid, already: result.already === true };
});

module.exports = { transferGroupOwner, decideTransfer, transferWrites, currentOwner, isMemberOf, kindOf, KINDS };
