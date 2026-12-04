// The daily store-review digest (Todd 2026-12-04): the scheduled job (storeReviewDigest) around lib/storeReviews.js,
// which has the design and the safety rules. Its own file, so the busy index.js only gains one line.
//
//   storeReviewDigest   every day at 07:13 America/Chicago. Reads Google Play and App Store reviews, keeps each in
//                       storeReviews/{store}_{reviewId} (server only), drafts a reply for each NEW or EDITED review
//                       without a developer reply (Haiku, at most STORE_REVIEW_DIGEST.maxDraftsPerRun a run), stores one
//                       digest under ops/storeReviewDigest/digests, posts a draft AUTOMATICALLY only when the Firestore
//                       switch config/reviewAutoReply is on, the review is not escalated and the draft passes every
//                       check (at most 25 a day; everything else waits for Todd on the morning brief page,
//                       /admin/brief, reviewAdmin.js), and logs the `coquina.morning.brief` line the alert policy
//                       emails, every day (lib/morningBrief.js). Manual run: Cloud Scheduler > Force run (project
//                       owners only; firebase/README.md).
//                       The first run for a store records its older reviews as seen without drafting, posting or
//                       listing them (only the last STORE_REVIEW_DIGEST.firstRunDays days are handled on that run).
//                       Runs as STORE_REVIEW_DIGEST.serviceAccount when set (a dedicated account, so only this job holds
//                       the Play Console access), else as the functions' default runtime account.
//
// Before Todd's one-time setup it deploys and runs safely: Play answering 403 (the API is off or the service account is
// not invited in Play Console) or missing App Store secrets only skip that store, with a warning that says what to do.
// The job never throws out of the scheduler handler, so one bad run cannot affect any other function or the deploy.
//
// Cost: Cloud Scheduler $0.10 a month beyond the free three jobs; one short invocation a day; Haiku drafts at about
// $0.001 each, booked on the same month counter (usage/_global_YYYY-MM spentMicros, so the monthly ceiling covers it)
// and cost ledger (aiCosts, kind storereviews) as every other model call.
'use strict';

