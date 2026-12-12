// Firebase for the web: Auth (Google, Apple), Firestore (the app's own documents), Storage (backed-up photos).
// The config is put in at build time (build.mjs): the real recipe-14bb2 web app, or the local emulator suite
// (project demo-coquina, as the Flutter tests use).
import { initializeApp } from 'firebase/app';
import {
  getAuth, connectAuthEmulator, onAuthStateChanged, GoogleAuthProvider, OAuthProvider, signInWithPopup,
  signOut, browserLocalPersistence, setPersistence,
} from 'firebase/auth';
import {
  initializeFirestore, connectFirestoreEmulator, persistentLocalCache, persistentMultipleTabManager, memoryLocalCache,
  collection, doc, getDoc, getDocFromServer, getDocs, onSnapshot, runTransaction, deleteDoc as deleteDocHard, updateDoc, setDoc, addDoc, writeBatch, query, where, serverTimestamp, Timestamp,
  deleteField, arrayRemove, CACHE_SIZE_UNLIMITED, documentId,
} from 'firebase/firestore';
import { DELTA_SYNCED as DELTA_READ, laterOf, newestStamp, planFor, readCursor, writeCursor } from './delta.js';
import { getStorage, connectStorageEmulator, ref as storageRef, getDownloadURL, uploadBytes } from 'firebase/storage';
import { getFunctions, connectFunctionsEmulator, httpsCallable } from 'firebase/functions';
import { initializeAppCheck, ReCaptchaEnterpriseProvider, ReCaptchaV3Provider } from 'firebase/app-check';
import { stampedWrite, newId, isLive, withCopyAt, tombstoneSpecFor, tombstoneWrite, contentOf } from './model.js';
import { SyncClock, feedClock, modifiedMillis } from './sync_clock.js';
import { votesFrom } from './family_box.js';
import { foodCourtWrite } from './rate_writes.js';
import { parseSoundsGoodCopy } from './sounds_good.js';
import { applyLocal, mergeViews, readLocal, writeLocal, onLocalChange, fieldsForUpload, LOCAL_SEGMENTS } from './localstore.js';
import { photoPathFor, photoSrcset, PHOTO_SIZES_ATTR, SRCSET_FOR_USE } from './photo_sizes.js';
import { DOC_PATH as APP_CONFIG_DOC, isUpdateRequired, withClient } from './update_gate.js';

/* global __COQUINA_CONFIG__ */
const CONFIG = __COQUINA_CONFIG__;

export const isEmulator = !!CONFIG.emulator;
export const appleEnabled = !!CONFIG.appleEnabled;
/** Family on the web: on once the family rules and functions are live (config "familyEnabled": true). */
export const familyEnabled = !!CONFIG.familyEnabled;
/** This site's build stamp (yyyymmddHHMM, UTC; build.mjs), for the minimum-version gate (update_gate.js). */
export const webBuild = Number.isSafeInteger(CONFIG.webBuild) && CONFIG.webBuild > 0 ? CONFIG.webBuild : null;

const app = initializeApp(CONFIG.firebase);

/**
 * App Check (2026-12-02): only when the build has a reCAPTCHA site key (build.mjs, "appCheckSiteKey"); never in the
 * emulator build. Started before Auth, Firestore, Storage and Functions so their first requests can carry a token.
 * The server only LOGS requests without one for now (firebase/functions/lib/appCheck.js), so a browser where reCAPTCHA
 * fails (blocked script, quota) keeps working. A failure here never stops the site.
 */
export const appCheckOn = startAppCheck(CONFIG.appCheck);
function startAppCheck(ac) {
  if (isEmulator || !ac || !ac.siteKey) return false;
  try {
    // A local build against a real project (COQUINA_APPCHECK_DEBUG=1): the SDK prints a debug token to register in the
    // Firebase console (App Check > Apps > web app > Manage debug tokens). Never in a deployed build.
    if (ac.debug) globalThis.FIREBASE_APPCHECK_DEBUG_TOKEN = true;
    const provider = ac.provider === 'v3' ? new ReCaptchaV3Provider(ac.siteKey) : new ReCaptchaEnterpriseProvider(ac.siteKey);
    initializeAppCheck(app, { provider, isTokenAutoRefreshEnabled: true });
    return true;
  } catch (e) {
    console.warn('App Check did not start', e);
    return false;
  }
}

export const auth = getAuth(app);
let cache;
// Delta reads (delta.js) draw the page from this cache, so it must keep every document: no size limit, no clean-up.
// A box of 2,500 recipes is about 8 MB.
let persistent = false;
try {
  cache = persistentLocalCache({ tabManager: persistentMultipleTabManager(), cacheSizeBytes: CACHE_SIZE_UNLIMITED });
  persistent = true;
} catch {
  cache = memoryLocalCache();
}
// The emulator build keeps a memory cache unless its config asks for the real one ("persistentCache": true, tests).
if (isEmulator && !CONFIG.persistentCache) persistent = false;
export const db = initializeFirestore(app, { localCache: persistent ? cache : memoryLocalCache() });
export const storage = getStorage(app);
const functions = getFunctions(app, 'us-central1');

if (isEmulator) {
  const host = location.hostname;
  const p = CONFIG.ports || {};
  connectAuthEmulator(auth, `http://${host}:${p.auth || 9099}`, { disableWarnings: true });
  connectFirestoreEmulator(db, host, p.firestore || 8080);
  connectStorageEmulator(storage, host, p.storage || 9199);
  connectFunctionsEmulator(functions, host, p.functions || 5001);
}

/**
 * The app's own deleteAccount callable (functions/index.js): deletes the caller's cloud data and sign-in. Before App
 * Check is enforced on it (config.js APP_CHECK), the website must be sending tokens (a site key in its build).
 */
