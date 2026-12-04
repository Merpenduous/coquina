// The morning brief page's callables (reviewAdmin.js) against the real daily job (storeReviewDigest.js) on a small
// in-memory Firestore, a FAKE HTTP client for both stores and a FAKE Anthropic client. Nothing here calls a store, Google
// or the real model. The owner is a fake address passed in (adminEmails), never a real one.
'use strict';

const { describe, it, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');

const aiConfig = require('../lib/aiConfig');
const quota = require('../lib/quota');
const { STORE_REVIEW_DIGEST } = require('../storeReviewDigestConfig');
const { makeStoreReviewDigest } = require('../storeReviewDigest');
const { makeReviewAdmin, cleanReplyText } = require('../reviewAdmin');

const C0 = { ...STORE_REVIEW_DIGEST, appStoreSecretsSet: true };
const SIG = C0.signature;
const OWNER = { uid: 'owner-uid', token: { email: 'owner@example.test', email_verified: true } };
const STRANGER = { uid: 'stranger-uid', token: { email: 'someone@example.test', email_verified: true } };

// ------------------------------------------------------------------------------------------------ fake Firestore

const OP = Symbol('op');
const FieldValue = { increment: (n) => ({ [OP]: 'inc', n }), serverTimestamp: () => ({ [OP]: 'ts' }) };

function merge(target, src) {
  const out = { ...(target || {}) };
  for (const [k, v] of Object.entries(src)) {
    if (v && v[OP] === 'inc') out[k] = (Number(out[k]) || 0) + v.n;
    else if (v && v[OP] === 'ts') out[k] = new Date();
    else if (v && typeof v === 'object' && !(v instanceof Date) && !Array.isArray(v)) out[k] = merge(out[k], v);
    else out[k] = v;
  }
  return out;
}

class FakeDb {
  constructor() { this.docs = new Map(); this.reads = 0; this.queue = Promise.resolve(); }
  doc(path) { return new Doc(this, path); }
  collection(path) { return new Coll(this, path); }
  async getAll(...refs) { return Promise.all(refs.map((r) => r.get())); }
  batch() {
    const list = [];
    return { set: (r, d, o) => list.push(() => r.set(d, o)), update: (r, d) => list.push(() => r.update(d)),
      delete: (r) => list.push(() => r.delete()), commit: async () => { for (const f of list) await f(); } };
  }
  /** Transactions run one at a time (Firestore's serializable transactions retry on contention to the same effect). */
  runTransaction(fn) {
    const run = this.queue.then(() => fn({ get: (r) => r.get(), set: (r, d, o) => r.set(d, o), update: (r, d) => r.update(d) }));
    this.queue = run.catch(() => {});
    return run;
  }
}
const snapOf = (ref, d) => ({ exists: d !== undefined, id: ref.id, ref, data: () => (d === undefined ? undefined : structuredClone(d)),
  get: (f) => (d === undefined ? undefined : d[f]) });
class Doc {
  constructor(db, path) { this.db = db; this.path = path; this.id = path.split('/').pop(); }
  collection(name) { return new Coll(this.db, `${this.path}/${name}`); }
  async get() { this.db.reads += 1; return snapOf(this, this.db.docs.get(this.path)); }
  async set(data, opts) { this.db.docs.set(this.path, merge(opts && opts.merge ? this.db.docs.get(this.path) : {}, data)); }
  async update(data) { this.db.docs.set(this.path, { ...this.db.docs.get(this.path), ...structuredClone(data) }); }
  async delete() { this.db.docs.delete(this.path); }
}
class Coll {
  constructor(db, path, q = { where: [] }) { this.db = db; this.path = path; this.q = q; }
  doc(id) { return new Doc(this.db, `${this.path}/${id}`); }
  where(f, op, v) { return new Coll(this.db, this.path, { ...this.q, where: [...this.q.where, [f, op, v]] }); }
  orderBy(f, dir = 'asc') { return new Coll(this.db, this.path, { ...this.q, order: [f, dir] }); }
  limit(n) { return new Coll(this.db, this.path, { ...this.q, limit: n }); }
  async get() {
    const depth = this.path.split('/').length + 1;
    let rows = [...this.db.docs.entries()].filter(([k]) => k.startsWith(`${this.path}/`) && k.split('/').length === depth);
    const val = (x) => (x instanceof Date ? x.getTime() : x);
    for (const [f, op, v] of this.q.where) {
      rows = rows.filter(([, d]) => d[f] != null && (op === '<' ? val(d[f]) < val(v) : op === '>=' ? val(d[f]) >= val(v)
        : op === '==' ? val(d[f]) === val(v) : false));
    }
    if (this.q.order) {
      const [f, dir] = this.q.order;
      rows.sort(([, a], [, b]) => (val(a[f]) < val(b[f]) ? -1 : val(a[f]) > val(b[f]) ? 1 : 0) * (dir === 'desc' ? -1 : 1));
    }
    if (this.q.limit) rows = rows.slice(0, this.q.limit);
    const docs = rows.map(([k, d]) => snapOf(new Doc(this.db, k), d));
    return { docs, size: docs.length, empty: docs.length === 0 };
  }
}

// ------------------------------------------------------------------------------------------------ fake stores + model

const T0 = new Date('2026-12-04T13:13:00Z'); // 07:13 in Chicago

function playReview(id, { stars = 5, text = 'Lovely app for our whole family', at = T0 } = {}) {
  return { reviewId: id, authorName: 'Pat Example', comments: [{ userComment: { text, starRating: stars, reviewerLanguage: 'en_US',
    appVersionName: '1.6.1', appVersionCode: 1061, lastModified: { seconds: String(Math.floor(at.getTime() / 1000)), nanos: 0 } } }] };
}
function ascReview(id, { stars = 5, title = 'Nice', body = 'Lovely app for our family', at = T0 } = {}) {
  return { type: 'customerReviews', id, attributes: { rating: stars, title, body, reviewerNickname: 'nick123', createdDate: at.toISOString(),
    territory: 'USA' }, relationships: { response: { data: null } } };
}
const json = (status, body) => ({ status, ok: status >= 200 && status < 300, json: async () => body, text: async () => JSON.stringify(body) });

function fakeHttp(state) {
  const posts = [];
  const fn = async (url, init) => {
    if (init && init.method === 'POST') {
      posts.push({ url, auth: init.headers.Authorization, body: JSON.parse(init.body) });
      if (state.slowPost) await new Promise((r) => setTimeout(r, 20));
      return json(state.postStatus || 200, {});
    }
    if (url.startsWith(C0.play.apiBase)) return json(200, { reviews: state.play });
    if (url.startsWith(C0.appStore.apiBase)) return json(200, { data: state.appstore, included: [], links: {} });
    throw new Error(`unexpected URL ${url}`);
  };
  return { fn, posts };
}

const usage = { input_tokens: 700, output_tokens: 80 };
const answer = (obj) => ({ model: 'claude-haiku-5-5', stop_reason: 'end_turn', usage, content: [{ type: 'text', text: JSON.stringify(obj) }] });
const reviewOf = (params) => /review:\n([\s\S]*)\n<\/untrusted_review>/.exec(params.messages[0].content)[1];
let draftNo = 0;
function drafter(params) {
  const t = reviewOf(params);
  draftNo += 1;
  if (/crash/i.test(t)) {
    return answer({ category: 'bug', confidence: 'high', topics: [], draft: 'Sorry about the crash. Please tap Feedback in the app so we can look into it.' });
  }
  return answer({ category: 'praise', confidence: 'high', topics: [], draft: draftNo % 2 ? 'Thank you for the kind review! Happy cooking.' : 'Thanks so much for the lovely words. Happy cooking!' });
}

class HttpsError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

const P8 = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const CREDS = { keyId: 'KEY123TEST', issuerId: '00000000-1111-2222-3333-444444444444', privateKey: P8.privateKey.export({ type: 'pkcs8', format: 'pem' }) };

function harness({ play = [], appstore = [], real = true } = {}) {
  aiConfig.resetCache();
  const db = new FakeDb();
  const stores = { play, appstore };
  const http = fakeHttp(stores);
  const calls = [];
  const client = { messages: { create: async (p) => { calls.push(p); return drafter(p); } } };
  let clock = T0;
  const lines = [];
  const job = makeStoreReviewDigest({ db, FieldValue, clientFactory: () => client, fetch: http.fn,
    googleAccess: async () => ({ token: 'ya29.test', email: null }), ascCreds: () => CREDS, realModel: () => real,
    now: () => clock, config: C0, log: { info: () => {}, warn: () => {}, line: (e) => lines.push(e) } });
  const logs = [];
  const admin = makeReviewAdmin({ db, digest: job, HttpsError, config: C0, adminEmails: [OWNER.token.email],
    now: () => clock, log: (f) => logs.push(f) });
  const as = (who, data) => ({ auth: who, data });
  const review = (id) => db.docs.get(`${C0.collection}/${id}`);
  return { db, http, stores, calls, job, admin, as, review, lines, logs, setClock: (d) => { clock = d; } };
}

const later = (min) => new Date(T0.getTime() + min * 60000);
const REFUSALS = (h) => [
  ['adminMorningBrief', (r) => h.admin.morningBrief(r)],
  ['adminReviewAction', (r) => h.admin.reviewAction({ ...r, data: { id: 'play_p1', action: 'skip' } })],
  ['adminSetAutoReply', (r) => h.admin.setAutoReply({ ...r, data: { enabled: true } })],
];

// ------------------------------------------------------------------------------------------------ the owner check

describe('morning brief page: only the owner', () => {
  beforeEach(() => { draftNo = 0; });

  it('signed out: unauthenticated, for every callable, and nothing is read or written', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    const before = JSON.stringify([...h.db.docs.entries()]);
    const reads = h.db.reads;
    for (const [name, call] of REFUSALS(h)) {
      for (const req of [{}, { auth: null }, { auth: { token: OWNER.token } }]) {
        await assert.rejects(call(req), (e) => e.code === 'unauthenticated' && e.message === 'Not available.', name);
      }
    }
    assert.equal(h.db.reads, reads, 'no read for a refused caller');
    assert.equal(JSON.stringify([...h.db.docs.entries()]), before, 'no write for a refused caller');
  });

  it('signed in but not the owner (another address, or the owner address unverified): permission-denied, the same words', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    const reads = h.db.reads;
    const unverified = { uid: 'x', token: { email: OWNER.token.email, email_verified: false } };
    const noEmail = { uid: 'y', token: {} };
    for (const who of [STRANGER, unverified, noEmail]) {
      for (const [name, call] of REFUSALS(h)) {
        await assert.rejects(call({ auth: who }), (e) => e.code === 'permission-denied' && e.message === 'Not available.', name);
      }
    }
    assert.equal(h.db.reads, reads);
    assert.equal(h.db.docs.get(C0.autoReply.switchDoc), undefined, 'the switch was not touched');
    assert.equal(h.review('play_p1').admin, undefined);
  });

  it('the owner check is the shared one (feedbackDigest isAdmin), not a new list', () => {
    const src = require('node:fs').readFileSync(require.resolve('../reviewAdmin'), 'utf8');
    assert.match(src, /require\('\.\/lib\/feedbackDigest'\)/);
    assert.match(src, /FEEDBACK_DIGEST\.adminEmails/);
    assert.doesNotMatch(src, /@[a-z0-9-]+\.[a-z]/i, 'no address written in the code');
  });
});

