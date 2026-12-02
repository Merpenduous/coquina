// SY-2 (Todd 2026-12-02, "build all your recommendations"): clamp per-field sync stamps that sit in the future.
//
// Every synced document keeps `_ts: {field: epochMillis}`, and a field is last-writer-wins on that stamp. A stamp far
// in the future (a phone whose clock is a year ahead, a bug, a hostile family member) can then never be overwritten
// by anyone, which looks like "sync lost my change". firestore.rules cannot look inside the `_ts` map, so this job
// does: every night (clampFutureStamps in index.js) it reads the sync documents written since the last run (by `_m`,
// which the rules now require to be the server's time on every write) and sets any stamp more than [aheadMs] ahead of
// now back to now, stamping `_m` so every phone re-reads the document.
//
// Dry run unless TS_CLAMP.apply (config.js) is true: it only logs what it would change. A one-time full pass over
// documents written before the rules required `_m` is tools/clamp-future-stamps.js (dry run by default too).
'use strict';

/** The collection groups that hold per-field stamped sync documents. */
const SYNC_GROUPS = Object.freeze(['recipes', 'pantry', 'plan', 'grocery']);

/** Only the person's own and the family's sync copies (groups/{g}/recipes are not per-field synced the same way). */
const SYNC_PATH = /^(users\/[^/]+\/(recipes|pantry|plan|grocery)|families\/[^/]+\/(plan|grocery|pantry))\/[^/]+$/;

const DAY_MS = 24 * 60 * 60 * 1000;

/** Pure: the `_ts` entries of [data] more than [aheadMs] past [nowMs], as {field: stamp}; empty when none. */
function futureStamps(data, nowMs, aheadMs = DAY_MS) {
  const ts = data && data._ts;
  const out = {};
  if (!ts || typeof ts !== 'object' || Array.isArray(ts)) return out;
  for (const [k, v] of Object.entries(ts)) {
    if (typeof v === 'number' && Number.isFinite(v) && v > nowMs + aheadMs) out[k] = v;
  }
  return out;
}

/** Pure: is this document path one of the stamped sync copies? */
function isSyncPath(p) {
  return SYNC_PATH.test(p);
}

/**
 * Finds (and with [apply], clamps) future stamps. [sinceMs]: only documents whose `_m` is newer (the nightly run);
 * null = every document in the groups (the one-time tool). Returns counts plus up to 20 example paths. Never throws for
 * one group: a missing index (FAILED_PRECONDITION) or another error is reported in `errors` and the rest still run.
 *
 * deps: {Timestamp, FieldPath, FieldValue} from firebase-admin/firestore.
 */
async function clampFutureStamps(db, deps, { nowMs = Date.now(), aheadMs = DAY_MS, sinceMs = null, apply = false,
  maxDocs = 20000, pageSize = 300 } = {}) {
  const { Timestamp, FieldPath, FieldValue } = deps;
  const out = { apply, scanned: 0, future: 0, stamps: 0, clamped: 0, skipped: 0, examples: [], errors: [], truncated: false };
  for (const group of SYNC_GROUPS) {
    let q = db.collectionGroup(group);
    q = sinceMs == null ? q.orderBy(FieldPath.documentId()) : q.where('_m', '>', Timestamp.fromMillis(sinceMs)).orderBy('_m');
    let last = null;
    try {
      for (;;) {
        if (out.scanned >= maxDocs) { out.truncated = true; break; }
        const page = await (last ? q.startAfter(last) : q).limit(pageSize).get();
        if (page.empty) break;
        for (const d of page.docs) {
          out.scanned += 1;
          if (!isSyncPath(d.ref.path)) continue;
          const bad = futureStamps(d.data(), nowMs, aheadMs);
          const keys = Object.keys(bad);
          if (keys.length === 0) continue;
          out.future += 1;
          out.stamps += keys.length;
          if (out.examples.length < 20) out.examples.push(`${d.ref.path} (${keys.join(', ')})`);
          if (!apply) continue;
          const args = [];
          for (const k of keys) args.push(new FieldPath('_ts', k), nowMs);
          args.push('_m', FieldValue.serverTimestamp());
          try {
            // Only if nobody wrote it since this read; otherwise the next run looks again.
            await d.ref.update(...args, { lastUpdateTime: d.updateTime });
            out.clamped += 1;
          } catch {
            out.skipped += 1;
          }
        }
        last = page.docs[page.docs.length - 1];
        if (page.size < pageSize) break;
      }
    } catch (e) {
      out.errors.push(`${group}: ${(e && (e.code || e.message)) || e}`);
    }
  }
  return out;
}

module.exports = { SYNC_GROUPS, futureStamps, isSyncPath, clampFutureStamps, DAY_MS };
