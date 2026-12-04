// The daily store-review digest (functions/storeReviewDigest.js) against the Firestore emulator:
//   firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
// The job runs in this process with the Admin SDK, a FAKE HTTP client for Google Play and the App Store and a FAKE
// Anthropic client (the emulator never calls a store or the model). Then: storeReviews/* and ops/storeReviewDigest/*
// stay server-only (no rule matches them; this suite adds none): no client reads or writes them, not even the owner,
// and the job's own run is unaffected by that. Neither is the auto-reply switch config/reviewAutoReply. Skips without the emulators.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, getDocs, setDoc, collection, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const functionsDir = path.join(__dirname, '..', 'functions');
const { makeStoreReviewDigest } = require(path.join(functionsDir, 'storeReviewDigest'));
const { STORE_REVIEW_DIGEST: C } = require(path.join(functionsDir, 'storeReviewDigestConfig'));
const { FEEDBACK_DIGEST } = require(path.join(functionsDir, 'feedbackDigestConfig'));

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';
const OWNER = { uid: 'srOwner', email: FEEDBACK_DIGEST.adminEmails[0] };

describe('store-review digest (emulator): stored server-only', { skip }, () => {
  let env;
  let admin;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore, FieldValue } = fromFunctions('firebase-admin/firestore');
    const app = initializeApp({ projectId: PROJECT_ID }, `store-reviews-test-${Date.now()}`);
    admin = { db: getFirestore(app), FieldValue };
    await admin.db.recursiveDelete(admin.db.collection(C.collection));
    await admin.db.recursiveDelete(admin.db.doc(C.stateDoc));
  });

  after(async () => {
    if (admin) {
      await admin.db.recursiveDelete(admin.db.collection(C.collection)).catch(() => {});
      await admin.db.recursiveDelete(admin.db.doc(C.stateDoc)).catch(() => {});
    }
    if (env) await env.cleanup();
  });

  it('a run stores the review and the digest; no client can read or write either', async () => {
    const now = new Date();
    const play = { reviewId: 'emu1', authorName: 'Someone', comments: [{ userComment: { text: 'Crashes when I open a recipe',
      starRating: 1, appVersionName: '1.6.1', lastModified: { seconds: String(Math.floor(now.getTime() / 1000)) } } }] };
    const http = async (url) => (url.startsWith(C.play.apiBase)
      ? { status: 200, ok: true, json: async () => ({ reviews: [play] }), text: async () => '' }
      : { status: 500, ok: false, json: async () => ({}), text: async () => '' });
    const client = { messages: { create: async () => ({ model: 'claude-haiku-5-5', stop_reason: 'end_turn',
      usage: { input_tokens: 500, output_tokens: 60 }, content: [{ type: 'text',
        text: JSON.stringify({ category: 'bug', confidence: 'high', topics: [], draft: 'Sorry about the crash! Please tap Feedback in the app so we can look into it.' }) }] }) } };
    const lines = [];
    const job = makeStoreReviewDigest({ db: admin.db, FieldValue: admin.FieldValue, clientFactory: () => client, fetch: http,
      googleAccess: async () => ({ token: 'test', email: null }), ascCreds: () => null, realModel: () => true,
      log: { info: () => {}, warn: (m) => lines.push(m), line: (e) => lines.push(e) } });
    const r = await job.run(now);
    assert.equal(r.step, 'digest');
    assert.ok(lines.some((l) => typeof l === 'string' && /App Store skipped/.test(l)), 'the App Store is not set up here');
    const stored = await admin.db.doc(`${C.collection}/play_emu1`).get();
    assert.equal(stored.get('rating'), 1);
    assert.match(stored.get('draftReply'), /— Todd, Coquina$/);
    assert.equal(stored.get('autoReply').status, 'escalated', '1 star: never automatic');
    assert.ok(lines.some((l) => l && l.message === C.brief.alertMarker), 'the morning brief line');
    const digestId = (await admin.db.doc(C.stateDoc).get()).get('lastDigest');
    assert.ok((await admin.db.doc(`${C.digests}/${digestId}`).get()).exists);

    const owner = env.authenticatedContext(OWNER.uid, { email: OWNER.email, email_verified: true }).firestore();
    const stranger = env.authenticatedContext('srStranger', { email: 'someone@example.com', email_verified: true }).firestore();
    const anon = env.unauthenticatedContext().firestore();
    for (const db of [owner, stranger, anon]) {
      await assertFails(getDoc(doc(db, `${C.collection}/play_emu1`)));
      await assertFails(getDocs(collection(db, C.collection)));
      await assertFails(setDoc(doc(db, `${C.collection}/play_fake`), { rating: 5, draftReply: 'x' }));
      await assertFails(getDoc(doc(db, C.stateDoc)));
      await assertFails(getDoc(doc(db, `${C.digests}/${digestId}`)));
      await assertFails(setDoc(doc(db, `${C.digests}/x`), { headline: 'x' }));
      // The automatic-reply switch: only Todd, through the console (Admin), ever changes it.
      await assertFails(getDoc(doc(db, C.autoReply.switchDoc)));
      await assertFails(setDoc(doc(db, C.autoReply.switchDoc), { enabled: true }));
    }

    // The next run finds nothing new and sends nothing.
    const again = await job.run(new Date(now.getTime() + 60000));
    assert.equal(again.step, 'none');
  });
});