export async function deleteAccountNow() {
  return callWithin('deleteAccount', {}, 300000);
}

// ------------------------------------------------------------------ the minimum-version gate (update_gate.js)
let onUpdateRequired = () => {};
/** What to do when a callable answers "this build is too old" (app.js shows the update screen). */
export function setUpdateRequiredHandler(fn) {
  onUpdateRequired = typeof fn === 'function' ? fn : () => {};
}

/** Every callable: the site's build goes along (`_client`, taken off by the server before the function runs). */
async function runCallable(name, data, timeout) {
  try {
    const res = await httpsCallable(functions, name, { timeout })(withClient(data, webBuild));
    return res.data;
  } catch (e) {
    if (isUpdateRequired(e)) onUpdateRequired();
    throw e;
  }
}

/** The server's config/app (the minimum versions), or null where there is none. Throws when it cannot be read. */
export async function readAppConfig() {
  const snap = await Promise.race([
    getDoc(doc(db, APP_CONFIG_DOC)),
    new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), 10000)),
  ]);
  return snap.exists() ? snap.data() : null;
}

/** The provider the person signed in with: 'google.com', 'apple.com' or null. */
export function providerOf(user) {
  return user?.providerData?.[0]?.providerId ?? null;
}
setPersistence(auth, browserLocalPersistence).catch(() => {});

export function watchUser(cb) {
  return onAuthStateChanged(auth, cb);
}

/**
 * Sign-in always opens the provider in its own window (a new tab on a phone) and comes back to this page signed in.
 *
 * Never signInWithRedirect here (2026-12-12): phones used to go that way, and it sent people straight back to the
 * sign-in page. The redirect comes back through recipe-14bb2.firebaseapp.com (the authDomain), which hands the result
 * to this page from storage that Safari, Chrome and Firefox now keep apart for a different site, so the page never saw
 * it. The window flow does not use that storage. Redirect is only safe once authDomain is this site's own address
 * (README, "Live setup" step 5), which needs https://coquina.cooking/__/auth/handler added to the Google web client.
 * A blocked window is reported as auth/popup-blocked; app.js says what to do.
 */
function signInWith(provider) {
  return signInWithPopup(auth, provider);
}

export function signInGoogle() {
  const p = new GoogleAuthProvider();
  p.setCustomParameters({ prompt: 'select_account' });
  return signInWith(p);
}

export function signInApple() {
  const p = new OAuthProvider('apple.com');
  p.addScope('email');
  p.addScope('name');
  return signInWith(p);
}

export async function signOutNow() {
  // Family box photos kept in this browser (family_photos.js) leave with the person.
  try { if (typeof caches !== 'undefined') await caches.delete('coquina-family-photos-v1'); } catch { /* none kept */ }
  return signOut(auth);
}

/**
 * Where a collection lives: [owner] is a uid (-> users/{uid}) or an explicit base path such as `families/{fid}` (the
 * family's shared plan, grocery and wishes use the same document format as the personal ones).
 */
function basePath(owner) {
  return owner.includes('/') ? owner : `users/${owner}`;
}

/**
 * Live documents of {base}/{segment}: calls [onChange] with a Map id -> data (deleted ones left out) on every change,
 * and [onError] if the listener dies. Returns the unsubscribe function. The person's own recipes / plan / pantry /
 * grocery also show what is saved in this browser ("Saved in this browser", localstore.js), laid over the cloud copy.
 */
/**
 * Calls [onSnap] with snapshots of the whole collection at [path], as onSnapshot does. For the `_m`-stamped collections
 * in a browser with a lasting cache, a visit after the first reads only what changed since the last one (delta.js);
 * the snapshots then come from the browser's cache, which the narrow server listener keeps up to date.
 */
/** Documents the server has sent these listeners, as Firestore bills them (a diagnostic for cost checks). */
const billed = (n) => { globalThis.__coquinaReads = (globalThis.__coquinaReads || 0) + n; };

/**
 * The sync clock (sync_clock.js, SY-1): every stamp this site writes is its tick, i.e. this computer's clock corrected
 * by what the server's `_m` says about it. Fed by every server snapshot below and by this site's own writes.
 */
export const syncClock = SyncClock.device();
/** Full doc path -> {sent: this computer's time when pushFields sent a write to it, ts: its stamps}, until it comes back. */
const ownWrites = new Map();

/** A snapshot that came from the server: its changed documents' `_m` are evidence for the sync clock. */
function feedFromServer(path, snap) {
  if (snap.metadata.fromCache) return;
  const docs = [];
  for (const c of snap.docChanges()) {
    if (c.type !== 'removed' && !c.doc.metadata.hasPendingWrites) docs.push({ id: c.doc.id, data: c.doc.data() });
  }
  if (docs.length) feedClock(syncClock, path, docs, ownWrites);
}

