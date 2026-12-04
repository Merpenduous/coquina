// The morning brief page's callables end to end (functions/reviewAdmin.js), against the emulators:
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// The callables answer only the owner (the verified address in FEEDBACK_DIGEST.adminEmails, read from the config here,
// never written in a test); signed-out callers and everyone else get no data. No client can read or write
// storeReviews/*, ops/storeReviewDigest* or config/reviewAutoReply through the rules (that is why no rules change was
// needed). Nothing here reaches a store: the only Post tried is one the validator refuses, or one already posted.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, authEmulator, callCallable, functionsReachable } = require('./helpers');
const { FEEDBACK_DIGEST } = require('../functions/feedbackDigestConfig');
const { STORE_REVIEW_DIGEST: C } = require('../functions/storeReviewDigestConfig');

const skip = firestoreEmulator() && authEmulator() ? false : 'Firestore/Auth/Functions emulators not running (use firebase emulators:exec)';

const OWNER = { uid: 'raOwner', email: FEEDBACK_DIGEST.adminEmails[0] };
const STRANGER = { uid: 'raStranger', email: 'stranger@example.com' };
const SIG = C.signature;

describe('morning brief page callables (emulators)', { skip }, () => {
  let env;
  let db;
  const now = new Date();
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: C.timeZone }).format(now);
  const digestId = `${day}T0713`;
  const review = (id, extra) => ({ store: 'play', reviewId: id.replace(/^play_/, ''), rating: 5, title: '',
    text: 'Lovely app for our whole family', author: 'Pat Example', appVersion: '1.6.1 (1061)', createdAt: now, hasReply: false,
    replyText: null, link: `https://play.google.com/store/apps/details?id=digital.bluegrass.coquina&reviewId=${id}`,
    contentHash: `hash-${id}`, category: 'praise', draftReply: `Thank you for the kind review! Happy cooking. ${SIG}`, draftNote: null,
    escalations: [], autoReply: { status: 'waiting', why: 'automatic replies are off' }, flags: [], lastSeenAt: now, digestId,
    firstSeenAt: now, ...extra });

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    const fnDir = path.join(__dirname, '..', 'functions');
    const need = (id) => require(require.resolve(id, { paths: [fnDir] }));
    const app = need('firebase-admin/app').initializeApp({ projectId: PROJECT_ID }, `review-admin-test-${Date.now()}`);
    db = need('firebase-admin/firestore').getFirestore(app);
    await db.recursiveDelete(db.collection(C.collection));
    await db.recursiveDelete(db.doc(C.stateDoc));
    await db.doc(C.autoReply.switchDoc).delete();
    const items = [review('play_ra1'), review('play_ra2', { rating: 1, text: 'It crashes on open', escalations: ['1 star'],
      autoReply: { status: 'escalated', why: '1 star' } }), review('play_ra3', { admin: { action: 'post', status: 'posted',
      hash: 'hash-play_ra3', byUid: OWNER.uid, at: now, text: `Thanks! ${SIG}` }, hasReply: true })];
    for (const it of items) await db.collection(C.collection).doc(`play_${it.reviewId}`).set(it);
    await db.collection(C.digests).doc(digestId).set({ id: digestId, day, time: '07:13', play: items.map((it) => ({ id: `play_${it.reviewId}` })),
      appstore: [], counts: { items: 3 } });
  });

  after(async () => {
    if (db) {
      await db.recursiveDelete(db.collection(C.collection)).catch(() => {});
      await db.recursiveDelete(db.doc(C.stateDoc)).catch(() => {});
      await db.doc(C.autoReply.switchDoc).delete().catch(() => {});
    }
    if (env) await env.cleanup();
  });

  const NAMES = [['adminMorningBrief', {}], ['adminReviewAction', { id: 'play_ra1', action: 'skip' }], ['adminSetAutoReply', { enabled: true }]];

  it('signed out, or not the owner (another address, the owner address unverified): refused with no data', async () => {
    assert.ok(await functionsReachable(), 'functions emulator answers');
    for (const [name, data] of NAMES) {
      const anon = await callCallable(name, data, null);
      assert.equal(anon.status, 401, name);
      assert.equal(anon.body.error.status, 'UNAUTHENTICATED', name);
      assert.equal(anon.body.result, undefined);
      const other = await callCallable(name, data, STRANGER);
      assert.equal(other.status, 403, name);
      assert.equal(other.body.error.status, 'PERMISSION_DENIED', name);
      assert.equal(other.body.error.message, 'Not available.');
      const unverified = await callCallable(name, data, { uid: 'raX', email: OWNER.email, emailVerified: false });
      assert.equal(unverified.body.error.status, 'PERMISSION_DENIED', name);
    }
    assert.equal((await db.doc(C.autoReply.switchDoc).get()).exists, false, 'the switch was not touched');
    assert.equal((await db.collection(C.collection).doc('play_ra1').get()).get('admin'), undefined, 'nothing skipped');
  });

  it('the owner gets the brief: needs you with each review in full, replies, stars, spend, the switch', async () => {
    const r = await callCallable('adminMorningBrief', {}, OWNER);
    assert.equal(r.status, 200, JSON.stringify(r.body));
    const b = r.body.result;
    assert.equal(b.ok, true);
    assert.deepEqual(b.needsYou.reviews.map((x) => [x.id, x.reason]), [['play_ra2', 'escalated'], ['play_ra1', 'waiting']]);
    const card = b.needsYou.reviews[1];
    assert.deepEqual([card.text, card.rating, card.storeName, card.appVersion, card.category], ['Lovely app for our whole family', 5, 'Google Play', '1.6.1 (1061)', 'praise']);
    assert.ok(card.draft.endsWith(SIG));
    assert.equal(card.author, undefined);
    assert.deepEqual(b.posted.map((x) => [x.id, x.by]), [['play_ra3', 'you']]);
    assert.equal(b.stars.total, 3);
    assert.equal(b.autoReply.enabled, false);
    assert.ok(b.spend && typeof b.spend.capDollars === 'number');
    assert.match(b.headline, /^Coquina morning brief: \d+ need you, 0 auto-replied$/);
  });

  it('Post: edited text that fails the validator is refused; an already posted review is never posted again', async () => {
    const bad = await callCallable('adminReviewAction', { id: 'play_ra1', action: 'post', text: `We can refund you at https://example.com ${SIG}` }, OWNER);
    assert.equal(bad.status, 200);
    assert.equal(bad.body.result.reason, 'invalid');
    assert.match(bad.body.result.problems.join(), /link to another site/);
    assert.match(bad.body.result.problems.join(), /refund/);
    assert.equal((await db.collection(C.collection).doc('play_ra1').get()).get('admin'), undefined, 'not claimed');
    const again = await callCallable('adminReviewAction', { id: 'play_ra3', action: 'post' }, OWNER);
    assert.deepEqual(again.body.result, { ok: true, already: 'posted' });
    const nope = await callCallable('adminReviewAction', { id: '../x', action: 'post' }, OWNER);
    assert.equal(nope.body.error.status, 'INVALID_ARGUMENT');
  });

  it('Skip marks the review handled; Redraft says why there is no model in the emulator', async () => {
    const s = await callCallable('adminReviewAction', { id: 'play_ra2', action: 'skip' }, OWNER);
    assert.equal(s.body.result.status, 'skipped', JSON.stringify(s.body));
    const d = await db.collection(C.collection).doc('play_ra2').get();
    assert.deepEqual([d.get('admin').status, d.get('admin').byUid, d.get('hasReply')], ['skipped', OWNER.uid, false]);
    const b = (await callCallable('adminMorningBrief', {}, OWNER)).body.result;
    assert.deepEqual(b.needsYou.reviews.map((x) => x.id), ['play_ra1']);
    const r = await callCallable('adminReviewAction', { id: 'play_ra1', action: 'redraft' }, OWNER);
    assert.equal(r.body.result.reason, 'nodraft');
    assert.match(r.body.result.message, /no model here|paused/);
  });

  it('the auto-reply switch writes config/reviewAutoReply.enabled', async () => {
    const on = await callCallable('adminSetAutoReply', { enabled: true }, OWNER);
    assert.deepEqual(on.body.result, { ok: true, enabled: true });
    assert.equal((await db.doc(C.autoReply.switchDoc).get()).get('enabled'), true);
    assert.equal((await callCallable('adminMorningBrief', {}, OWNER)).body.result.autoReply.enabled, true);
    const off = await callCallable('adminSetAutoReply', { enabled: false }, OWNER);
    assert.deepEqual(off.body.result, { ok: true, enabled: false });
    assert.equal((await db.doc(C.autoReply.switchDoc).get()).get('enabled'), false);
    assert.equal((await callCallable('adminSetAutoReply', { enabled: 'yes' }, OWNER)).body.error.status, 'INVALID_ARGUMENT');
  });

  it('no client reads or writes the reviews, the digests or the switch, not even the owner (no rule matches them)', async () => {
    const owner = env.authenticatedContext(OWNER.uid, { email: OWNER.email, email_verified: true });
    const other = env.authenticatedContext(STRANGER.uid, { email: STRANGER.email, email_verified: true });
    for (const ctx of [owner, other, env.unauthenticatedContext()]) {
      await assertFails(getDoc(doc(ctx.firestore(), `${C.collection}/play_ra1`)));
      await assertFails(getDoc(doc(ctx.firestore(), `${C.digests}/${digestId}`)));
      await assertFails(getDoc(doc(ctx.firestore(), C.stateDoc)));
      await assertFails(getDoc(doc(ctx.firestore(), C.autoReply.switchDoc)));
      await assertFails(setDoc(doc(ctx.firestore(), C.autoReply.switchDoc), { enabled: true }));
      await assertFails(setDoc(doc(ctx.firestore(), `${C.collection}/play_ra1`), { hasReply: true }));
    }
  });
});
