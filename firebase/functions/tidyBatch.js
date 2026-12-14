// "Tidy in the background" (Todd 2026-12-02): the tidyBatch callable and the poller around lib/tidyJobs.js (the design,
// the Anthropic facts and the Firestore shape are described there).
//
//   tidyBatch({step: 'begin', box, tool, meta})            -> {ok, jobId}           a new job for this box (or 'busy')
//   tidyBatch({step: 'add', box, jobId, items})            -> {ok, requests}        up to TIDY_BATCH.maxPerAdd requests
//   tidyBatch({step: 'start', box, jobId})                 -> {ok, ...status}       checks the threshold, holds the full
//                                                                                   price (aiRequest's own takeUses, per
//                                                                                   kind), sends the batch
//   tidyBatch({step: 'status', box})                       -> {ok, state, ...}      'none' | 'building' | 'submitted' |
//                                                                                   'canceling' | 'ready' | 'expired'
//   tidyBatch({step: 'results', box, jobId, after})        -> {ok, items, next}     the checked answers, a page at a time
//   tidyBatch({step: 'cancel', box, jobId})                -> {ok, ...status}       stops it; what did not finish is given back
//   tidyBatch({step: 'done', box, jobId})                  -> {ok}                  the person applied or let go: deleted
//
// Old app builds never call it (they keep the instant aiRequest path, unchanged). A new app on a server without it gets
// NOT_FOUND and falls back to the instant path by itself.
//
// One scheduled poller (tidyBatchPoll, TIDY_BATCH.pollSchedule) checks the jobs that are due (`pollAfter` <= now): it
// fetches ended batches' results, judges each answer exactly as aiRequest does (lib/model.js checkAnswer), gives back
// what did not finish or changed nothing, books what the batch cost (half price) on the same spend counters and cost
// ledger as aiRequest, asks a refused Simplify once more in a follow-up batch, and deletes what has expired. A person
// asking `status` gets their own job checked at once (at most every TIDY_BATCH.statusPollMs), so the poller is only the
// backstop. Cost: Cloud Scheduler bills $0.10 a month per job beyond the account's free three, plus ~8,600 short
// invocations a month (well inside the free tier); with no job due it reads nothing but one empty query.
'use strict';

const { randomUUID } = require('node:crypto');
const { TIDY_BATCH, PATHS } = require('./config');
const tj = require('./lib/tidyJobs');
const quota = require('./lib/quota');
const ledger = require('./lib/ledger');
const aiConfig = require('./lib/aiConfig');
const starterLib = require('./lib/starter');
const { buildRequest, checkAnswer, retryNoteFor, stubAnswer, ModelAnswerError, realModelAllowed } = require('./lib/model');

const CHUNK = 400; // writes per Firestore batch (the limit is 500)
const POLL_BUDGET_MS = 420 * 1000; // the poller stops taking new jobs after this (its timeout is 540 s)
const START_CLAIM_MS = 330 * 1000; // a start claim older than this is from an instance that died (the callable's timeout is 300 s)

/**
 * Everything the callable and the poller need from index.js, passed in so the busy file only wires them:
 *   db, FieldValue, HttpsError, requireUser, takeUses, giveBackHeld, recordHeldSpend, resolvePlus, advancedOff(uid)
 *   clientFactory()  the Anthropic SDK client (model.js defaultClientFactory); never called in the emulator or tests
 *   realModel()      true when the real API may be called (model.js realModelAllowed)
 *   inEmulator       FUNCTIONS_EMULATOR
 */
