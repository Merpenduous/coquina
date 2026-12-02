// A group's votes in one place (db review CP-3). Each member's vote on a shared recipe is groups/{g}/recipes/{r}/ratings/{uid}
// {stars, at}, written by the phones and the website as before. Readers used to open one listener per shared recipe
// (300 shared recipes = 300 listeners a member, each billed a read on every attach). This trigger keeps a copy of every
// vote in a few server-only docs a member reads with ONE listener:
//
//   groups/{g}/recipeVotes/meta       {built: true, v: 1, at}   present once the copy holds every vote of the group
//   groups/{g}/recipeVotes/b{0..f}    {votes: {recipeId: {uid: stars}}, at}   the recipes whose sha256(id) starts with
//                                     that hex character (16 docs, so a big group stays far below 1 MiB a doc)
//
// Members read them (firestore.rules); nobody but this function writes them. The first vote after this deploys in a
// group builds the whole copy from the ratings (one transaction), so readers can trust it once `meta.built` is true;
// until then they keep the per-recipe listeners. tools/backfill-group-votes.js builds every group ahead of time.
// Votes on a recipe that has been unshared stay in the copy until the next rebuild; readers only show votes for the
// shared recipes they have.
//
// Sounds good (Todd, 2026-12-02: "sounds good filter by people in family or group"): the same bucket docs also carry
//   soundsGood: {recipeId: {uid: atMs}}   who in the group gave the recipe a thumbs up in Rate, and when
// written only by the groupSoundsGood callable below (a member's own thumbs up, nobody else's), so a member sees who
// said Sounds good with the listener they already have and no read per recipe. A rebuild of the votes leaves it alone
// (mergeFields), and readers from before it ignore the field. It is the only copy: a thumbs up on a group recipe is
// otherwise private (users/{uid}/foodCourt). Planning a recipe never takes it off (Todd: "it's shadow stars").
'use strict';

const crypto = require('node:crypto');

const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');

const VOTES = 'recipeVotes';
const SOUNDS_GOOD = 'soundsGood';
const ID = /^[A-Za-z0-9_-]{1,128}$/;
const META = 'meta';
const VERSION = 1;
const HEX = '0123456789abcdef';

/** Pure: the bucket doc id of a recipe id. */
const bucketOf = (recipeId) => `b${crypto.createHash('sha256').update(String(recipeId)).digest('hex').charAt(0)}`;

/** Pure: a vote's stars (1..5) or null. */
const starsOf = (d) => (d && Number.isInteger(d.stars) && d.stars >= 1 && d.stars <= 5 ? d.stars : null);

/** Pure: {bucketId: {votes}} for every bucket from [byRecipe] (Map recipeId -> Map uid -> stars). */
function bucketsOf(byRecipe) {
  const out = {};
  for (const h of HEX) out[`b${h}`] = {};
  for (const [rid, votes] of byRecipe) {
    if (votes.size === 0) continue;
    out[bucketOf(rid)][rid] = Object.fromEntries(votes);
  }
  return out;
}

/** Reads every vote of group [gid] in [tx]: Map recipeId -> Map uid -> stars (shared recipes only). */
async function readAll(tx, groupRef) {
  const recipes = await tx.get(groupRef.collection('recipes').select());
  const byRecipe = new Map();
  const ratings = await Promise.all(recipes.docs.map((r) => tx.get(r.ref.collection('ratings'))));
  recipes.docs.forEach((r, k) => {
    const m = new Map();
    for (const d of ratings[k].docs) {
      const s = starsOf(d.data());
      if (s !== null) m.set(d.id, s);
    }
    byRecipe.set(r.id, m);
  });
  return byRecipe;
}

/** Writes the whole copy for a group in [tx] (after its reads). Only `votes` and `at` are replaced: a bucket's
 * `soundsGood` (written by groupSoundsGood, not rebuilt from anything) stays as it is. */
function writeAll(tx, groupRef, byRecipe, FieldValue) {
  const col = groupRef.collection(VOTES);
  for (const [id, votes] of Object.entries(bucketsOf(byRecipe))) {
    tx.set(col.doc(id), { votes, at: FieldValue.serverTimestamp() }, { mergeFields: ['votes', 'at'] });
  }
  tx.set(col.doc(META), { built: true, v: VERSION, at: FieldValue.serverTimestamp() });
}

/**
 * One vote changed (groups/{gid}/recipes/{rid}/ratings/{uid}): copies its current value (read again here, so a late or
 * repeated event can't put back an old vote), or builds the whole copy when the group has none yet.
 */
async function applyVote(db, FieldValue, { gid, rid, uid }) {
  const groupRef = db.collection('groups').doc(gid);
  const col = groupRef.collection(VOTES);
  return db.runTransaction(async (tx) => {
    const [meta, vote] = await tx.getAll(col.doc(META), groupRef.collection('recipes').doc(rid).collection('ratings').doc(uid));
    if (!meta.exists || meta.get('built') !== true || meta.get('v') !== VERSION) {
      writeAll(tx, groupRef, await readAll(tx, groupRef), FieldValue);
      return 'built';
    }
    const stars = vote.exists ? starsOf(vote.data()) : null;
    tx.set(col.doc(bucketOf(rid)), { votes: { [rid]: { [uid]: stars === null ? FieldValue.delete() : stars } }, at: FieldValue.serverTimestamp() }, { merge: true });
    return 'copied';
  });
}

/** Builds (or rebuilds) one group's copy; the backfill script's step. */
async function rebuildGroup(db, FieldValue, gid, { write = true } = {}) {
  const groupRef = db.collection('groups').doc(gid);
  return db.runTransaction(async (tx) => {
    const byRecipe = await readAll(tx, groupRef);
    if (write) writeAll(tx, groupRef, byRecipe, FieldValue);
    let votes = 0;
    for (const m of byRecipe.values()) votes += m.size;
    return { recipes: byRecipe.size, votes };
  });
}

