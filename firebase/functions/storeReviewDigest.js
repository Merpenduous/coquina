// The daily store-review digest (Todd 2026-12-04): the scheduled job (storeReviewDigest) around lib/storeReviews.js,
// which has the design and the safety rules. Its own file, so the busy index.js only gains one line.
//
//   storeReviewDigest   every day at 07:13 America/Chicago. Reads Google Play and App Store reviews, keeps each in
//                       storeReviews/{store}_{reviewId} (server only), drafts a reply for each NEW or EDITED review
//                       without a developer reply (Haiku, at most STORE_REVIEW_DIGEST.maxDraftsPerRun a run), stores one
//                       digest under ops/storeReviewDigest/digests and logs the `coquina.store.reviews` line the alert
//                       policy emails. No new or edited reviews: nothing is stored or sent. Manual run: Cloud Scheduler
//                       > Force run (project owners only; firebase/README.md). It posts NOTHING to either store.
//                       The first run for a store records its older reviews as seen without drafting or emailing them
//                       (only the last STORE_REVIEW_DIGEST.firstRunDays days go in that first digest).
//                       Runs as STORE_REVIEW_DIGEST.serviceAccount when set (a dedicated account, so only this job holds
//                       the Play Console access), else as the functions' default runtime account.
//
// Before Todd's one-time setup it deploys and runs safely: Play answering 403 (the API is off or the service account is
// not invited in Play Console) or missing App Store secrets only skip that store, with a warning that says what to do.
// The job never throws out of the scheduler handler, so one bad run cannot affect any other function or the deploy.
//
// Cost: Cloud Scheduler $0.10 a month beyond the free three jobs; one short invocation a day; Haiku drafts at about
// $0.0004 each, booked on the same month counter (usage/_global_YYYY-MM spentMicros, so the monthly ceiling covers it)
// and cost ledger (aiCosts, kind storereviews) as every other model call.
'use strict';

const { STORE_REVIEW_DIGEST } = require('./storeReviewDigestConfig');
const lib = require('./lib/storeReviews');
const quota = require('./lib/quota');
const costLog = require('./lib/costLog');
const counters = require('./lib/shardedCounter');
const aiConfig = require('./lib/aiConfig');
const { realModelAllowed, errorInfo } = require('./lib/model');
const { PATHS } = require('./config');

const CHUNK = 400; // writes per Firestore batch (the limit is 500)
const READ_CHUNK = 100; // documents per getAll
const LEASE_MS = 9 * 60 * 1000; // longer than one run (timeoutSeconds 300)
const HTTP_TIMEOUT_MS = 20 * 1000;
const SETUP = 'firebase/README.md, "Store review digest - one-time setup"';

const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : null);

/** The structured log line writer (Cloud Run turns one JSON line into jsonPayload). */
const defaultLog = {
  info: (message, fields = {}) => console.log(JSON.stringify({ severity: 'INFO', message, ...fields })),
  warn: (message, fields = {}) => console.warn(JSON.stringify({ severity: 'WARNING', message, ...fields })),
  line: (entry) => console.log(JSON.stringify(entry)),
};

/** The function's own Google credentials (ADC): an access token for the Play Developer API, and whose it is. */
function defaultGoogleAccess(C = STORE_REVIEW_DIGEST) {
  return async () => {
    const { GoogleAuth } = require('google-auth-library');
    const auth = new GoogleAuth({ scopes: [C.play.scope] });
    const token = await auth.getAccessToken();
    let email = null;
    try {
      email = (await auth.getCredentials()).client_email || null;
    } catch { /* the address only makes the log line clearer */ }
    return { token, email };
  };
}

/**
 * [d] {db, FieldValue, clientFactory, fetch?, googleAccess?, ascCreds?, realModel?, now?, log?, config?}.
 * clientFactory() is the Anthropic SDK client (model.js defaultClientFactory); tests pass a fake. fetch is the HTTP
 * client for both stores (global fetch by default). googleAccess() answers {token, email} (ADC). ascCreds() answers
 * {keyId, issuerId, privateKey} from the three secrets, or null when they are not bound. realModel() false (the
 * emulator, scripts): reviews are still read and stored, but nothing is drafted.
 */
