// The nightly feedback digest (Todd 2026-12-02, approved): the scheduled job (feedbackDigestNightly) and the owner-only
// callable (feedbackDigest) around lib/feedbackDigest.js, which has the design and the safety rules. Its own file, so
// the busy index.js only gains one line.
//
//   feedbackDigestNightly   every hour at :15 (America/Chicago). Nothing to do (the day's run started, or before
//                           FEEDBACK_DIGEST.startHour): one document read, nothing else. At startHour (02:15) it reads
//                           the feedback written since the last run; none = no batch, no digest, no email. Otherwise
//                           it sends one Message Batch (classify, Haiku), then on later hours collects it, sends the
//                           group batch (Sonnet) when there is enough to group, collects that, stores the digest and
//                           logs the alert line. Batches usually end within the hour; a batch still running after
//                           FEEDBACK_DIGEST.giveUpHours is canceled and the digest says what could not be sorted.
//   feedbackDigest({step: 'list'})          -> {ok, digests: [{day, label, headline, counts}], running, lastDay}
//   feedbackDigest({step: 'get', day?})     -> {ok, digest} (the newest when no day) | {ok: false, reason: 'none'}
//                           Only for the owner's verified address (FEEDBACK_DIGEST.adminEmails, the same identity as
//                           firestore.rules isTodd()); anyone else gets permission-denied. The digests themselves stay
//                           server-only (no rule matches ops/*), so no client can read them any other way.
//
// Cost (Todd pre-approved one scheduled function, like the Tidy poller): Cloud Scheduler $0.10 a month beyond the free
// three jobs; ~720 short invocations a month (free tier); model cost at batch price, booked on the same month counter
// (usage/_global_YYYY-MM spentMicros, so the monthly ceiling covers it) and cost ledger (aiCosts, kind feedbackdigest)
// as every other call. Hard caps per run: FEEDBACK_DIGEST.maxItemsPerRun items, FEEDBACK_DIGEST.maxDollarsPerRun
// (worst-case estimate); what does not fit waits for the next run and the digest says so.
'use strict';

const { randomUUID } = require('node:crypto');
const { FEEDBACK_DIGEST } = require('./feedbackDigestConfig');
const lib = require('./lib/feedbackDigest');
const quota = require('./lib/quota');
const costLog = require('./lib/costLog');
const counters = require('./lib/shardedCounter');
const aiConfig = require('./lib/aiConfig');
const { batchMicros } = require('./lib/tidyJobs');
const { realModelAllowed } = require('./lib/model');
const { PATHS } = require('./config');

const CHUNK = 400; // writes per Firestore batch (the limit is 500)
const LEASE_MS = 9 * 60 * 1000; // longer than one run (timeoutSeconds 300)

const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : null);

/** The structured log line writer (Cloud Run turns one JSON line into jsonPayload). */
const defaultLog = {
  info: (message, fields = {}) => console.log(JSON.stringify({ severity: 'INFO', message, ...fields })),
  warn: (message, fields = {}) => console.warn(JSON.stringify({ severity: 'WARNING', message, ...fields })),
  line: (entry) => console.log(JSON.stringify(entry)),
};

/**
 * [d] {db, FieldValue, FieldPath, clientFactory, realModel?, now?, log?, config?}. clientFactory() is the Anthropic SDK
 * client (model.js defaultClientFactory); tests pass a fake. realModel() false (the emulator, scripts) = no batch is
 * ever sent: the run is skipped and logged.
 */
