// Todd's change (2026-12-01): "Start tracking all the costs in detail. I want to be sure we don't get clobbered by
// someone with 10000 recipes". Every paid-for model call (aiRequest, ideas moderation) is written to a cost ledger
// the app never sees (no rule matches aiCosts/*, so clients can neither read nor write it):
//
//   aiCosts/{YYYY-MM}                       the month: micros, calls, units, tokens, byKind, bySource, byDay; since
//                                           the db review (DM-4) counted in aiCosts/{YYYY-MM}/shards/{0..9}, summed
//                                           with the doc itself on read (lib/shardedCounter.js)
//   aiCosts/{YYYY-MM}/people/{uid}          one account's month: the same, plus byDay and lastAt
//
// micros = US$ x 1e6 from the API's own token usage x MODEL_PRICES (quota.costMicros), the same number the spend
// ceiling uses. units = recipes in a batch Clean up, else 1, so cost per recipe can be read off. No payload, answer,
// email or name is ever written here: only numbers, the kind and the uid.
//
// AI economics review (Todd 2026-12-02): an Adapt answer also adds to byKind.adapt.verdicts.{adaptable, partly, not,
// none} (calls) and byKind.adapt.verdictMicros.{...} (what those calls cost). "not" answers are free to the person but
// still a paid model call, so their share is the number to watch (tools/ai-costs.js prints it; above 15% is a warning).
//
// Caches (Todd 2026-12-02, "build caches"; lib/answerCache.js): the month doc also keeps cache.{hits, misses,
// savedMicros, byKind.{kind}.{hits, misses, savedMicros}, byDay.{dd}.{hits, savedMicros}}. A miss is counted in the
// same write as the call's cost (recordCost's [cache]); a hit, which has no cost, is one write (recordCacheHit).
// savedMicros = what the call that made the cached answer cost: what the hit did not spend.
'use strict';

const { AI_LIMITS } = require('../config');
const { opsLog, OPS_EVENTS } = require('./opsLog');
const counters = require('./shardedCounter');

const COLLECTION = 'aiCosts';

/** Adapt verdicts the ledger counts (anything else is filed as 'none'). */
const VERDICTS = Object.freeze(['adaptable', 'partly', 'not', 'none']);

/** "2026-12" and "01" for the UTC month and day of [now]. */
function keys(now) {
  const month = `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, '0')}`;
  const day = String(now.getUTCDate()).padStart(2, '0');
  return { month, day };
}

/** Token counts of one or more API usages, summed (non-numbers and negatives count as 0). */
function tokensOf(usages) {
  const n = (x) => (Number.isFinite(Number(x)) && Number(x) > 0 ? Number(x) : 0);
  const t = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };
  for (const u of usages || []) {
    const v = u || {};
    t.input += n(v.input_tokens);
    t.output += n(v.output_tokens);
    t.cacheRead += n(v.cache_read_input_tokens);
    t.cacheWrite += n(v.cache_creation_input_tokens);
  }
  return t;
}

/** A Firestore-safe map key: letters, digits, _ and - only (a kind or source is one of our own words anyway). */
function safeKey(s) {
  const k = String(s == null ? 'unknown' : s).toLowerCase().replace(/[^a-z0-9_-]/g, '_').slice(0, 40);
  return k || 'unknown';
}

/**
 * Pure: the increments one request adds, as a plain description { micros, calls, units, tokens, kind, source, day }.
 * [calls] is how many API calls it took (a retry is 2). Exported for tests.
 */
function entryOf({ kind, source, micros, usages, units, now, verdict = null }) {
  return {
    micros: Math.max(0, Math.round(Number(micros) || 0)),
    calls: Math.max(1, (usages || []).length),
    units: Math.max(1, Math.round(Number(units) || 1)),
    tokens: tokensOf(usages),
    kind: safeKey(kind),
    source: safeKey(source),
    day: keys(now).day,
    ...(verdict == null ? {} : { verdict: VERDICTS.includes(verdict) ? verdict : 'none' }),
  };
}

/** The merge-set body for one doc, using [inc] (FieldValue.increment) for every number. */
function bodyOf(e, inc, extra = {}) {
  return {
    micros: inc(e.micros),
    calls: inc(e.calls),
    units: inc(e.units),
    tokens: { input: inc(e.tokens.input), output: inc(e.tokens.output), cacheRead: inc(e.tokens.cacheRead),
      cacheWrite: inc(e.tokens.cacheWrite) },
    byKind: { [e.kind]: { micros: inc(e.micros), calls: inc(e.calls), units: inc(e.units),
      ...(e.verdict ? { verdicts: { [e.verdict]: inc(1) }, verdictMicros: { [e.verdict]: inc(e.micros) } } : {}) } },
    bySource: { [e.source]: { micros: inc(e.micros), calls: inc(e.calls) } },
    byDay: { [e.day]: { micros: inc(e.micros), calls: inc(e.calls) } },
    ...extra,
  };
}

/** Is [before] -> [before + add] the call that crosses [limit]? (So a warning is logged once, not on every call.) */
function crosses(before, add, limit) {
  return limit > 0 && before < limit && before + add >= limit;
}

/**
 * Writes one request's cost. [uid] null = not one person's (moderation). Never throws: a failed write is logged and
 * the request carries on (the spend ceiling's own counter is written separately and is what stops spending).
 * Logs a warning the first time one account's month passes AI_LIMITS.costWarnPersonDollars, or the app's day passes
 * AI_LIMITS.costWarnDayDollars, so a runaway account shows up in the Cloud Functions log the same day.
 */
