// AI economics review, "Cache and precompute" (Todd 2026-12-02, "build caches"): the same work is paid for once.
//
// 1. Answer cache, aiAnswerCache/{key}. key = sha256 of (CACHE.version, kind, model, prompt version, payload). The prompt
//    version is a hash of everything that shapes the answer besides the payload: the kind's system prompt, its JSON
//    schema, effort and max_tokens (lib/aiKinds.js). So a new prompt, schema or model gives new keys by itself, and
//    CACHE.version drops everything at once. Settings that change an answer are inside the payload (Simplify's
//    "pass", the recipe's "sections"), so they are part of the key too. A person only ever gets a cached answer for
//    exactly the input they sent, and only after it passes the same server checks as a fresh one
//    (lib/model.js recheckCached).
//
//    A doc holds the checked answer to that input and kind, model, promptVersion, version, seen, hitCount,
//    costMicros (what the call that made it cost, so a hit can count what it saved), createdAt and expiresAt (the
//    Firestore TTL field). Never a uid, a request id or anything else about who asked. Until CACHE.storeAfterSeen
//    identical requests were seen, the doc is only a marker (the same fields, no answer): a recipe that one person
//    sends once is never kept, and popular web recipes are.
//
//    Which kinds (CACHE.kinds), and why:
//      simplify     cached: the answer depends only on the recipe sent (title, ingredients, steps, sections, pass),
//                   the model and the prompt. The main saving: Sonnet, about $0.0115 a call.
//      tidy         cached ("Clean up"): only the recipe sent. Haiku, about $0.0006 a call.
//      standardize  cached: only the recipe sent. Sonnet, about $0.0085 a call.
//      compare      cached: only the 2 to 5 versions sent. Repeats are rarer (each person picks their versions).
//      tidybatch    not cached: the key would be a batch of up to 6 of one person's recipes, which never repeats.
//      organize     not cached: a batch of one person's recipes with their own courses; never repeats.
//      filecollections  not cached ("File for me"): depends on the person's own collections and recipe ids.
//      adapt        not cached: depends on the person's preferences (diets, allergies: health data), and its
//                   verdict, consent and Save flow are per person.
//      scan         not cached ("Snap"): the person's own photos.
//      learnformat  not cached: a sample of the person's own export file; free, and learned layouts already have
//                   their own shared store (importFormats).
//      label        not in this cache: photos are personal. The barcode cache below covers it instead.
//      (Cook mode's natural voice has its own cache in lib/speak.js.)
//
// 2. Barcode cache, products/{GTIN-14}: brand, product and category from label reads of that barcode
//    ({brand, product, category, source: 'label', readAt, reads, confirmed, hitCount, costMicros, expiresAt}). The
//    app sends the scanned code inside the label payload ("barcode"); it never reaches the model. The photo is never
//    stored. A product is served once CACHE.products.confirmReads reads agreed on its name, so one blurry photo or a
//    prank never names a product for everyone. Store-only codes (in-store and variable-weight codes, coupons) are never
//    cached: they mean different things in different shops.
//
// Both collections match no Firestore rule, so no client can read or write them. Every read or write failure here is
// logged and treated as a miss: the cache never fails a request. config/ai {cache: {...}} switches it off without a
// deploy (lib/aiConfig.js).
'use strict';

const { createHash } = require('node:crypto');
const { CACHE } = require('../config');
const { KINDS, systemPrompt } = require('./aiKinds');

const DAY_MS = 24 * 60 * 60 * 1000;

const sha256 = (s) => createHash('sha256').update(s).digest('hex');
const num = (x) => (Number.isFinite(Number(x)) && Number(x) > 0 ? Number(x) : 0);
const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : null);

// ------------------------------------------------------------------------------------------------------ answer cache

const promptVersions = new Map();

/** A short hash of everything besides the payload that shapes [kind]'s answer: prompt, schema, effort, max_tokens. */
function promptVersion(kind) {
  if (!promptVersions.has(kind)) {
    const k = KINDS[kind];
    if (!k) throw new Error(`No model route for kind ${kind}`);
    promptVersions.set(kind, sha256(JSON.stringify([systemPrompt(kind), k.schema, k.effort, k.maxTokens])).slice(0, 16));
  }
  return promptVersions.get(kind);
}

