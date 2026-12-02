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
'use strict';

const crypto = require('node:crypto');

const VOTES = 'recipeVotes';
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

/** Writes the whole copy for a group in [tx] (after its reads). */
function writeAll(tx, groupRef, byRecipe, FieldValue) {
  const col = groupRef.collection(VOTES);
  for (const [id, votes] of Object.entries(bucketsOf(byRecipe))) tx.set(col.doc(id), { votes, at: FieldValue.serverTimestamp() });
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

module.exports = { VOTES, META, VERSION, bucketOf, starsOf, bucketsOf, applyVote, rebuildGroup };