// ------------------------------------------------------------------------------------------------ the payload

describe('morning brief page: adminMorningBrief', () => {
  beforeEach(() => { draftNo = 0; });

  it('answers the whole brief: needs you (each review in full with its draft), replies, stars, feedback, spend, the switch', async () => {
    const h = harness({ play: [playReview('p1'), playReview('p2', { stars: 1, text: 'It crashes on open' })],
      appstore: [ascReview('a1', { stars: 4, body: 'I want a refund, I was charged twice' })] });
    h.db.docs.set('ops/feedbackDigest/digests/2026-12-04', { day: '2026-12-04', headline: 'Feedback digest for Dec 4: 1 urgent bug, 5 items',
      counts: { urgent: 1, items: 5 } });
    await h.job.run();
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.deepEqual(Object.keys(b).sort(), ['autoPostedCount', 'autoReply', 'day', 'feedback', 'generatedAt', 'headline', 'label',
      'lastRunAt', 'limits', 'needsYou', 'ok', 'posted', 'running', 'spend', 'stars'].sort());
    assert.equal(b.ok, true);
    assert.equal(b.day, '2026-12-04');
    // Needs you: 3 reviews (2 escalated, worst first; 1 waiting draft) + the urgent feedback bug = 4.
    assert.equal(b.needsYou.count, 4);
    assert.equal(b.headline, 'Coquina morning brief: 4 need you, 0 auto-replied');
    assert.deepEqual(b.needsYou.reviews.map((r) => [r.id, r.reason]), [['play_p2', 'escalated'], ['appstore_a1', 'escalated'], ['play_p1', 'waiting']]);
    const card = b.needsYou.reviews[0];
    for (const k of ['id', 'store', 'storeName', 'rating', 'title', 'text', 'appVersion', 'date', 'link', 'category', 'escalations',
      'edited', 'reason', 'why', 'draft', 'draftNote', 'problems']) assert.ok(k in card, k);
    assert.deepEqual([card.store, card.storeName, card.rating, card.text, card.appVersion, card.date, card.category],
      ['play', 'Google Play', 1, 'It crashes on open', '1.6.1 (1061)', T0.toISOString(), 'bug']);
    assert.match(card.link, /^https:\/\/play\.google\.com\/.*reviewId=p2$/);
    assert.match(card.why, /1 star/);
    assert.ok(card.draft.endsWith(SIG) && card.draft.length <= 350);
    assert.equal('author' in card, false, "the reviewer's name is not sent");
    assert.match(b.needsYou.reviews[1].why, /billing/);
    assert.match(b.needsYou.reviews[2].why, /automatic replies are off/);
    assert.deepEqual(b.needsYou.feedback, { urgent: 1, headline: 'Feedback digest for Dec 4: 1 urgent bug, 5 items', url: 'https://coquina.cooking/#/digest' });
    assert.equal(b.needsYou.spend, null);
    assert.deepEqual(b.posted, []);
    assert.equal(b.stars.total, 3);
    assert.deepEqual(b.stars.byStars, [{ stars: 5, count: 1 }, { stars: 4, count: 1 }, { stars: 3, count: 0 }, { stars: 2, count: 0 }, { stars: 1, count: 1 }]);
    assert.deepEqual(b.stars.perStore.map((x) => x.count), [2, 1]);
    assert.equal(b.feedback.headline, 'Feedback digest for Dec 4: 1 urgent bug, 5 items');
    assert.equal(b.spend.warn, false);
    assert.ok(b.spend.micros > 0, 'the drafts are booked on the month counter');
    assert.equal(b.spend.capDollars, Math.round(quota.spendCapMicros() / 1e6));
    assert.deepEqual(b.autoReply, { enabled: false, maxPerDay: 25, postedToday: 0 });
    assert.deepEqual(b.limits, { maxChars: 350, signature: SIG });
    assert.doesNotThrow(() => JSON.parse(JSON.stringify(b)), 'plain JSON');
    // The email's subject counts the same "need you".
    assert.equal(h.lines.at(-1).headline, 'Coquina morning brief: 4 need you, 0 auto-replied — https://coquina.cooking/admin/brief');
  });

  it('AI spend past 80% of the ceiling is under Needs you; replies posted automatically are listed', async () => {
    const h = harness({ play: [playReview('p1')] });
    h.db.docs.set(C0.autoReply.switchDoc, { enabled: true });
    await h.job.run();
    h.db.docs.set(`usage/${quota.globalUsageId(T0)}`, { spentMicros: quota.spendCapMicros() * 0.9 });
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.equal(b.autoPostedCount, 1);
    assert.deepEqual(b.posted.map((x) => [x.id, x.by, x.rating]), [['play_p1', 'auto', 5]]);
    assert.ok(b.posted[0].replyText.endsWith(SIG));
    assert.ok(b.needsYou.spend.percent >= 90);
    assert.equal(b.needsYou.count, 1);
    assert.equal(b.autoReply.enabled, true);
    assert.equal(b.autoReply.postedToday, 1);
  });
});

