// Moving a recipe into a family or Friend Group box carries everything of the mover's with it (Todd, 2026-12-02:
// "moving to family box should move everything": private marks, flags, notes, ratings). The box copy holds the shared
// recipe (every field, the original and simplified steps, tags, courses, protein, photo, Tidy up flags: familyRecipes.js
// already sends those). What is the mover's own, and so never goes into the shared copy, follows them to the recipe in
// its new home instead:
//
//   users/{uid}/sharedMarks/f_{fid}_{id}  their stars, Ease face, heart and notes (what the app and the website already
//        show as "your marks" on a family or group recipe), plus their cook history on it: cookedCount and the make-time
//        average (makeSecondsTotal, makeTimedCount). Merged with any marks they already had on that box recipe.
//        Written here (admin), so the clients' rules stay as they are: clients write only the five keys they always
//        wrote, with merge, so the cook history stays.
//   boxMarks/f_{fid}_{id}/people/{uid}    their stars, face and heart, which the family sees at the bottom of the
//        recipe (boxMarks.js), exactly as if they had marked the box recipe themselves. Never notes.
//   users/{uid}/foodCourt/{day}.votes     Rate's thumbs up / down on the recipe in My box (m_<ownId>) become their
//        answer on the box recipe (f_<fid>_<id>), so Rate doesn't ask again and the answer isn't lost. Clients may write
//        only today's day doc (firestore.rules), so only the server can move older answers.
//
// A member's move waits for the owner: the carry waits with it in the pending doc (server only, never handed out) and
// is applied when the owner approves; declined, nothing is written and the person's own copy (with its marks) stays.
'use strict';

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const NOTES_MAX = 100000; // firestore.rules sharedMarkOk
const COUNT_MAX = 1000000;
const RATE_DAYS = 100; // Rate looks back 90 days

const star = (v) => (Number.isInteger(v) && v >= 1 && v <= 5 ? v : null);
const count = (v) => (Number.isFinite(v) && v > 0 ? Math.min(Math.trunc(v), COUNT_MAX) : 0);
const text = (v) => (typeof v === 'string' ? v.slice(0, NOTES_MAX) : '');

/** Pure: the sharedMarks / boxMarks key of a family or Friend Group recipe (the app's SharedMarkKeys.family). */
const markKey = (fid, id) => `f_${fid}_${id}`;

/** Pure: the mover's own part of the recipe they sent ([raw]: the fields as the app or website sent them, before
 * cleanFields drops these), with the id it had in their box ([ownId], when sent). Null when there is nothing to carry. */
function carryOf(raw, ownId) {
  const f = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  const c = {
    rating: star(f.rating),
    easeRating: star(f.easeRating),
    favorite: f.favorite === true || f.favorite === 'true',
    notes: text(f.notes),
    cookedCount: count(f.cookedCount),
    makeSecondsTotal: count(f.makeSecondsTotal),
    makeTimedCount: count(f.makeTimedCount),
  };
  if (c.makeSecondsTotal === 0 || c.makeTimedCount === 0) { c.makeSecondsTotal = 0; c.makeTimedCount = 0; }
  if (typeof ownId === 'string' && ID.test(ownId)) c.ownId = ownId;
  const empty = c.rating === null && c.easeRating === null && !c.favorite && !c.notes.trim() && c.cookedCount === 0
    && c.makeTimedCount === 0 && !c.ownId;
  return empty ? null : c;
}

/** Pure: two notes as one, nothing lost: either when the other is empty or already in it, else both (theirs first). */
function joinNotes(a, b) {
  const x = text(a);
  const y = text(b);
  if (!x.trim()) return y;
  if (!y.trim() || x.includes(y.trim())) return x;
  if (y.includes(x.trim())) return y;
  return `${x.trimEnd()}\n\n${y.trimStart()}`.slice(0, NOTES_MAX);
}

/**
 * Pure: the sharedMarks doc after the carry [c] lands on [existing] (the mover's marks already on that box recipe, or
 * null). The moved recipe's own marks win where it has them; anything only the existing marks have is kept; notes are
 * joined; cook history takes the larger (a recipe moved, pulled back and moved again is not counted twice).
 */
