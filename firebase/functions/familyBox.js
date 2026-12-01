// Family recipe box (Todd, 2026-12-01: "every family member's recipes visible in one family box, from which each person
// can pull a recipe into their own box").
//
// Two halves, so nobody's whole box is ever copied onto another person's phone and nobody gets read access to another
// person's users/{uid}/recipes:
//
//   families/{fid}/boxes/{uid}_{n}   each member's own LIST: titles only, written by that member's phone, read by the
//                                    family (firestore.rules). {owner, part, parts, entries: [{i, t, tg?, ph?}], at}.
//                                    A recipe the owner kept out of the family box is simply not listed.
//   familyRecipe({familyId, ownerUid, recipeId, photo?})
//                                    ONE recipe, read here with the Admin SDK after checking that the caller and the
//                                    owner are both current members of that family and that the owner lists it.
//                                    -> {recipe: {fields of users/{owner}/recipes/{id}}, photo?: base64 JPEG}
//
//   setFamilyBox({familyId?, onlyMine})
//                                    Todd (2026-12-01, "replace the family box with the todd@bluegrass.digital
//                                    recipes"): the family's OWNER may make the family box show only their own
//                                    recipes (families/{fid}.boxOwnerUid = them) or everyone's again (field removed).
//                                    Written only here; the rules let no client touch it. While it is set, familyRecipe
//                                    serves only that member's recipes and the apps list only theirs.
//
// Only recipes in the cloud can be fetched (members with a pack or on the family allowlist sync theirs); the app shows
// a member who has no list as "keeps recipes on their phone".
'use strict';

const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');

const BOXES = 'boxes';
const ID_SHAPE = /^[A-Za-z0-9_-]{1,128}$/;
// Same shape as the app's PhotoRefs and storage.rules: users/{uid}/recipes/{docId}/{32 hex}.jpg.
const PHOTO_REF = /^users\/([A-Za-z0-9_-]{1,128})\/recipes\/([A-Za-z0-9_-]{1,128})\/([0-9a-f]{32})\.jpg$/;
const MAX_PHOTO_BYTES = 512 * 1024;
// Fields of the synced doc that are the owner's own bookkeeping, never handed to someone else.
const PRIVATE_FIELDS = ['_ts', '_m', 'isDeleted', 'photoRef', 'favorite', 'rating', 'easeRating', 'cookedCount',
  'makeSecondsTotal', 'makeTimedCount', 'boxId', 'notes'];

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const callOpts = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS };

/** Pure: the member whose recipes ARE the family box (boxOwnerUid while still a member), or null = everyone's. */
function familyBoxOwner(family) {
  const members = family && Array.isArray(family.memberUids) ? family.memberUids : [];
  const v = family && family.boxOwnerUid;
  return typeof v === 'string' && members.includes(v) ? v : null;
}

/** Pure: may [uid] fetch [owner]'s recipe [recipeId] from [family] (the families/{fid} data), given the owner's lists? */
function decideFamilyRecipe({ family, uid, owner, recipeId, lists }) {
  if (!family) return { ok: false, code: 'not-found', message: 'That family is gone.' };
  const members = Array.isArray(family.memberUids) ? family.memberUids : [];
  if (!members.includes(uid)) return { ok: false, code: 'permission-denied', message: "You're not in that family any more." };
  if (!members.includes(owner)) return { ok: false, code: 'not-found', message: "They're not in the family any more." };
  const only = familyBoxOwner(family);
  if (only !== null && owner !== only) return { ok: false, code: 'not-found', message: "That recipe isn't in the family box any more." };
  const listed = (lists || []).some((l) => l && l.owner === owner && Array.isArray(l.entries)
    && l.entries.some((e) => e && e.i === recipeId));
  if (!listed) return { ok: false, code: 'not-found', message: "That recipe isn't in the family box any more." };
  return { ok: true };
}