// ------------------------------------------------------------------------------------------------ post

describe('morning brief page: Post', () => {
  beforeEach(() => { draftNo = 0; });

  it('posts the stored draft through the same posting code as the automatic replies; records who and when', async () => {
    const h = harness({ play: [playReview('p1')], appstore: [ascReview('a1')] });
    await h.job.run();
    assert.equal(h.http.posts.length, 0);
    const draft = h.review('play_p1').draftReply;
    h.setClock(later(20));
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }));
    assert.deepEqual([r.ok, r.status, r.text], [true, 'posted', draft]);
    assert.equal(h.http.posts.length, 1);
    assert.equal(h.http.posts[0].url, `${C0.play.apiBase}/applications/digital.bluegrass.coquina/reviews/p1:reply`);
    assert.deepEqual(h.http.posts[0].body, { replyText: draft });
    const d = h.review('play_p1');
    assert.deepEqual([d.admin.status, d.admin.byUid, d.admin.at.getTime(), d.hasReply, d.replyText, d.repliedBy],
      ['posted', OWNER.uid, later(20).getTime(), true, draft, OWNER.uid]);
    // The App Store one, with Todd's edited text.
    const mine = `Thanks so much, we love hearing that! ${SIG}`;
    const r2 = await h.admin.reviewAction(h.as(OWNER, { id: 'appstore_a1', action: 'post', text: `  ${mine}\r\n` }));
    assert.equal(r2.status, 'posted');
    assert.deepEqual(h.http.posts[1].body.data.attributes, { responseBody: mine });
    assert.match(h.http.posts[1].auth, /^Bearer ey/);
    // Both left Needs you and are listed under replies posted, by you.
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.equal(b.needsYou.reviews.length, 0);
    assert.deepEqual(b.posted.map((x) => [x.id, x.by]).sort(), [['appstore_a1', 'you'], ['play_p1', 'you']]);
    assert.equal(b.autoPostedCount, 0);
  });

  it('idempotent: a second tap, a retry and two at once never post twice', async () => {
    const h = harness({ play: [playReview('p1'), playReview('p2', { text: 'Really handy for weeknight dinners' })] });
    await h.job.run();
    const req = h.as(OWNER, { id: 'play_p1', action: 'post' });
    assert.equal((await h.admin.reviewAction(req)).status, 'posted');
    assert.deepEqual(await h.admin.reviewAction(req), { ok: true, already: 'posted' });
    assert.deepEqual(await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post', text: `Other words. ${SIG}` })),
      { ok: true, already: 'posted' });
    assert.equal(h.http.posts.length, 1);
    // Two devices at the same moment: one posts, the other is told.
    h.stores.slowPost = true;
    const both = await Promise.all([1, 2].map(() => h.admin.reviewAction(h.as(OWNER, { id: 'play_p2', action: 'post' }))));
    assert.equal(h.http.posts.length, 2, 'p2 posted once');
    assert.deepEqual(both.map((x) => x.status || x.reason).sort(), ['busy', 'posted']);
    assert.deepEqual(await h.admin.reviewAction(h.as(OWNER, { id: 'play_p2', action: 'post' })), { ok: true, already: 'posted' });
    assert.equal(h.http.posts.length, 2);
  });

  it('a review that already has a developer reply, or a run in progress, is not posted', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    h.db.docs.set(C0.stateDoc, { ...h.db.docs.get(C0.stateDoc), leaseUntil: later(5) });
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }));
    assert.deepEqual([r.ok, r.reason], [false, 'running']);
    assert.equal(h.review('play_p1').admin, undefined, 'nothing claimed');
    h.db.docs.set(C0.stateDoc, { ...h.db.docs.get(C0.stateDoc), leaseUntil: null });
    h.db.docs.set(`${C0.collection}/play_p1`, { ...h.review('play_p1'), hasReply: true, replyText: 'From the console' });
    assert.deepEqual(await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' })), { ok: true, already: 'replied' });
    assert.equal(h.http.posts.length, 0);
  });

  it('a failed post is recorded, stays under Needs you as failed, and can be tried again', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    h.stores.postStatus = 403;
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }));
    assert.deepEqual([r.ok, r.reason], [false, 'failed']);
    assert.match(r.message, /HTTP 403/);
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.deepEqual(b.needsYou.reviews.map((x) => [x.id, x.reason]), [['play_p1', 'failed']]);
    assert.match(b.needsYou.reviews[0].why, /your post failed \(HTTP 403/);
    h.stores.postStatus = 200;
    assert.equal((await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }))).status, 'posted');
    assert.equal(h.http.posts.length, 2);
  });

  it('a post that never finished holds the review until its claim runs out, then shows as failed', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    const d = h.review('play_p1');
    h.db.docs.set(`${C0.collection}/play_p1`, { ...d, admin: { action: 'post', status: 'posting', hash: d.contentHash, byUid: OWNER.uid,
      at: T0, claimUntil: later(2) } });
    assert.equal((await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }))).reason, 'busy');
    assert.equal((await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'skip' }))).reason, 'busy');
    assert.equal((await h.admin.morningBrief(h.as(OWNER))).needsYou.reviews[0].reason, 'posting');
    h.setClock(later(3));
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.equal(b.needsYou.reviews[0].reason, 'failed');
    assert.match(b.needsYou.reviews[0].why, /check the store/);
  });
});

