// Everyone's marks on a shared recipe (Todd, 2026-12-01: "stars faces and favorites should show the user's rating, but
// at the bottom of the recipe show everyone else's"). Each member's own marks live privately at
// users/{uid}/sharedMarks (the app); this keeps the shareable part, stars, face and heart (never notes), where the
// other members of that family or group can see it:
//
//   boxMarks/{f|g}_{boxId}_{recipeId}/people/{uid}   {rating, easeRating, favorite, at}
//
// Server only: no rule matches boxMarks, so no client reads or writes it; both callables check that the caller is a
// current member of that family or group, and the list shows current members only.
//
//   setBoxMarks({box: 'family'|'group', boxId, recipeId, rating, easeRating, favorite})   your own; all empty = removed
//   boxMarks({box, boxId, recipeId}) -> {people: [{uid, name, rating, easeRating, favorite}]}  everyone else's
'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { getFirestore } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const callOpts = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS };
const ID = /^[A-Za-z0-9_-]{1,128}$/;

/** Pure: 1..5 or null. */
const star = (v) => (Number.isInteger(v) && v >= 1 && v <= 5 ? v : null);

/** Pure: the request's box and recipe, or an error message. */
function targetOf(d) {
  const box = d && d.box;
  if (box !== 'family' && box !== 'group') return { error: 'Say which box.' };
  if (typeof d.boxId !== 'string' || !ID.test(d.boxId) || typeof d.recipeId !== 'string' || !ID.test(d.recipeId)) return { error: 'Say which recipe.' };
  return { box, boxId: d.boxId, recipeId: d.recipeId, key: `${box === 'family' ? 'f' : 'g'}_${d.boxId}_${d.recipeId}` };
}

/** Pure: the marks to keep, or null when there is nothing to keep. */
function marksOf(d) {
  const m = { rating: star(d.rating), easeRating: star(d.easeRating), favorite: d.favorite === true };
  return m.rating === null && m.easeRating === null && !m.favorite ? null : m;
}

/** Pure: everyone else's marks, current members only, named, best rated first. */
function peopleOf(rows, box, me) {
  const members = box.members || {};
  const uids = Array.isArray(box.memberUids) ? box.memberUids : [];
  return rows
    .filter((r) => r.uid !== me && uids.includes(r.uid))
    .map((r) => ({ uid: r.uid, name: (members[r.uid] && members[r.uid].name) || 'Member', rating: star(r.rating), easeRating: star(r.easeRating), favorite: r.favorite === true }))
    .sort((a, b) => (b.rating || 0) - (a.rating || 0) || a.name.localeCompare(b.name));
}

async function boxOf(request) {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const t = targetOf(request.data || {});
  if (t.error) throw new HttpsError('invalid-argument', t.error);
  const snap = await getFirestore().collection(t.box === 'family' ? 'families' : 'groups').doc(t.boxId).get();
  const box = snap.exists ? snap.data() : null;
  if (!box || !(box.memberUids || []).includes(request.auth.uid)) {
    throw new HttpsError('permission-denied', t.box === 'family' ? "You're not in that family." : "You're not in that group.");
  }
  return { uid: request.auth.uid, t, box };
}

const setBoxMarks = onCall(callOpts, async (request) => {
  const { uid, t } = await boxOf(request);
  const ref = getFirestore().collection('boxMarks').doc(t.key).collection('people').doc(uid);
  const m = marksOf(request.data || {});
  if (m === null) await ref.delete();
  else await ref.set({ ...m, at: Date.now() });
  return { ok: true };
});

const boxMarks = onCall(callOpts, async (request) => {
  const { uid, t, box } = await boxOf(request);
  const snap = await getFirestore().collection('boxMarks').doc(t.key).collection('people').limit(200).get();
  return { people: peopleOf(snap.docs.map((d) => ({ uid: d.id, ...d.data() })), box, uid) };
});

/**
 * Account deletion (2026-12-02): [uid]'s marks on every shared recipe, in any family or group, including ones they have
 * left since. The people docs hold no uid field and their parents (boxMarks/{key}) are never written, so this lists
 * every key (listDocuments finds keys without a document of their own) and looks for people/{uid} under each, 100 at a
 * time. Fine at today's size (one read per marked recipe in the whole app); past many thousands of marked recipes, add a
 * uid field and a collection-group index instead. Returns how many went.
 */
async function deleteMarksOf(db, uid) {
  if (typeof uid !== 'string' || !ID.test(uid)) throw new Error('uid required');
  const keys = await db.collection('boxMarks').listDocuments();
  let n = 0;
  for (let i = 0; i < keys.length; i += 100) {
    const refs = keys.slice(i, i + 100).map((k) => k.collection('people').doc(uid));
    const snaps = await db.getAll(...refs);
    const there = snaps.filter((s) => s.exists);
    if (!there.length) continue;
    const batch = db.batch();
    there.forEach((s) => batch.delete(s.ref));
    await batch.commit();
    n += there.length;
  }
  return n;
}

module.exports = { setBoxMarks, boxMarks, targetOf, marksOf, peopleOf, deleteMarksOf };
