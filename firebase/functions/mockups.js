// The mockup gallery's callable (Todd 2026-12-03, approved): lib/mockups.js has the design and where everything lives
// (server-only Firestore ops/mockups/*, Storage mockups/*; no rules change). Its own file, so index.js gains one line.
//
//   mockupReview({step: 'list'})                         -> {ok, role, me, screens, versions, feedback}
//   mockupReview({step: 'image', id})                    -> {ok, mime, data (base64)}
//   mockupReview({step: 'feedback', id, verdict, comment}) -> {ok, feedback}   (refused once the screen is approved)
//   mockupReview({step: 'status', screen, status})       -> {ok, screen}       owner only: 'approved' locks, 'open' reopens
//   mockupReview({step: 'upload', screen, version, title?, notes?, data}) -> {ok, id, reopened}  owner only
//
// Who: the owner (the same verified address as every owner-only feature: lib/feedbackDigest isAdmin) and the uids in
// ops/mockups reviewerUids (tools/mockups-reviewers.js, which Todd runs). Anyone else, signed in or not, gets
// "not-found", so the page says "Not found" and nothing tells them there is anything here.
//
// Cost: one callable (free tier). A list is one config read plus the screens, versions (<= 500) and feedback
// (<= 1000) of two people; an image is one Storage download (<= 3 MB). Images are sent through the callable as base64,
// like the family box photos (familyRecipes.js), so no signed URLs and no IAM change are needed.
'use strict';

const lib = require('./lib/mockups');

const C = lib.MOCKUPS;

/**
 * Saves one mockup image and its entry (the callable's upload step and tools/mockups-upload.js both use this). A new
 * version of an approved screen reopens it: the new picture has not been looked at yet.
 * [entry] from lib.entryOf; [bytes] a Buffer already checked with lib.imageProblem.
 */
async function saveMockup({ db, bucket, FieldValue }, entry, bytes, { by = null } = {}) {
  const problem = lib.imageProblem(bytes);
  if (problem) throw new Error(problem);
  const mime = lib.sniffMime(bytes);
  const path = lib.storagePath(entry, mime);
  const versionRef = db.collection(C.versions).doc(entry.id);
  const screenRef = db.collection(C.screens).doc(entry.screenId);
  const [had, screen] = await Promise.all([versionRef.get(), screenRef.get()]);
  // A replaced image of another type leaves no stale object behind.
  const oldPath = had.exists ? had.get('path') : null;
  await bucket.file(path).save(bytes, { contentType: mime, resumable: false,
    metadata: { cacheControl: 'private, max-age=0, no-store' } });
  if (oldPath && oldPath !== path && oldPath.startsWith(C.storagePrefix)) await bucket.file(oldPath).delete().catch(() => {});
  const now = FieldValue.serverTimestamp();
  await versionRef.set({ screen: entry.screenId, screenTitle: entry.screen, version: entry.version, title: entry.title,
    notes: entry.notes, path, mime, bytes: bytes.length, updatedAt: now, uploadedBy: by,
    ...(had.exists ? {} : { createdAt: now }) }, { merge: true });
  const reopened = screen.exists && screen.get('status') === 'approved';
  await screenRef.set({ title: entry.screen, updatedAt: now,
    ...(screen.exists && !reopened ? {} : { status: 'open', statusAt: now, statusBy: by }) }, { merge: true });
  return { id: entry.id, path, mime, bytes: bytes.length, replaced: had.exists, reopened };
}

/** Removes one version (its entry and image; its feedback stays, unlisted). tools/mockups-upload.js --remove. */
async function removeMockup({ db, bucket }, id) {
  if (!lib.isMockupId(id)) throw new Error('Not a mockup id (screen--version).');
  const ref = db.collection(C.versions).doc(id);
  const snap = await ref.get();
  if (!snap.exists) return { removed: false };
  const path = snap.get('path');
  if (typeof path === 'string' && path.startsWith(C.storagePrefix)) await bucket.file(path).delete().catch(() => {});
  await ref.delete();
  return { removed: true };
}