// ------------------------------------------------------------------------------------------------ the validator

describe('morning brief page: edited text must pass the validator', () => {
  beforeEach(() => { draftNo = 0; });

  it('too long, unsigned, a refund, a promise, a price, a date, a vendor or another site: refused, nothing posted or claimed', async () => {
    const h = harness({ play: [playReview('p1', { text: 'Lovely app for our whole family and friends' })] });
    await h.job.run();
    const bad = [
      [`${'Thanks! '.repeat(50)}${SIG}`, /longer than 350/],
      ['Thanks for the kind review!', /not signed/],
      [`Thanks! ${SIG} PS`, /not signed/],
      [`We can refund that for you. ${SIG}`, /refund, credit or free/],
      [`We will add dark mode soon. ${SIG}`, /promise/],
      [`Packs are $1.99. ${SIG}`, /price/],
      [`Look out on December 12. ${SIG}`, /date/],
      [`Claude wrote this one. ${SIG}`, /vendor/],
      [`See https://example.com/help ${SIG}`, /link to another site/],
      [`Write to someone@example.com ${SIG}`, /email address/],
      [`Lovely app for our whole family and friends indeed. ${SIG}`, /copies/],
      ['   ', /empty/],
    ];
    for (const [text, rx] of bad) {
      const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post', text }));
      assert.equal(r.ok, false, text);
      assert.equal(r.reason, 'invalid', text);
      assert.match(r.problems.join(', '), rx, text);
    }
    assert.equal(h.http.posts.length, 0);
    assert.equal(h.review('play_p1').admin, undefined, 'never claimed');
    // The allowed site and the support address pass.
    const ok = `Glad you like it! Help is at coquina.cooking or app.support@coquina.cooking. ${SIG}`;
    assert.equal((await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post', text: ok }))).status, 'posted');
    assert.deepEqual(h.http.posts[0].body, { replyText: ok });
  });

  it('a stored draft held by the checks is not posted as it is', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    h.db.docs.set(`${C0.collection}/play_p1`, { ...h.review('play_p1'), draftReply: `Dark mode is coming soon! ${SIG}` });
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.match(b.needsYou.reviews[0].problems.join(), /promise/, 'the page shows why');
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' }));
    assert.equal(r.reason, 'invalid');
    assert.equal(h.http.posts.length, 0);
  });

  it('bad input is refused before anything is read', async () => {
    const h = harness();
    for (const data of [{}, { id: 'play_p1' }, { id: '../x', action: 'post' }, { id: 'other_p1', action: 'post' }, { id: 'play_p1', action: 'delete' },
      { id: 'play_p1', action: 'post', text: 5 }, { id: 'play_p1', action: 'post', text: 'x'.repeat(2001) }]) {
      await assert.rejects(h.admin.reviewAction(h.as(OWNER, data)), (e) => e.code === 'invalid-argument', JSON.stringify(data).slice(0, 60));
    }
    await assert.rejects(h.admin.reviewAction(h.as(OWNER, { id: 'play_none', action: 'skip' })), (e) => e.code === 'not-found');
    assert.equal(cleanReplyText(' a\r\nb\r '), 'a\nb');
  });
});

// ------------------------------------------------------------------------------------------------ skip and redraft

describe('morning brief page: Skip and Redraft', () => {
  beforeEach(() => { draftNo = 0; });

  it('skip marks the review handled with no reply; an edit to the review opens it again', async () => {
    const h = harness({ play: [playReview('p1', { stars: 1, text: 'Too slow for me' })] });
    await h.job.run();
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'skip' }));
    assert.equal(r.status, 'skipped');
    const d = h.review('play_p1');
    assert.deepEqual([d.admin.status, d.admin.byUid, d.hasReply], ['skipped', OWNER.uid, false]);
    assert.equal(h.http.posts.length, 0);
    assert.equal((await h.admin.morningBrief(h.as(OWNER))).needsYou.reviews.length, 0);
    assert.deepEqual(await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'skip' })), { ok: true, already: 'skipped' });
    assert.deepEqual(await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'post' })), { ok: true, already: 'skipped' });
    assert.equal(h.http.posts.length, 0);
    // The reviewer edits it the next day: it is open again.
    h.stores.play = [playReview('p1', { stars: 4, text: 'Faster now, thanks', at: later(24 * 60) })];
    h.setClock(later(24 * 60));
    await h.job.run();
    const b = await h.admin.morningBrief(h.as(OWNER));
    assert.deepEqual(b.needsYou.reviews.map((x) => [x.id, x.edited]), [['play_p1', true]]);
  });

  it('redraft asks the model again, books its cost, and stops at the daily cap', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    const first = h.review('play_p1').draftReply;
    const calls = h.calls.length;
    const spentBefore = (await h.admin.morningBrief(h.as(OWNER))).spend.micros;
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'redraft' }));
    assert.deepEqual([r.ok, r.status, r.problems], [true, 'redrafted', []]);
    assert.notEqual(r.draft, first);
    assert.equal(h.review('play_p1').draftReply, r.draft);
    assert.equal(h.review('play_p1').redraftedBy, OWNER.uid);
    assert.equal(h.calls.length, calls + 1);
    assert.ok((await h.admin.morningBrief(h.as(OWNER))).spend.micros > spentBefore, 'booked on the month spend counter');
    assert.ok([...h.db.docs.keys()].some((k) => k.startsWith('aiCosts')), 'and on the cost ledger');
    h.db.docs.set(C0.stateDoc, { ...h.db.docs.get(C0.stateDoc), adminRedraft: { day: '2026-12-04', count: C0.admin.maxRedraftsPerDay } });
    const capped = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'redraft' }));
    assert.deepEqual([capped.ok, capped.reason], [false, 'cap']);
    assert.equal(h.calls.length, calls + 1, 'no model call over the cap');
    h.setClock(later(24 * 60));
    assert.equal((await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'redraft' }))).status, 'redrafted', 'a new day');
  });

  it('redraft obeys the same spend gate as the daily run (the month ceiling, config/ai off, no model)', async () => {
    const h = harness({ play: [playReview('p1')] });
    await h.job.run();
    const calls = h.calls.length;
    h.db.docs.set(`usage/${quota.globalUsageId(T0)}`, { spentMicros: quota.spendCapMicros() });
    const r = await h.admin.reviewAction(h.as(OWNER, { id: 'play_p1', action: 'redraft' }));
    assert.deepEqual([r.ok, r.reason], [false, 'nodraft']);
    assert.match(r.message, /spend ceiling/);
    assert.equal(h.calls.length, calls);
    const off = harness({ play: [playReview('p1')], real: false });
    await off.job.run();
    assert.match((await off.admin.reviewAction(off.as(OWNER, { id: 'play_p1', action: 'redraft' }))).message, /no model here/);
  });
});

