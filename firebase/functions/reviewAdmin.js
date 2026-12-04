// The morning brief page's callables (Todd 2026-12-04): https://coquina.cooking/admin/brief, where Todd spends about 15
// minutes each morning on his phone answering store reviews. Owner only: each callable checks that the caller is signed
// in AND is the owner, with the same check as every other owner-only callable (lib/feedbackDigest.js isAdmin with
// FEEDBACK_DIGEST.adminEmails: a verified email on that list). Everyone else gets 'unauthenticated' or
// 'permission-denied' and no data. Every read and write goes through the Admin SDK here: storeReviews/*,
// ops/storeReviewDigest and config/reviewAutoReply stay server only (no Firestore rule matches them; no rules change).
//
//   adminMorningBrief    everything the brief holds (lib/morningBrief.js briefPayload): NEEDS YOU (escalated reviews
//                        with the reason, drafts waiting for an OK, failed posts, urgent feedback bugs, the AI spend
//                        warning), replies posted in the last 24 hours, new reviews by stars, the feedback digest's
//                        headline, AI spend against its ceiling, the auto-reply switch, and every open review in full
//                        with its draft.
//   adminReviewAction    {id, action: 'post' | 'skip' | 'redraft', text?}
//                          post     posts [text] (or the stored draft) through the SAME posting code as the automatic
//                                   replies (storeReviewDigest.js postReply), only if it passes the same validator
//                                   (lib/storeReviews.js validateReply: length, signature, no refunds, promises, prices,
//                                   dates, versions, vendor names, or links except coquina.cooking and the support
//                                   address). Records who posted and when. Idempotent: a transaction claims the review
//                                   first, so a second tap, a retry or a second device never posts twice; a review
//                                   already posted or skipped answers {already}.
//                          skip     marks the review handled with no reply.
//                          redraft  a new draft from the model, through the daily run's own drafting (same prompt,
//                                   checks, config/ai switch and month AI spend ceiling, booked on the same counters),
//                                   at most C.admin.maxRedraftsPerDay a day.
//                        A review edited since (new text) is open again: what was done applied to the old text.
//   adminSetAutoReply    {enabled: boolean} -> config/reviewAutoReply.enabled (the switch the daily run reads).
'use strict';

const { STORE_REVIEW_DIGEST } = require('./storeReviewDigestConfig');
const { FEEDBACK_DIGEST } = require('./feedbackDigestConfig');
const { isAdmin } = require('./lib/feedbackDigest');
const lib = require('./lib/storeReviews');
const brief = require('./lib/morningBrief');

const ACTIONS = Object.freeze(['post', 'skip', 'redraft']);
const ID_RX = /^(?:play|appstore)_[^/]{1,300}$/;

/** Pure: the reply text as posted: line endings made plain, no space at either end. */
function cleanReplyText(t) {
  return String(t ?? '').replace(/\r\n?/g, '\n').trim();
}

/**
 * [d] {db, digest, HttpsError, config?, adminEmails?, now?, log?}. digest is makeStoreReviewDigest(...)
 * (gather, postOne, redraft, running); tests pass fakes for the stores and the model through it.
 */
