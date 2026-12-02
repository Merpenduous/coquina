// "Tidy in the background" (Todd 2026-12-02): a Tidy everything, Clean up or Organize run over TIDY_BATCH.minRecipes
// (50) or more recipes goes through Anthropic's Message Batches API instead of one aiRequest at a time. This file is the
// pure half (no Firestore, no network): what a job may hold, what it costs and holds, the batch requests, and how each
// answer is judged, charged or given back. tidyBatch.js is the callable and the poller around it.
//
// Why: the batch API bills every token at half price, so a large tidy costs Coquina half as much. The person pays the
// same actions as an instant run (config.js TIDY_BATCH.priceFactor: the saving is Coquina's). Anthropic facts this
// relies on (platform.claude.com/docs/en/build-with-claude/batch-processing, read 2026-12-02): up to 100,000 requests or
// 256 MB a batch; most end within an hour; a batch not done in 24 h expires; results stay downloadable for 29 days;
// results come back in any order, matched by custom_id (1-64 characters, [A-Za-z0-9_-]); errored, canceled and expired
// requests are not billed; system prompts, prompt caching (the 1-hour cache is recommended) and structured outputs
// (build-with-claude/structured-outputs, "Works with: Batch processing") work in batches; `fallbacks` (the server-side
// refusal fallback beta) is rejected inside a batch, so batch requests go without it.
//
// Firestore (server only: no rule matches either collection, so no client can read or write them; the app and the
// website reach a job only through the tidyBatch callable):
//   tidyJobs/{uid}__{box}                one job per person and box ("mine", "family_<id>", "group_<id>"): who, which tool,
//                                        state, what was held (takeUses' plain-data record per kind), what was charged
//                                        and given back, the Anthropic batch ids, counts and times. Never a recipe.
//   tidyJobs/{uid}__{box}/items/{id}     one request: kind, payload (the same JSON aiRequest takes; deleted as soon as
//                                        its answer is checked), the recipes it covers [{id, fp}] (the app's own id and
//                                        content fingerprint, so a recipe edited while waiting is skipped, not
//                                        overwritten), its cost, and then its checked answer (the same text aiRequest
//                                        would return) or why it has none.
//   tidyJobOrphans/{batchId}             a batch whose person deleted their account while it ran: no uid, no recipes;
//                                        the poller cancels it and books what it cost, then deletes it.
// A job's answers wait TIDY_BATCH.resultDays (7) for the person to collect them; then it is deleted. A job never
// collected is given back in full when it expires (nothing reached the person). deleteAccount removes the person's jobs.
//
// States: building (begin / add) -> submitted (start: held and sent) -> ready (every answer checked) -> deleted (done,
// or expired). cancel: building -> deleted; submitted -> canceling -> ready (what finished stays, the rest is given back).
'use strict';

const { TIDY_BATCH, AI_LIMITS, MODEL_PRICES, ACTION_COSTS } = require('../config');
const ledger = require('./ledger');
const quota = require('./quota');
const { payloadProblem } = require('./aiGuards');

const ID_RX = /^[A-Za-z0-9_-]{1,64}$/;
const BOX_RX = /^[A-Za-z0-9_-]{1,80}$/;
const TOOLS = Object.freeze(['everything', 'cleanup', 'organize']);
const LEVELS = Object.freeze(['off', 'simplify', 'aggressive', 'ruthless']);
/** Item ids: one letter for the kind and a running number (custom_id must be [A-Za-z0-9_-]{1,64}). */
const LETTER = Object.freeze({ tidybatch: 'c', organize: 'o', simplify: 's' });
/** Item states that are final (no more work, nothing more to give back). */
const FINAL = Object.freeze(['ok', 'refused', 'failed', 'canceled', 'expired']);
const ACTIVE_STATES = Object.freeze(['submitted', 'canceling']);

/** The words the server sends back (the app and the website have their own, warmer copy; these are fallbacks). */
const MESSAGES = Object.freeze({
  busy: 'A tidy is already running for this box. You can check on it in Tidy up.',
  tooFew: `Tidying in the background is for ${TIDY_BATCH.minRecipes} or more recipes. Fewer run right away.`,
  tooMany: 'That is more recipes than one background tidy can take. Try fewer at a time.',
  gone: "That tidy isn't here any more. Nothing more will be charged for it.",
  unavailable: "Couldn't start the tidy just now. Nothing was charged. Try again in a few minutes.",
  bad: "That tidy couldn't be set up. Nothing was charged.",
});

/** tidyJobs doc id for a person and a box, or null for a box name we don't take. */
function jobId(uid, box) {
  if (typeof uid !== 'string' || !uid || typeof box !== 'string' || !BOX_RX.test(box)) return null;
  return `${uid}__${box}`;
}