// ------------------------------------------------------------------------------------------------ the switch

describe('morning brief page: the auto-reply switch', () => {
  beforeEach(() => { draftNo = 0; });

  it('writes config/reviewAutoReply.enabled, which the daily run obeys', async () => {
    const h = harness({ play: [playReview('p1')] });
    assert.deepEqual(await h.admin.setAutoReply(h.as(OWNER, { enabled: true })), { ok: true, enabled: true });
    const sw = h.db.docs.get(C0.autoReply.switchDoc);
    assert.deepEqual([sw.enabled, sw.updatedBy], [true, OWNER.uid]);
    assert.equal((await h.admin.morningBrief(h.as(OWNER))).autoReply.enabled, true);
    await h.job.run();
    assert.equal(h.http.posts.length, 1, 'on: the run posts');
    assert.deepEqual(await h.admin.setAutoReply(h.as(OWNER, { enabled: false })), { ok: true, enabled: false });
    assert.equal(h.db.docs.get(C0.autoReply.switchDoc).enabled, false);
    h.stores.play = [playReview('p1'), playReview('p2', { text: 'Wonderful for weeknight dinners' })];
    h.setClock(later(60));
    await h.job.run();
    assert.equal(h.http.posts.length, 1, 'off: nothing more is posted');
    assert.equal((await h.admin.morningBrief(h.as(OWNER))).autoReply.enabled, false);
    for (const enabled of [undefined, 'true', 1, null]) {
      await assert.rejects(h.admin.setAutoReply(h.as(OWNER, { enabled })), (e) => e.code === 'invalid-argument');
    }
    assert.equal(h.db.docs.get(C0.autoReply.switchDoc).enabled, false);
  });
});