function makeTidyBatch(d) {
  const { db, FieldValue, HttpsError } = d;
  const jobs = () => db.collection(TIDY_BATCH.collection);
  const orphans = () => db.collection(TIDY_BATCH.orphans);
  const realModel = d.realModel || (() => realModelAllowed());
  let client = null;
  const anthropic = () => (client ??= d.clientFactory());
  const now0 = d.now || (() => new Date());

  function refFor(uid, box) {
    const id = tj.jobId(uid, box);
    if (!id) throw new HttpsError('invalid-argument', 'Which box is this?');
    return jobs().doc(id);
  }

  const gone = () => ({ ok: false, reason: 'gone', message: tj.MESSAGES.gone, counted: false });

  async function readItems(ref) {
    const snap = await ref.collection('items').get();
    return snap.docs.map((s) => ({ id: s.id, ref: s.ref, ...s.data() }));
  }

  async function commitChunks(ops) {
    for (let i = 0; i < ops.length; i += CHUNK) {
      const b = db.batch();
      for (const op of ops.slice(i, i + CHUNK)) op(b);
      await b.commit();
    }
  }

  // ------------------------------------------------------------------------------------------------------- the steps

  async function blocked(uid) {
    if (await d.advancedOff(uid)) {
      return { ok: false, reason: 'familyOff', message: "Your family's owner has turned advanced features off for you.", counted: false };
    }
    const settings = await aiConfig.aiSettings(db);
    if (settings.off) return { ok: false, reason: 'paused', message: aiConfig.PAUSED_MESSAGE, counted: false };
    return null;
  }

  async function begin(auth, ref, data) {
    const tool = typeof data.tool === 'string' ? data.tool : '';
    if (!tj.TOOLS.includes(tool)) throw new HttpsError('invalid-argument', 'Which tool is this?');
    const m = data.meta && typeof data.meta === 'object' ? data.meta : {};
    const meta = { level: tj.LEVELS.includes(m.level) ? m.level : 'off', replace: m.replace === true };
    const no = await blocked(auth.uid);
    if (no) return no;
    const now = now0();
    const was = await ref.get();
    if (was.exists && ['submitted', 'canceling', 'ready'].includes(was.get('state'))) {
      return { ok: false, reason: 'busy', message: tj.MESSAGES.busy, counted: false, ...tj.summary(was.data()) };
    }
    // An unfinished build (or an expired job) of this box is replaced.
    if (was.exists) await db.recursiveDelete(ref);
    const jobId = randomUUID();
    const expires = new Date(now.getTime() + TIDY_BATCH.buildingMinutes * 60 * 1000);
    await ref.set({ uid: auth.uid, box: String(data.box), tool, meta, jobId, state: 'building', requests: 0,
      createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp(), expiresAt: expires, pollAfter: expires });
    return { ok: true, jobId, minRecipes: TIDY_BATCH.minRecipes, maxPerAdd: TIDY_BATCH.maxPerAdd, maxRequests: TIDY_BATCH.maxRequests };
  }

  async function add(auth, ref, data) {
    const list = Array.isArray(data.items) ? data.items : null;
    if (!list || list.length === 0 || list.length > TIDY_BATCH.maxPerAdd) throw new HttpsError('invalid-argument', 'Send the requests in smaller parts.');
    const cleaned = [];
    for (let i = 0; i < list.length; i++) {
      const c = tj.cleanItem(list[i]);
      if (c.problem) return { ok: false, reason: 'bad', message: tj.MESSAGES.bad, index: i, problem: c.problem, counted: false };
      cleaned.push(c);
    }
    const out = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists || snap.get('jobId') !== data.jobId || snap.get('state') !== 'building') return gone();
      // A start is under way (startingAt): it has already read the items it will hold and send. A request added now
      // would be stored but never sent, and collect would give its share of the hold back for nothing.
      if (snap.get('startingAt') != null) return gone();
      const n = Number(snap.get('requests')) || 0;
      if (n + cleaned.length > TIDY_BATCH.maxRequests) return { ok: false, reason: 'tooMany', message: tj.MESSAGES.tooMany, counted: false };
      cleaned.forEach((c, i) => {
        tx.set(ref.collection('items').doc(tj.itemId(c.kind, n + i)), { kind: c.kind, payload: c.payload, recipes: c.recipes,
          units: c.units, status: 'new', round: 1 });
      });
      tx.update(ref, { requests: n + cleaned.length, updatedAt: FieldValue.serverTimestamp() });
      return { ok: true, requests: n + cleaned.length };
    });
    return out;
  }

  async function start(auth, ref, data) {
    // One start per job: the claim (startingAt) is taken in a transaction, so a second start at the same moment (a
    // double tap, a retry of this slow callable) answers where the job is instead of holding and sending it all twice,
    // and add refuses from here on. Every way out below either deletes the job or moves it to 'submitted'. A claim
    // older than the callable's own time limit belonged to an instance that died, and may be taken again.
    const claim = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists || snap.get('jobId') !== data.jobId) return { gone: true };
      const job = snap.data();
      const at = tj.millis(job.startingAt);
      if (job.state !== 'building' || (at != null && now0().getTime() - at < START_CLAIM_MS)) return { job, repeat: true };
      tx.update(ref, { startingAt: now0() });
      return { job };
    });
    if (claim.gone) return gone();
    const job = claim.job;
    if (claim.repeat) return { ok: true, ...tj.summary(job) }; // a repeat of start: where it is now
    const no = await blocked(auth.uid);
    if (no) {
      await db.recursiveDelete(ref);
      return no;
    }
    const items = await readItems(ref);
    const recipes = tj.recipeCount(items);
    // THE threshold, checked here too: fewer recipes go the instant way (the app chose wrong, or an old core).
    if (recipes < TIDY_BATCH.minRecipes) {
      await db.recursiveDelete(ref);
      return { ok: false, reason: 'tooFew', message: tj.MESSAGES.tooFew, minRecipes: TIDY_BATCH.minRecipes, counted: false };
    }
    const now = now0();
    const settings = await aiConfig.aiSettings(db);
    const { plus, source } = await d.resolvePlus(db, auth);
    if (!plus) await starterLib.ensureStarter(db, FieldValue, auth);
    const holds = tj.planHolds(items, { modelFor: (k) => aiConfig.modelFor(k, settings), covers: starterLib.coversModel });
    const resetsOn = quota.isoDate(quota.resetDate(now));
    // Todd: hold the full estimate up front; not enough actions = today's balance message, and nothing is taken.
    if (!plus) {
      const a = await db.doc(PATHS.actions(auth.uid)).get();
      const balance = Math.max(0, (a.exists && Number(a.get('balance'))) || 0);
      const starter = starterLib.starterBalanceOf(a.exists ? a.data() : null);
      const can = tj.affordable(holds, balance, starter);
      if (!can.enough) {
        await db.recursiveDelete(ref);
        return { ok: false, reason: 'balance', message: ledger.balanceMessage(can.have, can.need), balance: can.have, cost: can.need,
          counted: false, resetsOn };
      }
    }
    // Each kind is held exactly as aiRequest holds it (takeUses): the family bulk rule for Tidy everything, the
    // per-account and app-wide caps, the paid backstops, the tester cap, and the starter for the kinds it covers.
    const bulkData = job.tool === 'everything' ? { bulk: 'everything' } : {};
    const taken = [];
    const giveAllBack = () => Promise.all(taken.map((t) => d.giveBackHeld(auth.uid, t.held).catch(() => {})));
    for (const h of holds) {
      let t;
      try {
        t = await d.takeUses(auth, h.kind, '', now, plus, source, quota.isBulk(bulkData, h.kind, plus, source),
          { model: h.model, starterCovered: !plus && h.covered, cost: h.cost, uses: h.uses });
      } catch (e) {
        await giveAllBack();
        await db.recursiveDelete(ref);
        throw e;
      }
      if (t.refused) {
        await giveAllBack();
        await db.recursiveDelete(ref);
        return { ...t.refused, counted: false };
      }
      taken.push({ ...h, held: t.held });
    }
    const models = Object.fromEntries(holds.map((h) => [h.kind, h.model]));
    let batchId;
    try {
      if (realModel()) {
        const b = await anthropic().messages.batches.create({ requests: tj.batchRequests(buildRequest, items, models) });
        batchId = b.id;
      } else {
        tj.batchRequests(buildRequest, items, models); // the same request bodies are built (and so checked) as for real
        batchId = `${tj.STUB_PREFIX}${randomUUID().replace(/-/g, '')}`;
      }
    } catch (e) {
      console.error('tidyBatch create failed', (e && (e.status || e.name)) || 'error');
      await giveAllBack();
      await db.recursiveDelete(ref);
      return { ok: false, reason: 'unavailable', message: tj.MESSAGES.unavailable, counted: false };
    }
    const holdsDoc = {};
    for (const t of taken) holdsDoc[t.kind] = { model: t.model, cost: t.cost, uses: t.uses, requests: t.requests, held: t.held };
    const total = taken.reduce((a, t) => a + (t.held.branch === 'paid' ? t.cost : t.uses), 0);
    const body = { state: 'submitted', startingAt: FieldValue.delete(), recipes, holds: holdsDoc, given: {}, charged: total, givenBack: 0, unit: plus ? 'uses' : 'actions',
      plus, source: String(source), batches: [{ id: batchId, round: 1 }], round: 1, counts: { done: 0, ok: 0, notDone: 0 },
      startedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp(), expiresAt: null,
      pollAfter: new Date(now.getTime() + (batchId.startsWith(tj.STUB_PREFIX) ? 0 : 2 * 60 * 1000)), lastPolledAt: null };
    await ref.update(body);
    console.log(JSON.stringify({ event: 'tidyBatch', step: 'start', tool: job.tool, requests: items.length, recipes,
      kinds: holds.map((h) => h.kind) }));
    return { ok: true, ...tj.summary({ ...job, ...body, startedAt: now }) };
  }

  async function status(auth, ref) {
    let snap = await ref.get();
    if (!snap.exists) return { ok: true, state: 'none' };
    const job = snap.data();
    const last = tj.millis(job.lastPolledAt);
    const now = now0();
    const batches = job.batches || [];
    const stub = batches.length > 0 && String(batches[batches.length - 1].id).startsWith(tj.STUB_PREFIX);
    if (tj.ACTIVE_STATES.includes(job.state) && (stub || last == null || now.getTime() - last >= TIDY_BATCH.statusPollMs)) {
      await processJob(ref, now).catch((e) => console.error('tidyBatch status poll failed', (e && (e.status || e.code || e.name)) || 'error'));
      snap = await ref.get();
      if (!snap.exists) return { ok: true, state: 'none' };
    }
    return { ok: true, ...tj.summary(snap.data()) };
  }

  async function results(auth, ref, data) {
    const snap = await ref.get();
    if (!snap.exists || snap.get('jobId') !== data.jobId) return gone();
    if (snap.get('state') !== 'ready') return { ok: false, reason: 'notReady', counted: false, ...tj.summary(snap.data()) };
    let q = ref.collection('items').orderBy('__name__').limit(TIDY_BATCH.resultsPage);
    if (typeof data.after === 'string' && tj.ID_RX.test(data.after)) q = q.startAfter(data.after);
    const page = await q.get();
    if (snap.get('fetchedAt') == null) await ref.update({ fetchedAt: FieldValue.serverTimestamp() });
    const items = page.docs.map((s) => {
      const it = s.data();
      return { id: s.id, kind: it.kind, recipes: it.recipes || [], status: it.status,
        answer: it.status === 'ok' && typeof it.answer === 'string' ? it.answer : null };
    });
    const next = page.size === TIDY_BATCH.resultsPage ? page.docs[page.size - 1].id : null;
    return { ok: true, items, next };
  }

  async function cancel(auth, ref, data) {
    const snap = await ref.get();
    if (!snap.exists || snap.get('jobId') !== data.jobId) return gone();
    const job = snap.data();
    if (job.state === 'building') {
      await db.recursiveDelete(ref);
      return { ok: true, state: 'none' };
    }
    if (job.state !== 'submitted') return { ok: true, ...tj.summary(job) };
    const now = now0();
    const current = (job.batches || [])[job.batches.length - 1];
    if (current && !current.id.startsWith(tj.STUB_PREFIX) && realModel()) {
      try {
        await anthropic().messages.batches.cancel(current.id);
      } catch (e) {
        // Already ended (or a passing error): the poller collects it either way.
        console.warn('tidyBatch cancel', (e && (e.status || e.name)) || 'error');
      }
    }
    await ref.update({ state: 'canceling', canceledAt: FieldValue.serverTimestamp(), pollAfter: now, lastPolledAt: null,
      updatedAt: FieldValue.serverTimestamp() });
    await processJob(ref, now).catch(() => {});
    const after = await ref.get();
    return { ok: true, ...tj.summary(after.exists ? after.data() : null) };
  }

  async function done(auth, ref, data) {
    const snap = await ref.get();
    if (!snap.exists) return { ok: true };
    if (snap.get('jobId') !== data.jobId) return gone();
    if (tj.ACTIVE_STATES.includes(snap.get('state'))) return { ok: false, reason: 'busy', message: tj.MESSAGES.busy, counted: false };
    await db.recursiveDelete(ref);
    return { ok: true };
  }

  async function handle(request) {
    const auth = d.requireUser(request);
    const data = request.data || {};
    const ref = refFor(auth.uid, typeof data.box === 'string' ? data.box : '');
    switch (data.step) {
      case 'begin': return begin(auth, ref, data);
      case 'add': return add(auth, ref, data);
      case 'start': return start(auth, ref, data);
      case 'status': return status(auth, ref, data);
      case 'results': return results(auth, ref, data);
      case 'cancel': return cancel(auth, ref, data);
      case 'done': return done(auth, ref, data);
      default: throw new HttpsError('invalid-argument', 'Unknown step.');
    }
  }

  // -------------------------------------------------------------------------------------------------- the poller

  /** One lease at a time per job: answers the job data when this run may work on it, else null. */
  async function lease(ref, now) {
    return db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      if (!s.exists) return null;
      const until = tj.millis(s.get('leaseUntil'));
      if (until != null && until > now.getTime()) return null;
      tx.update(ref, { leaseUntil: new Date(now.getTime() + TIDY_BATCH.leaseMs), lastPolledAt: now });
      return s.data();
    });
  }

  const release = (ref, extra = {}) => ref.update({ leaseUntil: null, updatedAt: FieldValue.serverTimestamp(), ...extra });

  /**
   * Gives back what the job owes (refundDue) and books what it cost (spendDue), then clears both. Written first as
   * increments in the same commits as the items they come from, so a run cut short settles them next time.
   */
  async function settle(ref, job, now) {
    const holds = job.holds || {};
    const change = {};
    let givenNow = 0;
    for (const [kind, due] of Object.entries(job.refundDue || {})) {
      const n = Number(due) || 0;
      if (n <= 0 || !holds[kind]) continue;
      const amount = Math.min(n, tj.room(holds[kind].held, (job.given || {})[kind]));
      if (amount > 0) await d.giveBackHeld(job.uid, holds[kind].held, amount);
      change[`given.${kind}`] = FieldValue.increment(amount);
      change[`refundDue.${kind}`] = FieldValue.increment(-n);
      givenNow += amount;
    }
    for (const [kind, s] of Object.entries(job.spendDue || {})) {
      const micros = Number(s && s.micros) || 0;
      if (micros <= 0 || !holds[kind]) continue;
      const calls = Math.max(1, Number(s.calls) || 1);
      const usages = Array.from({ length: calls }, (_, i) => (i === 0 ? { input_tokens: Number(s.input) || 0,
        output_tokens: Number(s.output) || 0, cache_read_input_tokens: Number(s.cacheRead) || 0,
        cache_creation_input_tokens: Number(s.cacheWrite) || 0 } : {}));
      await d.recordHeldSpend(job.uid, holds[kind].held, { kind, micros, usages, units: Number(s.units) || 1, now,
        savedMicros: Math.max(0, (Number(s.full) || 0) - micros), source: job.source });
      for (const f of ['micros', 'full', 'calls', 'units', 'input', 'output', 'cacheRead', 'cacheWrite']) {
        change[`spendDue.${kind}.${f}`] = FieldValue.increment(-(Number(s[f]) || 0));
      }
    }
    if (givenNow > 0) {
      change.givenBack = FieldValue.increment(givenNow);
      change.charged = FieldValue.increment(-givenNow);
    }
    if (Object.keys(change).length) await ref.update(change);
  }

  /** The batch's results as a Map custom_id -> result. Stub batches (emulator, tests) are made up from the items. */
  async function fetchResults(batch, pending, canceled) {
    const out = new Map();
    if (batch.id.startsWith(tj.STUB_PREFIX)) {
      for (const it of pending) {
        out.set(it.id, canceled ? { type: 'canceled' } : d.inEmulator ? tj.emulatorResult(it, batch.round, stubAnswer)
          : { type: 'succeeded', message: { model: 'stub', stop_reason: 'end_turn', usage: {}, content: [{ type: 'text', text: stubAnswer(it.kind) }] } });
      }
      return { ended: true, results: out };
    }
    const b = await anthropic().messages.batches.retrieve(batch.id);
    if (b.processing_status !== 'ended') return { ended: false };
    for await (const line of await anthropic().messages.batches.results(batch.id)) {
      if (line && typeof line.custom_id === 'string') out.set(line.custom_id, line.result);
    }
    return { ended: true, results: out };
  }

  /** Checks one job: settles what it owes, collects an ended batch, asks again, expires. Never throws past a release. */
  async function processJob(ref, now = now0()) {
    const job = await lease(ref, now);
    if (!job) return 'busy';
    try {
      await settle(ref, job, now);
      const expired = tj.millis(job.expiresAt) != null && tj.millis(job.expiresAt) <= now.getTime();
      if (job.state === 'building' || job.state === 'expired') {
        if (expired || job.state === 'building' && tj.millis(job.pollAfter) <= now.getTime()) {
          await db.recursiveDelete(ref);
          return 'deleted';
        }
        await release(ref);
        return job.state;
      }
      if (job.state === 'ready') {
        if (!expired) {
          await release(ref, { pollAfter: job.expiresAt });
          return 'ready';
        }
        return expire(ref, now);
      }
      if (!tj.ACTIVE_STATES.includes(job.state)) {
        await release(ref);
        return job.state;
      }
      return collect(ref, job, now);
    } catch (e) {
      await release(ref, { pollAfter: new Date(now.getTime() + 5 * 60 * 1000) }).catch(() => {});
      throw e;
    }
  }

  /** A ready job nobody collected in TIDY_BATCH.resultDays: its answers go, and if the person never saw them, so does
   *  every charge (nothing reached them). The job stays as 'expired' (no answers) so the screen can say so. */
  async function expire(ref, now) {
    const fresh = (await ref.get()).data();
    const due = {};
    const neverOpened = fresh.fetchedAt == null;
    if (neverOpened) {
      for (const [kind, h] of Object.entries(fresh.holds || {})) due[`refundDue.${kind}`] = FieldValue.increment(tj.room(h.held, (fresh.given || {})[kind]));
    }
    if (Object.keys(due).length) await ref.update(due);
    await settle(ref, (await ref.get()).data(), now);
    await db.recursiveDelete(ref.collection('items'));
    const until = new Date(now.getTime() + TIDY_BATCH.resultDays * tj.DAY_MS);
    await release(ref, { state: 'expired', expiresAt: until, pollAfter: until, refundedAll: neverOpened });
    return 'expired';
  }

  async function collect(ref, job, now) {
    const batches = job.batches || [];
    const batch = batches[batches.length - 1];
    const items = await readItems(ref);
    const pending = items.filter((it) => !tj.FINAL.includes(it.status));
    const got = await fetchResults(batch, pending, job.state === 'canceling');
    if (!got.ended) {
      await release(ref, { pollAfter: new Date(now.getTime() + 5 * 60 * 1000) });
      return 'waiting';
    }
    const holds = job.holds || {};
    const ops = [];
    const retries = [];
    const counts = { done: 0, ok: 0 };
    for (const it of pending) {
      const h = holds[it.kind];
      const model = h ? h.model : null;
      const price = tj.priceOf(it.kind, it.payload || '', model);
      const share = tj.shareOf({ cost: price.cost, uses: price.uses }, h && h.held);
      const result = got.results.get(it.id) || { type: 'errored' };
      const j = tj.judge(it, result, { checkAnswer, retryNoteOf: retryNoteFor, ModelAnswerError, share, round: batch.round });
      const due = {};
      if (j.back > 0) due[`refundDue.${it.kind}`] = FieldValue.increment(j.back);
      if (j.usage && j.model !== 'stub') {
        const m = tj.batchMicros(j.usage, j.model || model);
        const u = j.usage;
        const n = (x) => (Number.isFinite(Number(x)) && Number(x) > 0 ? Number(x) : 0);
        const p = `spendDue.${it.kind}`;
        Object.assign(due, { [`${p}.micros`]: FieldValue.increment(m.micros), [`${p}.full`]: FieldValue.increment(m.full),
          [`${p}.calls`]: FieldValue.increment(1), [`${p}.units`]: FieldValue.increment(j.status === 'retry' ? 0 : it.units || 1),
          [`${p}.input`]: FieldValue.increment(n(u.input_tokens)), [`${p}.output`]: FieldValue.increment(n(u.output_tokens)),
          [`${p}.cacheRead`]: FieldValue.increment(n(u.cache_read_input_tokens)),
          [`${p}.cacheWrite`]: FieldValue.increment(n(u.cache_creation_input_tokens)) });
      }
      if (j.status === 'retry') {
        retries.push({ ...it, retryNote: j.retryNote });
        ops.push((b) => { b.update(it.ref, { status: 'retry', retryNote: j.retryNote, round: batch.round + 1 }); if (Object.keys(due).length) b.update(ref, due); });
        continue;
      }
      counts.done += 1;
      if (j.status === 'ok') counts.ok += 1;
      ops.push((b) => {
        b.update(it.ref, { status: j.status, answer: j.status === 'ok' ? j.answer : FieldValue.delete(), back: j.back,
          payload: FieldValue.delete(), retryNote: FieldValue.delete() });
        if (Object.keys(due).length) b.update(ref, due);
      });
    }
    // Each chunk carries its items and the job's dues together, so nothing is judged twice or owed and forgotten.
    await commitChunks(ops);
    const finalBefore = items.filter((it) => tj.FINAL.includes(it.status));
    const totals = { done: finalBefore.length + counts.done, ok: finalBefore.filter((it) => it.status === 'ok').length + counts.ok };
    let next = null;
    if (retries.length > 0 && job.state !== 'canceling') {
      // Simplify answers refused for a reason aiRequest asks again about: once more, in a follow-up batch (still one
      // action for the person; both calls go on the spend).
      const models = Object.fromEntries(Object.entries(holds).map(([k, h]) => [k, h.model]));
      try {
        const id = realModel() && !batch.id.startsWith(tj.STUB_PREFIX)
          ? (await anthropic().messages.batches.create({ requests: tj.batchRequests(buildRequest, retries, models) })).id
          : `${tj.STUB_PREFIX}${randomUUID().replace(/-/g, '')}`;
        next = { id, round: batch.round + 1 };
      } catch (e) {
        console.error('tidyBatch retry batch failed', (e && (e.status || e.name)) || 'error');
      }
    }
    if (retries.length > 0 && !next) {
      // Not asked again (canceled, or the follow-up could not be sent): refused, and given back.
      const more = [];
      for (const it of retries) {
        const h = holds[it.kind];
        const p = tj.priceOf(it.kind, it.payload || '', h ? h.model : null);
        const share = tj.shareOf({ cost: p.cost, uses: p.uses }, h && h.held);
        more.push((b) => {
          b.update(it.ref, { status: 'refused', back: share, payload: FieldValue.delete(), retryNote: FieldValue.delete(), answer: FieldValue.delete() });
          b.update(ref, { [`refundDue.${it.kind}`]: FieldValue.increment(share) });
        });
        totals.done += 1;
      }
      await commitChunks(more);
    }
    const ended = !next;
    const update = { counts: { done: totals.done, ok: totals.ok, notDone: totals.done - totals.ok } };
    if (next) {
      Object.assign(update, { batches: [...batches, next], round: next.round,
        pollAfter: new Date(now.getTime() + (next.id.startsWith(tj.STUB_PREFIX) ? 0 : 2 * 60 * 1000)) });
    } else {
      const until = tj.readyExpiry(now);
      Object.assign(update, { state: 'ready', endedAt: now, expiresAt: until, pollAfter: until });
    }
    await ref.update(update);
    await settle(ref, (await ref.get()).data(), now);
    await release(ref);
    console.log(JSON.stringify({ event: 'tidyBatch', step: ended ? 'ready' : 'retry', done: totals.done, ok: totals.ok,
      retries: retries.length }));
    return ended ? 'ready' : 'retry';
  }

  /** A batch left behind by a deleted account: canceled, then its cost booked (no uid) and the record deleted. */
  async function processOrphan(snap, now) {
    const o = snap.data() || {};
    const id = String(o.batchId || snap.id);
    if (id.startsWith(tj.STUB_PREFIX) || !realModel()) {
      await snap.ref.delete();
      return;
    }
    const b = await anthropic().messages.batches.retrieve(id);
    if (b.processing_status !== 'ended') {
      if (b.processing_status === 'in_progress') await anthropic().messages.batches.cancel(id).catch(() => {});
      await snap.ref.update({ pollAfter: new Date(now.getTime() + 5 * 60 * 1000) });
      return;
    }
    let micros = 0;
    let full = 0;
    const usages = [];
    for await (const line of await anthropic().messages.batches.results(id)) {
      const m = line && line.result && line.result.type === 'succeeded' ? line.result.message : null;
      if (!m) continue;
      const c = tj.batchMicros(m.usage, m.model);
      micros += c.micros;
      full += c.full;
      usages.push(m.usage || {});
    }
    if (micros > 0) await d.recordOrphanSpend({ micros, usages, now, savedMicros: full - micros });
    await snap.ref.delete();
  }

  /** The scheduled poller: every job (and orphan) that is due, until the time budget is spent. */
  async function poll(now = now0()) {
    const started = Date.now();
    const counts = { jobs: 0, orphans: 0, failed: 0 };
    const due = await jobs().where('pollAfter', '<=', now).orderBy('pollAfter').limit(100).get();
    for (const s of due.docs) {
      if (Date.now() - started > POLL_BUDGET_MS) break;
      try {
        await processJob(s.ref, now0());
        counts.jobs += 1;
      } catch (e) {
        counts.failed += 1;
        console.error('tidyBatch poll failed', (e && (e.status || e.code || e.name)) || 'error');
      }
    }
    const lost = await orphans().where('pollAfter', '<=', now).limit(50).get();
    for (const s of lost.docs) {
      if (Date.now() - started > POLL_BUDGET_MS) break;
      try {
        await processOrphan(s, now0());
        counts.orphans += 1;
      } catch (e) {
        counts.failed += 1;
      }
    }
    if (counts.jobs || counts.orphans || counts.failed) console.log(JSON.stringify({ event: 'tidyBatchPoll', ...counts }));
    return counts;
  }

  return { handle, poll, processJob, settle };
}

module.exports = { makeTidyBatch };