function listenCloud(path, onSnap, onError) {
  const col = collection(db, path);
  if (!persistent || !DELTA_READ.test(path)) {
    return onSnapshot(col, { includeMetadataChanges: false }, (snap) => {
      if (DELTA_READ.test(path)) feedFromServer(path, snap);
      onSnap(snap);
    }, onError);
  }
  const unsubs = [];
  let stopped = false;
  const stopAll = () => { for (const u of unsubs.splice(0)) u(); };
  const remember = (mark, n, full) => writeCursor(localStorage, path, { s: mark?.s ?? 0, ns: mark?.ns ?? 0, n, full });

  const full = () => {
    stopAll();
    let fullAt = null;
    let shown = false;
    // With metadata changes: when the server only confirms what the cache already showed, that is the one snapshot
    // saying "from the server now", and the whole read must be noted even then.
    unsubs.push(onSnapshot(col, { includeMetadataChanges: true }, (snap) => {
      if (stopped) return;
      if (!shown || snap.docChanges().length > 0) onSnap(snap);
      shown = true;
      if (snap.metadata.fromCache || snap.metadata.hasPendingWrites) return;
      feedFromServer(path, snap);
      billed(fullAt === null ? Math.max(1, snap.size) : snap.docChanges().length);
      // The first answer from the server holds every document: the whole read is done.
      fullAt ??= Date.now();
      remember(newestStamp(snap.docs.map((d) => d.data())), snap.size, fullAt);
    }, onError));
  };

  const delta = (cursor) => {
    let checked = false;
    let n = cursor.n;
    let mark = { s: cursor.s, ns: cursor.ns };
    let first = true;
    unsubs.push(onSnapshot(col, { source: 'cache', includeMetadataChanges: false }, (snap) => {
      if (stopped) return;
      if (!checked) {
        checked = true;
        // Fewer documents here than the last visit saw: the browser's cache was cleared or trimmed. Read it whole.
        if (snap.size < cursor.n) {
          writeCursor(localStorage, path, null);
          full();
          return;
        }
      }
      if (snap.size !== n) {
        n = snap.size;
        remember(mark, n, cursor.full);
      }
      onSnap(snap);
    }, onError));
    // At or after the mark: the newest document seen comes again (one read), and nothing stamped in the same instant
    // can be skipped.
    unsubs.push(onSnapshot(query(col, where('_m', '>=', new Timestamp(cursor.s, cursor.ns))), { includeMetadataChanges: true }, (snap) => {
      if (stopped || snap.metadata.fromCache || snap.metadata.hasPendingWrites) return;
      feedFromServer(path, snap);
      billed(first ? Math.max(1, snap.size) : snap.docChanges().length);
      first = false;
      mark = laterOf(mark, newestStamp(snap.docs.map((d) => d.data())));
      remember(mark, n, cursor.full);
    }, onError));
  };

  const plan = planFor(readCursor(localStorage, path), Date.now());
  if (plan.mode === 'delta') delta(plan.cursor);
  else full();
  return () => { stopped = true; stopAll(); };
}

export function watchCollection(owner, segment, onChange, onError) {
  const path = `${basePath(owner)}/${segment}`;
  const personal = personalGated(path);
  let cloud = new Map();
  let meta;
  const emit = () => onChange(personal ? mergeViews(cloud, readLocal(personal.uid, segment)) : cloud, meta);
  const unsubCloud = listenCloud(path, (snap) => {
    const out = new Map();
    const raw = new Map();
    for (const d of snap.docs) {
      const data = d.data();
      raw.set(d.id, data);
      if (isLive(data)) out.set(d.id, { ...data, id: d.id });
    }
    cloud = out;
    meta = snap.metadata;
    if (personal) cloudCopies.set(path, raw);
    emit();
  }, onError);
  if (!personal) return unsubCloud;
  const unsubLocal = onLocalChange((u, seg) => { if (u === personal.uid && seg === segment) emit(); });
  return () => { unsubCloud(); unsubLocal(); };
}

/** users/{uid}/{recipes|plan|pantry|grocery} -> {uid}; anything else (families, groups...) -> null. */
function personalGated(path) {
  const m = /^users\/([^/]+)\/([a-z]+)$/.exec(path);
  return m && SYNC_GATED.includes(m[2]) ? { uid: m[1], segment: m[2] } : null;
}

/** The last cloud snapshot of each personal gated collection, deleted docs included (the base for a local edit). */
const cloudCopies = new Map();

/** The uid whose recipes / plan / pantry / grocery save in this browser, or null (they save to the cloud). */
let localUid = null;
const localModeListeners = new Set();
export function setLocalMode(uid) {
  if (localUid === uid) return;
  localUid = uid;
  for (const fn of localModeListeners) fn(uid);
}
export function localModeUid() { return localUid; }
/** [fn](uid|null) when saving switches between this browser and the cloud. */
export function onLocalMode(fn) { localModeListeners.add(fn); }

/** Saves one document of the person's own gated collections in this browser (localstore.js applyLocal). */
function pushLocal(uid, segment, id, fields) {
  const docs = readLocal(uid, segment);
  const current = docs[id] || cloudCopies.get(`users/${uid}/${segment}`)?.get(id) || null;
  const path = `users/${uid}/${segment}/${id}`;
  if (fields[DELETED_FIELD] === true && current) rememberCleared(path, contentOf(current, tombstoneSpecFor(`users/${uid}/${segment}`)));
  const next = applyLocal(current, fields, syncClock.tick(), tombstoneSpecFor(`users/${uid}/${segment}`));
  if (!next) return null;
  writeLocal(uid, segment, { ...docs, [id]: next });
  return next;
}

/**
 * The person got a pack (or turns out to be on the family allowlist): every document saved in this browser goes up to
 * their account, through the same pushFields as any edit, and leaves this browser once the server has it. Returns the
 * number moved; throws (keeping what wasn't moved) if the server refuses or the connection drops.
 */
export async function moveLocalToCloud(uid) {
  if (localUid === uid) setLocalMode(null);
  let moved = 0;
  for (const seg of LOCAL_SEGMENTS) {
    const docs = readLocal(uid, seg);
    const done = [];
    for (const [id, d] of Object.entries(docs)) {
      // A recipe made and deleted here, never in the cloud: nothing to send.
      if (isLive(d) || cloudCopies.get(`users/${uid}/${seg}`)?.has(id)) {
        await pushFields(uid, seg, id, fieldsForUpload(d));
        if (isLive(d)) moved += 1;
      }
      done.push(id);
    }
    const left = readLocal(uid, seg);
    for (const id of done) if (JSON.stringify(left[id]) === JSON.stringify(docs[id])) delete left[id];
    writeLocal(uid, seg, left);
  }
  return moved;
}