function makeStoreReviewDigest(d) {
  const { db, FieldValue } = d;
  const C = d.config || STORE_REVIEW_DIGEST;
  const now0 = d.now || (() => new Date());
  const realModel = d.realModel || (() => realModelAllowed());
  const log = d.log || defaultLog;
  const http = d.fetch || ((...a) => fetch(...a));
  const googleAccess = d.googleAccess || defaultGoogleAccess(C);
  const ascCreds = d.ascCreds || (() => null);
  let client = null;
  const anthropic = () => (client ??= d.clientFactory());
  const stateRef = () => db.doc(C.stateDoc);
  const reviews = () => db.collection(C.collection);

  async function commitChunks(ops) {
    for (let i = 0; i < ops.length; i += CHUNK) {
      const b = db.batch();
      for (const op of ops.slice(i, i + CHUNK)) op(b);
      await b.commit();
    }
  }

  const get = (url, headers) => http(url, { headers, signal: AbortSignal.timeout(HTTP_TIMEOUT_MS) });
  const bodyText = async (res) => {
    try { return String(await res.text()).slice(0, 2000); } catch { return ''; }
  };

  /** A store that could not be read: one warning that says what to do, and the reason for the digest's notes. */
  function skip(store, reason, fields = {}) {
    log.warn(`store review digest: ${lib.STORES[store]} skipped: ${reason}`, { store, ...fields });
    return { store, ok: false, reviews: [], reason };
  }

  // ---------------------------------------------------------------------------------------------- Google Play

  async function readPlay() {
    let access;
    try {
      access = await googleAccess();
      if (!access || !access.token) throw new Error('no token');
    } catch (e) {
      return skip('play', 'no Google credentials here (this only works on Cloud Functions)', errorInfo(e));
    }
    const who = access.email || "the functions' runtime service account";
    const out = [];
    let page = '';
    for (let p = 0; p < C.play.maxPages; p++) {
      const url = `${C.play.apiBase}/applications/${encodeURIComponent(C.play.packageName)}/reviews?maxResults=${C.play.pageSize}`
        + (page ? `&token=${encodeURIComponent(page)}` : '');
      let res;
      try {
        res = await get(url, { Authorization: `Bearer ${access.token}`, Accept: 'application/json' });
      } catch (e) {
        if (!out.length) return skip('play', 'the Play Developer API could not be reached', errorInfo(e));
        break;
      }
      if (res.status === 403) {
        const body = await bodyText(res);
        const off = /SERVICE_DISABLED|has not been used|is disabled|accessNotConfigured/i.test(body);
        return skip('play', off
          ? 'the Google Play Android Developer API is not enabled in Google Cloud project recipe-14bb2. Enable it, then '
            + `the next run reads the reviews (${SETUP}).`
          : `the Play Developer API answered 403: ${who} is not invited in Play Console yet. Play Console > Users and `
            + 'permissions > Invite new users: that address, app access to Coquina, with "View app information (read-only)" '
            + `and "Reply to reviews" (${SETUP}).`, { status: 403, serviceAccount: access.email || null });
      }
      if (!res.ok) {
        if (!out.length) {
          return skip('play', `the Play Developer API answered HTTP ${res.status}${res.status === 404
            ? ` (no app ${C.play.packageName} for this account)` : ''}`, { status: res.status });
        }
        break;
      }
      const body = await res.json().catch(() => ({}));
      for (const r of Array.isArray(body.reviews) ? body.reviews : []) {
        const x = lib.fromPlay(r, C);
        if (x) out.push(x);
      }
      page = body.tokenPagination && body.tokenPagination.nextPageToken;
      if (!page) break;
    }
    return { store: 'play', ok: true, reviews: out };
  }

  // ------------------------------------------------------------------------------------------------ App Store

  async function readAppStore(now) {
    const names = Object.values(C.secretNames).join(', ');
    if (!C.appStoreSecretsSet) {
      return skip('appstore', `the App Store Connect key is not set up yet: set the secrets ${names} with firebase `
        + 'functions:secrets:set, then set STORE_REVIEW_DIGEST.appStoreSecretsSet to true (storeReviewDigestConfig.js) and '
        + `deploy (${SETUP}).`);
    }
    let creds = null;
    try { creds = ascCreds(); } catch { creds = null; }
    const missing = Object.entries(C.secretNames).filter(([k]) => !(creds && String(creds[k] || '').trim())).map(([, n]) => n);
    if (missing.length) {
      return skip('appstore', `the secret${missing.length > 1 ? 's' : ''} ${missing.join(', ')} ${missing.length > 1 ? 'are' : 'is'} `
        + `missing or empty. Set ${missing.length > 1 ? 'them' : 'it'} with firebase functions:secrets:set and deploy (${SETUP}).`);
    }
    let token;
    try {
      token = lib.ascToken({ keyId: String(creds.keyId).trim(), issuerId: String(creds.issuerId).trim(), privateKey: creds.privateKey },
        now, C.appStore.tokenSeconds);
    } catch (e) {
      return skip('appstore', `${e instanceof lib.AscKeyError ? e.message : 'the App Store token could not be made'}: store the `
        + `downloaded AuthKey_XXXX.p8 with firebase functions:secrets:set ASC_PRIVATE_KEY --data-file <the .p8 file> (${SETUP}).`);
    }
    const out = [];
    let url = `${C.appStore.apiBase}/apps/${encodeURIComponent(C.appStore.appId)}/customerReviews?sort=-createdDate`
      + `&include=response&limit=${C.appStore.pageSize}`;
    for (let p = 0; p < C.appStore.maxPages && url; p++) {
      let res;
      try {
        res = await get(url, { Authorization: `Bearer ${token}`, Accept: 'application/json' });
      } catch (e) {
        if (!out.length) return skip('appstore', 'the App Store Connect API could not be reached', errorInfo(e));
        break;
      }
      if (res.status === 401) {
        return skip('appstore', 'App Store Connect refused the key (401): check that ASC_KEY_ID and ASC_ISSUER_ID belong to '
          + `the stored .p8 key and that the key is not revoked (${SETUP}).`, { status: 401 });
      }
      if (res.status === 403) {
        return skip('appstore', 'App Store Connect answered 403: the key\'s role cannot read reviews. Make a Team key with the '
          + `"Customer Support" role (${SETUP}).`, { status: 403 });
      }
      if (!res.ok) {
        if (!out.length) return skip('appstore', `the App Store Connect API answered HTTP ${res.status}`, { status: res.status });
        break;
      }
      const body = await res.json().catch(() => ({}));
      out.push(...lib.fromAppStorePage(body, C));
      const next = body.links && body.links.next;
      // Only ever follow Apple's own next page.
      url = typeof next === 'string' && next.startsWith(`${C.appStore.apiBase}/`) ? next : null;
    }
    return { store: 'appstore', ok: true, reviews: out };
  }

  // ------------------------------------------------------------------------------------------------ drafting

  /** Why nothing can be drafted this run (config/ai off, no model, the month's ceiling), or null. */
  async function draftGate(now) {
    const settings = await aiConfig.aiSettings(db);
    if (settings.off) return 'advanced features are paused (config/ai off), so no replies were drafted';
    if (!realModel()) return 'no model here (emulator or script), so no replies were drafted';
    const g = await counters.total(db, db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)));
    if ((Number(g.spentMicros) || 0) >= quota.spendCapMicros()) return 'the month\'s AI spend ceiling is reached, so no replies were drafted';
    return null;
  }

  /** Drafts for [list] (in order), within the caps. Answers {spent: {micros, usages, units}, notes}. Sets it.category / draftReply / draftNote. */
  async function draftAll(list, now) {
    const spent = { micros: 0, usages: [], units: 0 };
    const notes = [];
    if (!list.length) return { spent, notes };
    const gate = await draftGate(now);
    if (gate) {
      list.forEach((it) => { it.draftNote = gate; });
      notes.push(`${gate[0].toUpperCase()}${gate.slice(1)}.`);
      log.warn(`store review digest: ${gate}`, { reviews: list.length });
      return { spent, notes };
    }
    const capMicros = Math.round(C.maxDollarsPerRun * 1e6);
    let estimate = 0;
    let made = 0;
    let capped = 0;
    for (const it of list) {
      const params = lib.draftParams(it, C);
      const cost = lib.estimateMicros(params);
      if (made >= C.maxDraftsPerRun || estimate + cost > capMicros) {
        it.draftNote = made >= C.maxDraftsPerRun ? `over this run's cap of ${C.maxDraftsPerRun} drafts`
          : `over this run's cost cap ($${C.maxDollarsPerRun})`;
        capped += 1;
        continue;
      }
      estimate += cost;
      made += 1;
      let resp;
      try {
        resp = await anthropic().messages.create(params);
      } catch (e) {
        it.draftNote = 'the model call failed';
        log.warn('store review digest: a draft failed', { review: it.id, ...errorInfo(e) });
        continue;
      }
      const r = lib.readResponse(resp);
      if (r.usage) {
        spent.micros += quota.costMicros(r.usage, r.model || C.model);
        spent.usages.push(r.usage);
        spent.units += 1;
      }
      if (!r.ok) {
        it.draftNote = `the model gave no usable answer (${r.why})`;
        continue;
      }
      try {
        const a = lib.checkDraftAnswer(r.parsed, C);
        it.category = a.category;
        it.draftReply = a.draft || null;
        if (!a.draft) it.draftNote = 'sorted as abuse or spam: no reply';
      } catch (e) {
        if (!(e instanceof lib.DraftError)) throw e;
        it.draftNote = `the draft was refused by the checks (${e.message})`;
      }
    }
    if (capped) notes.push(`${capped} review${capped === 1 ? ' was' : 's were'} not drafted: over this run's caps. Draft those by hand.`);
    return { spent, notes };
  }

  /** Books what the drafts cost, as every model call is booked (month counter + cost ledger). Never throws. */
  async function book(spent, now) {
    if (!(spent.micros > 0)) return;
    await Promise.all([
      counters.add(db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)), { spentMicros: FieldValue.increment(spent.micros) })
        .catch((e) => console.error('store review digest spend not counted', spent.micros, e && e.code)),
      costLog.recordCost(db, FieldValue, { uid: null, kind: C.ledgerKind, source: C.ledgerSource, micros: spent.micros,
        usages: spent.usages, units: spent.units, now }),
    ]);
  }

  // ------------------------------------------------------------------------------------------------- the run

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

  /** One run. Answers {step, ...} for the logs and the tests: 'busy' | 'none' | 'digest'. */
  async function run(now = now0()) {
    const s = await lease(now);
    if (!s) return { step: 'busy' };
    try {
      return await runLeased(now, s);
    } finally {
      await stateRef().set({ leaseUntil: null }, { merge: true }).catch(() => {});
    }
  }

  /**
   * The first run for a store (no seeded mark for it yet): [fresh] splits into the reviews to draft and email (written
   * or edited in the last firstRunDays days) and the backlog, which is recorded as seen and never drafted or emailed.
   * Answers {firstRun: Set of stores, backlog, recent}.
   */
  function splitFirstRun(fresh, sources, state, now) {
    const seeded = (state && state.seeded) || {};
    const firstRun = new Set(sources.filter((src) => src.ok && !seeded[src.store]).map((src) => src.store));
    const since = now.getTime() - (Number(C.firstRunDays) || 7) * 24 * 3600 * 1000;
    const backlog = [];
    const recent = [];
    for (const it of fresh) {
      const at = Date.parse(it.createdAt || '');
      if (firstRun.has(it.store) && !(Number.isFinite(at) && at >= since)) backlog.push(it);
      else recent.push(it);
    }
    return { firstRun, backlog, recent };
  }

  async function runLeased(now, state = {}) {
    const sources = await Promise.all([readPlay().catch((e) => skip('play', 'reading failed', errorInfo(e))),
      readAppStore(now).catch((e) => skip('appstore', 'reading failed', errorInfo(e)))]);
    const seen = new Map();
    for (const src of sources) for (const r of src.reviews) seen.set(lib.docId(r.store, r.reviewId), r);
    const ids = [...seen.keys()];
    const before = new Map();
    for (let i = 0; i < ids.length; i += READ_CHUNK) {
      const refs = ids.slice(i, i + READ_CHUNK).map((id) => reviews().doc(id));
      const snaps = await db.getAll(...refs);
      snaps.forEach((x) => { if (x.exists) before.set(x.id, x.data()); });
    }

    const found = [];
    const replyOnly = [];
    for (const [id, r] of seen) {
      const hash = lib.contentHash(r);
      const old = before.get(id);
      if (!old || old.contentHash !== hash) {
        found.push({ ...r, id, hash, edited: Boolean(old), category: null, draftReply: null, draftNote: null,
          flags: lib.flagsOf(`${r.title || ''}\n${r.text || ''}`) });
      } else if (Boolean(old.hasReply) !== r.hasReply || (old.replyText || null) !== (r.replyText || null)) {
        replyOnly.push({ id, hasReply: r.hasReply, replyText: r.replyText || null });
      }
    }
    const { firstRun, backlog, recent: fresh } = splitFirstRun(found, sources, state, now);
    const storesLine = Object.fromEntries(sources.map((src) => [src.store, src.ok ? `${src.reviews.length} read` : 'skipped']));
    const runFields = { play: storesLine.play, appstore: storesLine.appstore, fresh: fresh.length,
      ...(backlog.length ? { backlog: backlog.length } : {}) };

    await commitChunks(replyOnly.map((x) => (b) => b.set(reviews().doc(x.id), { hasReply: x.hasReply, replyText: x.replyText,
      lastSeenAt: now }, { merge: true })));
    // The first run's older reviews: seen, so tomorrow does not find them new; never drafted, never in a digest.
    const backlogNote = `there before the first run (older than ${Number(C.firstRunDays) || 7} days): recorded, not drafted`;
    await commitChunks(backlog.map((it) => (b) => b.set(reviews().doc(it.id), {
      store: it.store, reviewId: it.reviewId, rating: it.rating, title: it.title, text: it.text, author: it.author,
      territory: it.territory, language: it.language, appVersion: it.appVersion,
      createdAt: it.createdAt ? new Date(it.createdAt) : null, hasReply: it.hasReply, replyText: it.replyText || null,
      link: it.link, contentHash: it.hash, category: null, draftReply: null, draftNote: backlogNote,
      flags: it.flags, lastSeenAt: now, digestId: null, firstSeenAt: now, backlog: true,
    }, { merge: true })));
    const seeded = firstRun.size ? { seeded: Object.fromEntries([...firstRun].map((st) => [st, now])) } : {};
    const firstRunNotes = [...firstRun].map((st) => [st, backlog.filter((it) => it.store === st).length]).filter(([, n]) => n > 0)
      .map(([st, n]) => `First run for ${lib.STORES[st]}: ${n} older review${n === 1 ? '' : 's'} recorded as seen, not drafted or listed.`);
    if (firstRun.size) log.info('store review digest: first run for a store; older reviews recorded without drafting', { stores: [...firstRun], backlog: backlog.length });
    if (!fresh.length) {
      log.info('store review digest: no new or edited reviews; nothing sent', runFields);
      await stateRef().set({ lastRunAt: now, ...seeded }, { merge: true });
      return { step: 'none', ...runFields };
    }

    // Newest first, so the caps leave the oldest undrafted.
    fresh.sort((a, b) => String(b.createdAt || '').localeCompare(String(a.createdAt || '')));
    const { spent, notes } = await draftAll(fresh.filter((it) => !it.hasReply), now);
    await book(spent, now);
    for (const src of sources) if (!src.ok) notes.push(`${lib.STORES[src.store]} skipped: ${src.reason}`);
    notes.push(...firstRunNotes);

    const stamp = lib.zonedStamp(now, C.timeZone);
    const digestId = `${stamp.day}T${stamp.time.replace(':', '')}`;
    const digest = lib.buildDigest({ id: digestId, now, notes, model: spent.units ? C.model : null, cost: spent.micros,
      stores: storesLine, items: fresh.map((it) => { const rest = { ...it }; delete rest.hash; return rest; }) });
    await commitChunks(fresh.map((it) => (b) => b.set(reviews().doc(it.id), {
      store: it.store, reviewId: it.reviewId, rating: it.rating, title: it.title, text: it.text, author: it.author,
      territory: it.territory, language: it.language, appVersion: it.appVersion,
      createdAt: it.createdAt ? new Date(it.createdAt) : null, hasReply: it.hasReply, replyText: it.replyText || null,
      link: it.link, contentHash: it.hash, category: it.category, draftReply: it.draftReply, draftNote: it.draftNote,
      flags: it.flags, lastSeenAt: now, digestId,
      ...(it.edited ? { editedAt: now } : { firstSeenAt: now }),
    }, { merge: true })));
    await db.collection(C.digests).doc(digestId).set({ ...digest, createdAt: FieldValue.serverTimestamp() });
    await stateRef().set({ lastRunAt: now, lastDigest: digestId, ...seeded }, { merge: true });
    // Old digests go (the reviews themselves stay in storeReviews/*, which the dedup needs).
    const cutoff = new Date(now.getTime() - C.keepDays * 24 * 3600 * 1000).toISOString().slice(0, 10);
    const old = await db.collection(C.digests).where('day', '<', cutoff).limit(100).get();
    await commitChunks(old.docs.map((x) => (b) => b.delete(x.ref)));
    log.line(lib.alertEntry(digest));
    return { step: 'digest', id: digestId, counts: digest.counts, ...runFields };
  }

  return { run, readPlay, readAppStore };
}