const isObj = (v) => Boolean(v) && typeof v === 'object' && !Array.isArray(v);

/**
 * One request as the app sends it to `add`: {kind, payload, recipes: [{id, fp}]}. Answers the cleaned item
 * ({kind, payload, recipes, units}) or {problem}. The same payload checks aiRequest makes (length, the kind's guard).
 */
function cleanItem(raw) {
  if (!isObj(raw)) return { problem: 'item' };
  const kind = typeof raw.kind === 'string' ? raw.kind.trim().toLowerCase() : '';
  if (!TIDY_BATCH.kinds.includes(kind)) return { problem: 'kind' };
  const payload = typeof raw.payload === 'string' ? raw.payload : '';
  if (!payload || payload.length > AI_LIMITS.maxPayloadChars) return { problem: 'payload' };
  let parsed;
  try { parsed = JSON.parse(payload); } catch (e) { return { problem: 'payload' }; }
  if (!isObj(parsed)) return { problem: 'payload' };
  if (kind === 'simplify' && !Array.isArray(parsed.steps)) return { problem: 'payload' };
  if (payloadProblem(kind, payload)) return { problem: 'payload' };
  const list = Array.isArray(raw.recipes) ? raw.recipes : [];
  const recipes = [];
  for (const r of list) {
    if (!isObj(r) || typeof r.id !== 'string' || !r.id || r.id.length > 200) return { problem: 'recipes' };
    const fp = typeof r.fp === 'string' ? r.fp.slice(0, 40) : '';
    recipes.push({ id: r.id, fp });
  }
  if (recipes.length === 0) return { problem: 'recipes' };
  // The recipes listed must be the ones in the payload: one for Simplify, the batch's count for the others.
  const inPayload = kind === 'simplify' ? 1 : Array.isArray(parsed.recipes) ? parsed.recipes.length : -1;
  if (recipes.length !== inPayload) return { problem: 'recipes' };
  return { kind, payload, recipes, units: recipes.length };
}

/** The item id for the [n]th request of a job (0-based). */
function itemId(kind, n) {
  return `${LETTER[kind] || 'x'}${n}`;
}

/** Distinct recipes across a job's items: what TIDY_BATCH.minRecipes is checked against. */
function recipeCount(items) {
  const ids = new Set();
  for (const it of items) for (const r of it.recipes || []) ids.add(r.id);
  return ids.size;
}

/** What one request costs: actions (ledger.actionCost on its model, as aiRequest charges) and family uses (aiRequest's
 *  count: a batch Clean up one per recipe, anything else one per request). */
function priceOf(kind, payload, model) {
  return {
    cost: ledger.actionCost(kind, payload, model),
    uses: kind === 'tidybatch' ? ledger.batchSize(payload) : 1,
  };
}

/**
 * The holds a job needs, one per kind it has (Clean up, Organize, Simplify), in that order: {kind, model, cost, uses,
 * requests, covered}. [modelFor] = aiConfig.modelFor with today's config/ai; [covers] = starterLib.coversModel.
 * Each kind is held as aiRequest holds that kind (so the starter pays only the kinds it covers).
 */
function planHolds(items, { modelFor, covers }) {
  const out = [];
  for (const kind of TIDY_BATCH.kinds) {
    const mine = items.filter((it) => it.kind === kind);
    if (mine.length === 0) continue;
    const model = modelFor(kind);
    let cost = 0;
    let uses = 0;
    for (const it of mine) {
      const p = priceOf(kind, it.payload, model);
      cost += p.cost;
      uses += p.uses;
    }
    out.push({ kind, model, cost, uses, requests: mine.length, covered: covers(kind, model) });
  }
  return out;
}

/**
 * Pure: can a pack buyer pay the whole job? [balance] pack actions, [starterBalance] starter actions (which pay only
 * kinds they cover). Answers {enough, have, need}: have = what the person can put towards this job.
 */
function affordable(holds, balance, starterBalance) {
  const need = holds.reduce((a, h) => a + h.cost, 0);
  const coveredCost = holds.filter((h) => h.covered).reduce((a, h) => a + h.cost, 0);
  const fromStarter = Math.min(Math.max(0, Number(starterBalance) || 0), coveredCost);
  const have = Math.max(0, Number(balance) || 0) + fromStarter;
  return { enough: have >= need, have, need };
}

/** One request's body for the batch: aiRequest's own request for that kind (lib/model.js buildRequest, the same
 *  system prompt, schema, effort and max_tokens), without the refusal-fallback beta (rejected in a batch) and with the
 *  1-hour prompt cache. [buildRequest] is model.js's. */