/**
 * Can this account save its own recipes etc. to the cloud? Deleting a document that does not exist is a write the sync
 * gate checks, and it changes nothing either way. true / false, or null when the answer didn't come (offline).
 */
export async function probeCloudSync(uid) {
  try {
    await Promise.race([
      deleteDocHard(doc(db, `users/${uid}/grocery/_coquinaSyncProbe`)),
      new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), 15000)),
    ]);
    return true;
  } catch (e) {
    return e?.code === 'permission-denied' ? false : null;
  }
}

/** One document, live; [onChange] gets its data or null. */
export function watchDoc(path, onChange, onError) {
  return onSnapshot(doc(db, path), (snap) => onChange(snap.exists() ? snap.data() : null), onError);
}

/**
 * Writes [fields] to {base}/{segment}/{id} the way the phone does: one transaction that reads the document, stamps
 * each changed field in `_ts`, and sets only those with merge (FirestoreFieldSync.push).
 */
/** Shopping mode (2026-12-03): the family's list lines this browser put there itself (their addedBy may be missing
 * while the server doesn't take the field yet), so they never pop up as someone else's add (shopping_live.js). */
export const ownListAdds = new Set();

const FAMILY_GROCERY = /^families\/[^/]+\/grocery$/;

export async function pushFields(owner, segment, id, fieldsAsked, { noAddedBy = false } = {}) {
  const colPath = `${basePath(owner)}/${segment}`;
  const path = `${colPath}/${id}`;
  // Undo right after a delete ({isDeleted: false}): the delete cleared the content, so it comes back with the flag.
  const fields = fieldsAsked[DELETED_FIELD] === false && recentlyCleared.has(path)
    ? { ...recentlyCleared.get(path), ...fieldsAsked } : fieldsAsked;
  const personal = personalGated(colPath);
  if (personal && personal.uid === localUid) return pushLocal(personal.uid, segment, id, fields);
  const ref = doc(db, path);
  const docPath = path;
  const delta = DELTA_SYNCED.test(colPath);
  // A delete (privacy, 2026-12-02): the tombstone keeps no content (model.js tombstoneWrite), where the rules let it.
  const spec = fields[DELETED_FIELD] === true ? tombstoneSpecFor(colPath) : null;
  const sent = syncClock.wallNow();
  let stamped = false;
  try {
    return await runTransaction(db, async (tx) => {
      const snap = await tx.get(ref);
      const remote = snap.exists() ? snap.data() : null;
      // The server copy's `_m` was the server's time at its last write: this computer's clock is at least that far on.
      const m = remote ? modifiedMillis(remote._m) : null;
      if (m !== null) syncClock.sawServerTime(m, syncClock.wallNow());
      if (spec && remote) rememberCleared(path, contentOf(remote, spec));
      const now = syncClock.tick();
      // Shopping mode (2026-12-03): a NEW line on the family's list says who added it (addedBy, the app's core
      // GroceryItem.addedBy), so the others' Shopping mode can say "Sarah added eggs".
      const me = auth.currentUser?.uid;
      const stamp = !noAddedBy && !spec && !remote && me && FAMILY_GROCERY.test(colPath) && typeof fields.name === 'string'
        && fields.name && fields.isDeleted !== true && !('addedBy' in fields);
      if (stamp) { stamped = true; ownListAdds.add(id); }
      const write = spec ? tombstoneWrite(remote, spec, now) : stampedWrite(remote, stamp ? { ...fields, addedBy: me } : fields, now);
      // Delta sync (app 1.0.36): phones re-read only documents whose `_m` (server time of the last write) is newer than
      // their last sync, so every write to these collections stamps it in the same set. `_m` stays the server's
      // timestamp (serverTimestamp()), never this computer's time.
      if (write) tx.set(ref, delta ? { ...write, _m: serverTimestamp() } : write, { merge: true });
      // prior: the `_m` this write replaces, its token (only a copy with a later `_m` is its echo; sync_clock.js).
      if (write && delta) ownWrites.set(docPath, { sent, ts: write._ts, prior: m });
      return write;
    });
  } catch (e) {
    ownWrites.delete(docPath);
    // Until the server's rules take addedBy (their own PR), a line that carries it is refused whole: it goes again
    // without it, so the list never stops saving (the others then see "Someone added").
    if (e?.code === 'permission-denied' && stamped) return pushFields(owner, segment, id, fieldsAsked, { noAddedBy: true });
    // "Cloud sync needs a pack" (firestore.rules sync gate): the server refuses saves to the person's own recipes,
    // plan, pantry and grocery when no pack is on the account. Say so once, plainly, instead of a connection error.
    // With "Saved in this browser" the save is kept here instead, and saving switches to this browser from now on.
    if (e?.code === 'permission-denied' && personal) {
      syncRefused();
      if (personal.uid === auth.currentUser?.uid) {
        setLocalMode(personal.uid);
        return pushLocal(personal.uid, segment, id, fields);
      }
      e.handled = true;
    }
    throw e;
  }
}

/** Collections the phones read by `_m` (delta sync): users/{uid}/recipes|pantry|plan|grocery, families/{fid}/plan|grocery,
 * and the family pantry (2026-12-01), which the phones listen to by `_m` too; and (db review CP-4) the family's meal wishes
 * and recipe snapshots. */
const DELTA_SYNCED = /^(users\/[^/]+\/(recipes|pantry|plan|grocery)|families\/[^/]+\/(plan|grocery|pantry|mealWishes|recipes))$/;

/** The collections the server's sync gate covers (keep in step with firestore.rules mayCloudSync). */
export const SYNC_GATED = ['recipes', 'plan', 'pantry', 'grocery'];