function makeFeedbackDigest(d) {
  const { db, FieldValue, FieldPath } = d;
  const C = d.config || FEEDBACK_DIGEST;
  const now0 = d.now || (() => new Date());
  const realModel = d.realModel || (() => realModelAllowed());
  const log = d.log || defaultLog;
  let client = null;
  const anthropic = () => (client ??= d.clientFactory());
  const stateRef = () => db.doc(C.stateDoc);
  const items = () => db.collection(C.runItems);

  async function commitChunks(ops) {
    for (let i = 0; i < ops.length; i += CHUNK) {
      const b = db.batch();
      for (const op of ops.slice(i, i + CHUNK)) op(b);
      await b.commit();
    }
  }

  async function clearItems() {
    const snap = await items().get();
    await commitChunks(snap.docs.map((s) => (b) => b.delete(s.ref)));
  }

  // --------------------------------------------------------------------------------------------------- the tick

  /** One run of the scheduled job. Answers {step} (what it did), for the logs and the tests. */
  async function tick(now = now0()) {
    const first = await stateRef().get();
    const s0 = first.exists ? first.data() : {};
    const { day, hour } = lib.zonedParts(now, C.timeZone);
    if (!s0.run && (hour < C.startHour || s0.lastStartedDay === day)) return { step: 'idle' };
    const s = await lease(now);
    if (!s) return { step: 'busy' };
    try {
      if (s.run) return await advance(s, now);
      if (hour < C.startHour || s.lastStartedDay === day) return { step: 'idle' };
      return await start(s, now, day);
    } finally {
      await stateRef().set({ leaseUntil: null }, { merge: true }).catch(() => {});
    }
  }

  async function lease(now) {
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(stateRef());
      const s = snap.exists ? snap.data() : {};
      const until = millis(s.leaseUntil);
      if (until != null && until > now.getTime()) return null;
      tx.set(stateRef(), { leaseUntil: new Date(now.getTime() + LEASE_MS) }, { merge: true });
      return s;
    });
  }

  /** The day's run is done (or skipped): it is not tried again until tomorrow. The cursor is NOT moved here. */
  const claimDay = (day, extra = {}) => stateRef().set({ lastStartedDay: day, ...extra }, { merge: true });

  // ------------------------------------------------------------------------------------------------- start a run

  async function start(s, now, day) {
    const settings = await aiConfig.aiSettings(db);
    if (settings.off) {
      log.warn('feedback digest skipped: advanced features are paused (config/ai off); the feedback waits for the next run', { day });
      await claimDay(day);
      return { step: 'paused' };
    }
    if (!realModel()) {
      log.info('feedback digest skipped: no model here (emulator or script)', { day });
      await claimDay(day);
      return { step: 'noModel' };
    }
    const g = await counters.total(db, db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)));
    if ((Number(g.spentMicros) || 0) >= quota.spendCapMicros()) {
      log.warn('feedback digest skipped: the month AI spend ceiling is reached; the feedback waits for the next run', { day });
      await claimDay(day);
      return { step: 'ceiling' };
    }

    // Everything written since the last run (the first run: the last day), oldest first, one more than the cap.
    const cursor = s.cursor && s.cursor.at ? s.cursor : null;
    let q = db.collection('feedback').where('createdAt', '<=', now);
    if (!(cursor && cursor.id)) {
      q = q.where('createdAt', '>', cursor ? cursor.at : new Date(now.getTime() - C.firstRunLookbackHours * 3600 * 1000));
    }
    q = q.orderBy('createdAt').orderBy(FieldPath.documentId());
    if (cursor && cursor.id) q = q.startAfter(cursor.at, String(cursor.id));
    const snap = await q.limit(C.maxItemsPerRun + 1).get();
    if (snap.empty) {
      log.info('feedback digest: no new feedback', { day });
      await claimDay(day);
      return { step: 'none' };
    }
    const notes = [];
    let docs = snap.docs;
    if (docs.length > C.maxItemsPerRun) {
      docs = docs.slice(0, C.maxItemsPerRun);
      notes.push(`More new feedback came in than one run takes (${C.maxItemsPerRun} items): the rest is in the next digest.`);
    }

    // The dollar cap: every request at its worst case, with room kept for the group request.
    const capMicros = Math.round(C.maxDollarsPerRun * 1e6);
    const reserve = lib.groupReserveMicros(docs.length, C.models.group, C.groupMinItems);
    const taken = [];
    let estimate = 0;
    for (const doc of docs) {
      const params = lib.classifyParams(doc.data(), C.models.classify);
      const cost = lib.estimateMicros(params);
      if (estimate + cost + reserve > capMicros) break;
      estimate += cost;
      taken.push({ doc, params });
    }
    if (taken.length < docs.length) {
      notes.push(`The run's cost cap ($${C.maxDollarsPerRun}) was reached: ${docs.length - taken.length} items wait for the next digest.`);
    }
    if (!taken.length) {
      log.warn('feedback digest skipped: one item is over the cost cap', { day });
      await claimDay(day);
      return { step: 'overCap' };
    }

    const rows = taken.map(({ doc, params }, i) => {
      const data = doc.data();
      return { wire: `f${i + 1}`, params, row: { ref: doc.id, createdAt: data.createdAt || null, platform: lib.platformOf(data),
        appVersion: lib.plainField(data.appVersion, 40), flags: lib.flagsOf(data.message), status: 'sent' } };
    });
    let batchId;
    try {
      const b = await anthropic().messages.batches.create({ requests: rows.map((r) => ({ custom_id: r.wire, params: r.params })) });
      batchId = b.id;
    } catch (e) {
      // Not claimed: the next hour tries again (a refused create costs nothing).
      log.warn('feedback digest: the batch could not be sent; trying again next hour', { day, error: (e && (e.status || e.name)) || 'error' });
      return { step: 'sendFailed' };
    }
    await clearItems();
    await commitChunks(rows.map((r) => (b) => b.set(items().doc(r.wire), r.row)));
    const last = taken[taken.length - 1].doc;
    const run = { id: randomUUID(), day, state: 'classifying', batchId, groupBatchId: null, count: rows.length, notes,
      cursorTo: { at: last.get('createdAt'), id: last.id }, from: taken[0].doc.get('createdAt'), to: last.get('createdAt'),
      startedAt: now, sentAt: now, micros: 0, fullMicros: 0, estimateMicros: estimate };
    await stateRef().set({ lastStartedDay: day, run }, { merge: true });
    log.info('feedback digest: batch sent', { day, items: rows.length, estimateDollars: estimate / 1e6 });
    return { step: 'sent', items: rows.length };
  }

  // ---------------------------------------------------------------------------------------------- collect a batch

  /** The ended batch's results as a Map custom_id -> result; null while it is still running. */
  async function resultsOf(batchId, sentAt, now) {
    const b = await anthropic().messages.batches.retrieve(batchId);
    if (b.processing_status !== 'ended') {
      if (now.getTime() - millis(sentAt) > C.giveUpHours * 3600 * 1000 && b.processing_status === 'in_progress') {
        await anthropic().messages.batches.cancel(batchId).catch(() => {});
      }
      return null;
    }
    const out = new Map();
    for await (const line of await anthropic().messages.batches.results(batchId)) {
      if (line && typeof line.custom_id === 'string') out.set(line.custom_id, line.result);
    }
    return out;
  }

  /** What a round of results cost (batch price) and would have cost one at a time; books it like every model call. */
  async function book(spent, now) {
    if (!(spent.micros > 0)) return;
    await Promise.all([
      counters.add(db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)), { spentMicros: FieldValue.increment(spent.micros) })
        .catch((e) => console.error('feedback digest spend not counted', spent.micros, e && e.code)),
      costLog.recordCost(db, FieldValue, { uid: null, kind: C.ledgerKind, source: C.ledgerSource, micros: spent.micros,
        usages: spent.usages, units: spent.units, now, batch: { savedMicros: Math.max(0, spent.full - spent.micros) } }),
    ]);
  }

  function addUsage(spent, usage, model) {
    if (!usage) return;
    const m = batchMicros(usage, model);
    spent.micros += m.micros;
    spent.full += m.full;
    spent.usages.push(usage);
    spent.units += 1;
  }

  async function readItems() {
    const snap = await items().get();
    return snap.docs.map((x) => ({ wire: x.id, ...x.data() })).sort((a, b) => Number(a.wire.slice(1)) - Number(b.wire.slice(1)));
  }

  async function advance(s, now) {
    const run = s.run;
    if (run.state === 'classifying') return collectClassify(run, now);
    if (run.state === 'grouping') return collectGroup(run, now);
    log.warn('feedback digest: a run in an unknown state was dropped', { state: String(run.state) });
    await stateRef().set({ run: null }, { merge: true });
    return { step: 'dropped' };
  }

  async function collectClassify(run, now) {
    const results = await resultsOf(run.batchId, run.sentAt, now);
    if (!results) return { step: 'waiting' };
    const list = await readItems();
    const spent = { micros: 0, full: 0, usages: [], units: 0 };
    const judged = list.map((it) => {
      const j = lib.judgeItem(results.get(it.wire) || { type: 'errored' });
      addUsage(spent, j.usage, j.model || run.model || C.models.classify);
      return { ...it, status: j.status, why: j.why || null, answer: j.answer || null };
    });
    await commitChunks(judged.map((it) => (b) => b.update(items().doc(it.wire), { status: it.status, why: it.why, answer: it.answer })));
    await book(spent, now);
    const micros = (run.micros || 0) + spent.micros;
    const full = (run.fullMicros || 0) + spent.full;
    const groupable = judged.filter((it) => it.status === 'ok' && it.answer.category !== 'spam_or_abuse');
    const notes = [...(run.notes || [])];
    if (groupable.length >= C.groupMinItems) {
      const params = lib.groupParams(groupable, C.models.group);
      if (micros + lib.estimateMicros(params) <= Math.round(C.maxDollarsPerRun * 1e6)) {
        try {
          const b = await anthropic().messages.batches.create({ requests: [{ custom_id: 'g1', params }] });
          await stateRef().set({ run: { ...run, state: 'grouping', groupBatchId: b.id, sentAt: now, micros, fullMicros: full } }, { merge: true });
          log.info('feedback digest: group batch sent', { day: run.day, items: groupable.length });
          return { step: 'grouping' };
        } catch {
          notes.push('Grouping by the model was not available tonight: only identical summaries are grouped.');
        }
      } else {
        notes.push("The run's cost cap left no room for grouping: only identical summaries are grouped.");
      }
    }
    return finish({ ...run, micros, fullMicros: full, notes }, judged, lib.simpleGroups(groupable), 'simple');
  }

  async function collectGroup(run, now) {
    const results = await resultsOf(run.groupBatchId, run.sentAt, now);
    if (!results) return { step: 'waiting' };
    const list = await readItems();
    const groupable = list.filter((it) => it.status === 'ok' && it.answer && it.answer.category !== 'spam_or_abuse');
    const r = lib.readResult(results.get('g1') || { type: 'errored' });
    const spent = { micros: 0, full: 0, usages: [], units: 0 };
    addUsage(spent, r.usage, r.model || C.models.group);
    await book(spent, now);
    const notes = [...(run.notes || [])];
    let groups;
    let grouped = 'model';
    try {
      if (!r.ok) throw new lib.DigestAnswerError(r.why || 'no answer');
      groups = lib.checkGroups(r.parsed, groupable);
    } catch (e) {
      if (!(e instanceof lib.DigestAnswerError)) throw e;
      notes.push('The grouping answer did not pass the checks: only identical summaries are grouped.');
      groups = lib.simpleGroups(groupable);
      grouped = 'simple';
    }
    return finish({ ...run, micros: (run.micros || 0) + spent.micros, fullMicros: (run.fullMicros || 0) + spent.full, notes },
      list, groups, grouped);
  }

  // ---------------------------------------------------------------------------------------------------- finish

  async function finish(run, list, groups, grouped) {
    const iso = (t) => { const m = millis(t); return m == null ? null : new Date(m).toISOString(); };
    const digest = lib.buildDigest({ day: run.day, items: list, groups, notes: run.notes, grouped,
      models: { classify: C.models.classify, group: grouped === 'model' ? C.models.group : null },
      cost: { micros: run.micros, fullMicros: run.fullMicros }, window: { from: iso(run.from), to: iso(run.to) } });
    await db.collection(C.digests).doc(run.day).set({ ...digest, createdAt: FieldValue.serverTimestamp() });
    await stateRef().set({ cursor: run.cursorTo, run: null, lastDay: run.day }, { merge: true });
    await clearItems();
    // Old digests go (they hold summaries of feedback; never a uid or an email).
    const old = await db.collection(C.digests).where('day', '<', lib.dayMinus(run.day, C.keepDays)).limit(100).get();
    await commitChunks(old.docs.map((x) => (b) => b.delete(x.ref)));
    log.line(lib.alertEntry(digest));
    return { step: 'digest', day: run.day, counts: digest.counts };
  }

  // ------------------------------------------------------------------------------------------------ the callable

  async function handle(request, HttpsError) {
    const auth = request.auth;
    if (!auth || !auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
    if (!lib.isAdmin(auth.token, C.adminEmails)) throw new HttpsError('permission-denied', 'This page is for the owner of Coquina.');
    const data = request.data || {};
    if (data.step === 'list') {
      const [snap, state] = await Promise.all([
        db.collection(C.digests).orderBy('day', 'desc').limit(C.listLimit).get(),
        stateRef().get(),
      ]);
      const s = state.exists ? state.data() : {};
      return { ok: true, running: Boolean(s.run), lastDay: s.lastDay || null,
        digests: snap.docs.map((x) => ({ day: x.get('day'), label: x.get('label'), headline: x.get('headline'), counts: x.get('counts') })) };
    }
    if (data.step === 'get') {
      let snap;
      if (data.day == null) {
        const q = await db.collection(C.digests).orderBy('day', 'desc').limit(1).get();
        snap = q.empty ? null : q.docs[0];
      } else {
        if (typeof data.day !== 'string' || !lib.DAY_RX.test(data.day)) throw new HttpsError('invalid-argument', 'Which day?');
        snap = await db.collection(C.digests).doc(data.day).get();
        if (!snap.exists) snap = null;
      }
      if (!snap) return { ok: false, reason: 'none' };
      const { createdAt, ...digest } = snap.data();
      return { ok: true, digest: { ...digest, createdAt: millis(createdAt) == null ? null : new Date(millis(createdAt)).toISOString() } };
    }
    throw new HttpsError('invalid-argument', 'Unknown step.');
  }

  return { tick, handle, start, advance, finish };
}