function makeReviewAdmin(d) {
  const { db, digest, HttpsError } = d;
  const C = d.config || STORE_REVIEW_DIGEST;
  const A = C.admin;
  const emails = d.adminEmails || FEEDBACK_DIGEST.adminEmails;
  const now0 = d.now || (() => new Date());
  const log = d.log || ((fields) => console.log(JSON.stringify({ message: 'morning brief page', ...fields })));
  const reviews = () => db.collection(C.collection);
  const stateRef = () => db.doc(C.stateDoc);

  /** Signed in and the owner, or throws. Answers the uid. The same words for everyone refused, and no data. */
  function requireAdmin(request) {
    const auth = request && request.auth;
    if (!auth || !auth.uid) throw new HttpsError('unauthenticated', 'Not available.');
    if (!isAdmin(auth.token, emails)) throw new HttpsError('permission-denied', 'Not available.');
    return auth.uid;
  }

  // ------------------------------------------------------------------------------------------- adminMorningBrief

  async function morningBrief(request) {
    requireAdmin(request);
    return digest.gather(now0());
  }

  // ------------------------------------------------------------------------------------------- adminSetAutoReply

  async function setAutoReply(request) {
    const uid = requireAdmin(request);
    const data = (request && request.data) || {};
    if (typeof data.enabled !== 'boolean') throw new HttpsError('invalid-argument', 'enabled must be true or false.');
    await db.doc(C.autoReply.switchDoc).set({ enabled: data.enabled, updatedAt: now0(), updatedBy: uid }, { merge: true });
    log({ action: 'autoReply', enabled: data.enabled });
    return { ok: true, enabled: data.enabled };
  }

  // ------------------------------------------------------------------------------------------- adminReviewAction

  const claimLive = (a, at) => Boolean(a && a.status === 'posting' && brief.millisOf(a.claimUntil) > at.getTime());

  async function reviewAction(request) {
    const uid = requireAdmin(request);
    const data = (request && request.data) || {};
    const id = typeof data.id === 'string' ? data.id : '';
    if (!ID_RX.test(id)) throw new HttpsError('invalid-argument', 'Which review?');
    if (!ACTIONS.includes(data.action)) throw new HttpsError('invalid-argument', 'Post, skip or redraft?');
    if (data.text != null && (typeof data.text !== 'string' || data.text.length > A.maxTextChars)) {
      throw new HttpsError('invalid-argument', 'The reply is too long.');
    }
    const ref = reviews().doc(id);
    const snap = await ref.get();
    if (!snap.exists) throw new HttpsError('not-found', 'No such review.');
    const review = { id, ...snap.data() };
    const at = now0();
    let out;
    if (data.action === 'post') out = await post(ref, review, data.text, uid, at);
    else if (data.action === 'skip') out = await skip(ref, review, uid, at);
    else out = await redraft(ref, review, uid, at);
    log({ action: data.action, review: id, result: out.status || out.reason || (out.already ? `already ${out.already}` : 'ok') });
    return out;
  }

  /** Post: check the text, claim the review in a transaction, post through the digest's postReply, record the result. */
  async function post(ref, review, rawText, uid, at) {
    if (brief.handled(review)) return { ok: true, already: review.admin.status };
    if (review.hasReply) return { ok: true, already: 'replied' };
    const text = cleanReplyText(rawText == null ? review.draftReply : rawText);
    const problems = lib.validateReply(text, review, C);
    if (problems.length) return { ok: false, reason: 'invalid', problems };

    const claim = await db.runTransaction(async (tx) => {
      const [s, st] = [await tx.get(ref), await tx.get(stateRef())];
      if (!s.exists) return { stop: 'gone' };
      const x = s.data();
      if (x.contentHash !== review.contentHash) return { stop: 'changed' };
      if (brief.handled(x)) return { stop: 'already', status: x.admin.status };
      if (x.hasReply) return { stop: 'already', status: 'replied' };
      if (claimLive(x.admin, at)) return { stop: 'busy' };
      const lease = st.exists ? brief.millisOf(st.data().leaseUntil) : null;
      if (lease != null && lease > at.getTime()) return { stop: 'running' };
      tx.update(ref, { admin: { action: 'post', status: 'posting', hash: x.contentHash, byUid: uid, at,
        claimUntil: new Date(at.getTime() + A.claimSeconds * 1000), text } });
      return { ok: true };
    });
    if (claim.stop === 'already') return { ok: true, already: claim.status };
    if (claim.stop) {
      return { ok: false, reason: claim.stop, message: {
        gone: 'That review is gone.', changed: 'The review was edited since this page loaded. Reload to see it.',
        busy: 'A post for this review is in progress. Reload in a minute.',
        running: 'The morning run is working right now. Try again in a minute.' }[claim.stop] };
    }

    const r = await digest.postOne({ store: review.store, reviewId: review.reviewId }, text, at);
    const done = now0();
    if (r.ok) {
      await ref.update({ admin: { action: 'post', status: 'posted', hash: review.contentHash, byUid: uid, at: done, text },
        hasReply: true, replyText: text, repliedAt: done, repliedBy: uid });
      return { ok: true, status: 'posted', at: done.toISOString(), text };
    }
    const why = String(r.why || 'not posted').slice(0, 300);
    await ref.update({ admin: { action: 'post', status: 'failed', hash: review.contentHash, byUid: uid, at: done, text, why } });
    return { ok: false, reason: 'failed', message: `Not posted: ${why}.` };
  }

  /** Skip: handled, no reply. */
  async function skip(ref, review, uid, at) {
    const r = await db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      if (!s.exists) return { stop: 'gone' };
      const x = s.data();
      if (brief.handled(x)) return { stop: 'already', status: x.admin.status };
      if (claimLive(x.admin, at)) return { stop: 'busy' };
      tx.update(ref, { admin: { action: 'skip', status: 'skipped', hash: x.contentHash || null, byUid: uid, at } });
      return { ok: true };
    });
    if (r.stop === 'already') return { ok: true, already: r.status };
    if (r.stop) return { ok: false, reason: r.stop, message: r.stop === 'busy' ? 'A post for this review is in progress.' : 'That review is gone.' };
    return { ok: true, status: 'skipped', at: at.toISOString() };
  }

  /** Redraft: within the day's cap, through the daily run's drafting (and its spend gate and booking). */
  async function redraft(ref, review, uid, at) {
    if (brief.handled(review)) return { ok: true, already: review.admin.status };
    const { day } = lib.zonedStamp(at, C.timeZone);
    const allowed = await db.runTransaction(async (tx) => {
      const st = await tx.get(stateRef());
      const r = (st.exists && st.data().adminRedraft) || {};
      const count = r.day === day ? Number(r.count) || 0 : 0;
      if (count >= A.maxRedraftsPerDay) return false;
      tx.set(stateRef(), { adminRedraft: { day, count: count + 1 } }, { merge: true });
      return true;
    });
    if (!allowed) return { ok: false, reason: 'cap', message: `Today's ${A.maxRedraftsPerDay} redrafts are used.` };
    const r = await digest.redraft(review, at);
    if (!r.ok) return { ok: false, reason: 'nodraft', message: `No new draft: ${r.why}.` };
    await ref.update({ draftReply: r.draft, draftNote: null, redraftedAt: at, redraftedBy: uid });
    return { ok: true, status: 'redrafted', draft: r.draft, problems: lib.validateReply(r.draft, review, C) };
  }

  return { requireAdmin, morningBrief, reviewAction, setAutoReply };
}