/** The doc id for one exact request: kind, model, prompt version and payload (and CACHE.version). Pure. */
function cacheKey(kind, model, payload, version = CACHE.version) {
  return sha256(JSON.stringify(['coquina-answer-cache', version, kind, model, promptVersion(kind), String(payload)]));
}

/** True when [kind]'s answers may be cached under [settings] (aiConfig.aiSettings). Pure. */
function enabledFor(kind, settings, cfg = CACHE) {
  const c = (settings && settings.cache) || {};
  return Boolean(cfg.enabled) && c.off !== true && cfg.kinds.includes(kind) && !(c.kinds && c.kinds[kind] === false);
}

/** True when a doc is past its expiresAt (the TTL policy deletes it within a day or so; until then it is ignored). */
function expired(d, now) {
  const at = d ? millis(d.expiresAt) : null;
  return at != null && at <= now.getTime();
}

/** Pure: the answer [d] holds for this request, or null (none yet, another model or prompt, too old). */
function usableAnswer(d, { kind, model, now, cfg = CACHE }) {
  if (!d || typeof d.answer !== 'string' || !d.answer) return null;
  if (d.kind !== kind || d.model !== model || d.promptVersion !== promptVersion(kind) || d.version !== cfg.version) return null;
  return expired(d, now) ? null : d.answer;
}

/**
 * Reads the cache doc for this request. Never throws: {ref, answer (string or null), costMicros, seen, error}.
 * [error] true = the read failed (the caller asks the model and does not write).
 */
async function lookup(db, { kind, model, payload, now = new Date(), cfg = CACHE }) {
  const ref = db.collection(cfg.collection).doc(cacheKey(kind, model, payload, cfg.version));
  try {
    const snap = await ref.get();
    const d = snap.exists ? snap.data() : null;
    const answer = usableAnswer(d, { kind, model, now, cfg });
    const live = d && !expired(d, now) && d.promptVersion === promptVersion(kind) && d.version === cfg.version;
    return { ref, answer, costMicros: answer ? num(d.costMicros) : 0, seen: live ? num(d.seen) : 0, error: false };
  } catch (e) {
    return { ref, answer: null, costMicros: 0, seen: 0, error: true, code: (e && e.code) || 'error' };
  }
}

/** True for an answer worth keeping: real JSON of this kind (never the stub) and not too big for one doc. Pure. */
function cacheableAnswer(kind, text, cfg = CACHE) {
  if (typeof text !== 'string' || !text || text.length > cfg.maxAnswerChars) return false;
  try {
    const p = JSON.parse(text);
    return Boolean(p) && typeof p === 'object' && !Array.isArray(p) && p.kind === kind && !p.stub;
  } catch (e) {
    return false;
  }
}

/**
 * Pure: the doc to write after a fresh answer, given how many identical requests were seen before ([seen]): a marker
 * (no answer) until this request makes CACHE.storeAfterSeen, then the answer. [FieldValue] gives serverTimestamp.
 */
function storeBody({ kind, model, answer, costMicros, seen, now, FieldValue, cfg = CACHE }) {
  const count = num(seen) + 1;
  const base = { kind, model, promptVersion: promptVersion(kind), version: cfg.version, seen: count,
    createdAt: FieldValue.serverTimestamp(), expiresAt: new Date(now.getTime() + cfg.ttlDays * DAY_MS) };
  if (count < cfg.storeAfterSeen) return base;
  return { ...base, answer, costMicros: Math.max(0, Math.round(num(costMicros))), hitCount: 0 };
}

/**
 * After a fresh answer: writes the marker or the answer (storeBody). Never throws. Answers 'stored', 'seen' (marker
 * only), 'skipped' (not cacheable, or the lookup failed) or 'error'.
 */
async function store(FieldValue, found, { kind, model, answer, costMicros, now = new Date(), cfg = CACHE }) {
  if (!found || found.error || found.answer || !cacheableAnswer(kind, answer, cfg)) return 'skipped';
  const body = storeBody({ kind, model, answer, costMicros, seen: found.seen, now, FieldValue, cfg });
  try {
    await found.ref.set(body);
    return body.answer ? 'stored' : 'seen';
  } catch (e) {
    return 'error';
  }
}

/** Counts a hit on the doc. Never throws. */
async function recordHit(FieldValue, ref) {
  try {
    await ref.update({ hitCount: FieldValue.increment(1) });
  } catch (e) { /* the count is only for the record */ }
}