// ------------------------------------------------------------------------------------------- the deployed functions

/** Built only when Cloud Functions loads this file (tests use makeFeedbackDigest). */
function deployed() {
  const { onSchedule } = require('firebase-functions/v2/scheduler');
  const { HttpsError } = require('firebase-functions/v2/https');
  const { onCall } = require('./lib/appCheck');
  const { getFirestore, FieldValue, FieldPath } = require('firebase-admin/firestore');
  const { REGION, WEB_ORIGINS, AI_ENFORCE_APP_CHECK } = require('./config');
  let job = null;
  const get = () => (job ??= makeFeedbackDigest({ db: getFirestore(), FieldValue, FieldPath,
    clientFactory: () => require('./lib/model').defaultClientFactory() }));
  const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
  const feedbackDigestNightly = onSchedule({ schedule: FEEDBACK_DIGEST.schedule, timeZone: FEEDBACK_DIGEST.timeZone,
    region: REGION, timeoutSeconds: 300, memory: '512MiB', retryCount: 0 }, async () => {
    const r = await get().tick();
    if (r.step !== 'idle') console.log(JSON.stringify({ message: 'feedback digest tick', step: r.step }));
  });
  // The same callable options as every other callable (index.js aiCallableOptions): App Check monitor, the website's
  // origins (CORS). The owner check is in handle().
  const feedbackDigest = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS,
    timeoutSeconds: 30 }, (request) => get().handle(request, HttpsError));
  return { feedbackDigestNightly, feedbackDigest };
}

module.exports = { makeFeedbackDigest, deployed };