// ------------------------------------------------------------------------------------------- the deployed functions

/**
 * Built only when Cloud Functions loads this file. The callables' options are every owner callable's (feedbackDigest.js:
 * the App Check monitor through lib/appCheck.js, the website's origins), in the same region. adminReviewAction posts
 * and drafts, so it runs with the daily job's own identity and App Store secrets (storeReviewDigest.js scheduleOptions),
 * which is the account Play Console lets reply.
 */
function deployed() {
  const { HttpsError } = require('firebase-functions/v2/https');
  const { onCall } = require('./lib/appCheck');
  const { getFirestore } = require('firebase-admin/firestore');
  const { REGION, WEB_ORIGINS, AI_ENFORCE_APP_CHECK } = require('./config');
  const { live } = require('./storeReviewDigest');
  const C = STORE_REVIEW_DIGEST;
  const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
  const job = live(C);
  let admin = null;
  const get = () => (admin ??= makeReviewAdmin({ db: getFirestore(), digest: job.get(), HttpsError }));
  const base = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS, memory: '256MiB' };
  const identity = String(C.serviceAccount || '').trim();
  const adminMorningBrief = onCall({ ...base, timeoutSeconds: 30 }, (request) => get().morningBrief(request));
  const adminReviewAction = onCall({ ...base, timeoutSeconds: 60, ...(identity ? { serviceAccount: identity } : {}),
    ...(job.secrets ? { secrets: Object.values(job.secrets) } : {}) }, (request) => get().reviewAction(request));
  const adminSetAutoReply = onCall({ ...base, timeoutSeconds: 30 }, (request) => get().setAutoReply(request));
  return { adminMorningBrief, adminReviewAction, adminSetAutoReply };
}

module.exports = { makeReviewAdmin, deployed, cleanReplyText, ACTIONS };