/** Pure: is a cache hit free to the person? CACHE.chargeOnHit (Todd: charge it; the saving is ours). */
const hitIsFree = (cfg = CACHE) => !cfg.chargeOnHit;

// ----------------------------------------------------------------------------------------------------- barcode cache

/** GS1 check digit test for a GTIN of 8, 12, 13 or 14 digits. Pure. */
function validCheckDigit(digits) {
  const d = digits.split('').map(Number);
  const check = d.pop();
  let sum = 0;
  for (let i = d.length - 1, w = 3; i >= 0; i -= 1, w = w === 3 ? 1 : 3) sum += d[i] * w;
  return (10 - (sum % 10)) % 10 === check;
}

/**
 * The GTIN-14 a scanned code stands for (UPC-A, EAN-13, EAN-8 or GTIN-14, zero-padded, so a UPC-A and the same EAN-13
 * share one doc), or null: not digits, a wrong length or check digit, or a store-only code that means different things
 * in different shops (GS1 restricted circulation: UPC/EAN prefixes 02, 04, 05 (coupons), 2, 98, 99; EAN-8 starting
 * 0 or 2). UPC-E (8 digits) fails the EAN-8 check digit almost always and is then simply not cached. Pure.
 */
function gtinOf(raw) {
  const s = typeof raw === 'string' ? raw.trim() : typeof raw === 'number' ? String(raw) : '';
  if (!/^\d+$/.test(s) || ![8, 12, 13, 14].includes(s.length) || !validCheckDigit(s)) return null;
  if (/^0+$/.test(s.slice(0, -1))) return null;
  if (s.length === 8 && /^[02]/.test(s)) return null;
  const g = s.padStart(14, '0');
  const ean13 = g.slice(1);
  if (s.length !== 8 && /^(02|04|05|2|98|99)/.test(ean13)) return null;
  return g;
}

/** The barcode a label payload carries ("barcode": the scanned code), as a GTIN-14, or null. Pure. */
function barcodeOf(payload) {
  try {
    const p = JSON.parse(payload || '{}');
    return p && typeof p === 'object' ? gtinOf(p.barcode) : null;
  } catch (e) {
    return null;
  }
}

/** True when label reads may use the barcode cache under [settings]. Pure. */
function productsEnabled(settings, cfg = CACHE) {
  const c = (settings && settings.cache) || {};
  return Boolean(cfg.enabled && cfg.products.enabled) && c.off !== true && c.products !== false;
}

