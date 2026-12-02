// App-wide counters in shards (db review DM-4). One Firestore document sustains about one write a second, and the
// app-wide month counters (usage/_global_YYYY-MM, usage/_paid_YYYY-MM, usage/_tts_YYYY-MM, aiCosts/{YYYY-MM}) took a
// write, and most of them a transaction's read lock, on every AI or voice call.
//
// Now every increment goes to one of SHARDS docs picked at random, <doc>/shards/{0..SHARDS-1}, and a reader sums the
// doc itself and its shards (total / totalTx). The doc itself keeps what was counted on it before this change (so a
// month already under way keeps its numbers) and the rarely written fields (packActions and bonusMicros from the
// RevenueCat webhook, month).
//
// Cap checks stay safe:
//   - Nothing is ever lost from a count: every increment lands on some shard, and a read sums every shard.
//   - Spend (spentMicros, micros) was never transactional: it is added after the model answers, so a check always
//     saw the spend recorded so far. A fresh read of the shards (never cached) sees the same.
//   - A count whose cap a transaction enforced exactly (the family count with a count cap, the voice month's
//     characters) is checked on a fresh read outside the transaction while far from its cap, and inside the
//     transaction (every shard read, so it serializes exactly as the one doc did) once within HEADROOM requests of
//     it. Far from the cap, requests that race between their read and their write can only add up to the requests
//     in flight at once, which is far below HEADROOM; so the cap itself is never passed.
'use strict';

const SHARDS = 10;
const HEADROOM = 50; // requests: the last stretch before a cap is checked exactly, in the transaction

/** The shard docs of [ref] (fixed ids, so a transaction can read them all with getAll). */
function shardRefs(ref) {
  return Array.from({ length: SHARDS }, (_, k) => ref.collection('shards').doc(String(k)));
}

/** A random shard of [ref] for one increment. */
function pick(ref, rand = Math.random) {
  return ref.collection('shards').doc(String(Math.floor(rand() * SHARDS) % SHARDS));
}

/**
 * Pure: the doc's data and its shards' data summed: numbers add up (nested maps too, so byDay / byKind work);
 * anything else is the doc's own value, else the first shard's that has one. Missing docs are null.
 */
function sum(datas) {
  let out = {};
  for (const d of datas) if (d) out = merge(out, d);
  return out;
}
// Plain objects are maps; Timestamps and other class instances are values.
const isMap = (v) => v !== null && typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype;
function merge(a, b) {
  if (b === undefined || b === null) return a;
  if (a === undefined || a === null) return isMap(b) ? merge({}, b) : b;
  if (typeof a === 'number' && typeof b === 'number') return a + b;
  if (isMap(a) && isMap(b)) {
    const out = { ...a };
    for (const [k, v] of Object.entries(b)) out[k] = merge(out[k], v);
    return out;
  }
  return a;
}

/** The summed data of [ref] and its shards ({} when none exists), read now (never cached). Not in a transaction. */
async function total(db, ref) {
  const snaps = await db.getAll(ref, ...shardRefs(ref));
  return sum(snaps.map((s) => (s.exists ? s.data() : null)));
}

/** The same inside transaction [tx]: every shard is read, so the transaction serializes as the one doc did. */
async function totalTx(tx, ref) {
  const snaps = await tx.getAll(ref, ...shardRefs(ref));
  return sum(snaps.map((s) => (s.exists ? s.data() : null)));
}

/** Adds [body] (FieldValue.increment values, plus any plain fields) to a random shard of [ref], in [tx] when given. */
function add(ref, body, tx = null) {
  const shard = pick(ref);
  if (tx) {
    tx.set(shard, body, { merge: true });
    return Promise.resolve();
  }
  return shard.set(body, { merge: true });
}

/** Pure: check exactly (in the transaction) when [room] left under a cap is within HEADROOM requests of [need] each.
 * [room] null = no cap. */
function nearCap(room, need) {
  return room != null && room < Math.max(1, need) * (HEADROOM + 1);
}

module.exports = { SHARDS, HEADROOM, shardRefs, pick, sum, total, totalTx, add, nearCap };