function batchParams(buildRequest, kind, payload, model, retryNote = '') {
  const req = buildRequest(kind, payload, retryNote, model);
  delete req.betas;
  delete req.fallbacks;
  req.system = (req.system || []).map((b) => (b && b.cache_control ? { ...b, cache_control: { type: 'ephemeral', ttl: TIDY_BATCH.cacheTtl } } : b));
  return req;
}

/** The {custom_id, params} list for one round. [items] [{id, kind, payload, retryNote?}]; [models] {kind: model}. */
function batchRequests(buildRequest, items, models) {
  return items.map((it) => {
    if (!ID_RX.test(it.id)) throw new Error('bad item id');
    return { custom_id: it.id, params: batchParams(buildRequest, it.kind, it.payload, models[it.kind], it.retryNote || '') };
  });
}

/**
 * What one batch answer cost Coquina, in micro-dollars: its tokens at MODEL_PRICES x TIDY_BATCH.priceFactor, with the
 * 1-hour cache writes at their own price (cacheWrite1hFactor x input instead of the 5-minute cacheWrite). Also what the
 * same tokens would have cost one at a time (full), so the ledger can show the saving.
 */
function batchMicros(usage, model) {
  const u = usage || {};
  const full = quota.costMicros(u, model, false);
  const p = MODEL_PRICES[model] || null;
  const n = (x) => (Number.isFinite(Number(x)) && Number(x) > 0 ? Number(x) : 0);
  const oneHour = n(u.cache_creation && u.cache_creation.ephemeral_1h_input_tokens);
  const extra = p ? oneHour * Math.max(0, p.input * TIDY_BATCH.cacheWrite1hFactor - p.cacheWrite) : 0;
  const micros = Math.ceil((full + extra) * TIDY_BATCH.priceFactor);
  return { micros, full: Math.ceil(full + extra) };
}

/** Recipes in a tidybatch answer left unchanged or refused (aiRequest gives those back). */
function batchGivenBack(text) {
  try {
    const recipes = JSON.parse(text).recipes;
    if (!Array.isArray(recipes)) return { total: 0, back: 0 };
    return { total: recipes.length, back: recipes.filter((r) => r && (r.unchanged === true || r.refused === true)).length };
  } catch (e) {
    return { total: 0, back: 0 };
  }
}

const unchanged = (text) => {
  try { return JSON.parse(text).unchanged === true; } catch (e) { return false; }
};

/**
 * Pure: judges one batch result for one item, exactly as aiRequest judges a fresh answer. [result] is the batch line's
 * `result` ({type, message?}); [checkAnswer] model.js's; [retryNoteOf] model.js's (null = not asked again).
 * Answers {status, answer?, back, retryNote?, usage?, model?}:
 *   status ok       answer = the checked JSON text; back = the share given back (a Clean up batch: its unchanged and
 *                   refused recipes; a Simplify "Go further" that changed nothing: all of it; Organize: nothing)
 *   status retry    a Simplify answer refused for a reason aiRequest asks once more about (round 1 only)
 *   status refused  the answer failed the checks: all given back
 *   status failed / canceled / expired: no answer (not billed by Anthropic): all given back
 * [share] = what the item holds (its cost or uses); back is in the same unit.
 */
function judge(item, result, { checkAnswer, retryNoteOf, ModelAnswerError, share, round }) {
  const type = result && result.type;
  if (type === 'canceled') return { status: 'canceled', back: share };
  if (type === 'expired') return { status: 'expired', back: share };
  if (type !== 'succeeded' || !result.message) return { status: 'failed', back: share };
  const m = result.message;
  const usage = m.usage || {};
  const model = m.model || null;
  const text = (m.content || []).filter((b) => b && b.type === 'text').map((b) => b.text).join('');
  const refused = (why) => {
    const note = item.kind === 'simplify' && round === 1 ? retryNoteOf(why) : null;
    return note ? { status: 'retry', retryNote: note, back: 0, usage, model } : { status: 'refused', back: share, usage, model };
  };
  // The emulator's and the tests' stand-in (no real API): sent on as it is, as aiRequest sends its stub answer.
  if (model === 'stub') return { status: 'ok', answer: text, back: 0 };
  if (m.stop_reason === 'refusal' || m.stop_reason === 'max_tokens') return { status: 'refused', back: share, usage, model };
  let parsed;
  try { parsed = JSON.parse(text); } catch (e) { return { status: 'refused', back: share, usage, model }; }
  let answer;
  try {
    answer = checkAnswer(item.kind, item.payload, parsed, m.stop_reason);
  } catch (e) {
    if (e instanceof ModelAnswerError) return refused(e);
    return { status: 'refused', back: share, usage, model };
  }
  let back = 0;
  if (item.kind === 'tidybatch') {
    const g = batchGivenBack(answer);
    back = g.total > 0 && g.back >= g.total ? share : Math.min(share, g.back);
  } else if (item.kind === 'simplify' && unchanged(answer)) {
    back = share;
  }
  return { status: 'ok', answer, back, usage, model };
}