function makeMockups({ db, bucket, FieldValue }) {
  const notFound = (HttpsError) => new HttpsError('not-found', 'Not found.');

  async function list(uid, role, token) {
    const [screens, versions, feedback] = await Promise.all([
      db.collection(C.screens).get(),
      db.collection(C.versions).orderBy('createdAt', 'desc').limit(C.maxVersionsListed).get(),
      db.collection(C.feedback).orderBy('at', 'desc').limit(C.maxFeedbackListed).get(),
    ]);
    return { ok: true, role, me: { firstName: lib.nameFor(token, role) },
      screens: screens.docs.map((x) => lib.screenOut(x.id, x.data())),
      versions: versions.docs.map((x) => lib.versionOut(x.id, x.data())),
      feedback: feedback.docs.map((x) => lib.feedbackOut(x.id, x.data(), uid)) };
  }

  async function image(data, HttpsError) {
    if (!lib.isMockupId(data.id)) throw new HttpsError('invalid-argument', 'Which mockup?');
    const snap = await db.collection(C.versions).doc(data.id).get();
    const path = snap.exists ? snap.get('path') : null;
    if (typeof path !== 'string' || !path.startsWith(C.storagePrefix)) throw new HttpsError('not-found', "That mockup isn't here any more.");
    let bytes;
    try {
      [bytes] = await bucket.file(path).download();
    } catch (e) {
      console.warn('mockup image missing', e && e.code);
      throw new HttpsError('not-found', "That mockup's image isn't here any more.");
    }
    const mime = lib.sniffMime(bytes);
    if (!mime || bytes.length > C.maxImageBytes) throw new HttpsError('failed-precondition', "That mockup's image can't be shown.");
    return { ok: true, id: data.id, mime, data: bytes.toString('base64') };
  }

  async function feedback(uid, role, token, data, HttpsError) {
    const f = lib.feedbackOf(data);
    if (!f.ok) throw new HttpsError('invalid-argument', f.reason);
    const v = await db.collection(C.versions).doc(f.feedback.mockupId).get();
    if (!v.exists) throw new HttpsError('not-found', "That mockup isn't here any more.");
    const screenId = v.get('screen');
    const screen = await db.collection(C.screens).doc(screenId).get();
    if (screen.exists && screen.get('status') === 'approved') {
      throw new HttpsError('failed-precondition', 'This screen is approved and locked. Ask the owner to reopen it.');
    }
    const doc = { mockupId: f.feedback.mockupId, screen: screenId, uid, firstName: lib.nameFor(token, role),
      verdict: f.feedback.verdict, comment: f.feedback.comment, at: FieldValue.serverTimestamp() };
    const ref = await db.collection(C.feedback).add(doc);
    return { ok: true, feedback: { ...lib.feedbackOut(ref.id, { ...doc, at: null }, uid), at: new Date().toISOString() } };
  }

  async function status(role, token, data, HttpsError) {
    if (role !== 'owner') throw new HttpsError('permission-denied', 'Only the owner approves a screen.');
    if (!lib.isScreenId(data.screen)) throw new HttpsError('invalid-argument', 'Which screen?');
    if (data.status !== 'approved' && data.status !== 'open') throw new HttpsError('invalid-argument', 'Approved or open?');
    const ref = db.collection(C.screens).doc(data.screen);
    const snap = await ref.get();
    if (!snap.exists) throw new HttpsError('not-found', "That screen isn't here any more.");
    await ref.set({ status: data.status, statusAt: FieldValue.serverTimestamp(), statusBy: lib.nameFor(token, role) }, { merge: true });
    return { ok: true, screen: { ...lib.screenOut(data.screen, { ...snap.data(), status: data.status, statusBy: lib.nameFor(token, role) }),
      statusAt: new Date().toISOString() } };
  }

  async function upload(role, token, data, HttpsError) {
    if (role !== 'owner') throw new HttpsError('permission-denied', 'Only the owner adds mockups.');
    const e = lib.entryOf(data);
    if (!e.ok) throw new HttpsError('invalid-argument', e.reason);
    if (typeof data.data !== 'string' || data.data.length > Math.ceil(C.maxImageBytes / 3) * 4 + 4) {
      throw new HttpsError('invalid-argument', `Send a PNG, JPEG or WebP image of at most ${C.maxImageBytes / 1024 / 1024} MB.`);
    }
    const bytes = Buffer.from(data.data, 'base64');
    const problem = lib.imageProblem(bytes);
    if (problem) throw new HttpsError('invalid-argument', problem);
    const r = await saveMockup({ db, bucket, FieldValue }, e.entry, bytes, { by: lib.nameFor(token, role) });
    return { ok: true, id: r.id, replaced: r.replaced, reopened: r.reopened };
  }

  async function handle(request, HttpsError) {
    const auth = request.auth;
    // Signed out, or signed in but not on the list: the same answer, so the page reads "Not found" for everyone else.
    if (!auth || !auth.uid) throw notFound(HttpsError);
    const config = lib.isAdminToken(auth.token) ? null : await db.doc(C.configDoc).get();
    const role = lib.roleOf(auth, config && config.exists ? config.data() : null);
    if (!role) throw notFound(HttpsError);
    const data = request.data && typeof request.data === 'object' ? request.data : {};
    if (data.step === 'list') return list(auth.uid, role, auth.token);
    if (data.step === 'image') return image(data, HttpsError);
    if (data.step === 'feedback') return feedback(auth.uid, role, auth.token, data, HttpsError);
    if (data.step === 'status') return status(role, auth.token, data, HttpsError);
    if (data.step === 'upload') return upload(role, auth.token, data, HttpsError);
    throw new HttpsError('invalid-argument', 'Unknown step.');
  }

  return { handle };
}

/** Built only when Cloud Functions loads this file (tests use makeMockups). */
function deployed() {
  const { HttpsError } = require('firebase-functions/v2/https');
  const { onCall } = require('./lib/appCheck');
  const { getFirestore, FieldValue } = require('firebase-admin/firestore');
  const { getStorage } = require('firebase-admin/storage');
  const { REGION, WEB_ORIGINS, AI_ENFORCE_APP_CHECK } = require('./config');
  let made = null;
  const get = () => (made ??= makeMockups({ db: getFirestore(), bucket: getStorage().bucket(), FieldValue }));
  const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
  // The same callable options as the digest's (App Check monitor, the website's origins). The gate is in handle().
  const mockupReview = onCall({ region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS,
    timeoutSeconds: 60 }, (request) => get().handle(request, HttpsError));
  return { mockupReview };
}

module.exports = { makeMockups, saveMockup, removeMockup, deployed };