let refusedListeners = [];
/** [fn] runs when the server first refuses a save because the account has no pack. */
export function onSyncRefused(fn) { refusedListeners.push(fn); }
function syncRefused() {
  globalThis.__coquinaRefusedAt = Date.now();
  for (const fn of refusedListeners) fn();
}

/** The account's Advanced features switches (users/{uid}/settings/advanced; the app reads the same doc). */
export function watchAdvanced(uid, onChange) {
  return watchDoc(`users/${uid}/settings/advanced`, (d) => onChange(d), () => onChange(null));
}

/** Saves the account's switches: {enabled: bool, off: 'cleanUp,snap'}. */
export function saveAdvanced(uid, { enabled, off }) {
  return setDoc(doc(db, `users/${uid}/settings/advanced`), { enabled: !!enabled, off: String(off || ''), updatedAt: serverTimestamp() }, { merge: true });
}

/** Experience (2026-12-01, app Settings > Experience): saves the hidden list with the switches the app keeps beside it,
 *  the same {enabled, off, experience, updatedAt} the app's advancedAccount.ts writes. [experience] is the encoded
 *  hidden list ('' = chosen, nothing hidden); [enabled] the advanced main switch; [off] its one-by-one list. */
export function saveExperience(uid, { experience, enabled, off }) {
  return setDoc(doc(db, `users/${uid}/settings/advanced`),
    { enabled: !!enabled, off: String(off || ''), experience: String(experience ?? ''), updatedAt: serverTimestamp() }, { merge: true });
}

/** "Shopping partner links" (2026-12-03): {partnerLinks: bool} in the same doc, written on its own (the app's
 *  PartnerLinkSync writes the same), so it never holds up the other switches. */
export function savePartnerLinks(uid, on) {
  return setDoc(doc(db, `users/${uid}/settings/advanced`), { partnerLinks: !!on, updatedAt: serverTimestamp() }, { merge: true });
}

/** The person's stores (users/{uid}/settings/stores; the app reads and writes the same doc; src/stores_sync.js). */
export function watchStores(uid, onChange) {
  return watchDoc(`users/${uid}/settings/stores`, (d) => onChange(d), () => onChange(null));
}

/** Writes some stores' fields with their stamps ({key: {name, _ts: {name}}}, from stores_sync.js), merged in. */
export function saveStores(uid, stores) {
  return setDoc(doc(db, `users/${uid}/settings/stores`), { v: 1, stores, updatedAt: serverTimestamp() }, { merge: true });
}

/** The person's action ledger (users/{uid}/entitlements/actions; readable by them, written only by the server). */
export function watchEntitlement(uid, onChange) {
  return watchDoc(`users/${uid}/entitlements/actions`, (d) => onChange(d), () => onChange(null));
}

export async function createDoc(owner, segment, fields) {
  const id = newId();
  await pushFields(owner, segment, id, fields);
  return id;
}

/** A soft delete: the tombstone, with the content cleared (model.js tombstoneWrite). An Undo that writes
 * {isDeleted: false} soon after puts the content back (pushFields). */
export function deleteDoc(owner, segment, id) {
  return pushFields(owner, segment, id, { isDeleted: true });
}

const DELETED_FIELD = 'isDeleted';
/** path -> the content the last delete of it cleared in this tab, for Undo (the newest 200). */
const recentlyCleared = new Map();
function rememberCleared(path, content) {
  recentlyCleared.delete(path);
  recentlyCleared.set(path, content);
  while (recentlyCleared.size > 200) recentlyCleared.delete(recentlyCleared.keys().next().value);
}

/** Calls one of the app's callable functions (us-central1) and returns its data. */
export async function call(name, data = {}) {
  return runCallable(name, data, 60000);
}

// ------------------------------------------------------------------ advanced features (the app's cloud.ts pieces)
// Todd (2026-12-02): "AI features should come to the website". The app's core (ai_core.js) does the asking; these are
// the same Firebase calls the app's services/cloud.ts makes for it.

/** Any callable with its own deadline ([timeoutMs]); a failure is thrown as the SDK gives it ({code, details}). */
export async function callWithin(name, data, timeoutMs) {
  return runCallable(name, data, timeoutMs);
}

/** The app's agreementsRemote: the person's own users/{uid} doc (AI consent: aiConsentVersion, aiConsentAt). */
export const agreementsRemote = {
  read: async (uid) => (await getDoc(doc(db, `users/${uid}`))).data() ?? null,
  write: (uid, a) => setDoc(doc(db, `users/${uid}`), { [a.versionField]: a.version, [a.atField]: serverTimestamp() }, { merge: true }),
};

/** The app's ConsentRemote: users/{uid}/consents/{id} (the Adapt disclaimer), read from the server and created once,
 *  stamped with the server's time (firestore.rules: create-only). */
export const consentRemote = {
  exists: async (uid, id) => (await getDocFromServer(doc(db, `users/${uid}/consents/${id}`))).exists(),
  create: (uid, id, fields) => setDoc(doc(db, `users/${uid}/consents/${id}`), { ...fields, acceptedAt: serverTimestamp() }),
};

/**
 * Shares a recipe snapshot with the family: families/{fid}/recipes/{recipeId} (set, merge), keyed by the sharer's own
 * box id, which family plan entries and meal wishes point at (REVISED family model, 2026-11-27 16:40Z).
 */
export function shareRecipe(fid, recipeId, snapshot, sharedBy) {
  const sharedAt = Date.now();
  // The whole copy (2026-12-02, model.js snapshotCopy) counts only while its `at` is this sharedAt.
  const body = { id: recipeId, ...snapshot, sharedBy, sharedAt };
  if (snapshot && snapshot.copy) body.copy = withCopyAt(snapshot.copy, sharedAt);
  // `_m`: readers ask for these by it (db review CP-4).
  return setDoc(doc(db, `families/${fid}/recipes/${recipeId}`), { ...body, _m: serverTimestamp() }, { merge: true });
}

