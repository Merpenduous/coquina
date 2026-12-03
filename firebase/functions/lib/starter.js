// One-time starter actions (AI economics review, Todd 2026-12-02: "your recommendations", "Before public launch"):
// "replace demo-only with a one-time 10-action starter after verified sign-in, limited to Haiku and Sonnet features
// and keyed to the existing identity hash so re-installs do not get another". People rarely buy a pack for a feature
// they have not felt; 10 actions cost about 3 cents per new person.
//
//   usage/starter_<identity sha256>     {at, actions}  one per PERSON (quota.identityKey: the verified email, else the
//                                       Google account id). Server only: no rule matches it for clients (the usage rule
//                                       lets a person get only usage/<uid>_YYYY-MM), and deleteAccount keeps it on
//                                       purpose, like usage/id_<sha256>_*, so deleting the account, reinstalling or
//                                       making a new account on the same identity never hands out a second starter.
//                                       Holds no uid and no email: only the hash, in its id.
//   users/{uid}/entitlements/actions    {starterBalance, starterGranted, starterUsed, starterAt}: the account's starter,
//                                       kept APART from balance / bought / used on purpose. Cloud sync and backup
//                                       (firestore.rules mayCloudSync, the app's CloudSyncGate), starting a family
//                                       (families.memberEntitled), family sync and label reads all read bought / used /
//                                       balance, so a starter switches none of them on: it is AI actions only.
//
// Granted here, on the server, the first time a verified account asks getQuota or aiRequest (never from anything the
// client sends). That covers existing accounts too: every verified account that never had one gets it once, pack
// buyers included. Family-allowlist accounts never need one (they spend no actions) and are not given one.
//
// Which features it covers is worked out from the MODEL a request will actually run on (config/ai override, else
// config.js AI_MODELS, else the default; lib/model.js modelFor), not from a list of kinds, so it stays right when a kind
// is moved to another model: Haiku or Sonnet = covered; Opus (today Snap and Adapt) = needs a pack. Label reads,
// learn-format (free, but only with a bought pack) and the natural voice need a bought pack whatever the model.
// Starter actions never expire, like pack actions.
'use strict';

const { STARTER, PATHS } = require('../config');
const quota = require('./quota');
const aiConfig = require('./aiConfig');

/** 'haiku' | 'sonnet' | 'opus' | null for a model id. */
function modelTier(modelId) {
  const m = /^claude-(haiku|sonnet|opus)\b/.exec(String(modelId || ''));
  return m ? m[1] : null;
}

/** The model [kind] runs on with these config/ai [settings] (lib/aiConfig.js modelFor, what aiRequest sends). */
function modelOf(kind, settings) {
  return aiConfig.modelFor(kind, settings || null);
}

/** Kinds that are pack features whatever model they run on. */
const PACK_ONLY_KINDS = Object.freeze(['label', 'voice', 'learnformat']);

/** Does the starter cover a [kind] request today? Pure. 'adaptsave' pays as 'adapt' (index.js adaptSave). */
function covers(kind, settings) {
  const k = kind === 'adaptsave' ? 'adapt' : kind;
  return coversModel(k, modelOf(k, settings));
}

/** The same, for a request already known to run on [modelId]. Pure. */
function coversModel(kind, modelId) {
  const k = kind === 'adaptsave' ? 'adapt' : kind;
  if (PACK_ONLY_KINDS.includes(k)) return false;
  return STARTER.tiers.includes(modelTier(modelId));
}

/** The server kinds the starter covers today, for getQuota (the app and website name them). Pure. */
function coveredKinds(allKinds, settings) {
  return allKinds.filter((k) => covers(k, settings));
}

/** usage/starter_<sha256>: the person's one starter claim. */
function claimId(identityKey) {
  return `starter_${identityKey}`;
}

/** Starter actions left on a ledger doc's data (0 when none). Pure. */
function starterBalanceOf(actionsData) {
  return Math.max(0, Math.floor(Number(actionsData && actionsData.starterBalance) || 0));
}

/**
 * Pure (2026-12-03): the action numbers getQuota sends for a ledger doc's data (users/{uid}/entitlements/actions).
 *
 * Not family: `balance` is every action the person can spend (pack + starter), what every app build gates on and shows;
 * `packBalance` and `starterBalance` say which are which.
 *
 * Family allowlist ([family] true): the family covers every request, so nothing on the ledger is spent while it lasts.
 * `balance` is then the BOUGHT (pack) actions only, kept for later, with `packBalance` the same, and starterBalance is
 * left out on purpose. The app (PacksUi.bought, packages/core billing/packs.ts, since coquina-app #224) and the website
 * (web/src/model.js actionsLine) say "Covered by your family · N bought actions saved for later" from balance less
 * starterBalance, so an account given starter actions before it was allowlisted (the App Review account) must not have
 * them counted as bought. Sending starterBalance instead would also do that for those builds, but every build since
 * the starter (store build 1013 onwards) and the website then add "These are free actions to try." under "Covered by
 * your family" (StarterWords.line / starterLine have no family check), which is not true there. With starterBalance
 * left out, every build and the website show the right words with no client change: builds before #224 never read
 * balance for a family account, #224 and later read it as the bought actions, and no starter line shows. The starter
 * stays on the ledger untouched and comes back in balance if the account leaves the allowlist.
 */