function mergedMarks(existing, c, now = Date.now()) {
  const e = existing && typeof existing === 'object' ? existing : {};
  const out = {
    rating: c.rating ?? star(e.rating),
    easeRating: c.easeRating ?? star(e.easeRating),
    favorite: c.favorite || e.favorite === true,
    notes: joinNotes(e.notes, c.notes),
    at: now,
  };
  const cooked = Math.max(c.cookedCount, count(e.cookedCount));
  if (cooked > 0) out.cookedCount = cooked;
  // The make-time average as a pair: the one with more timed cooks behind it.
  const mine = [c.makeSecondsTotal, c.makeTimedCount];
  const theirs = [count(e.makeSecondsTotal), count(e.makeTimedCount)];
  const [secs, n] = theirs[1] > mine[1] && theirs[0] > 0 ? theirs : mine;
  if (secs > 0 && n > 0) { out.makeSecondsTotal = secs; out.makeTimedCount = n; }
  return out;
}

/** Pure: the part the family sees (boxMarks.js people doc), or null when there is none. */
function boxPartOf(m, now = Date.now()) {
  const out = { rating: star(m.rating), easeRating: star(m.easeRating), favorite: m.favorite === true };
  return out.rating === null && out.easeRating === null && !out.favorite ? null : { ...out, at: now };
}

/** Pure: a carry as stored (a pending doc's `carry`) read back the same way, or null. */
const cleanCarry = (c) => (c && typeof c === 'object' && !Array.isArray(c) ? carryOf(c, c.ownId) : null);

/** Pure: whether the carry changes the marks at all (only an ownId: Rate's answers move, the marks stay as they are). */
function hasMarks(carry) {
  const c = cleanCarry(carry);
  return !!c && (c.rating !== null || c.easeRating !== null || c.favorite || !!c.notes.trim() || c.cookedCount > 0 || c.makeTimedCount > 0);
}

/** The refs one carry writes (sharedMarks, boxMarks) for [uid]'s recipe [id] in box [fid]. */
function refsOf(db, uid, fid, id) {
  const key = markKey(fid, id);
  return {
    marks: db.collection('users').doc(uid).collection('sharedMarks').doc(key),
    box: db.collection('boxMarks').doc(key).collection('people').doc(uid),
  };
}

/** In a transaction, after every read: [c] onto [existingSnap] (read in the same transaction). */
function writeCarry(tx, refs, existingSnap, carry, now = Date.now()) {
  const c = cleanCarry(carry);
  if (!hasMarks(c)) return null;
  const m = mergedMarks(existingSnap && existingSnap.exists ? existingSnap.data() : null, c, now);
  tx.set(refs.marks, m);
  const part = boxPartOf(m, now);
  if (part) tx.set(refs.box, part);
  return m;
}

/** Pure: Rate's day docs' votes with each answer on m_<from> moved to [to] (a later answer already there stays). Returns
 * the changed docs as [{id, set: {key: verdict}, drop: [key]}]. */
function rekeyedVotes(days, moves) {
  const out = [];
  for (const d of days) {
    const votes = d && d.votes && typeof d.votes === 'object' ? d.votes : {};
    const set = {};
    const drop = [];
    for (const [from, to] of moves) {
      const old = `m_${from}`;
      const v = votes[old];
      if (v !== 'up' && v !== 'down') continue;
      if (votes[to] !== 'up' && votes[to] !== 'down') set[to] = v;
      drop.push(old);
    }
    if (drop.length) out.push({ id: d.id, set, drop });
  }
  return out;
}

/** Best effort, after the move: Rate's answers on the moved recipes follow them ([moves]: [ownId, boxKey]). */
async function moveRateVotes(db, uid, moves, now = Date.now()) {
  if (!moves.length) return 0;
  const { FieldPath, FieldValue } = require('firebase-admin/firestore');
  const since = new Date(now - RATE_DAYS * 86400000).toISOString().slice(0, 10);
  try {
    const snap = await db.collection('users').doc(uid).collection('foodCourt').orderBy(FieldPath.documentId()).startAt(since).limit(400).get();
    const changes = rekeyedVotes(snap.docs.map((d) => ({ id: d.id, votes: d.get('votes') })), moves);
    for (const ch of changes) {
      const args = [];
      for (const [k, v] of Object.entries(ch.set)) args.push(new FieldPath('votes', k), v);
      for (const k of ch.drop) args.push(new FieldPath('votes', k), FieldValue.delete());
      await db.collection('users').doc(uid).collection('foodCourt').doc(ch.id).update(...args);
    }
    return changes.length;
  } catch (e) {
    console.warn('rate answers not moved', e && e.code);
    return 0;
  }
}

module.exports = { carryOf, cleanCarry, joinNotes, mergedMarks, boxPartOf, hasMarks, markKey, refsOf, writeCarry, rekeyedVotes, moveRateVotes, NOTES_MAX, RATE_DAYS };