// ------------------------------------------------------------------ groups (cooking classes etc.; app GroupDocs)

/** The person's groups, live (groups where memberUids contains them). */
export function watchGroups(uid, onChange, onError) {
  return onSnapshot(query(collection(db, 'groups'), where('memberUids', 'array-contains', uid)), (snap) => {
    onChange(new Map(snap.docs.map((d) => [d.id, { ...d.data(), id: d.id }])));
  }, onError);
}

/** In-app invites addressed to [uid] (2026-12-01): 'groupInvites' or 'familyInvitesTo'; written only by the server. */
export function watchInvites(uid, coll, onChange) {
  return onSnapshot(query(collection(db, coll), where('toUid', '==', uid)),
    (snap) => onChange(snap.docs.map((d) => ({ ...d.data(), id: d.id }))), () => onChange([]));
}

/** "No thanks", or done after joining: the invitee deletes their own invite (the rules allow only them). */
export function dismissInvite(coll, id) {
  return deleteDocHard(doc(db, coll, id));
}

const INVITE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const INVITE_DAYS = 30;
export function newInviteCode() {
  const b = crypto.getRandomValues(new Uint8Array(8));
  return [...b].map((x) => INVITE_ALPHABET[x % INVITE_ALPHABET.length]).join('');
}

/** Creates a group the way the app does (GroupDocs.groupData + inviteData, one batch). Returns its id. */
export async function createGroup(name, me) {
  const id = newId();
  const code = newInviteCode();
  const expires = Timestamp.fromMillis(Date.now() + INVITE_DAYS * 86400000);
  const batch = writeBatch(db);
  batch.set(doc(db, `groups/${id}`), {
    name, ownerUid: me.uid,
    members: { [me.uid]: { name: me.name, photoUrl: me.photoUrl || null, role: 'owner', joinedAt: Timestamp.now() } },
    memberUids: [me.uid], inviteCode: code, inviteExpiresAt: expires, createdAt: serverTimestamp(),
  });
  batch.set(doc(db, `invites/${code}`), { groupId: id, createdBy: me.uid, expiresAt: expires, createdAt: serverTimestamp() });
  await batch.commit();
  return id;
}

/** The owner's fresh invite code (old one retired), like the app's replaceInvite. */
export async function rotateGroupInvite(group, me) {
  const code = newInviteCode();
  const expires = Timestamp.fromMillis(Date.now() + INVITE_DAYS * 86400000);
  const batch = writeBatch(db);
  batch.update(doc(db, `groups/${group.id}`), { inviteCode: code, inviteExpiresAt: expires });
  if (group.inviteCode && group.inviteCode !== code) batch.delete(doc(db, `invites/${group.inviteCode}`));
  batch.set(doc(db, `invites/${code}`), { groupId: group.id, createdBy: me, expiresAt: expires, createdAt: serverTimestamp() });
  await batch.commit();
  return code;
}

/** A member (not the owner) leaves: their own entry goes, nothing else changes. */
export function leaveGroup(groupId, me) {
  return updateDoc(doc(db, `groups/${groupId}`), { [`members.${me}`]: deleteField(), memberUids: arrayRemove(me) });
}

/** The owner deletes a group once they are its only member. */
export async function deleteGroup(group) {
  const batch = writeBatch(db);
  batch.delete(doc(db, `groups/${group.id}`));
  if (group.inviteCode) batch.delete(doc(db, `invites/${group.inviteCode}`));
  await batch.commit();
}

export function renameGroup(groupId, name) {
  return updateDoc(doc(db, `groups/${groupId}`), { name });
}

/** A group's shared recipe copies, live. */
export function watchGroupRecipes(groupId, onChange, onError) {
  return watchCollection(`groups/${groupId}`, 'recipes', onChange, onError);
}

/** A family's name (the only family field  a member may write from a client). */
export async function renameFamily(fid, name) {
  return updateDoc(doc(db, `families/${fid}`), { name });
}
const photoUrls = new Map();
/** Storage refused a thumbnail (storage.rules from before thumbnails): originals only for this visit. */
let thumbsOff = false;

/** The download address of one of my own Storage objects, asked for once a visit. Firebase keeps one token per object,
 * so it is the same address every time and the browser's cache (a year, immutable) works. */
function urlOfPath(path) {
  if (photoUrls.has(path)) return photoUrls.get(path);
  const promise = getDownloadURL(storageRef(storage, path)).catch((e) => {
    if (e?.code === 'storage/unauthorized' && path.endsWith('.webp')) thumbsOff = true;
    return null;
  });
  photoUrls.set(path, promise);
  return promise;
}

/** My own backed-up photo's path, or null (Storage lets only the owner read one, so a group copy's is not asked for). */
function ownPhotoRef(recipe) {
  const r = recipe.photoRef;
  if (typeof r !== 'string' || !r) return null;
  const me = auth.currentUser?.uid;
  return me && r.startsWith(`users/${me}/`) ? r : null;
}

/**
 * A recipe's photo to show: an http(s) URL as is, else its backed-up copy (photoRef), else null. Storage lets only
 * the owner read a backed-up photo, so a ref under someone else's folder (a group's shared copy) is not asked for.
 * size (2026-12-02, photo_sizes.js): 'small' or 'medium' is the server's thumbnail when it has been made, else the
 * original; the default is the original (sharing, export and the cookbook use it).
 */