function quotaActions(actionsData, family) {
  const packBalance = Math.max(0, Number(actionsData && actionsData.balance) || 0);
  if (family) return { balance: packBalance, packBalance };
  const starterBalance = starterBalanceOf(actionsData);
  return { balance: packBalance + starterBalance, packBalance, starterBalance };
}

/** Pure: has this ledger had its starter decided (granted, or refused because the identity had one)? */
function decided(actionsData) {
  return !!(actionsData && actionsData.starterAt != null);
}

/**
 * Pure: how one request of [cost] actions is paid. Starter actions go first when the kind is covered (so the free ones
 * are felt first and bought ones are kept), then pack actions. {fromStarter, fromPack}.
 */
function split({ cost, starterBalance, covered }) {
  const c = Math.max(0, Number(cost) || 0);
  const fromStarter = covered ? Math.min(Math.max(0, Number(starterBalance) || 0), c) : 0;
  return { fromStarter, fromPack: c - fromStarter };
}

/** Pure: of [n] actions given back from a request paid {fromStarter, fromPack}, how many go back to each (pack first). */
function giveBackSplit(n, paid) {
  const k = Math.max(0, Math.min(Number(n) || 0, paid.fromStarter + paid.fromPack));
  const toPack = Math.min(k, paid.fromPack);
  return { toPack, toStarter: k - toPack };
}

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December'];

/** The starter pool (config.js AI_LIMITS.starterPool) is used up this month: honest, and nothing is lost. */
function poolMessage(now = new Date()) {
  const reset = quota.resetDate(now);
  return `Free starter actions are resting until ${MONTHS[reset.getUTCMonth()]} ${reset.getUTCDate()}: this month's free `
    + "allowance is used up. Yours don't expire. Packs work as usual: Settings > Advanced features.";
}

const NOT_COVERED_MESSAGE = "Your free starter actions don't cover this feature. Get a pack in Settings > Advanced features.";

/**
 * Grants the starter once per person, if this account has not had it decided yet and the sign-in is verified (an
 * identity key exists). Idempotent and safe to call on every getQuota / aiRequest: after the first decision it costs
 * one read. Never throws (a failed grant just tries again next time).
 * Returns the ledger data as it is afterwards (or null when there is none).
 */
async function ensureStarter(db, FieldValue, auth) {
  const actionsRef = db.doc(PATHS.actions(auth.uid));
  try {
    const snap = await actionsRef.get();
    const data = snap.exists ? snap.data() : null;
    if (decided(data)) return data;
    const key = quota.identityKey(auth.token);
    if (!key) return data; // not verified yet: no starter until a verified sign-in
    const claimRef = db.collection(PATHS.usageCollection).doc(claimId(key));
    return await db.runTransaction(async (tx) => {
      const [a, c] = await Promise.all([tx.get(actionsRef), tx.get(claimRef)]);
      const now = a.exists ? a.data() : null;
      if (decided(now)) return now;
      const stamp = FieldValue.serverTimestamp();
      if (c.exists) {
        // This person had their starter already (another account, or this one before it was deleted).
        const change = { starterGranted: 0, starterBalance: 0, starterAt: stamp, updatedAt: stamp };
        tx.set(actionsRef, change, { merge: true });
        return { ...(now || {}), starterGranted: 0, starterBalance: 0, starterAt: true };
      }
      tx.set(claimRef, { at: stamp, actions: STARTER.actions });
      tx.set(actionsRef, { starterGranted: STARTER.actions, starterBalance: STARTER.actions, starterUsed: 0, starterAt: stamp,
        updatedAt: stamp }, { merge: true });
      return { ...(now || {}), starterGranted: STARTER.actions, starterBalance: STARTER.actions, starterUsed: 0, starterAt: true };
    });
  } catch (e) {
    console.warn('starter grant skipped', (e && e.code) || 'error');
    return null;
  }
}

module.exports = { modelTier, modelOf, covers, coversModel, coveredKinds, claimId, starterBalanceOf, quotaActions, decided, split, giveBackSplit,
  ensureStarter, NOT_COVERED_MESSAGE, PACK_ONLY_KINDS, poolMessage };