async function recordCost(db, FieldValue, { uid, kind, source, micros, usages, units, now = new Date(), verdict = null,
  cache = null, batch = null }) {
  const e = entryOf({ kind, source, micros, usages, units, now, verdict });
  if (e.micros <= 0) return;
  const inc = (x) => FieldValue.increment(x);
  const { month, day } = keys(now);
  const cacheBody = cache === 'miss' ? { cache: cacheIncrements(inc, { kind: e.kind, day, hits: 0, misses: 1, savedMicros: 0 }) } : {};
  // Tidy in the background (2026-12-02, lib/tidyJobs.js): [batch] {savedMicros} = these calls went through the Message
  // Batches API at half price. micros is already the batch price; the month doc's batch.{micros, calls, units,
  // savedMicros} show how much of the month ran that way and what it saved against one at a time.
  if (batch) {
    const saved = Math.max(0, Math.round(Number(batch.savedMicros) || 0));
    cacheBody.batch = { micros: inc(e.micros), calls: inc(e.calls), units: inc(e.units), savedMicros: inc(saved) };
  }
  const monthRef = db.collection(COLLECTION).doc(month);
  const personRef = uid ? monthRef.collection('people').doc(String(uid)) : null;
  try {
    // Read the totals before this call's increments, for the once-only warnings (not a transaction: a warning that
    // two parallel calls both miss or both log is acceptable; the counts themselves are exact increments).
    const [monthData, personSnap] = await Promise.all([counters.total(db, monthRef), personRef ? personRef.get() : null]);
    const writes = [counters.add(monthRef, bodyOf(e, inc, { month, updatedAt: FieldValue.serverTimestamp(), ...cacheBody }))];
    if (personRef) {
      writes.push(personRef.set(bodyOf(e, inc, { uid: String(uid), month, lastAt: FieldValue.serverTimestamp() }),
        { merge: true }));
    }
    await Promise.all(writes);
    const dayBefore = Number((monthData.byDay || {})[day]?.micros) || 0;
    const personBefore = personSnap && personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0;
    const dayLimit = Math.round(AI_LIMITS.costWarnDayDollars * 1e6);
    const personLimit = Math.round(AI_LIMITS.costWarnPersonDollars * 1e6);
    if (crosses(dayBefore, e.micros, dayLimit)) {
      opsLog('WARNING', OPS_EVENTS.COST_DAY, 'aiCosts: the app passed its daily cost warning',
        { day: `${month}-${day}`, dollars: AI_LIMITS.costWarnDayDollars });
    }
    if (uid && crosses(personBefore, e.micros, personLimit)) {
      opsLog('WARNING', OPS_EVENTS.COST_ACCOUNT, 'aiCosts: one account passed its monthly cost warning',
        { uid: String(uid), month, dollars: AI_LIMITS.costWarnPersonDollars });
    }
  } catch (err) {
    console.error('aiCosts not recorded', e.micros, err && err.code);
  }
}

/**
 * Cook mode's natural voice (speak): Google Cloud Text-to-Speech bills by characters synthesized, not tokens, so the
 * ledger keeps the characters (a cache hit costs nothing and is not recorded). Same docs, under tts. Never throws.
 */
async function recordTts(db, FieldValue, { uid, chars, now = new Date() }) {
  const n = Math.max(0, Math.round(Number(chars) || 0));
  if (n <= 0) return;
  const inc = (x) => FieldValue.increment(x);
  const { month, day } = keys(now);
  const monthRef = db.collection(COLLECTION).doc(month);
  const body = { tts: { chars: inc(n), calls: inc(1), byDay: { [day]: { chars: inc(n) } } } };
  try {
    const writes = [counters.add(monthRef, { ...body, month })];
    if (uid) writes.push(monthRef.collection('people').doc(String(uid)).set({ ...body, uid: String(uid), month }, { merge: true }));
    await Promise.all(writes);
  } catch (err) {
    console.error('aiCosts tts not recorded', n, err && err.code);
  }
}

/** Pure: the cache.{...} increments of one hit or miss (see the header). */
function cacheIncrements(inc, { kind, day, hits, misses, savedMicros }) {
  const saved = Math.max(0, Math.round(Number(savedMicros) || 0));
  return {
    hits: inc(hits), misses: inc(misses), savedMicros: inc(saved),
    byKind: { [safeKey(kind)]: { hits: inc(hits), misses: inc(misses), savedMicros: inc(saved) } },
    byDay: { [day]: { hits: inc(hits), savedMicros: inc(saved) } },
  };
}

/** One cache hit (no model call): the month doc's cache counts and what it saved. Never throws. */
async function recordCacheHit(db, FieldValue, { kind, savedMicros, now = new Date() }) {
  const inc = (x) => FieldValue.increment(x);
  const { month, day } = keys(now);
  try {
    await counters.add(db.collection(COLLECTION).doc(month),
      { cache: cacheIncrements(inc, { kind, day, hits: 1, misses: 0, savedMicros }), month });
  } catch (err) {
    console.error('aiCosts cache hit not recorded', err && err.code);
  }
}

module.exports = { COLLECTION, VERDICTS, keys, tokensOf, safeKey, entryOf, bodyOf, crosses, recordCost, recordTts,
  cacheIncrements, recordCacheHit };