/** Pure: the synced doc as a recipe someone else may copy (null when deleted or not a recipe). */
function shareableFields(doc) {
  if (!doc || doc.isDeleted === true || typeof doc.title !== 'string' || !doc.title.trim()) return null;
  const out = {};
  for (const [k, v] of Object.entries(doc)) if (!PRIVATE_FIELDS.includes(k)) out[k] = v;
  // A phone's own file path means nothing on another device.
  if (typeof out.photo === 'string' && !/^https?:\/\//.test(out.photo)) delete out.photo;
  return out;
}

/** Pure: the backed-up photo object of [owner]'s recipe, or null when the ref is not exactly theirs. */
function photoPathOf(doc, owner) {
  const ref = doc && doc.photoRef;
  if (typeof ref !== 'string') return null;
  const m = PHOTO_REF.exec(ref);
  return m && m[1] === owner ? ref : null;
}

const db = () => getFirestore();

const familyRecipe = onCall(callOpts, async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const uid = request.auth.uid;
  const d = request.data || {};
  const fid = d.familyId;
  const owner = d.ownerUid;
  const recipeId = d.recipeId;
  if (![fid, owner, recipeId].every((x) => typeof x === 'string' && ID_SHAPE.test(x))) {
    throw new HttpsError('invalid-argument', 'That recipe link is not right.');
  }
  const famRef = db().collection('families').doc(fid);
  const [fam, lists] = await Promise.all([
    famRef.get(),
    famRef.collection(BOXES).where('owner', '==', owner).get(),
  ]);
  const decision = decideFamilyRecipe({
    family: fam.exists ? fam.data() : null, uid, owner, recipeId, lists: lists.docs.map((x) => x.data()),
  });
  if (!decision.ok) throw new HttpsError(decision.code, decision.message);
  const snap = await db().doc(`users/${owner}/recipes/${recipeId}`).get();
  const fields = shareableFields(snap.exists ? snap.data() : null);
  if (!fields) throw new HttpsError('not-found', "That recipe isn't in the cloud yet. Ask them to open Coquina once.");
  const out = { recipe: fields };
  const path = d.photo === true ? photoPathOf(snap.data(), owner) : null;
  if (path) {
    try {
      const { getStorage } = require('firebase-admin/storage');
      const file = getStorage().bucket().file(path);
      const [meta] = await file.getMetadata();
      if (Number(meta.size) > 0 && Number(meta.size) <= MAX_PHOTO_BYTES) {
        const [bytes] = await file.download();
        out.photo = bytes.toString('base64');
      }
    } catch (e) {
      // No photo backed up yet (or Storage refused): the recipe still comes without it.
      console.warn('familyRecipe photo skipped', e && e.code);
    }
  }
  return out;
});

/** Pure: may [uid] set the family box to only their recipes (or back to everyone's)? Owner only. */
function decideSetFamilyBox({ family, uid, ownerUid }) {
  const members = (family && family.members) || {};
  if (!family || !Object.prototype.hasOwnProperty.call(members, uid)) {
    return { ok: false, code: 'not-found', message: "You're not in that family." };
  }
  if (ownerUid !== uid) return { ok: false, code: 'permission-denied', message: "Only the family's owner can change the family box." };
  return { ok: true };
}

const setFamilyBox = onCall(callOpts, async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const uid = request.auth.uid;
  const d = request.data || {};
  if (typeof d.onlyMine !== 'boolean') throw new HttpsError('invalid-argument', 'Say whose recipes.');
  const { familyOwner, pickFamily } = require('./families');
  const mine = await db().collection('familyMembers').doc(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, d.familyId);
  if (!fid) throw new HttpsError('not-found', "You're not in a family.");
  const ref = db().collection('families').doc(fid);
  const result = await db().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const family = snap.exists ? snap.data() : null;
    const decision = decideSetFamilyBox({ family, uid, ownerUid: family ? familyOwner(family) : null });
    if (!decision.ok) return decision;
    tx.update(ref, { boxOwnerUid: d.onlyMine ? uid : FieldValue.delete() });
    return decision;
  });
  if (!result.ok) throw new HttpsError(result.code, result.message);
  return { familyId: fid, boxOwnerUid: d.onlyMine ? uid : null };
});

/** Deletes [uid]'s lists from family [fid] (they left, or their account is going). Best effort. */
async function deleteBoxOf(fid, uid) {
  const snap = await db().collection('families').doc(fid).collection(BOXES).where('owner', '==', uid).get();
  if (snap.empty) return 0;
  const batch = db().batch();
  snap.docs.forEach((x) => batch.delete(x.ref));
  await batch.commit();
  return snap.size;
}

module.exports = { familyRecipe, setFamilyBox, deleteBoxOf, decideFamilyRecipe, decideSetFamilyBox, familyBoxOwner, shareableFields, photoPathOf, BOXES, PRIVATE_FIELDS };