// ------------------------------------------------------------------ Sounds good

/** Pure: the request's group, recipe and on/off, or {error}. */
function soundsGoodRequest(d) {
  if (!d || typeof d.groupId !== 'string' || !ID.test(d.groupId)) return { error: 'Say which group.' };
  if (typeof d.recipeId !== 'string' || !ID.test(d.recipeId)) return { error: 'Say which recipe.' };
  if (typeof d.on !== 'boolean') return { error: 'Say Sounds good or not.' };
  return { groupId: d.groupId, recipeId: d.recipeId, on: d.on };
}

/** Pure: the bucket's soundsGood entries of people no longer in the group, as [[recipeId, uid]] to delete. */
function staleSoundsGood(bucket, memberUids) {
  const members = new Set(memberUids || []);
  const out = [];
  const sg = bucket && typeof bucket[SOUNDS_GOOD] === 'object' && bucket[SOUNDS_GOOD] ? bucket[SOUNDS_GOOD] : {};
  for (const [rid, byUid] of Object.entries(sg)) {
    if (!byUid || typeof byUid !== 'object') continue;
    for (const uid of Object.keys(byUid)) if (!members.has(uid)) out.push([rid, uid]);
  }
  return out;
}

/** Pure: the merge that sets (at) or clears (at = null) one person's Sounds good, and clears [stale] ones. */
function soundsGoodPatch(recipeId, uid, at, stale, FieldValue) {
  const sg = {};
  for (const [rid, u] of stale) (sg[rid] ??= {})[u] = FieldValue.delete();
  (sg[recipeId] ??= {})[uid] = at === null ? FieldValue.delete() : at;
  return { [SOUNDS_GOOD]: sg, at: FieldValue.serverTimestamp() };
}

/**
 * One member's Sounds good on one shared recipe of the group, on or off. The group's copy is built first when it has
 * none yet (so readers switch to it and see the mark). While writing a bucket, the marks there of people who have left
 * the group go too. Returns 'on' | 'off'.
 */
async function applySoundsGood(db, FieldValue, { gid, rid, uid, on, now = Date.now() }) {
  const groupRef = db.collection('groups').doc(gid);
  const col = groupRef.collection(VOTES);
  const meta = await col.doc(META).get();
  if (!meta.exists || meta.get('built') !== true || meta.get('v') !== VERSION) await rebuildGroup(db, FieldValue, gid);
  return db.runTransaction(async (tx) => {
    const [group, bucket] = await tx.getAll(groupRef, col.doc(bucketOf(rid)));
    const members = group.exists ? group.get('memberUids') || [] : [];
    if (!members.includes(uid)) throw new HttpsError('permission-denied', "You're not in that group.");
    const stale = staleSoundsGood(bucket.exists ? bucket.data() : null, members);
    tx.set(col.doc(bucketOf(rid)), soundsGoodPatch(rid, uid, on ? now : null, stale, FieldValue), { merge: true });
    return on ? 'on' : 'off';
  });
}

/**
 * groupSoundsGood({groupId, recipeId, on}) -> {ok, on}: the caller's own thumbs up (on) on a recipe shared in a group
 * they are in, or taking it back. Only for a recipe the group still has (on); taking one back always works. The app's
 * and the website's Rate call it after a thumbs up on a group's card, beside the private Rate vote. Built like
 * boxMarks' callables (the same options).
 */
const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const groupSoundsGood = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS }, async (request) => {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const r = soundsGoodRequest(request.data || {});
  if (r.error) throw new HttpsError('invalid-argument', r.error);
  const { getFirestore, FieldValue } = require('firebase-admin/firestore');
  const db = getFirestore();
  const groupRef = db.collection('groups').doc(r.groupId);
  const [group, recipe] = await db.getAll(groupRef, groupRef.collection('recipes').doc(r.recipeId));
  if (!group.exists || !(group.get('memberUids') || []).includes(request.auth.uid)) {
    throw new HttpsError('permission-denied', "You're not in that group.");
  }
  if (r.on && (!recipe.exists || recipe.get('isDeleted') === true)) throw new HttpsError('not-found', 'That recipe is no longer in the group.');
  const done = await applySoundsGood(db, FieldValue, { gid: r.groupId, rid: r.recipeId, uid: request.auth.uid, on: r.on });
  return { ok: true, on: done === 'on' };
});

/** Account deletion: [uid]'s Sounds good in [gid]'s copy (every bucket). Returns how many went. */
async function deleteSoundsGoodOf(db, FieldValue, gid, uid) {
  const col = db.collection('groups').doc(gid).collection(VOTES);
  const snaps = await col.get();
  let n = 0;
  for (const d of snaps.docs) {
    if (d.id === META) continue;
    const sg = d.get(SOUNDS_GOOD) || {};
    const mine = Object.keys(sg).filter((rid) => sg[rid] && typeof sg[rid] === 'object' && uid in sg[rid]);
    if (!mine.length) continue;
    const patch = {};
    for (const rid of mine) patch[rid] = { [uid]: FieldValue.delete() };
    await d.ref.set({ [SOUNDS_GOOD]: patch }, { merge: true });
    n += mine.length;
  }
  return n;
}

module.exports = {
  VOTES, META, VERSION, SOUNDS_GOOD, bucketOf, starsOf, bucketsOf, applyVote, rebuildGroup,
  soundsGoodRequest, staleSoundsGood, soundsGoodPatch, applySoundsGood, groupSoundsGood, deleteSoundsGoodOf,
};
