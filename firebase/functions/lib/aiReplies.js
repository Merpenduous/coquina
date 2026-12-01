// Todd 2026-12-01 ("do your recommendations"): a retried AI request is never charged twice.
//
// The app waited 60 s while aiRequest may run for up to 180 s, so a slow answer was charged, then lost, and the
// person's retry was charged again. Now the app sends a `requestId` (a fresh UUID per tap, the same one on its own
// retries). The first call with that id claims aiReplies/{uid}_{requestId}; when it finishes, the answer it returned
// is kept there for REPLY_MINUTES. A repeat with the same id gets that same answer back without a model call and
// without taking anything, or "still working" while the first is running. A call that failed (threw) clears its
// claim, so its retry runs normally. Requests without a requestId (older apps) work exactly as before.
//
// aiReplies/* matches no rule, so no client can read or write it; deleteAccount removes the person's docs, and
// `expireAt` lets a Firestore TTL policy clean up the rest.
'use strict';

const COLLECTION = 'aiReplies';
const REPLY_MINUTES = 15;
/** A "running" claim older than this is treated as dead (aiRequest's timeout is 180 s). */
const RUNNING_STALE_MS = 200 * 1000;
const BUSY_MESSAGE = 'Still working on that one. Give it a minute, then try again.';

/** A usable request id (letters, digits, - and _, 8 to 64 long), or null. Exported for tests. */
function requestIdOf(v) {
  return typeof v === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(v) ? v : null;
}

const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : typeof t === 'number' ? t : 0);

/**
 * Pure: what to do with an existing reply doc (or none). 'run' = claim it and run; 'replay' = send d.reply;
 * 'busy' = the first call is still running. Exported for tests.
 */
function decide(d, nowMs) {
  if (!d) return 'run';
  if (d.state === 'done' && d.reply && nowMs - millis(d.at) <= REPLY_MINUTES * 60000) return 'replay';
  if (d.state === 'running' && nowMs - millis(d.at) < RUNNING_STALE_MS) return 'busy';
  return 'run';
}

/**
 * Runs [run] once per (uid, requestId). Without a valid requestId it just runs. [run] returns the callable's answer.
 */
async function withReplyCache(db, FieldValue, uid, rawId, run, now = new Date()) {
  const requestId = requestIdOf(rawId);
  if (!requestId) return run();
  const ref = db.collection(COLLECTION).doc(`${uid}_${requestId}`);
  const nowMs = now.getTime();
  const expireAt = new Date(nowMs + REPLY_MINUTES * 60000);
  const outcome = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const d = snap.exists ? snap.data() : null;
    const what = decide(d, nowMs);
    if (what === 'run') tx.set(ref, { uid, state: 'running', at: FieldValue.serverTimestamp(), expireAt });
    return { what, reply: what === 'replay' ? d.reply : null };
  });
  if (outcome.what === 'replay') return { ...outcome.reply, replayed: true };
  if (outcome.what === 'busy') return { ok: false, reason: 'busy', message: BUSY_MESSAGE, counted: false };
  let reply;
  try {
    reply = await run();
  } catch (e) {
    await ref.delete().catch(() => {});
    throw e;
  }
  await ref.set({ uid, state: 'done', reply, at: FieldValue.serverTimestamp(), expireAt }).catch((e) => {
    console.error('aiReplies: answer not kept', (e && e.code) || 'error');
  });
  return reply;
}

module.exports = { COLLECTION, REPLY_MINUTES, RUNNING_STALE_MS, BUSY_MESSAGE, requestIdOf, decide, withReplyCache };