const { STORE_REVIEW_DIGEST } = require('./storeReviewDigestConfig');
const lib = require('./lib/storeReviews');
const brief = require('./lib/morningBrief');
const { FEEDBACK_DIGEST } = require('./feedbackDigestConfig');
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
  // What this run may post with: the Play token and the App Store token it read with (null = that store was skipped).
  const posting = { play: null, appstore: null };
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
    posting.play = null;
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
    posting.play = access.token;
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
    posting.appstore = token;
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

  /**
   * One model call for one review's draft; adds what it cost to [spent]. Answers {ok: true, category, confidence, topics,
   * draft ('' for abuse or spam)} or {ok: false, why}. Throws only on a programming error.
   */
  async function askDraft(it, params, spent) {
    let resp;
    try {
      resp = await anthropic().messages.create(params);
    } catch (e) {
      log.warn('store review digest: a draft failed', { review: it.id, ...errorInfo(e) });
      return { ok: false, why: 'the model call failed' };
    }
    const r = lib.readResponse(resp);
    if (r.usage) {
      spent.micros += quota.costMicros(r.usage, r.model || C.model);
      spent.usages.push(r.usage);
      spent.units += 1;
    }
    if (!r.ok) return { ok: false, why: `the model gave no usable answer (${r.why})` };
    try {
      return { ok: true, ...lib.checkDraftAnswer(r.parsed, C) };
    } catch (e) {
      if (!(e instanceof lib.DraftError)) throw e;
      return { ok: false, why: `the draft was refused by the checks (${e.message})` };
    }
  }

  /**
   * A new draft for one stored review, asked from the morning brief page (reviewAdmin.js): the same model, prompt,
   * checks and gate (config/ai off, no model here, the month's AI spend ceiling) as the daily run, and booked on the
   * same month counter and cost ledger. Answers {ok: true, draft, category, confidence, topics} or {ok: false, why}.
   */
  async function redraft(it, now = now0()) {
    const gate = await draftGate(now);
    if (gate) return { ok: false, why: gate };
    const spent = { micros: 0, usages: [], units: 0 };
    const a = await askDraft(it, lib.draftParams(it, C), spent);
    await book(spent, now);
    if (!a.ok) return a;
    if (!a.draft) return { ok: false, why: 'sorted as abuse or spam: no reply' };
    return a;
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
      const a = await askDraft(it, params, spent);
      if (!a.ok) {
        it.draftNote = a.why;
        continue;
      }
      it.category = a.category;
      it.confidence = a.confidence;
      it.topics = a.topics;
      it.answer = { category: a.category, confidence: a.confidence, topics: a.topics };
      it.draftReply = a.draft || null;
      if (!a.draft) it.draftNote = 'sorted as abuse or spam: no reply';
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

  // ------------------------------------------------------------------------------------------- automatic replies

  /** The switch: Firestore config/reviewAutoReply {enabled: true}. Missing, unreadable or anything else = off. */
  async function autoReplyOn() {
    try {
      const snap = await db.doc(C.autoReply.switchDoc).get();
      return snap.exists && snap.get('enabled') === true;
    } catch {
      return false;
    }
  }

  /**
   * Posts one reply to its store with [tokens] (this run's, by default). Answers {ok, why?}. Never throws. The only code
   * that posts a reply: the automatic replies below and the morning brief page's Post (postOne) both come here.
   */
  async function postReply(it, text, tokens = posting) {
    try {
      let res;
      if (it.store === 'play') {
        if (!tokens.play) return { ok: false, why: 'Google Play was not read this run' };
        res = await http(`${C.play.apiBase}/applications/${encodeURIComponent(C.play.packageName)}/reviews/`
          + `${encodeURIComponent(it.reviewId)}:reply`, { method: 'POST', signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
          headers: { Authorization: `Bearer ${tokens.play}`, 'Content-Type': 'application/json', Accept: 'application/json' },
          body: JSON.stringify({ replyText: text }) });
      } else {
        if (!tokens.appstore) return { ok: false, why: 'the App Store was not read this run' };
        res = await http(`${C.appStore.apiBase}/customerReviewResponses`, { method: 'POST', signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
          headers: { Authorization: `Bearer ${tokens.appstore}`, 'Content-Type': 'application/json', Accept: 'application/json' },
          body: JSON.stringify({ data: { type: 'customerReviewResponses', attributes: { responseBody: text },
            relationships: { review: { data: { type: 'customerReviews', id: it.reviewId } } } } }) });
      }
      if (res.ok) return { ok: true };
      return { ok: false, why: `HTTP ${res.status}${res.status === 403 ? ': the account may not reply to reviews' : ''}` };
    } catch (e) {
      return { ok: false, why: (e && (e.name || e.code)) || 'network error' };
    }
  }

  /**
   * Posts one reply outside a run (the morning brief page's Post): gets this store's own credentials as a run does (the
   * function's Google token for Play, an ES256 token from the three secrets for the App Store) and posts through
   * postReply. The caller has already checked the text (validateReply). Answers {ok, why?}. Never throws.
   */
  async function postOne(it, text, now = now0()) {
    const tokens = { play: null, appstore: null };
    if (it.store === 'play') {
      try {
        const access = await googleAccess();
        if (!access || !access.token) throw new Error('no token');
        tokens.play = access.token;
      } catch {
        return { ok: false, why: 'no Google credentials here (this only works on Cloud Functions)' };
      }
    } else if (it.store === 'appstore') {
      if (!C.appStoreSecretsSet) return { ok: false, why: 'the App Store Connect key is not set up yet' };
      let creds = null;
      try { creds = ascCreds(); } catch { creds = null; }
      if (!creds || !Object.keys(C.secretNames).every((k) => String(creds[k] || '').trim())) {
        return { ok: false, why: 'the App Store secrets are missing' };
      }
      try {
        tokens.appstore = lib.ascToken({ keyId: String(creds.keyId).trim(), issuerId: String(creds.issuerId).trim(),
          privateKey: creds.privateKey }, now, C.appStore.tokenSeconds);
      } catch {
        return { ok: false, why: 'the App Store token could not be made' };
      }
    } else {
      return { ok: false, why: 'unknown store' };
    }
    return postReply(it, text, tokens);
  }

  /** Is a run working right now (its lease is held)? The page waits rather than post beside it. */
  async function running(now = now0()) {
    const st = (await stateRef().get()).data() || {};
    const until = millis(st.leaseUntil);
    return until != null && until > now.getTime();
  }

  /**
   * Every new or edited review without a developer reply gets its escalation reasons; a draft is posted only when the
   * switch is on, nothing escalates it, it passes validateReply and today's cap has room. Sets it.escalations and
   * it.autoReply {status: 'posted' | 'waiting' | 'failed' | 'escalated' | 'none', why?, at?, problems?}.
   */
  async function autoReplyAll(list, now) {
    const on = await autoReplyOn();
    const { day } = lib.zonedStamp(now, C.timeZone);
    const st = (await stateRef().get()).data() || {};
    let count = st.autoReply && st.autoReply.day === day ? Number(st.autoReply.count) || 0 : 0;
    let posted = 0;
    for (const it of list) {
      it.escalations = lib.escalationReasons(it, it.answer || null);
      if (it.escalations.length) {
        it.autoReply = { status: 'escalated', why: it.escalations.join(', ') };
        continue;
      }
      if (!it.draftReply) {
        it.autoReply = { status: 'none', why: it.draftNote || 'no draft' };
        continue;
      }
      const problems = lib.validateReply(it.draftReply, it, C);
      if (problems.length) {
        it.autoReply = { status: 'waiting', why: `held by the checks: ${problems.join(', ')}`, problems };
        continue;
      }
      if (!on) {
        it.autoReply = { status: 'waiting', why: 'automatic replies are off' };
        continue;
      }
      if (count >= C.autoReply.maxPerDay) {
        it.autoReply = { status: 'waiting', why: `today's ${C.autoReply.maxPerDay} automatic replies are used` };
        continue;
      }
      const r = await postReply(it, it.draftReply);
      if (r.ok) {
        count += 1;
        posted += 1;
        it.autoReply = { status: 'posted', at: now.toISOString() };
        it.hasReply = true;
        it.replyText = it.draftReply;
        log.info('store review digest: reply posted automatically', { review: it.id, store: it.store });
      } else {
        it.autoReply = { status: 'failed', why: r.why };
        log.warn('store review digest: posting a reply failed', { review: it.id, store: it.store, why: r.why });
      }
    }
    if (posted) await stateRef().set({ autoReply: { day, count } }, { merge: true });
    return { on, posted };
  }

  // ------------------------------------------------------------------------------------------- the morning brief

  /** Gathers the brief's inputs (each read on its own; one failing leaves its line saying so) and logs the line. */
  async function sendBrief({ now, items, sources, notes, autoOn }) {
    const since = new Date(now.getTime() - 24 * 3600 * 1000);
    const [posted, feedback, spend] = await Promise.all([
      reviews().where('autoRepliedAt', '>=', since).limit(60).get()
        .then((q) => q.docs.map((x) => x.data())).catch(() => []),
      db.collection(FEEDBACK_DIGEST.digests).orderBy('day', 'desc').limit(1).get()
        .then((q) => (q.empty ? null : q.docs[0].data())).catch(() => null),
      counters.total(db, db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)))
        .then((g) => ({ micros: Number(g.spentMicros) || 0, capMicros: quota.spendCapMicros() })).catch(() => null),
    ]);
    // The subject's "N need you" is what the page shows (every open review, not only this run's).
    const page = await gather(now).catch(() => null);
    const b = brief.buildBrief({ now, items, posted, sources, feedback, feedbackUrl: FEEDBACK_DIGEST.pageUrl, spend,
      autoReplyOn: autoOn, notes, needCount: page ? page.needsYou.count : null, C });
    log.line(brief.briefEntry(b, C));
    return b;
  }

  /**
   * The morning brief page's payload (lib/morningBrief.js briefPayload): every review of the digests of the last
   * C.admin.openDays days as it is stored NOW (so a reply posted or skipped since shows), the automatic replies of the
   * last 24 hours, the newest feedback digest, the month's AI spend and the switch. Reads only.
   */
  async function gather(now = now0()) {
    const A = C.admin;
    const since = new Date(now.getTime() - 24 * 3600 * 1000);
    const cutoff = lib.zonedStamp(new Date(now.getTime() - A.openDays * 24 * 3600 * 1000), C.timeZone).day;
    const [digests, autoPosted, feedback, spend, autoOn, state] = await Promise.all([
      db.collection(C.digests).where('day', '>=', cutoff).limit(A.maxDigests).get().then((q) => q.docs.map((x) => x.data())),
      reviews().where('autoRepliedAt', '>=', since).limit(60).get()
        .then((q) => q.docs.map((x) => ({ id: x.id, ...x.data() }))).catch(() => []),
      db.collection(FEEDBACK_DIGEST.digests).orderBy('day', 'desc').limit(1).get()
        .then((q) => (q.empty ? null : q.docs[0].data())).catch(() => null),
      counters.total(db, db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)))
        .then((g) => ({ micros: Number(g.spentMicros) || 0, capMicros: quota.spendCapMicros() })).catch(() => null),
      autoReplyOn(),
      stateRef().get().then((x) => x.data() || {}),
    ]);
    const ids = [...new Set(digests.sort((a, b) => String(b.id || '').localeCompare(String(a.id || '')))
      .flatMap((d) => [...(d.play || []), ...(d.appstore || [])].map((it) => it && it.id).filter((id) => typeof id === 'string' && id)))];
    const list = [];
    for (let i = 0; i < ids.length; i += READ_CHUNK) {
      const snaps = await db.getAll(...ids.slice(i, i + READ_CHUNK).map((id) => reviews().doc(id)));
      snaps.forEach((x) => { if (x.exists) list.push({ id: x.id, ...x.data() }); });
    }
    return brief.briefPayload({ now, reviews: list, autoPosted, feedback, feedbackUrl: FEEDBACK_DIGEST.pageUrl, spend,
      autoReplyOn: autoOn, state, C });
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
      log.info('store review digest: no new or edited reviews', runFields);
      await stateRef().set({ lastRunAt: now, ...seeded }, { merge: true });
      const b = await sendBrief({ now, items: [], sources, notes: firstRunNotes, autoOn: await autoReplyOn() });
      return { step: 'none', brief: b.headline, ...runFields };
    }

    // Newest first, so the caps leave the oldest undrafted.
    fresh.sort((a, b) => String(b.createdAt || '').localeCompare(String(a.createdAt || '')));
    const { spent, notes } = await draftAll(fresh.filter((it) => !it.hasReply), now);
    await book(spent, now);
    const auto = await autoReplyAll(fresh.filter((it) => !it.hasReply), now);
    for (const src of sources) if (!src.ok) notes.push(`${lib.STORES[src.store]} skipped: ${src.reason}`);
    notes.push(...firstRunNotes);

    const stamp = lib.zonedStamp(now, C.timeZone);
    const digestId = `${stamp.day}T${stamp.time.replace(':', '')}`;
    const digest = lib.buildDigest({ id: digestId, now, notes, model: spent.units ? C.model : null, cost: spent.micros,
      stores: storesLine, items: fresh.map((it) => { const rest = { ...it }; delete rest.hash; delete rest.answer; return rest; }) });
    await commitChunks(fresh.map((it) => (b) => b.set(reviews().doc(it.id), {
      store: it.store, reviewId: it.reviewId, rating: it.rating, title: it.title, text: it.text, author: it.author,
      territory: it.territory, language: it.language, appVersion: it.appVersion,
      createdAt: it.createdAt ? new Date(it.createdAt) : null, hasReply: it.hasReply, replyText: it.replyText || null,
      link: it.link, contentHash: it.hash, category: it.category, draftReply: it.draftReply, draftNote: it.draftNote,
      confidence: it.confidence || null, topics: it.topics || [], escalations: it.escalations || [], autoReply: it.autoReply || null,
      ...(it.autoReply && it.autoReply.status === 'posted' ? { autoRepliedAt: now } : {}),
      flags: it.flags, lastSeenAt: now, digestId,
      ...(it.edited ? { editedAt: now } : { firstSeenAt: now }),
    }, { merge: true })));
    await db.collection(C.digests).doc(digestId).set({ ...digest, createdAt: FieldValue.serverTimestamp() });
    await stateRef().set({ lastRunAt: now, lastDigest: digestId, ...seeded }, { merge: true });
    // Old digests go (the reviews themselves stay in storeReviews/*, which the dedup needs).
    const cutoff = new Date(now.getTime() - C.keepDays * 24 * 3600 * 1000).toISOString().slice(0, 10);
    const old = await db.collection(C.digests).where('day', '<', cutoff).limit(100).get();
    await commitChunks(old.docs.map((x) => (b) => b.delete(x.ref)));
    const b = await sendBrief({ now, items: fresh, sources, notes, autoOn: auto.on });
    return { step: 'digest', id: digestId, counts: digest.counts, posted: auto.posted, brief: b.headline, ...runFields };
  }

  return { run, readPlay, readAppStore, gather, postOne, redraft, running };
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

/**
 * What the deployed job (and the morning brief page's callables, reviewAdmin.js) run with: the App Store secrets, bound
 * only once Todd has set them (appStoreSecretsSet: binding a secret that does not exist yet fails every deploy; never in
 * the emulator, which has no such secrets), and a lazily made job on the Admin SDK. Answers {secrets, get}.
 */
function live(C = STORE_REVIEW_DIGEST) {
  const { getFirestore, FieldValue } = require('firebase-admin/firestore');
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
  return { secrets, get };
}

/** Built only when Cloud Functions loads this file (tests use makeStoreReviewDigest). */
function deployed() {
  const { onSchedule } = require('firebase-functions/v2/scheduler');
  const { REGION } = require('./config');
  const C = STORE_REVIEW_DIGEST;
  const { secrets, get } = live(C);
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

module.exports = { makeStoreReviewDigest, deployed, live, defaultGoogleAccess, scheduleOptions };