// ------------------------------------------------------------------------------------------- the deployed function

/**
 * The onSchedule options. A dedicated identity (serviceAccount) only when one is configured: unset keeps the functions'
 * default runtime account, so a deploy never depends on an account that does not exist yet.
 */
function scheduleOptions(C = STORE_REVIEW_DIGEST, region = require('./config').REGION, secrets = null) {
  const identity = String(C.serviceAccount || '').trim();
  return { schedule: C.schedule, timeZone: C.timeZone, region, timeoutSeconds: 300, memory: '256MiB', retryCount: 0,
    ...(identity ? { serviceAccount: identity } : {}), ...(secrets ? { secrets: Object.values(secrets) } : {}) };
}

/** Built only when Cloud Functions loads this file (tests use makeStoreReviewDigest). */
function deployed() {
  const { onSchedule } = require('firebase-functions/v2/scheduler');
  const { getFirestore, FieldValue } = require('firebase-admin/firestore');
  const { REGION } = require('./config');
  const C = STORE_REVIEW_DIGEST;
  // The App Store secrets are bound only once Todd has set them (appStoreSecretsSet): binding a secret that does not
  // exist yet fails every deploy. Never in the emulator (it has no such secrets).
  let secrets = null;
  if (C.appStoreSecretsSet && process.env.FUNCTIONS_EMULATOR !== 'true') {
    const { defineSecret } = require('firebase-functions/params');
    secrets = Object.fromEntries(Object.entries(C.secretNames).map(([k, name]) => [k, defineSecret(name)]));
  }
  const ascCreds = () => {
    if (!secrets) return null;
    const read = (s) => {
      try { return s.value() || ''; } catch { return ''; }
    };
    return { keyId: read(secrets.keyId), issuerId: read(secrets.issuerId), privateKey: read(secrets.privateKey) };
  };
  let job = null;
  const get = () => (job ??= makeStoreReviewDigest({ db: getFirestore(), FieldValue, ascCreds,
    clientFactory: () => require('./lib/model').defaultClientFactory() }));
  const storeReviewDigest = onSchedule(scheduleOptions(C, REGION, secrets), async () => {
    try {
      const r = await get().run();
      console.log(JSON.stringify({ message: 'store review digest run', step: r.step, play: r.play || null,
        appstore: r.appstore || null, fresh: r.fresh ?? null }));
    } catch (e) {
      // Logged, never rethrown: a failed run waits for tomorrow and touches nothing else.
      console.error(JSON.stringify({ severity: 'ERROR', message: 'store review digest run failed', ...errorInfo(e) }));
    }
  });
  return { storeReviewDigest };
}

module.exports = { makeStoreReviewDigest, deployed, defaultGoogleAccess, scheduleOptions };