/** Pure: how much more of [held] (a takeUses record) may still be given back, after [already] was. */
function room(held, already) {
  const total = held ? (held.branch === 'paid' ? Number(held.cost) || 0 : Number(held.uses) || 0) : 0;
  return Math.max(0, total - Math.max(0, Number(already) || 0));
}

/** The share of an item in its hold's unit: actions when actions paid, family uses otherwise. A Clean up batch's
 *  recipes are one of each; given back per recipe. */
function shareOf(item, held) {
  return held && held.branch === 'paid' ? Number(item.cost) || 0 : Number(item.uses) || 0;
}

/** For the emulator only (FUNCTIONS_EMULATOR): a result made up from the item, so the suite can drive every path
 *  without Anthropic. A payload's "emulatorTest" picks it: errored, expired, canceled, echo (a real-looking answer that
 *  goes through the checks: Simplify's own steps back), badcount (round 1: one step too many, so it is asked again;
 *  round 2: echo), unchanged (a "pass" 2 Simplify that changed nothing). Anything else: the stub answer, as aiRequest
 *  answers in the emulator. */
function emulatorResult(item, round, stubAnswer) {
  let p = {};
  try { p = JSON.parse(item.payload || '{}'); } catch (e) { p = {}; }
  const t = typeof p.emulatorTest === 'string' ? p.emulatorTest : '';
  // 'emulator' answers go through every check, as a real one would; 'stub' is aiRequest's stand-in, sent on as it is.
  const ok = (text, model = 'emulator') => ({ type: 'succeeded', message: { model, stop_reason: 'end_turn', usage: {},
    content: [{ type: 'text', text }] } });
  if (t === 'errored') return { type: 'errored', error: { type: 'test' } };
  if (t === 'expired') return { type: 'expired' };
  if (t === 'canceled') return { type: 'canceled' };
  const steps = Array.isArray(p.steps) ? p.steps.map((s) => ({ text: typeof s === 'string' ? s : String((s && s.text) || ''), section: '' })) : [];
  if (t === 'echo' || t === 'unchanged' || (t === 'badcount' && round > 1)) return ok(JSON.stringify({ steps }));
  if (t === 'badcount') {
    const extra = ['One more step.', 'And another.', 'And one more.', 'Last.'].map((text) => ({ text, section: '' }));
    return ok(JSON.stringify({ steps: [...steps, ...steps, ...extra] }));
  }
  return ok(stubAnswer(item.kind), 'stub');
}

/** True when [p] (an emulator payload) asks for a made-up result. */
const STUB_PREFIX = 'stub_';

/** Days -> ms. */
const DAY_MS = 24 * 60 * 60 * 1000;

/** When a ready job's answers are deleted. */
function readyExpiry(now) {
  return new Date(now.getTime() + TIDY_BATCH.resultDays * DAY_MS);
}

const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : null);

/** Pure: what the person sees of a job (status). Never a payload, an answer or a held record. */
function summary(d) {
  if (!d) return { state: 'none' };
  const counts = d.counts || {};
  const iso = (t) => { const m = millis(t); return m == null ? null : new Date(m).toISOString(); };
  return {
    state: d.state,
    jobId: d.jobId,
    box: d.box,
    tool: d.tool,
    meta: d.meta || {},
    recipes: Number(d.recipes) || 0,
    requests: Number(d.requests) || 0,
    done: Number(counts.done) || 0,
    tidied: Number(counts.ok) || 0,
    notDone: Number(counts.notDone) || 0,
    charged: Number(d.charged) || 0,
    givenBack: Number(d.givenBack) || 0,
    unit: d.unit || 'actions',
    createdAt: iso(d.createdAt),
    startedAt: iso(d.startedAt),
    endedAt: iso(d.endedAt),
    expiresAt: iso(d.expiresAt),
    canceled: d.canceledAt != null,
    // An expired job: true when it was never opened, so everything set aside for it was given back.
    refundedAll: d.refundedAll === true,
  };
}

module.exports = { ID_RX, BOX_RX, TOOLS, LEVELS, LETTER, FINAL, ACTIVE_STATES, MESSAGES, STUB_PREFIX, DAY_MS, jobId, cleanItem,
  itemId, recipeCount, priceOf, planHolds, affordable, batchParams, batchRequests, batchMicros, batchGivenBack, judge, room,
  shareOf, emulatorResult, readyExpiry, millis, summary, ACTION_COSTS };