/** Product names agree when they match apart from case, spacing and punctuation. Pure. */
const sameName = (a, b) => {
  const n = (s) => String(s || '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
  return n(a) !== '' && n(a) === n(b);
};

/** Pure: the label answer (JSON text, as model.js answers a label read) a products doc gives, or null. */
function productAnswer(d, now) {
  if (!d || d.confirmed !== true || typeof d.product !== 'string' || !d.product || expired(d, now)) return null;
  return JSON.stringify({ kind: 'label', brand: String(d.brand || ''), product: d.product, category: String(d.category || '') });
}

/** Reads products/{gtin}. Never throws: {ref, doc, answer, costMicros, error}. */
async function lookupProduct(db, gtin, { now = new Date(), cfg = CACHE } = {}) {
  const ref = db.collection(cfg.products.collection).doc(gtin);
  try {
    const snap = await ref.get();
    const d = snap.exists ? snap.data() : null;
    const answer = productAnswer(d, now);
    return { ref, doc: d && !expired(d, now) ? d : null, answer, costMicros: answer ? num(d.costMicros) : 0, error: false };
  } catch (e) {
    return { ref, doc: null, answer: null, costMicros: 0, error: true, code: (e && e.code) || 'error' };
  }
}

/**
 * Pure: the products doc after a fresh read {brand, product, category} of it. A read that agrees with the doc's name
 * adds to `reads` (confirmed at CACHE.products.confirmReads); one that does not replaces it and starts again.
 * Null for a read with no product (nothing usable on the photo): nothing is written.
 */
function productBody({ prev, read, costMicros, now, cfg = CACHE }) {
  if (!read || typeof read.product !== 'string' || !read.product) return null;
  const agrees = Boolean(prev) && sameName(prev.product, read.product);
  const reads = agrees ? num(prev.reads) + 1 : 1;
  return {
    brand: read.brand || (agrees ? String(prev.brand || '') : ''),
    product: read.product,
    category: read.category || (agrees ? String(prev.category || '') : ''),
    source: 'label',
    readAt: now,
    reads,
    confirmed: reads >= cfg.products.confirmReads,
    hitCount: agrees ? num(prev.hitCount) : 0,
    costMicros: Math.max(0, Math.round(num(costMicros))),
    expiresAt: new Date(now.getTime() + cfg.products.ttlDays * DAY_MS),
  };
}

/** After a fresh label read with a barcode: writes productBody. Never throws. 'stored' | 'skipped' | 'error'. */
async function storeProduct(found, { read, costMicros, now = new Date(), cfg = CACHE }) {
  if (!found || found.error) return 'skipped';
  const body = productBody({ prev: found.doc, read, costMicros, now, cfg });
  if (!body) return 'skipped';
  try {
    await found.ref.set(body);
    return 'stored';
  } catch (e) {
    return 'error';
  }
}

/** Pure: the {brand, product, category} of a fresh label answer (JSON text), or null (the stub, nothing read). */
function labelRead(text) {
  try {
    const p = JSON.parse(text);
    return p && !p.stub && typeof p.product === 'string' && p.product
      ? { brand: String(p.brand || ''), product: p.product, category: String(p.category || '') } : null;
  } catch (e) {
    return null;
  }
}

/**
 * The one call index.js makes in place of the model call (aiRequest). Answers {text, hit, savedMicros}:
 *   hit true   the answer came from a cache (no model call) and passed [recheck] (lib/model.js recheckCached), so the
 *              person gets exactly what a fresh, checked answer would give; savedMicros = what the call that made
 *              it cost.
 *   hit false  [ask]() was called (the model, through every check, as before) and its answer was stored when allowed.
 * [costOf]() = what the fresh call cost so far (micros), read after [ask]. Throws only what [ask] throws: every cache
 * read, recheck or write failure is logged and treated as a miss.
 */
async function answerVia(db, FieldValue, { kind, model, payload, settings, now = new Date(), ask, recheck, costOf,
  cfg = CACHE }) {
  const gtin = kind === 'label' && productsEnabled(settings, cfg) ? barcodeOf(payload) : null;
  const useAnswers = kind !== 'label' && enabledFor(kind, settings, cfg);
  if (!gtin && !useAnswers) return { text: await ask(), hit: false, savedMicros: 0, cached: false };
  const found = gtin ? await lookupProduct(db, gtin, { now, cfg }) : await lookup(db, { kind, model, payload, now, cfg });
  if (found.error) logOutcome(kind, 'readError', { code: found.code });
  if (found.answer) {
    try {
      const text = recheck(found.answer);
      await recordHit(FieldValue, found.ref);
      logOutcome(kind, 'hit');
      return { text, hit: true, savedMicros: found.costMicros, cached: true };
    } catch (e) {
      logOutcome(kind, 'recheckRefused', { why: e && e.stopReason === 'payload' ? 'payload' : 'answer' });
      // A stored answer the checks now refuse is asked again; the fresh answer replaces it below.
      found.answer = null;
      found.doc = null;
    }
  }
  const text = await ask();
  const costMicros = costOf ? costOf() : 0;
  const outcome = gtin
    ? await storeProduct(found, { read: labelRead(text), costMicros, now, cfg })
    : await store(FieldValue, found, { kind, model, answer: text, costMicros, now, cfg });
  if (outcome === 'error') logOutcome(kind, 'writeError');
  return { text, hit: false, savedMicros: 0, cached: true };
}

/** One log line per cache outcome (Cloud Logging, jsonPayload.event = "aiCache"): our own words and numbers only. */
function logOutcome(kind, outcome, extra = {}) {
  console.log(JSON.stringify({ event: 'aiCache', kind, outcome, ...extra }));
}

module.exports = { DAY_MS, promptVersion, cacheKey, enabledFor, expired, usableAnswer, lookup, cacheableAnswer, storeBody,
  store, recordHit, hitIsFree, validCheckDigit, gtinOf, barcodeOf, productsEnabled, sameName, productAnswer, lookupProduct,
  productBody, storeProduct, logOutcome, labelRead, answerVia };