export async function photoUrlOf(recipe, size = 'original') {
  const p = recipe.photo;
  if (typeof p === 'string' && /^https?:\/\//i.test(p)) return p;
  const r = ownPhotoRef(recipe);
  if (!r) return null;
  if (size !== 'original' && !thumbsOff) {
    const t = photoPathFor(r, size);
    const u = t ? await urlOfPath(t) : null;
    if (u) return u;
  }
  return urlOfPath(r);
}

/**
 * What an <img> shows for a recipe's photo in [use] ('grid' or 'page'): {src, srcset, sizes}, or null for none. The
 * browser picks one address from srcset for the space and the screen, and downloads only that one. A website photo is
 * its own address; a thumbnail not made yet is left out, and with none the original is the src.
 */
export async function photoSourcesOf(recipe, use = 'grid') {
  const p = recipe.photo;
  if (typeof p === 'string' && /^https?:\/\//i.test(p)) return { src: p, srcset: null, sizes: null };
  const r = ownPhotoRef(recipe);
  if (!r) return null;
  const want = SRCSET_FOR_USE[use] || SRCSET_FOR_USE.grid;
  const urls = {};
  await Promise.all(want.map(async (size) => {
    if (size !== 'original' && thumbsOff) return;
    const path = photoPathFor(r, size);
    urls[size] = path ? await urlOfPath(path) : null;
  }));
  const thumbs = want.filter((s) => s !== 'original' && urls[s]);
  if (!thumbs.length) {
    const src = urls.original ?? await urlOfPath(r);
    return src ? { src, srcset: null, sizes: null } : null;
  }
  return { src: urls[thumbs[0]], srcset: photoSrcset(urls), sizes: PHOTO_SIZES_ATTR[use] || PHOTO_SIZES_ATTR.grid };
}

// ------------------------------------------------------------------ family recipe box (Todd, 2026-12-01)

/** The family box's titles, live: families/{fid}/familyBoxIndex/* = {entries: [{i, t, tg?, m?, s?, ph?, by}]} (buckets by id
 * prefix since index v 4; the listener only receives the buckets that changed). */
export function watchFamilyBoxIndex(fid, onChange, onError) {
  return onSnapshot(collection(db, `families/${fid}/familyBoxIndex`), (snap) => onChange(snap.docs.map((d) => d.data())), onError);
}

/**
 * A pulled recipe's photo (base64 JPEG from familyRecipe) backed up in the person's own Storage folder, named as the
 * phones name it (the first 16 bytes of its SHA-256 in hex), so their phones show it too. The photoRef, or null.
 */
export async function backUpPulledPhoto(uid, recipeId, base64) {
  try {
    return await uploadRecipePhoto(uid, recipeId, Uint8Array.from(atob(base64), (c) => c.charCodeAt(0)));
  } catch {
    return null;
  }
}

/**
 * A recipe photo (JPEG bytes) into the person's own Storage folder, where the app's photo backup keeps one (core
 * photo/photoBackup.ts PhotoRefs: users/{uid}/recipes/{recipeId}/{hash}.jpg, the hash the first 16 bytes of the
 * JPEG's SHA-256 in hex; storage.rules allow JPEGs up to 512 KB). Resolves to the photoRef; throws when it can't.
 */
export async function uploadRecipePhoto(uid, recipeId, bytes) {
  if (!bytes.length || bytes.length > 512 * 1024) throw new Error('photo size');
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  const hash = [...digest.subarray(0, 16)].map((b) => b.toString(16).padStart(2, '0')).join('');
  const path = `users/${uid}/recipes/${recipeId}/${hash}.jpg`;
  await uploadBytes(storageRef(storage, path), bytes, { contentType: 'image/jpeg', cacheControl: 'private, max-age=31536000, immutable' });
  return path;
}

// ------------------------------------------------------------------ your own marks on a family recipe (2026-12-01)

/** Your stars, face, heart and notes on a family recipe, live: users/{uid}/sharedMarks/{key} (the app's SharedMarks). */
export function watchSharedMark(uid, key, onChange) {
  return watchDoc(`users/${uid}/sharedMarks/${key}`, onChange, () => onChange(null));
}

/** All your marks on family and group recipes, live: [onChange] gets doc id -> data (the Recipes list's Favorites and stars). */
export function watchSharedMarks(uid, onChange) {
  return onSnapshot(collection(db, `users/${uid}/sharedMarks`),
    (snap) => onChange(new Map(snap.docs.map((d) => [d.id, d.data()]))), () => onChange(new Map()));
}

/** All of the person's own marks on shared recipes, once: key -> doc data (empty when they can't be read). A copy into
 *  My box takes the copier's own marks with it (2026-12-02), as the app's does. */
export async function readSharedMarks(uid) {
  try {
    const snap = await getDocs(collection(db, `users/${uid}/sharedMarks`));
    return new Map(snap.docs.map((d) => [d.id, d.data()]));
  } catch {
    return new Map();
  }
}

/** One of them, once (null when there is none or it can't be read). */
export async function readSharedMark(uid, key) {
  try {
    const d = await getDoc(doc(db, `users/${uid}/sharedMarks/${key}`));
    return d.exists() ? d.data() : null;
  } catch {
    return null;
  }
}

/** Writes them as the app does (null = nothing left to keep: the doc goes). Merged (2026-12-02): only these five keys,
 *  so the cook history a move into the box brought (written by the server) stays. */
export function saveSharedMark(uid, key, m, withTime = false) {
  const ref = doc(db, `users/${uid}/sharedMarks/${key}`);
  if (!m) return deleteDocHard(ref);
  // Todd (2026-12-06): your time to make it too, only when it changed (firestore.rules sharedMarkOk; 0 and 0 clear it).
  const time = withTime ? { makeSecondsTotal: Math.max(0, Math.trunc(Number(m.makeSecondsTotal) || 0)),
    makeTimedCount: Math.max(0, Math.trunc(Number(m.makeTimedCount) || 0)) } : {};
  return setDoc(ref, { rating: m.rating, easeRating: m.easeRating, favorite: m.favorite, notes: m.notes, ...time, at: Date.now() }, { merge: true });
}

// ------------------------------------------------------------------ Rate's answers (2026-12-02)

/** The person's cook log (users/{uid}/cooks, written by the app's Cook mode): recipe id -> when it was last cooked
 * (epoch ms). Read once; empty when saved in this browser or unreadable. Plan my meals counts a recipe cooked lately
 * as a favorite, as the app's WeekFill does. */
export async function readLastCooked(uid) {
  const out = new Map();
  if (!uid || localModeUid() === uid) return out;
  try {
    const snap = await getDocs(collection(db, `users/${uid}/cooks`));
    for (const d of snap.docs) {
      const id = String(d.get('recipeId') ?? '');
      const at = Number(d.get('cookedAt') ?? 0);
      if (id !== '' && at > 0) out.set(id, Math.max(out.get(id) ?? 0, at));
    }
  } catch {
    // no cook log: nothing counts as cooked lately
  }
  return out;
}

/** The person's own plan entries on recipe [recipeId] (users/{uid}/plan, and any saved in this browser), for when the
 *  family's plan is the one on screen (plan_follow.js). Ids only, deleted ones left out; nothing when it can't be read. */
export async function ownPlanIdsOn(uid, recipeId) {
  const out = new Set();
  if (!uid || !recipeId) return [];
  if (localModeUid() !== uid) {
    try {
      const snap = await getDocs(query(collection(db, `users/${uid}/plan`), where('recipeId', '==', recipeId)));
      for (const d of snap.docs) if (d.get('isDeleted') !== true) out.add(d.id);
    } catch {
      // offline or refused: those stay as they are
    }
  }
  for (const [id, d] of Object.entries(readLocal(uid, 'plan'))) {
    if (isLive(d) && d.recipeId === recipeId) out.add(id);
  }
  return [...out];
}

/** Rate's answers from sinceId on, live (users/{uid}/foodCourt/{yyyy-mm-dd}, the person's own), for Rate and Plan my
 *  meals' "Include Sounds good recipes". [onDays] gets [[dayId, data]] ([] on failure). */
export function watchFoodCourt(uid, sinceId, onDays) {
  return onSnapshot(query(collection(db, `users/${uid}/foodCourt`), where(documentId(), '>=', sinceId)),
    (snap) => onDays(snap.docs.map((d) => [d.id, d.data()])), () => onDays([]));
}

/** A Cooking Class's Sounds good, live (Todd, 2026-12-02): who said it on each shared recipe, from the group's vote copy
 *  (groups/{g}/recipeVotes, soundsGood.{recipeId}.{uid} = when; written by the callable groupSoundsGood). [onMarks] gets
 *  Map recipeId -> {uid: at} (empty on failure). */
export function watchGroupSoundsGood(gid, onMarks) {
  return onSnapshot(collection(db, `groups/${gid}/recipeVotes`),
    (snap) => onMarks(parseSoundsGoodCopy(snap.docs.map((d) => [d.id, d.data()]))), () => onMarks(new Map()));
}

/** One Rate vote (null = taken back), merged into that day's doc exactly as the app writes it (rate_writes.js). */
export function putFoodCourtVote(uid, dayId, key, verdict) {
  const w = foodCourtWrite(uid, dayId, key, verdict, Date.now(), deleteField());
  return setDoc(doc(db, w.path), w.data, { merge: w.merge });
}

// ------------------------------------------------------------------ Cooking Class votes (2026-12-01)

/** A group recipe's votes, live: groups/{g}/recipes/{id}/ratings/{uid} {stars, at}; [onChange] gets uid -> stars. */
export function watchGroupRatings(gid, recipeId, onChange) {
  return onSnapshot(collection(db, `groups/${gid}/recipes/${recipeId}/ratings`),
    (snap) => onChange(votesFrom(snap.docs.map((d) => [d.id, d.data()]))), () => onChange(new Map()));
}

/** Your vote on a group recipe (1..5), once; null when there is none or it can't be read. */
export async function readGroupVote(gid, recipeId, me) {
  try {
    const d = await getDoc(doc(db, `groups/${gid}/recipes/${recipeId}/ratings/${me}`));
    const v = d.exists() ? d.data().stars : null;
    return Number.isInteger(v) && v >= 1 && v <= 5 ? v : null;
  } catch {
    return null;
  }
}

/** Your vote (1..5), or null to take it back. */
export function setGroupVote(gid, recipeId, me, stars) {
  const ref = doc(db, `groups/${gid}/recipes/${recipeId}/ratings/${me}`);
  return stars == null ? deleteDocHard(ref) : setDoc(ref, { stars, at: Date.now() });
}

// ------------------------------------------------------------------ Report and Block (the app's safetyRemote.ts)

/** reports/{autoId}: [fields] from core ContentReports.fields, stamped with the server's time (firestore.rules reportOk
 *  wants createdAt == request.time). Create-only; nobody reads them back but Todd. */
export function sendReport(fields) {
  return addDoc(collection(db, 'reports'), { ...fields, createdAt: serverTimestamp() });
}

/** People this person blocked, live: users/{uid}/blocked/{other} {name, at}; [onChange] gets uid -> name. */
export function watchBlocked(uid, onChange) {
  return onSnapshot(collection(db, `users/${uid}/blocked`), (snap) => {
    const m = new Map();
    for (const d of snap.docs) {
      const name = d.data()?.name;
      m.set(d.id, typeof name === 'string' ? name : '');
    }
    onChange(m);
  }, () => {});
}

export function blockPerson(uid, other, name) {
  return setDoc(doc(db, `users/${uid}/blocked/${other}`), { name, at: serverTimestamp() });
}

export function unblockPerson(uid, other) {
  return deleteDocHard(doc(db, `users/${uid}/blocked/${other}`));
}
