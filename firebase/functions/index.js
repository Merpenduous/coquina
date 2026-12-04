// Coquina Cloud Functions (v2, plain JavaScript, Node 22).
//
// Deployed to recipe-14bb2 by .github/workflows/deploy.yml on every merge to main (functions + firestore.rules).
// Tests run against the emulators as project demo-coquina.
//
//   aiRequest({kind, payload, requestId?})  -> {ok:true, text, remaining}  |  {ok:false, reason, message, remaining, resetsOn}
//   getQuota()                  -> {used, limit, remaining, plus, source: 'family'|null, resetsOn}
//   deleteAccount()             -> {ok:true, deleted:{...counts}}  (all the caller's cloud data, then the Auth user)
//
// All need a signed-in user. App Check is NOT enforced on any callable (AI_ENFORCE_APP_CHECK = false in config.js,
// reused by every callable): Todd's GrapheneOS phone never passes Play Integrity and the website has no App Check.
// Sign-in, the per-account and app-wide spend caps, and the rules are the protection.
// Since 2026-12-02 every callable is made with lib/appCheck.js's onCall, which logs requests without a valid App Check
// token (MONITOR mode, marker `coquina.appcheck`) and can refuse them later by one switch (config.js APP_CHECK).
'use strict';

const { onRequest, HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable (lib/appCheck.js)
const { defineSecret } = require('firebase-functions/params');
const { initializeApp, getApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');

const { AI_LIMITS, AI_KINDS, PATHS, REGION, AI_FUNCTION_TIMEOUT_SECONDS, AI_ENFORCE_APP_CHECK, ADAPT_DISCLAIMER,
  ADAPT_PENDING_HOURS, PAID_LIMITS } = require('./config');
const { randomUUID } = require('node:crypto');
const adaptLib = require('./lib/adapt');
const quota = require('./lib/quota');
const { resolvePlus } = require('./lib/plus');
const { callModel, recheckCached, ModelAnswerError } = require('./lib/model');
const answerCache = require('./lib/answerCache');
const { modelFailure } = require('./lib/aiErrors');
const { getAuth } = require('firebase-admin/auth');
const { getStorage } = require('firebase-admin/storage');
const { deleteUserData, deletePhotosAndUser } = require('./lib/deleteAccount');
const { opsLog, OPS_EVENTS } = require('./lib/opsLog'); // DB review RO-6: structured lines the alert policies match
const ledger = require('./lib/ledger');
const costLog = require('./lib/costLog');
// db review DM-4: the app-wide month counters are sharded (lib/shardedCounter.js).
const counters = require('./lib/shardedCounter');
const aiConfig = require('./lib/aiConfig');
const aiReplies = require('./lib/aiReplies');
const { applyRevenueCatEvent } = require('./lib/revenueCat');
const labelLib = require('./lib/label');
const starterLib = require('./lib/starter'); // one-time starter actions (AI economics review, 2026-12-02)

initializeApp();
const db = getFirestore();

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';

/** Production: true. Emulator: false (no App Check there). Exported for the tests. */
function callableOptions() {
  return { region: REGION, enforceAppCheck: !inEmulator, cors: false };
}

/**
 * What EVERY callable in this codebase uses (families, groups, boxes and boxMarks build the same thing from
 * AI_ENFORCE_APP_CHECK): App Check is off on purpose (why: config.js). Sign-in is still required and the
 * per-account and app-wide spend caps bound the cost. callableOptions() above is the enforced variant, used by none.
 */
function aiCallableOptions() {
  return { ...callableOptions(), enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator };
}

function requireUser(request) {
  if (!request.auth || !request.auth.uid) {
    throw new HttpsError('unauthenticated', 'Sign in to use advanced features.');
  }
  return request.auth;
}

/**
 * Counter docs for one request. userRef = usage/{uid}_YYYY-MM (the app reads it); identityRef =
 * usage/id_<sha256>_YYYY-MM keyed on the person (verified email or Google id), or null when the token has neither.
 * Both carry the monthly `count` plus today's `{day, dayCount}`; the larger of the two is what counts, so deleting
 * the account and signing in again (a new uid) does not reset anything.
 */
function usageRefs(auth, now) {
  const col = db.collection(PATHS.usageCollection);
  const key = quota.identityKey(auth.token);
  return {
    userRef: col.doc(quota.userUsageId(auth.uid, now)),
    identityRef: key ? col.doc(quota.identityUsageId(key, now)) : null,
    globalRef: col.doc(quota.globalUsageId(now)),
    freeGlobalRef: col.doc(quota.freeGlobalUsageId(now)),
  };
}

/** Todd 2026-12-01: this account's month in the cost ledger (lib/costLog.js); its `micros` is what the account cap reads. */
function accountCostRef(uid, now) {
  return db.collection(costLog.COLLECTION).doc(quota.monthKey(now)).collection('people').doc(uid);
}

function countsFrom(snap, now) {
  const d = snap && snap.exists ? snap.data() : null;
  return { month: (d && Number(d.count)) || 0, day: quota.dayCountOf(d, now) };
}

/**
 * Takes what one request costs. Phase 8 (app 1.0.13): family = the old monthly counters (Plus limits); everyone else
 * spends actions from their ledger. There are no free actions (Todd, 2026-11-26).
 * Todd's change (1.0.22): moved out of aiRequest unchanged, so the Save of a "partly" Adapt answer ('adaptsave') pays
 * the same way. Answers {refused} (the ok:false answer to send) or {giveBack, extra, refunded}: giveBack() returns the
 * request, extra = what an ok answer adds (remaining, balance), refunded = the same numbers once given back.
 * AI economics review (Todd 2026-12-02): [opts.model] is the model the request runs on (lib/aiConfig.js modelFor), which
 * sets what a kind like Adapt costs (ledger.actionCost); [opts.cost] overrides it (the Save of a "partly" Adapt answer
 * pays what the answer was priced at). The answer also carries [cost], what was taken (actions, or family uses).
 */
async function takeUses(auth, kind, payload, now, plus, source, bulk = false, opts = {}) {
  const globalRef = db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now));
  const resetsOn = quota.isoDate(quota.resetDate(now));
  let charge; // how to give the request back if the model call fails
  let answerExtra; // what an ok answer adds (remaining, balance)
  let refunded;
  let paidRefs = null; // Todd's change (1.0.25 server): where a paid request's real cost is counted
  let costTaken = 0; // what was taken: actions (pack buyers) or uses (family)
  let starterSpendRef = null; // 2026-12-02: a request the starter alone paid counts its cost here (the starter pool)
  // Tidy in the background (2026-12-02): what was taken, as plain data (giveBackHeld), so a batch job can give it back
  // hours later from another function instance. charge() below is giveBackHeld on it.
  let held = null;
  if (plus && bulk) {
    // Todd's change (2026-12-01): a family Tidy everything request (quota.isBulk) skips the daily cap and the app-wide
    // monthly count, and is counted in bulkCount instead of count/dayCount, so it uses up nobody's day or month. Only
    // the month's spend ceiling stops it (the same check as below).
    // Tidy in the background (2026-12-02): a held batch job says its own count (opts.uses).
    const uses = opts.uses ?? (kind === 'tidybatch' ? ledger.batchSize(payload) : 1);
    const { userRef, identityRef } = usageRefs(auth, now);
    const personRef = accountCostRef(auth.uid, now);
    // Only the spend ceiling stops it, and spend is added after the model answers: a fresh read of the shards is the
    // same check the transaction made (lib/shardedCounter.js).
    const g = await counters.total(db, globalRef);
    const outcome = await db.runTransaction(async (tx) => {
      const personSnap = await tx.get(personRef);
      const c = ledger.caps(g);
      const spent = Number(g.spentMicros) || 0;
      if (spent >= c.spendMicros) return { allowed: false, left: 0 };
      // Todd 2026-12-01: one account's own month cap (AI_LIMITS.accountMonthlyDollars), Tidy everything included.
      const mine = personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0;
      if (quota.accountCapReached(mine)) return { allowed: false, account: true, left: 0 };
      const add = { bulkCount: FieldValue.increment(uses), month: quota.monthKey(now), updatedAt: FieldValue.serverTimestamp() };
      tx.set(userRef, { ...add, plus, uid: auth.uid }, { merge: true });
      if (identityRef) tx.set(identityRef, add, { merge: true });
      counters.add(globalRef, add, tx);
      return { allowed: true, left: Math.min(quota.bulkUsesLeft(spent, c.spendMicros), quota.accountUsesLeft(mine)) };
    });
    if (!outcome.allowed && outcome.account) {
      return { refused: { ok: false, reason: 'limit', message: quota.accountMessage(now), remaining: 0, resetsOn } };
    }
    if (!outcome.allowed) {
      return { refused: { ok: false, reason: 'global', message: quota.globalMessage(now), remaining: 0, resetsOn } };
    }
    held = { branch: 'bulk', uses, userDoc: userRef.id, identityDoc: identityRef ? identityRef.id : null, globalDoc: globalRef.id,
      spendTo: 'global' };
    charge = (n = uses) => giveBackHeld(auth.uid, held, n);
    answerExtra = { remaining: Math.max(0, outcome.left - uses), resetsOn };
    refunded = { remaining: outcome.left, resetsOn };
    costTaken = uses;
  } else if (plus) {
    // A photo scan counts as two uses (Todd's change, app 1.0.10); everything else as one.
    // Todd's change (1.0.38): a batch Clean up counts one use per recipe.
    // AI economics review (2026-12-02): Adapt and Snap count as many uses as they cost in actions on their model.
    const uses = opts.uses != null ? opts.uses : kind === 'tidybatch' ? ledger.batchSize(payload)
      : kind === 'adapt' || kind === 'scan' ? Math.max(1, opts.cost ?? ledger.actionCost(kind, payload, opts.model))
        : (AI_LIMITS.usesPerKind && AI_LIMITS.usesPerKind[kind]) || 1;
    const today = quota.dayKey(now);
    const { userRef, identityRef } = usageRefs(auth, now);
    const personRef = accountCostRef(auth.uid, now);
    // The app-wide count: a fresh read of its shards, and read again inside the transaction (exact) once a count cap
    // is within reach (lib/shardedCounter.js). Spend is added after the model answers, so a fresh read is exact enough.
    const pre = await counters.total(db, globalRef);
    const preCaps = ledger.caps(pre);
    const exact = counters.nearCap(preCaps.count == null ? null : preCaps.count - (Number(pre.count) || 0), uses);
    const outcome = await db.runTransaction(async (tx) => {
      const [userSnap, identitySnap, g, personSnap] = await Promise.all([
        tx.get(userRef), identityRef ? tx.get(identityRef) : Promise.resolve(null),
        exact ? counters.totalTx(tx, globalRef) : pre, tx.get(personRef)]);
      const mine = personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0;
      const u = countsFrom(userSnap, now);
      const id = countsFrom(identitySnap, now);
      const userCount = Math.max(u.month, id.month);
      const dayCount = Math.max(u.day, id.day);
      const globalCount = Number(g.count) || 0;
      const spentMicros = Number(g.spentMicros) || 0;
      const c = ledger.caps(g);
      // App-wide uses left this month: what a family account (no monthly cap of its own) is told it has left. With no
      // count cap (2026-12-01), the uses the spend ceiling still allows.
      const appRoom = c.count == null ? quota.usesLeftBySpend(spentMicros, c.spendMicros) : Math.max(0, c.count - globalCount);
      // Todd 2026-12-01: and never more than this account's own month cap still allows.
      const room = Math.min(appRoom, quota.accountUsesLeft(mine));
      // Needs room for every use it counts as: judged as if the uses before the last one were already spent.
      const decision = quota.decide({ userCount: userCount + uses - 1, globalCount: 0, plus, source,
        dayCount: dayCount + uses - 1, spentMicros: 0 });
      if (!decision.allowed) return { ...decision, userCount, room };
      if ((c.count != null && globalCount + uses > c.count) || spentMicros >= c.spendMicros) {
        return { allowed: false, reason: 'global', limit: decision.limit, userCount, room };
      }
      if (quota.accountCapReached(mine)) return { allowed: false, reason: 'account', limit: decision.limit, userCount, room: 0 };
      const counter = { count: userCount + uses, day: today, dayCount: dayCount + uses, month: quota.monthKey(now),
        updatedAt: FieldValue.serverTimestamp() };
      tx.set(userRef, { ...counter, plus, uid: auth.uid }, { merge: true });
      // The identity doc holds only the hash (in its id) and the counts: no uid, no email.
      if (identityRef) tx.set(identityRef, counter, { merge: true });
      counters.add(globalRef, { count: FieldValue.increment(uses), month: quota.monthKey(now),
        updatedAt: FieldValue.serverTimestamp() }, tx);
      return { ...decision, userCount: userCount + uses, room: room - uses };
    });
    // Uses left this month (+ [back] given back): to the person's cap, or with none (family) to the app-wide count.
    const left = (back = 0) => Math.max(0, (outcome.limit == null ? outcome.room : outcome.limit - outcome.userCount) + back);
    if (!outcome.allowed && outcome.reason === 'account') {
      return { refused: { ok: false, reason: 'limit', message: quota.accountMessage(now), remaining: 0, resetsOn } };
    }
    if (!outcome.allowed) {
      const message = outcome.reason === 'global' ? quota.globalMessage(now)
        : outcome.reason === 'daily' ? quota.dailyMessage(outcome.dailyLimit)
          : quota.limitMessage(outcome.limit, now);
      return { refused: { ok: false, reason: outcome.reason, message, remaining: left(), resetsOn } };
    }
    // giveBack(n) returns n of the uses (a batch Clean up gives back the recipes it left unchanged); default all.
    held = { branch: 'plus', uses, userDoc: userRef.id, identityDoc: identityRef ? identityRef.id : null, globalDoc: globalRef.id,
      spendTo: 'global' };
    charge = (n = uses) => giveBackHeld(auth.uid, held, n);
    answerExtra = { remaining: left(), resetsOn };
    refunded = { remaining: left(uses), resetsOn };
    costTaken = uses;
  } else {
    // Todd 2026-12-01: a label read costs 1 action on the read that starts each block of AI_LIMITS.labelReadsPerAction
    // and 0 on the rest (lib/label.js); worked out inside the transaction from the ledger's labelReads.
    const isLabel = kind === 'label';
    // AI economics review (2026-12-02): the price follows the model this request runs on (Adapt: 2 on Opus, 1 else);
    // learnformat is free (0) but, like label reads, only for someone who has bought a pack.
    const needsPack = isLabel || kind === 'learnformat';
    let cost = isLabel ? 1 : (opts.cost ?? ledger.actionCost(kind, payload, opts.model));
    // AI economics review (2026-12-02): the one-time starter (lib/starter.js) pays first when it covers the model this
    // request runs on; pack actions pay the rest. [opts.starterCovered] comes from the caller.
    const wantsStarter = !needsPack && opts.starterCovered === true;
    const actionsRef = db.doc(PATHS.actions(auth.uid));
    // Todd's change (1.0.25 server): paid requests skip the $50 free/family cap and meet the paid backstops instead.
    paidRefs = {
      month: db.collection(PATHS.usageCollection).doc(ledger.paidUsageId(quota.monthKey(now))),
      user: db.collection(PATHS.usageCollection).doc(ledger.paidUserUsageId(auth.uid, quota.dayKey(now))),
    };
    const personRef = accountCostRef(auth.uid, now);
    // The paid month's spend: sharded, and added after the model answers, so a fresh read outside the transaction is
    // the same check (lib/shardedCounter.js).
    const paidMonth = await counters.total(db, paidRefs.month);
    // DB review CP-1: the paid month cap grows with this month's net pack revenue (usage/_global packNetMicros). Read
    // outside the transaction as the shard total (DM-4): packNetMicros / packActions / bonusMicros stay on the base doc
    // (the RevenueCat webhook's rare writes), which the total includes, and the count's shards add to it.
    const globalNow = await counters.total(db, globalRef);
    const monthCapMicros = ledger.paidCapMicros(globalNow);
    // Packs-only economics review (2026-12-02): every starter action together meets its own month pool
    // (AI_LIMITS.starterPool, ledger.starterCapMicros); once it is used up, starter actions rest until next month and
    // only pack actions pay. Spend is added after the model answers, so a fresh read is the same check.
    const starterRef = db.collection(PATHS.usageCollection).doc(ledger.starterUsageId(quota.monthKey(now)));
    const poolOpen = !wantsStarter ? false
      : (Number((await counters.total(db, starterRef)).spentMicros) || 0) < ledger.starterCapMicros(globalNow);
    const covered = wantsStarter && poolOpen;
    const outcome = await db.runTransaction(async (tx) => {
      const [actionsSnap, userSnap, personSnap] = await Promise.all([
        tx.get(actionsRef), tx.get(paidRefs.user), tx.get(personRef)]);
      const balance = (actionsSnap.exists && Number(actionsSnap.get('balance'))) || 0;
      const actionsData = actionsSnap.exists ? actionsSnap.data() : null;
      const starterBalance = starterLib.starterBalanceOf(actionsData);
      // Todd 2026-12-01 ("anything I have to pay for becomes an advanced feature"): a label read needs a bought pack,
      // checked here on its own because a 0-action read would pass decidePaid's balance check.
      if (isLabel && labelLib.neverPaid(actionsData)) return { allowed: false, reason: 'balance', balance: 0, cost: 1, starterBalance };
      if (needsPack && labelLib.neverPaid(actionsData)) return { allowed: false, reason: 'balance', balance, cost, starterBalance };
      const reads = isLabel ? Math.max(0, Number(actionsData && actionsData.labelReads) || 0) : 0;
      const thisCost = isLabel ? labelLib.readCost(reads) : cost;
      const paid = starterLib.split({ cost: thisCost, starterBalance, covered });
      if (!(thisCost > 0 && paid.fromPack === 0)) {
        // (All from the starter = free use, already checked against the starter pool above, never the paid backstops.)
        // Todd 2026-12-01 ("add a $5 limit to testers"): only test packs = this month's AI_LIMITS.testerMonthlyDollars.
        // A 0-action label read still meets every check below except the balance one (tester cap, paid backstops).
        const decision = ledger.decidePaid({ balance, cost: paid.fromPack,
          paidSpentMicros: Number(paidMonth.spentMicros) || 0,
          userDaySpentMicros: userSnap.exists ? Number(userSnap.get('spentMicros')) || 0 : 0,
          tester: ledger.isTesterOnly(actionsSnap.exists ? actionsSnap.data() : null),
          accountSpentMicros: personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0, monthCapMicros });
        if (!decision.allowed) return { ...decision, balance, cost: thisCost, starterBalance, monthCapMicros };
      }
      const change = { updatedAt: FieldValue.serverTimestamp() };
      // Never balance / used for starter actions: bought / used / balance are what cloud sync, families and label reads
      // read as "has a pack" (firestore.rules mayCloudSync, families.memberEntitled; lib/starter.js).
      if (paid.fromPack > 0 || !paid.fromStarter) {
        change.balance = balance - paid.fromPack;
        change.used = FieldValue.increment(paid.fromPack);
      }
      if (paid.fromStarter > 0) {
        change.starterBalance = starterBalance - paid.fromStarter;
        change.starterUsed = FieldValue.increment(paid.fromStarter);
      }
      if (isLabel) change.labelReads = reads + 1;
      tx.set(actionsRef, change, { merge: true });
      counters.add(globalRef, { count: FieldValue.increment(thisCost), month: quota.monthKey(now),
        updatedAt: FieldValue.serverTimestamp() }, tx);
      return { allowed: true, balance: balance - paid.fromPack, starterBalance: starterBalance - paid.fromStarter, paid,
        cost: thisCost, labelReads: reads + 1, monthCapMicros };
    });
    cost = outcome.cost;
    paidRefs.monthCapMicros = outcome.monthCapMicros; // for recordPaidSpend's 80% warning
    // What every app build reads as the person's actions (`balance` / `remaining`, which AiGate gates on): pack actions
    // plus starter actions, so build 1012 and the latest OTA can use the starter too. New builds also get the split.
    const starterOut = (left) => ({ starterBalance: Math.max(0, left || 0) });
    const total = (b, left) => Math.max(0, b) + Math.max(0, left || 0);
    const both = (o) => ({ remaining: total(o.balance, o.starterBalance), balance: total(o.balance, o.starterBalance),
      ...starterOut(o.starterBalance) });
    if (!outcome.allowed && outcome.reason === 'paused') {
      opsLog('WARNING', OPS_EVENTS.PAID_PAUSED, `aiRequest paid backstop reached ${outcome.which}`, { which: outcome.which });
      return { refused: { ok: false, reason: 'paused', message: ledger.PAUSED_MESSAGE, counted: false, ...both(outcome), cost, resetsOn } };
    }
    if (!outcome.allowed && outcome.reason === 'tester') {
      // 'limit' is a reason every app version already shows as a limit with its reset date (no app change needed).
      return { refused: { ok: false, reason: 'limit', message: quota.testerMessage(now), counted: false, ...both(outcome), cost, resetsOn } };
    }
    if (!outcome.allowed) {
      // Starter actions that don't cover this request (or are resting: the month's starter pool is used up) say so.
      const unpaidStarter = outcome.reason === 'balance' && !covered && outcome.starterBalance > 0 && !needsPack;
      const message = outcome.reason === 'global' ? quota.globalMessage(now)
        : unpaidStarter && wantsStarter ? starterLib.poolMessage(now)
          : unpaidStarter ? starterLib.NOT_COVERED_MESSAGE
            : ledger.balanceMessage(outcome.balance + (covered ? outcome.starterBalance : 0), outcome.cost);
      return { refused: { ok: false, reason: outcome.reason, message, ...both(outcome), cost, resetsOn } };
    }
    const paid = outcome.paid;
    // Only the starter paid: its AI cost goes on the starter pool (usage/_starter_YYYY-MM), not on paid use.
    if (paid.fromPack === 0 && paid.fromStarter > 0) {
      paidRefs = null;
      starterSpendRef = starterRef;
    }
    held = { branch: 'paid', cost, paid: { fromStarter: paid.fromStarter, fromPack: paid.fromPack }, isLabel,
      globalDoc: globalRef.id, spendTo: paidRefs ? 'paid' : 'starter',
      ...(paidRefs ? { paidMonthDoc: paidRefs.month.id, paidUserDoc: paidRefs.user.id, monthCapMicros: paidRefs.monthCapMicros }
        : { starterDoc: starterSpendRef.id }) };
    charge = (n = cost) => giveBackHeld(auth.uid, held, n);
    const block = (reads) => (isLabel ? { labelReadsLeftInBlock: labelLib.readsLeftInBlock(reads) } : {});
    answerExtra = { ...both(outcome), ...block(outcome.labelReads) };
    refunded = { ...both({ balance: outcome.balance + paid.fromPack, starterBalance: outcome.starterBalance + paid.fromStarter }),
      ...block(outcome.labelReads - 1) };
    costTaken = cost;
  }
  return { giveBack: charge, extra: answerExtra, refunded, paidRefs, cost: costTaken, starterSpendRef, held };
}

/**
 * Gives back [n] of what takeUses took ([held], its plain-data record; default all of it), exactly as each branch's
 * charge() always did: family bulk uses off bulkCount, family uses off count / dayCount, actions back to the pack first
 * then the starter (and a label read un-counted). Used by aiRequest's charge() and by Tidy in the background, which keeps
 * [held] on the job (tidyJobs) and gives back what a batch did not finish, hours later.
 */
function giveBackHeld(uid, held, n) {
  if (!held) return Promise.resolve();
  const usage = db.collection(PATHS.usageCollection);
  const globalRef = usage.doc(held.globalDoc);
  if (held.branch === 'bulk' || held.branch === 'plus') {
    const k = Math.max(0, Math.min(held.uses, n ?? held.uses));
    if (k <= 0) return Promise.resolve();
    const giveBack = held.branch === 'bulk' ? { bulkCount: FieldValue.increment(-k) }
      : { count: FieldValue.increment(-k), dayCount: FieldValue.increment(-k) };
    return Promise.all([
      usage.doc(held.userDoc).update(giveBack),
      held.identityDoc ? usage.doc(held.identityDoc).update(giveBack) : Promise.resolve(),
      counters.add(globalRef, held.branch === 'bulk' ? giveBack : { count: FieldValue.increment(-k) }),
    ]);
  }
  const back = starterLib.giveBackSplit(n ?? held.cost, held.paid);
  const k = back.toPack + back.toStarter;
  const change = {};
  if (back.toPack > 0) Object.assign(change, { balance: FieldValue.increment(back.toPack), used: FieldValue.increment(-back.toPack) });
  if (back.toStarter > 0) Object.assign(change, { starterBalance: FieldValue.increment(back.toStarter), starterUsed: FieldValue.increment(-back.toStarter) });
  // A label read given back is not a read: the next one is charged (or not) as this one was.
  if (held.isLabel) change.labelReads = FieldValue.increment(-1);
  return Promise.all([
    Object.keys(change).length ? db.doc(PATHS.actions(uid)).update(change) : Promise.resolve(),
    k > 0 ? counters.add(globalRef, { count: FieldValue.increment(-k) }) : Promise.resolve(),
  ]);
}

/**
 * Todd's change (1.0.22): Save of a "partly" Adapt answer (kind 'adaptsave', payload {"token"}): one action (family:
 * one use), no model call. The token is the answer's saveToken (users/{uid}/entitlements/adaptPending, server
 * writes only); paying twice for one token is impossible (a repeat answers ok with nothing taken).
 * AI economics review (Todd 2026-12-02): it costs what the answer was priced at (adaptPending `cost`, from the model
 * that answered: 2 actions on Opus, 1 on Sonnet). A pending answer from before that field = today's Adapt price.
 */
async function adaptSave(auth, payload) {
  const token = adaptLib.saveTokenOf(payload);
  const pendingRef = db.doc(PATHS.adaptPending(auth.uid));
  const now = new Date();
  let pricedAt = null; // the pending answer's cost, when it has one
  const claim = await db.runTransaction(async (tx) => {
    const s = await tx.get(pendingRef);
    const d = s.exists ? s.data() : null;
    if (!token || !d || d.token !== token) return 'expired';
    pricedAt = Number.isInteger(d.cost) && d.cost >= 0 ? d.cost : null;
    if (d.state === 'paid') return 'paid';
    const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : 0);
    if (d.state === 'charging') return now.getTime() - millis(d.updatedAt) > 120000 ? 'expired' : 'busy';
    if (now.getTime() - millis(d.createdAt) > ADAPT_PENDING_HOURS * 3600000) return 'expired';
    tx.update(pendingRef, { state: 'charging', updatedAt: FieldValue.serverTimestamp() });
    return 'claimed';
  });
  const saved = JSON.stringify({ kind: 'adaptsave', saved: true });
  if (claim === 'expired') return { ok: false, reason: 'expired', message: adaptLib.EXPIRED_MESSAGE, counted: false };
  if (claim === 'busy') return { ok: false, reason: 'busy', message: adaptLib.BUSY_MESSAGE, counted: false };
  if (claim === 'paid') return { ok: true, text: saved };
  const reopen = () => pendingRef.update({ state: 'open', updatedAt: FieldValue.serverTimestamp() }).catch(() => {});
  let taken;
  try {
    const { plus, source } = await resolvePlus(db, auth);
    const settings = await aiConfig.aiSettings(db);
    const opts = pricedAt != null ? { cost: pricedAt } : { model: aiConfig.modelFor('adapt', settings) };
    // The starter pays a Save only when Adapt runs on a model it covers (lib/starter.js).
    if (!plus) await starterLib.ensureStarter(db, FieldValue, auth);
    opts.starterCovered = !plus && starterLib.covers('adapt', settings);
    taken = await takeUses(auth, 'adapt', '', now, plus, source, false, opts);
  } catch (e) {
    await reopen();
    throw e;
  }
  if (taken.refused) {
    await reopen();
    return taken.refused;
  }
  await pendingRef.update({ state: 'paid', paidAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
  return { ok: true, text: saved, ...taken.extra };
}

// timeoutSeconds sits above the model client's timeout x (retries + 1) (config.js ANTHROPIC).
// Todd 2026-12-01: a repeat of the same requestId gets the first answer back instead of being charged again
// (lib/aiReplies.js). Requests without one run as before.
// Todd 2026-12-02 ("AI features should come to the website"): the website's origins may call it (CORS), so its recipe
// page asks exactly as the app does. Nothing else changes: sign-in, the ledger, the tester cap, the daily limits, the
// family owner's per-member switch and the spend caps all apply as for the app.
const aiRequest = onCall({ ...aiCallableOptions(), timeoutSeconds: AI_FUNCTION_TIMEOUT_SECONDS, cors: require('./config').WEB_ORIGINS }, async (request) => {
  const auth = requireUser(request);
  return aiReplies.withReplyCache(db, FieldValue, auth.uid, (request.data || {}).requestId, () => handleAiRequest(request));
});

async function handleAiRequest(request) {
  const auth = requireUser(request);
  const data = request.data || {};
  const kind = typeof data.kind === 'string' ? data.kind.trim().toLowerCase() : '';
  // Todd's change (1.0.22): Save of a "partly" Adapt answer pays here, without a model call.
  if (kind === 'adaptsave') return adaptSave(auth, data.payload == null ? '' : String(data.payload).slice(0, 200));
  if (!AI_KINDS.includes(kind)) throw new HttpsError('invalid-argument', 'Unknown AI request.');
  // Todd (2026-11-30): a family owner may switch advanced features off for a member. Nothing is taken.
  if (await require('./families').advancedOffByOwner(auth.uid)) {
    return { ok: false, reason: 'familyOff', message: "Your family's owner has turned advanced features off for you.", counted: false };
  }
  // Todd 2026-12-01: config/ai {off: true} pauses AI without a deploy; nothing is counted (lib/aiConfig.js).
  const settings = await aiConfig.aiSettings(db);
  if (settings.off) return { ok: false, reason: 'paused', message: aiConfig.PAUSED_MESSAGE, counted: false };
  // AI economics review (2026-12-02): the model this request runs on (config/ai override, else the kind's default). It is
  // sent to the model and it sets the price (ledger.actionCost: Adapt 2 actions on Opus, 1 on Sonnet).
  const model = aiConfig.modelFor(kind, settings);
  const payload = data.payload == null ? '' : String(data.payload);
  const maxChars = kind === 'scan' ? AI_LIMITS.scanMaxPayloadChars
    : kind === 'label' ? AI_LIMITS.labelMaxPayloadChars
      : kind === 'learnformat' ? AI_LIMITS.learnFormatMaxPayloadChars : AI_LIMITS.maxPayloadChars;
  if (payload.length > maxChars) throw new HttpsError('invalid-argument', 'That request is too long.');
  // Todd 2026-12-01: a label read is exactly one photo; anything else is refused before anything is counted.
  if (kind === 'label' && labelLib.labelPayloadProblem(payload)) {
    throw new HttpsError('invalid-argument', 'Send one photo of the label.');
  }
  const now = new Date();
  // Todd's change (1.0.22): no Adapt until the person accepted the current disclaimer (the app writes
  // users/{uid}/consents/adapt_v{N} first). Nothing is taken.
  if (kind === 'adapt' && !(await db.doc(PATHS.consent(auth.uid, ADAPT_DISCLAIMER.docId)).get()).exists) {
    return { ok: false, reason: 'consent', message: adaptLib.CONSENT_MESSAGE, counted: false };
  }
  const { plus, source } = await resolvePlus(db, auth);
  const globalRef = db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now));
  // Todd 2026-12-01: at most AI_LIMITS.labelPerDay label reads per account a UTC day, whoever pays.
  const labelDay = kind === 'label' ? await takeLabelDay(auth.uid, now) : null;
  if (labelDay && labelDay.refused) return labelDay.refused;
  // AI economics review (2026-12-02): learning a file layout is free, so it has its own day cap (AI_LIMITS
  // .learnFormatPerDay). Given back only when nothing was sent: a failed answer was still paid for.
  const learnDay = kind === 'learnformat' ? await takeLearnDay(auth.uid, now) : null;
  if (learnDay && learnDay.refused) return learnDay.refused;
  const dayBack = () => Promise.all([labelDay && labelDay.giveBack(), learnDay && learnDay.giveBack()]).catch(() => {});
  // AI economics review (2026-12-02): a verified account gets its one-time starter here if it never had one
  // (lib/starter.js); it pays only when [model] is one the starter covers.
  if (!plus) await starterLib.ensureStarter(db, FieldValue, auth);
  const starterCovered = !plus && starterLib.coversModel(kind, model);
  let taken;
  try {
    taken = await takeUses(auth, kind, payload, now, plus, source, quota.isBulk(data, kind, plus, source), { model, starterCovered });
  } catch (e) {
    await dayBack();
    throw e;
  }
  if (taken.refused) {
    await dayBack();
    return taken.refused;
  }
  const charge = labelDay
    ? (n) => Promise.all([taken.giveBack(n), labelDay.giveBack()])
    : taken.giveBack;
  const answerExtra = taken.extra;

  // The real cost of this call goes on the month's spend (usage/_global_YYYY-MM spentMicros) whether or not the answer
  // passes its checks: the tokens were paid for either way.
  let spend = 0;
  const usages = []; // Todd's change (2026-12-01): every API call's token usage, for the cost ledger (lib/costLog.js)
  const onUsage = ({ model, usage, fallback }) => {
    spend += quota.costMicros(usage, model, fallback);
    usages.push(usage || {});
  };
  // Todd's change (1.0.25 server): a paid request's cost goes on the paid counters (month + this person's day), not on
  // the $50 free/family counter; a warning is logged when a counter passes 80% of its cap.
  // [verdict] (Adapt only): the answer's verdict, so the cost ledger counts "not" answers (given back, still paid for).
  const addSpend = (verdict = null, cache = null) => {
    if (spend <= 0) return Promise.resolve();
    const fail = (e) => console.error('aiRequest spend not recorded', spend, e && e.code);
    // The detailed ledger: who, which feature, how many recipes, which tokens (never the payload or the answer).
    const logged = costLog.recordCost(db, FieldValue, { uid: auth.uid, kind,
      source: taken.paidRefs ? 'paid' : taken.starterSpendRef ? 'starter' : String(source),
      micros: spend, usages, units: kind === 'tidybatch' ? ledger.batchSize(payload) : 1, now, verdict, cache });
    if (taken.starterSpendRef) {
      return Promise.all([counters.add(taken.starterSpendRef, { spentMicros: FieldValue.increment(spend), month: quota.monthKey(now),
        updatedAt: FieldValue.serverTimestamp() }).catch(fail), logged]);
    }
    if (!taken.paidRefs) {
      return Promise.all([counters.add(globalRef, { spentMicros: FieldValue.increment(spend) }).catch(fail), logged]);
    }
    return Promise.all([recordPaidSpend(taken.paidRefs, spend).catch(fail), logged]);
  };

  let text;
  let cacheHit = false;
  try {
    // Todd 2026-12-02 ("build caches"): the same request answered before comes from the answer cache, a label read of a
    // known barcode from the barcode cache, after the same checks as a fresh answer (lib/answerCache.js). Else the model.
    const got = await answerCache.answerVia(db, FieldValue, { kind, model, payload, settings, now, costOf: () => spend,
      ask: () => callModel(kind, payload, onUsage, { model }), recheck: (t) => recheckCached(kind, payload, t) });
    text = got.text;
    cacheHit = got.hit;
    if (cacheHit) await costLog.recordCacheHit(db, FieldValue, { kind, savedMicros: got.savedMicros, now });
    // AI economics review (2026-12-02): every Adapt answer's verdict is counted (aiCosts byKind.adapt.verdicts), so the
    // share of "not" answers (free to the person, a paid model call for Coquina) can be watched (tools/ai-costs.js).
    await addSpend(kind === 'adapt' ? adaptLib.verdictLabel(text) : null, got.cached && !cacheHit ? 'miss' : null);
  } catch (e) {
    await addSpend();
    // Status / stop reason only: never the payload or the answer. A ModelAnswerError's message is always one of our own
    // fixed sentences (which check failed), so it is safe to log.
    console.error('aiRequest model call failed', kind, (e && (e.stopReason || e.status || e.name)) || 'error',
      e instanceof ModelAnswerError ? e.message : '');
    // Give it back: a failed model call (or a refused answer) never costs the person anything.
    await charge().catch(() => {});
    // 1.0.12: say WHY (refused answer vs model down) in details; the code stays `unavailable` for older apps.
    const f = modelFailure(e);
    throw new HttpsError(f.code, f.message, f.details);
  }
  // Todd 2026-12-01: the app's "Read the label" (coquina-app LabelRead.name) uses `text` as the name itself: one plain
  // line, "" when nothing usable was read (the stub too). Still counted: the read was made.
  // Todd 2026-12-01 ("product as the item name, brand in the note"): `text` is the product, `brand` the maker ("" if none).
  let labelBrand;
  let labelCategory;
  if (kind === 'label') {
    const parts = labelLib.answerParts(text);
    text = parts.text;
    labelBrand = parts.brand;
    labelCategory = parts.category;
  }
  // Todd's change (1.0.22): the adapt verdict. "not" = a refusal, "partly" = free until Save; both give the use back.
  if (kind === 'adapt') {
    const v = adaptLib.verdictOf(text);
    if (v && v.verdict === 'not') {
      await charge().catch(() => {});
      return { ok: false, reason: 'notAdaptable', message: adaptLib.notAdaptableMessage(v.reason), why: v.reason,
        counted: false, ...taken.refunded };
    }
    if (v && v.verdict === 'partly') {
      await charge().catch(() => {});
      const saveToken = randomUUID();
      // AI economics review (2026-12-02): `cost` = what Save will take, the price on the model that answered.
      await db.doc(PATHS.adaptPending(auth.uid)).set({ token: saveToken, state: 'open', cost: taken.cost,
        createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
      return { ok: true, text: JSON.stringify({ ...JSON.parse(text), saveToken }), counted: false, ...taken.refunded };
    }
  }
  // Todd 2026-12-02: a cache hit costs what a fresh answer would (CACHE.chargeOnHit); if that is ever switched off,
  // the use is given back here, once. `cached` tells the app (and the tests) where the answer came from.
  const fromCache = cacheHit ? { cached: true } : {};
  if (cacheHit && answerCache.hitIsFree()) {
    await charge().catch(() => {});
    return { ok: true, text, ...(kind === 'label' ? { brand: labelBrand, category: labelCategory } : {}), counted: false,
      ...taken.refunded, ...fromCache };
  }
  // Todd's change (1.0.25): a Clean up answer that changes nothing worth having (every edit was trivial or undone by
  // the checks) is free: the use is given back and the app shows the recipe as already tidy.
  // Todd's change (1.0.26): a "Go further" Simplify pass that changed nothing is free too.
  // Todd 2026-12-01 (item 8): a Standardize that changed nothing is free too.
  if (((kind === 'tidy' || kind === 'simplify') && unchangedAnswer(text)) || (kind === 'standardize' && unchangedAnswer(text))) {
    await charge().catch(() => {});
    return { ok: true, text, counted: false, ...taken.refunded };
  }
  // Todd's change (1.0.38): a batch Clean up costs one use per recipe it changed; recipes left unchanged (or refused
  // by the checks) are given back, and a batch that changed nothing is free.
  if (kind === 'tidybatch') {
    const { total, back } = batchRefund(text);
    if (total > 0 && back >= total) {
      await charge().catch(() => {});
      return { ok: true, text, counted: false, ...taken.refunded };
    }
    if (back > 0) {
      await charge(back).catch(() => {});
      const bump = (o) => ({ ...o, remaining: o.remaining + back, ...(o.balance !== undefined ? { balance: o.balance + back } : {}) });
      return { ok: true, text, ...bump(answerExtra), givenBack: back };
    }
  }
  // AI economics review (2026-12-02): a free request (learnformat) says nothing was counted.
  const free = kind === 'learnformat' && taken.cost === 0 ? { counted: false } : {};
  return { ok: true, text, ...(kind === 'label' ? { brand: labelBrand, category: labelCategory } : {}), ...answerExtra, ...free,
    ...fromCache };
}

/**
 * Todd 2026-12-01: one label read off today's allowance (usage/label_<uid>_<YYYY-MM-DD> {count}). Answers {refused}
 * once AI_LIMITS.labelPerDay reads were made today, else {giveBack} to return it (refused or failed requests).
 */
async function takeLabelDay(uid, now) {
  const ref = db.collection(PATHS.usageCollection).doc(labelLib.dayUsageId(uid, quota.dayKey(now)));
  const allowed = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const count = snap.exists ? Number(snap.get('count')) || 0 : 0;
    if (count >= AI_LIMITS.labelPerDay) return false;
    tx.set(ref, { count: count + 1, day: quota.dayKey(now), updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    return true;
  });
  if (!allowed) {
    // 'daily' is a reason every app version shows as a limit (one that clears tomorrow, so no month date is shown).
    return { refused: { ok: false, reason: 'daily', message: labelLib.DAILY_MESSAGE, counted: false, remaining: 0 } };
  }
  return { giveBack: () => ref.update({ count: FieldValue.increment(-1) }) };
}

const LEARN_DAY_MESSAGE = "You've learned enough file layouts for today. Try again tomorrow. Nothing was used.";
const LEARN_GLOBAL_MESSAGE = 'Learning new file layouts is resting until tomorrow. Try again then. Nothing was used.';

/**
 * AI economics review (Todd 2026-12-02): learning an import file's layout is free to the person, so at most
 * AI_LIMITS.learnFormatPerDay asks per account a UTC day, whoever pays. Counted as `learnCount` on the day's format-saves
 * doc (usage/formats_<uid>_<YYYY-MM-DD>, which saveImportFormat counts `count` on and deleteAccount already removes),
 * and at most AI_LIMITS.learnFormatGlobalPerDay for the whole app (usage/_learnformat_<YYYY-MM-DD> count: rare, one doc).
 * Answers {refused} once the day's asks are used, else {giveBack}.
 */
async function takeLearnDay(uid, now) {
  const day = quota.dayKey(now);
  const ref = db.collection(PATHS.usageCollection).doc(`formats_${uid}_${day}`);
  const globalRef = db.collection(PATHS.usageCollection).doc(`_learnformat_${day}`);
  const outcome = await db.runTransaction(async (tx) => {
    const [snap, g] = await Promise.all([tx.get(ref), tx.get(globalRef)]);
    const count = snap.exists ? Number(snap.get('learnCount')) || 0 : 0;
    if (count >= AI_LIMITS.learnFormatPerDay) return 'mine';
    const all = g.exists ? Number(g.get('count')) || 0 : 0;
    if (all >= AI_LIMITS.learnFormatGlobalPerDay) return 'global';
    tx.set(ref, { learnCount: count + 1, uid, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    tx.set(globalRef, { count: all + 1, day, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    return 'ok';
  });
  if (outcome !== 'ok') {
    if (outcome === 'global') console.warn('aiRequest: the app-wide learnformat day cap is reached');
    // 'daily' is a reason every app version shows as a limit that clears tomorrow (no month date is shown).
    return { refused: { ok: false, reason: 'daily', message: outcome === 'global' ? LEARN_GLOBAL_MESSAGE : LEARN_DAY_MESSAGE,
      counted: false, remaining: 0 } };
  }
  return { giveBack: () => Promise.all([ref.update({ learnCount: FieldValue.increment(-1) }),
    globalRef.update({ count: FieldValue.increment(-1) })]) };
}

async function recordPaidSpend(refs, spend) {
  // DB review CP-1: this month's cap as the request saw it (ledger.paidCapMicros); the base cap if it is missing.
  const month = Number(refs.monthCapMicros) > 0 ? Number(refs.monthCapMicros) : ledger.paidCapMicros(null);
  const day = Math.round(PAID_LIMITS.perUserDailyDollars * 1e6);
  const [m, u] = await Promise.all([counters.total(db, refs.month), refs.user.get()]);
  if (ledger.crossesWarning(Number(m.spentMicros) || 0, spend, month)) {
    opsLog('WARNING', OPS_EVENTS.PAID_80, 'aiRequest paid month spend passed 80% of its cap', { which: 'month', capMicros: month });
  }
  if (ledger.crossesWarning(u.exists ? Number(u.get('spentMicros')) || 0 : 0, spend, day)) {
    opsLog('WARNING', OPS_EVENTS.PAID_80, 'aiRequest one account passed 80% of its paid day cap', { which: 'day', capMicros: day });
  }
  await Promise.all([
    counters.add(refs.month, { spentMicros: FieldValue.increment(spend), updatedAt: FieldValue.serverTimestamp() }),
    refs.user.set({ spentMicros: FieldValue.increment(spend), updatedAt: FieldValue.serverTimestamp() }, { merge: true }),
  ]);
}

/** Recipes in a tidybatch answer, and how many of them were left unchanged or refused (given back). */
function batchRefund(text) {
  try {
    const recipes = JSON.parse(text).recipes;
    if (!Array.isArray(recipes)) return { total: 0, back: 0 };
    return { total: recipes.length, back: recipes.filter((r) => r && (r.unchanged === true || r.refused === true)).length };
  } catch (e) {
    return { total: 0, back: 0 };
  }
}

function unchangedAnswer(text) {
  try { return JSON.parse(text).unchanged === true; } catch (e) { return false; }
}

// Todd (2026-11-30): the website's Account page shows the same count, so its origins may call this (CORS). It only
// reads the caller's own numbers. (aiRequest takes the same origins since 2026-12-02.)
// AI economics review (Todd 2026-12-02): every answer also carries `costs` ({kind: actions}, ledger.kindCosts), the price
// of each single-request feature on the model it runs on right now (config/ai included), so the app and the website show
// the right cost before the tap ("Adapt: 2 actions") and a config/ai switch needs no app update. Older apps ignore it.
const getQuota = onCall({ ...aiCallableOptions(), cors: require('./config').WEB_ORIGINS }, async (request) => {
  const [answer, settings] = await Promise.all([quotaFor(request), aiConfig.aiSettings(db)]);
  return { ...answer, costs: ledger.kindCosts(settings) };
});

async function quotaFor(request) {
  const auth = requireUser(request);
  const now = new Date();
  const { plus, source } = await resolvePlus(db, auth);
  // AI economics review (2026-12-02): a verified account gets its one-time starter here if it never had one.
  if (!plus) await starterLib.ensureStarter(db, FieldValue, auth);
  const actionsSnap = await db.doc(PATHS.actions(auth.uid)).get();
  // `balance` is every action the person can spend (pack + starter), what every app build gates on and shows; new
  // builds and the website also read packBalance / starterBalance / starterKinds to say which are the free ones and what
  // they cover (worked out from today's models, lib/starter.js). A family account gets other numbers (below).
  const { balance, packBalance, starterBalance } = starterLib.quotaActions(actionsSnap.exists ? actionsSnap.data() : null, false);
  const resetsOn = quota.isoDate(quota.resetDate(now));
  // Phase 8 (app 1.0.13): `ledger: true` + `balance` tell a new app the person's actions; used/limit stay for apps up
  // to 1.0.12, which show "N of M left this month" (for a pack buyer that reads "balance of balance").
  if (!plus) {
    // The starter pool (AI_LIMITS.starterPool): used up this month = starter actions rest (no kinds covered) until resetsOn.
    let poolOpen = true;
    if (starterBalance > 0) {
      const g = await counters.total(db, db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)));
      const st = await counters.total(db, db.collection(PATHS.usageCollection).doc(ledger.starterUsageId(quota.monthKey(now))));
      poolOpen = (Number(st.spentMicros) || 0) < ledger.starterCapMicros(g);
    }
    const starterFields = { packBalance, starterBalance,
      starterGranted: Math.max(0, Number(actionsSnap.exists && actionsSnap.get('starterGranted')) || 0),
      starterKinds: poolOpen ? starterLib.coveredKinds(AI_KINDS, await aiConfig.aiSettings(db)) : [],
      ...(poolOpen ? {} : { starterPausedUntil: resetsOn }) };
    // Todd 2026-12-01: label reads still paid for in the current block of AI_LIMITS.labelReadsPerAction (0 = the next read costs an action).
    const labelLeft = labelLib.readsLeftInBlock(actionsSnap.exists ? actionsSnap.get('labelReads') : 0);
    // Todd 2026-12-01 ("add a $5 limit to testers"): an account with only test packs also gets testerLeft, the uses its
    // $5 month still allows (spend room / useEstimateDollars). balance stays the actions held (the app shows it).
    if (quota.testerCapMicros() != null && ledger.isTesterOnly(actionsSnap.exists ? actionsSnap.data() : null)) {
      const personSnap = await accountCostRef(auth.uid, now).get();
      const testerLeft = quota.testerUsesLeft(personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0);
      return { used: 0, limit: balance, remaining: Math.min(packBalance, testerLeft) + starterBalance, plus: false, source: null,
        resetsOn, ledger: true, balance, tester: true, testerLeft, labelReadsLeftInBlock: labelLeft, ...starterFields };
    }
    return { used: 0, limit: balance, remaining: balance, plus: false, source: null, resetsOn, ledger: true, balance,
      labelReadsLeftInBlock: labelLeft, ...starterFields };
  }
  // 2026-12-03: the family spends nothing from the ledger, so `balance` is the bought actions kept for later (what the
  // app and website show as "Covered by your family · N bought actions saved for later"), never a starter given before
  // the account was allowlisted; why starterBalance is left out: lib/starter.js quotaActions.
  const familyActions = starterLib.quotaActions(actionsSnap.exists ? actionsSnap.data() : null, true);
  const { userRef, identityRef, globalRef } = usageRefs(auth, now);
  const [userSnap, identitySnap, g, personSnap] = await Promise.all([userRef.get(),
    identityRef ? identityRef.get() : null, counters.total(db, globalRef), accountCostRef(auth.uid, now).get()]);
  // Todd 2026-12-01: what this account's own month cap still allows (Infinity with no cap).
  const accountLeft = quota.accountUsesLeft(personSnap.exists ? Number(personSnap.get('micros')) || 0 : 0);
  const u = countsFrom(userSnap, now);
  const id = countsFrom(identitySnap, now);
  const used = Math.max(u.month, id.month);
  const dailyLimit = quota.dailyLimitFor(plus);
  // Todd's change (2026-11-30): a family account has no monthly cap of its own (limitFor = null). The app needs a
  // number, so it gets the app-wide uses left this month as its room: limit = used + room, remaining = room.
  // Todd's change (2026-12-01): Tidy everything asks with {bulk: 'everything'}; for a family account it is told the uses
  // the spend ceiling still allows and no daily numbers.
  if (quota.isBulk(request.data, 'tidy', plus, source)) {
    const left = Math.min(quota.bulkUsesLeft(g.spentMicros, ledger.caps(g).spendMicros), accountLeft);
    return { used, limit: used + left, remaining: left, plus, source: String(source).toLowerCase(), resetsOn,
      ledger: true, ...familyActions, bulk: true };
  }
  let limit = quota.limitFor(plus, source);
  if (limit == null) {
    // Todd's change (2026-12-01): with no app-wide count cap either, the room is what the spend ceiling still allows.
    const c = ledger.caps(g);
    const room = Math.min(accountLeft,
      c.count == null ? quota.usesLeftBySpend(g.spentMicros, c.spendMicros) : Math.max(0, c.count - (Number(g.count) || 0)));
    limit = used + room;
  }
  // No daily cap (null since 2026-12-01): usedToday/dailyLimit go as null, which the app reads as "no daily numbers".
  return { used, limit, remaining: Math.max(0, limit - used), plus,
    // "family" | "none": the app maps this to AiQuota.plusSource (no Play subscription since 2026-12-02).
    source: String(source).toLowerCase(),
    resetsOn, usedToday: dailyLimit == null ? null : Math.max(u.day, id.day), dailyLimit, ledger: true, ...familyActions };
}

/** The project's default bucket (FIREBASE_CONFIG storageBucket), or null when none is named. */
function photoBucket() {
  const name = getApp().options.storageBucket;
  return name ? getStorage().bucket(name) : null;
}

// deleteAccount(): the Play "delete your account in the app" requirement. Needs sign-in. Idempotent: running it
// twice (or after a half-finished run) just finds less to delete. See lib/deleteAccount.js for exactly what goes.
// 2026-11-26: App Check OFF here too (aiCallableOptions, AI_ENFORCE_APP_CHECK): Todd's GrapheneOS phone never passes
// Play Integrity, so his delete was refused at 17:51Z ("AppCheck token was rejected", 401) and nothing was deleted.
// Sign-in is still required, and the function only ever deletes the caller's own data.
// Todd (17:40Z): the web app's origins may call deleteAccount (CORS).
const deleteAccount = onCall({ ...aiCallableOptions(), timeoutSeconds: 300, cors: require('./config').WEB_ORIGINS }, async (request) => {
  const auth = request.auth;
  if (!auth || !auth.uid) throw new HttpsError('unauthenticated', 'Sign in to delete your account.');
  try {
    // 1.0.13: feedback sent with their verified email goes too.
    const token = auth.token || {};
    const email = token.email_verified === true ? token.email : null;
    const deleted = await deleteUserData(db, auth.uid, { email });
    deleted.photos = await deletePhotosAndUser(photoBucket(), getAuth(), auth.uid);
    return { ok: true, deleted };
  } catch (e) {
    // Never echo internals (paths can hold other people's ids); the count of what went is enough.
    opsLog('ERROR', OPS_EVENTS.DELETE_ACCOUNT_FAILED, 'deleteAccount failed', { code: (e && e.code) || null });
    throw new HttpsError('internal', 'Your account could not be fully deleted. Try again in a minute.');
  }
});

// Groups agent: joinGroup({code}) lives in groups.js (invite codes; the only way to join a group).
const { joinGroup, inviteToGroup } = require('./groups');

// Family (Todd, 2026-11-27): shared plan / grocery / meal wishes; membership only through these callables.
const { createFamily, familyInvite, joinFamily, leaveFamily, familyStatus, switchFamily, setMemberAdvanced, familyInviteTo } = require('./families');
// In-app invites by email (2026-12-01): never says whether the person has an account (invites.js).
const { inviteByEmail } = require('./invites');
// Designate owner (Todd, 2026-12-02): the owner of a Family, Friend Group or Cooking Class hands it to a member (owners.js).
const { transferGroupOwner } = require('./owners');
// Family recipe box (Todd, 2026-12-01): one recipe from another member's box, checked here (familyBox.js).
const { familyRecipe } = require('./familyBox');
// Standalone family box (Todd, 2026-12-01): members add, move and pull family recipes (familyRecipes.js).
const { addToFamilyBox, removeFromFamilyBox, updateFamilyBoxRecipe, markFamilyBoxTidy, familyBoxRecipe, familyBoxPhotos, familyBoxExport, familyBoxPending, decideFamilyBoxPending } = require('./familyRecipes');
// Everyone's stars, faces and hearts on a family or group recipe (Todd, 2026-12-01): server-only (boxMarks.js).
const { setBoxMarks, boxMarks } = require('./boxMarks');

// Todd's change (app 1.0.11): saveImportFormat({mapping}) keeps a learned import format for everyone. Only this
// function writes importFormats/*; the app checked the mapping against the file first (lib/importFormats.js checks
// its shape again here). At most AI_LIMITS.formatSavesPerDay saves per person per day.
const { cleanMapping, formatId } = require('./lib/importFormats');
// Same App Check stance as aiRequest (AI_ENFORCE_APP_CHECK): GrapheneOS phones never pass Play Integrity.
const saveImportFormat = onCall(aiCallableOptions(), async (request) => {
  const auth = requireUser(request);
  const mapping = cleanMapping((request.data || {}).mapping);
  if (!mapping) throw new HttpsError('invalid-argument', 'That format could not be saved.');
  const now = new Date();
  const limitRef = db.collection(PATHS.usageCollection).doc(`formats_${auth.uid}_${quota.dayKey(now)}`);
  const id = formatId(mapping);
  const formatRef = db.collection(PATHS.importFormats).doc(id);
  const saved = await db.runTransaction(async (tx) => {
    const [snap, existing] = await Promise.all([tx.get(limitRef), tx.get(formatRef)]);
    const count = (snap.exists && Number(snap.get('count'))) || 0;
    if (count >= AI_LIMITS.formatSavesPerDay) return false;
    tx.set(limitRef, { count: count + 1, uid: auth.uid, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    // Security review (1.0.38): the first person to share a format keeps it. Before, anyone could save a mapping with
    // the same file signature and overwrite a working format for every phone. Todd can still delete a bad one.
    if (existing.exists && existing.get('createdBy') !== auth.uid) return true;
    tx.set(formatRef, { ...mapping, createdBy: auth.uid, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    return true;
  });
  if (!saved) throw new HttpsError('resource-exhausted', 'Enough formats saved for today.');
  return { ok: true, id };
});

// ---------------------------------------------------------------------------------------- Phase 8: RevenueCat webhook
// RevenueCat posts every store event here (Project settings > Integrations > Webhooks). It sends the Authorization
// header Todd sets there; the same value lives in Secret Manager as REVENUECAT_WEBHOOK_AUTH (stored with
// a local DPAPI secret store and `firebase functions:secrets:set`, never in a file or chat). The app sets
// the RevenueCat app user id to the Firebase uid, so app_user_id is the person whose ledger is credited.
// Idempotent per store transaction (purchases/{store}_{transaction}); a refund (CANCELLATION on a one-time purchase)
// takes the pack back, and REFUND_REVERSED gives it again. Always answers 200 once the event is understood (or is
// one we ignore), so RevenueCat does not resend it forever; 401 for a wrong header, 500 to ask for a retry.
const webhookOn = require('./config').REVENUECAT_WEBHOOK_ENABLED || inEmulator;
const revenueCatAuth = webhookOn ? defineSecret('REVENUECAT_WEBHOOK_AUTH') : null;

function sameSecret(a, b) {
  const crypto = require('node:crypto');
  const x = Buffer.from(String(a || ''));
  const y = Buffer.from(String(b || ''));
  return x.length > 0 && x.length === y.length && crypto.timingSafeEqual(x, y);
}

const revenueCatWebhook = !webhookOn ? null : onRequest({ region: REGION, secrets: [revenueCatAuth], cors: false }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).send('POST only');
    return;
  }
  if (!sameSecret(req.get('Authorization'), revenueCatAuth.value())) {
    res.status(401).send('Unauthorized');
    return;
  }
  const event = req.body && req.body.event;
  if (!event || typeof event !== 'object') {
    res.status(200).json({ status: 'ignored', reason: 'no-event' });
    return;
  }
  try {
    const out = await applyRevenueCatEvent(db, event);
    // Ids and counts only: never a purchase token or an email.
    console.log('revenueCat', event.type, out.status, out.id || '', out.delta || 0);
    res.status(200).json({ status: out.status });
  } catch (e) {
    console.error('revenueCat failed', event.type, e && (e.code || e.name));
    res.status(500).send('Try again');
  }
});

// ------------------------------------------------------------------------- Ideas moderation (Todd, 2026-11-27)
// "Feedback publicly could get ugly. Can you moderate it nightly and stay safe from prompt injections". Why and how:
// lib/moderation.js. Both functions write ONLY the moderation fields of ideas/{id} (and the spend counter).
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const moderation = require('./lib/moderation');

/** A new idea is hidden at once and waits for the nightly check; the cheap filter may hold or reject it now. */
const onIdeaCreated = onDocumentCreated({ document: 'ideas/{id}', region: REGION }, async (event) => {
  const snap = event.data;
  if (!snap) return;
  const d = snap.data() || {};
  if (d.moderation !== undefined) return; // written by an admin script (the seed) or already handled
  // The emulator suites write ideas to test the rules; hiding them under the tests' feet would make those flaky.
  if (inEmulator && process.env.MODERATE_IN_EMULATOR !== '1') return;
  const now = new Date();
  const dayStart = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  let postedToday = 1;
  try {
    const mine = await db.collection('ideas').where('uid', '==', String(d.uid || '')).get();
    postedToday = mine.docs.filter((x) => {
      const t = x.get('createdAt');
      return t && typeof t.toDate === 'function' && t.toDate() >= dayStart;
    }).length;
  } catch (e) {
    postedToday = 1; // the rate limit is a backstop; the post-rate rule (one a minute) still holds
  }
  const held = moderation.prefilter(d, postedToday);
  await snap.ref.update({
    hidden: true,
    moderation: held ? held.status : 'pending',
    moderationReason: held ? held.reason : '',
    moderatedAt: FieldValue.serverTimestamp(),
  });
  console.log('idea moderation on create', held ? held.status : 'pending', held ? held.reason : '');
});

/** Every night at 03:00 US Central: classify the pending ideas (and, the first time, every idea never moderated). */
const moderateIdeas = onSchedule({ schedule: '0 3 * * *', timeZone: 'America/Chicago', region: REGION,
  timeoutSeconds: 300 }, async () => {
  // Todd 2026-12-01 (audit item 11): read only the ideas still pending, except one night a week, when every idea is
  // looked at so one that never got a moderation field (its create trigger failed) is still caught.
  const all = moderation.fullSweepDay(new Date())
    ? await db.collection('ideas').get()
    : await db.collection('ideas').where('moderation', '==', 'pending').get();
  const todo = all.docs.filter((x) => moderation.needsClassifying(x.data()));
  const counts = { looked: todo.length, approved: 0, rejected: 0, needs_human: 0, failedBatches: 0 };
  if (!todo.length) {
    console.log('ideas moderation run', JSON.stringify(counts));
    return;
  }
  const now = new Date();
  const globalRef = db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now));
  const g = await counters.total(db, globalRef);
  if ((Number(g.spentMicros) || 0) >= quota.spendCapMicros()) {
    console.warn('ideas moderation skipped: the month spend cap is reached');
    return;
  }
  const { defaultClientFactory } = require('./lib/model');
  const client = defaultClientFactory();
  for (let i = 0; i < todo.length; i += moderation.BATCH) {
    const batch = todo.slice(i, i + moderation.BATCH).map((x) => ({ ref: x.ref, data: x.data() }));
    let verdicts;
    try {
      const response = await client.messages.create({
        model: moderation.MODEL,
        max_tokens: 1500,
        system: moderation.SYSTEM_PROMPT,
        messages: [{ role: 'user', content: moderation.userMessage(batch) }],
      });
      const spend = quota.costMicros(response.usage || {}, response.model || moderation.MODEL, false);
      if (spend > 0) {
        await counters.add(globalRef, { spentMicros: FieldValue.increment(spend) });
        await costLog.recordCost(db, FieldValue, { uid: null, kind: 'moderation', source: 'app', micros: spend,
          usages: [response.usage || {}], units: batch.length, now });
      }
      const text = (response.content || []).filter((b) => b.type === 'text').map((b) => b.text).join('');
      verdicts = response.stop_reason === 'end_turn' ? moderation.parseVerdicts(text, batch.length)
        : moderation.parseVerdicts('', batch.length);
    } catch (e) {
      counts.failedBatches += 1;
      console.error('ideas moderation batch failed', (e && (e.status || e.name)) || 'error');
      continue; // they stay pending for tomorrow
    }
    const stamp = FieldValue.serverTimestamp();
    const w = db.batch();
    batch.forEach((it, k) => {
      const u = moderation.moderationUpdate(verdicts[k], stamp);
      counts[u.moderation === 'approved' ? 'approved' : u.moderation === 'rejected' ? 'rejected' : 'needs_human'] += 1;
      w.update(it.ref, u);
    });
    await w.commit();
  }
  console.log('ideas moderation run', JSON.stringify(counts));
});

// ------------------------------------------------------------------------- hard spending stop (Todd, 2026-11-27)
// A $100/month Cloud Billing budget publishes to the `billing-kill` topic; at or over budget this detaches billing from
// recipe-14bb2 (lib/billingStop.js). Its service account needs Project Billing Manager on the project (Todd grants it).
const { onMessagePublished } = require('firebase-functions/v2/pubsub');
const billingStop = require('./lib/billingStop');

const stopBilling = onMessagePublished({ topic: 'billing-kill', region: REGION }, async (event) => {
  const data = event.data && event.data.message ? event.data.message.data : null;
  const d = billingStop.decide(billingStop.parseMessage(data));
  if (!d.stop) {
    console.log('stopBilling: no action,', d.reason);
    return;
  }
  opsLog('ERROR', OPS_EVENTS.STOP_BILLING, `stopBilling: BUDGET REACHED, detaching billing from ${billingStop.PROJECT_ID} - ${d.reason}`,
    { phase: 'detaching', reason: d.reason });
  const { GoogleAuth } = require('google-auth-library');
  const client = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-billing'] }).getClient();
  const outcome = await billingStop.detachBilling((opts) => client.request(opts));
  opsLog('ERROR', OPS_EVENTS.STOP_BILLING, 'stopBilling: detach finished', { phase: 'finished', outcome });
});

// Todd's change (app 1.0.37, "Build the family shopping notify, deploy the server part"): a NEW item on a family's
// shared grocery list notifies the other members, one message per burst of adds (familyNotify.js).
const { onDocumentCreatedWithAuthContext } = require('firebase-functions/v2/firestore');
const familyNotify = require('./familyNotify');
const onFamilyGroceryAdded = onDocumentCreatedWithAuthContext(
  { document: 'families/{fid}/grocery/{id}', region: REGION, timeoutSeconds: 180, memory: '256MiB' },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    // Only a signed-in member's add notifies. Eventarc reports an end user as 'app_user' (the SDK's type list leaves it
    // out), so anything but the Admin SDK / system / nobody with an id counts; the member check below is the guard.
    const NOT_USER = new Set(['system', 'service_account', 'unauthenticated', 'api_key']);
    const writer = event.authId && !NOT_USER.has(event.authType) ? event.authId : null;
    if (!writer) console.log('family grocery notify: no user writer', { authType: event.authType || 'none' });
    const deps = {
      db,
      messaging: require('firebase-admin/messaging').getMessaging(),
      sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
      now: () => Date.now(),
    };
    const add = { fid: event.params.fid, writer, data: snap.data() };
    // Shopping mode (2026-12-03): phones shopping hear it at once (and are left out of the minute's burst).
    await Promise.all([
      familyNotify.onFamilyGroceryAdded(add, deps).then((r) => {
        if (r.sent || r.pruned) console.log('family grocery notify', { sent: r.sent, pruned: r.pruned });
      }, (e) => {
        // Never the item or the names: only what failed.
        console.error('family grocery notify failed', (e && (e.code || e.name)) || 'error');
      }),
      familyNotify.notifyShoppers(add, deps).then((r) => {
        if (r.sent || r.pruned) console.log('shopping notify', { sent: r.sent, pruned: r.pruned });
      }, (e) => {
        console.error('shopping notify failed', (e && (e.code || e.name)) || 'error');
      }),
    ]);
  });

// ------------------------------------------------------------------------------- Todd's change (app 1.0.39): speak
// Natural voices for Cook mode (lib/speak.js has the rules and why). Off by a server switch: config/speak {off: true}
// answers "not available" and the app reads with the phone's own voice, no store review needed.
const speakLib = require('./lib/speak');

/** MP3 bytes for [text] in [voice]. The emulator never calls Google: it answers a tiny fixed "sound". */
async function synthesize(voice, text) {
  if (inEmulator) return Buffer.from(`FAKE-MP3:${voice}:${text.length}`);
  const { GoogleAuth } = require('google-auth-library');
  const client = await new GoogleAuth({ scopes: ['https://www.googleapis.com/auth/cloud-platform'] }).getClient();
  const res = await client.request({
    url: 'https://texttospeech.googleapis.com/v1/text:synthesize',
    method: 'POST',
    data: speakLib.synthesizeBody(voice, text),
    timeout: 20000,
  });
  const b64 = res && res.data && res.data.audioContent;
  if (typeof b64 !== 'string' || !b64) throw new Error('no audio');
  return Buffer.from(b64, 'base64');
}

const speak = onCall({ ...aiCallableOptions(), timeoutSeconds: 60 }, async (request) => {
  const auth = requireUser(request);
  const data = request.data || {};
  const text = speakLib.cleanText(data.text);
  const voice = speakLib.voiceOf(data.voice);
  const recipeKey = speakLib.recipeKeyOf(data.recipeKey);
  if (!text) return { ok: false, reason: 'tooLong', message: speakLib.MESSAGES.tooLong, counted: false };
  if (!voice) return { ok: false, reason: 'voice', message: speakLib.MESSAGES.badVoice, counted: false };
  if (!recipeKey) throw new HttpsError('invalid-argument', 'Which recipe is this?');
  // Todd (2026-11-30): the natural voice is an advanced feature, so a family owner's off switch covers it too.
  if (await require('./families').advancedOffByOwner(auth.uid)) {
    return { ok: false, reason: 'familyOff', message: "Your family's owner has turned advanced features off for you.", counted: false };
  }
  const switchSnap = await db.doc('config/speak').get();
  if (switchSnap.exists && switchSnap.get('off') === true) {
    return { ok: false, reason: 'off', message: speakLib.MESSAGES.down, counted: false };
  }
  const now = new Date();
  const file = getStorage().bucket().file(speakLib.cachePath(voice, text));
  const readRef = db.collection('voiceReads').doc(speakLib.voiceReadId(auth.uid, recipeKey));

  // The first natural read of this recipe costs one use; the rest of it is free.
  let charged = null;
  if (!(await readRef.get()).exists) {
    const { plus, source } = await resolvePlus(db, auth);
    const taken = await takeUses(auth, 'voice', '', now, plus, source);
    if (taken.refused) return { ...taken.refused, counted: false };
    charged = taken;
  }
  const giveBack = () => (charged ? charged.giveBack().catch(() => {}) : Promise.resolve());

  let audio = null;
  let cached = false;
  try {
    const [exists] = await file.exists();
    if (exists) {
      [audio] = await file.download();
      cached = true;
    }
  } catch (e) {
    audio = null; // a cache that can't be read is just a miss
  }
  if (!audio) {
    const userRef = db.collection(PATHS.usageCollection).doc(speakLib.userDayId(auth.uid, quota.dayKey(now)));
    const globalRef = db.collection(PATHS.usageCollection).doc(speakLib.globalMonthId(quota.monthKey(now)));
    // The month's characters: sharded; checked in the transaction (every shard read, exact) once within reach of the
    // cap, else on a fresh read (lib/shardedCounter.js).
    const pre = await counters.total(db, globalRef);
    const exact = counters.nearCap(speakLib.LIMITS.globalMonthlyChars - (Number(pre.chars) || 0), speakLib.LIMITS.maxChars);
    const room = await db.runTransaction(async (tx) => {
      const [u, g] = await Promise.all([tx.get(userRef), exact ? counters.totalTx(tx, globalRef) : pre]);
      const num = (s) => (s.exists && Number(s.get('chars'))) || 0;
      const d = speakLib.decideChars({ userDayChars: num(u), globalMonthChars: Number(g.chars) || 0, chars: text.length });
      if (!d.allowed) return d;
      tx.set(userRef, { chars: num(u) + text.length, uid: auth.uid, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
      counters.add(globalRef, { chars: FieldValue.increment(text.length), updatedAt: FieldValue.serverTimestamp() }, tx);
      return d;
    });
    if (!room.allowed) {
      await giveBack();
      if (room.reason === 'global') console.warn('speak: the month\'s character cap is reached');
      return { ok: false, reason: room.reason, message: speakLib.MESSAGES[room.reason], counted: false };
    }
    try {
      audio = await synthesize(voice, text);
    } catch (e) {
      await giveBack();
      console.error('speak synthesis failed', (e && ((e.response && e.response.status) || e.code || e.name)) || 'error');
      return { ok: false, reason: 'down', message: speakLib.MESSAGES.down, counted: false };
    }
    await file.save(audio, { contentType: 'audio/mpeg', resumable: false }).catch((e) => {
      console.error('speak cache write failed', (e && e.code) || 'error');
    });
    // Todd's change (2026-12-01): the characters synthesized go on the cost ledger too (lib/costLog.js).
    await costLog.recordTts(db, FieldValue, { uid: auth.uid, chars: text.length, now });
  }
  if (charged) {
    await readRef.set({ uid: auth.uid, at: FieldValue.serverTimestamp() }).catch(() => {});
  }
  return { ok: true, audio: audio.toString('base64'), cached, counted: charged != null, ...(charged ? charged.extra : {}) };
});

// Kroger (app 1.0.45): tokens for product search and the customer's cart; the client secret never leaves Secret
// Manager. See lib/kroger.js. App Check is off here like aiRequest (Todd's GrapheneOS phone never passes it): sign-in
// plus the KROGER allowlist are the gate.
const krogerLib = require('./lib/kroger');
const krogerClientId = defineSecret('KROGER_CLIENT_ID');
const krogerClientSecret = defineSecret('KROGER_CLIENT_SECRET');
// Web (2026-11-30): the website's origins may call it too (CORS); every action reads or acts only on the caller's own
// account (krogerTokens/{uid}), as from the phone.
const krogerToken = onCall({ ...aiCallableOptions(), timeoutSeconds: 30, cors: require('./config').WEB_ORIGINS,
  secrets: [krogerClientId, krogerClientSecret] },
  krogerLib.makeHandler({
    db,
    fetchFn: (...a) => fetch(...a),
    HttpsError,
    creds: () => {
      try {
        // trim(): a value piped into `secrets:set --data-file -` from PowerShell ends with a newline.
        return { id: (krogerClientId.value() || '').trim(), secret: (krogerClientSecret.value() || '').trim() };
      } catch (_) {
        return null;
      }
    },
  }));

// ------------------------------------------------------------- Feedback screenshots (Todd, 2026-11-30)
// Every night: delete feedback images older than 90 days (lib/feedbackImages.js). Admin SDK, so the storage rules'
// "nobody deletes" does not apply; it touches only objects under feedbackImages/.
const feedbackImages = require('./lib/feedbackImages');
const cleanFeedbackImages = onSchedule({ schedule: '30 3 * * *', timeZone: 'America/Chicago', region: REGION,
  timeoutSeconds: 300 }, async () => {
  const counts = await feedbackImages.deleteOldFeedbackImages(photoBucket(), new Date());
  console.log('feedback images cleanup', JSON.stringify(counts));
});

// db review CP-3 / CP-4 (2026-12-02): a group's votes copied into a few docs read with one listener (groupVotes.js),
// and `_m` on family recipe snapshots and meal wishes from app builds that don't stamp it (familyStamps.js).
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const groupVotes = require('./groupVotes');
const familyStamps = require('./familyStamps');
const onGroupVoteWritten = onDocumentWritten({ document: 'groups/{gid}/recipes/{rid}/ratings/{uid}', region: REGION },
  (event) => groupVotes.applyVote(db, FieldValue, event.params));
const onFamilyRecipeWritten = onDocumentWritten({ document: 'families/{fid}/recipes/{id}', region: REGION },
  (event) => familyStamps.stampIfNeeded(event, FieldValue));
const onFamilyWishWritten = onDocumentWritten({ document: 'families/{fid}/mealWishes/{id}', region: REGION },
  (event) => familyStamps.stampIfNeeded(event, FieldValue));
// Sounds good on a Cooking Class recipe (Todd, 2026-12-02: "sounds good filter by people in family or group"): a
// member's own thumbs up, kept in the group's vote copy so the others see who said it (groupVotes.js).
const { groupSoundsGood } = groupVotes;

// ------------------------------------------------------------- Photo thumbnails (Todd, 2026-12-02: ready for scale)
// Every recipe, cook and family/friend box photo gets a 384 px and a 768 px WebP next to it (lib/photoThumbs.js), so
// grids download about a tenth of the bytes and the recipe page about a third. Fires for every object written to the
// default bucket (us-central1, like these functions) and returns at once for anything that is not an original photo.
// maxInstances bounds the cost of a burst; a photo missed then is caught by tools/backfill-photo-thumbs.js, and the
// clients show the original meanwhile. Admin SDK, so the storage rules do not apply to what it writes.
const { onObjectFinalized, onObjectDeleted } = require('firebase-functions/v2/storage');
const photoThumbs = require('./lib/photoThumbs');
const photoThumbnails = onObjectFinalized({ region: REGION, memory: '512MiB', cpu: 1, concurrency: 8, maxInstances: 10,
  timeoutSeconds: 60 }, async (event) => {
  const o = event.data || {};
  if (!photoThumbs.originalOf(o.name)) return;
  const sharp = require('sharp');
  const r = await photoThumbs.makeThumbnails(getStorage().bucket(o.bucket), o, { sharp });
  if (r.skipped && r.skipped !== 'already there') console.log('photo thumbnails skipped', r.skipped);
});
// An original deleted (the app's 30-day clean-up, a family box removal): its thumbnails go too.
const photoThumbnailsCleanup = onObjectDeleted({ region: REGION, memory: '256MiB', maxInstances: 5, timeoutSeconds: 60 },
  async (event) => {
    const o = event.data || {};
    if (!photoThumbs.originalOf(o.name)) return;
    await photoThumbs.deleteThumbnails(getStorage().bucket(o.bucket), o.name);
  });

// ------------------------------------------------------------- Future sync stamps (SY-2, Todd 2026-12-02)
// Every night: per-field `_ts` stamps more than a day in the future are set back to now (lib/tsClamp.js), on the sync
// documents written since the last run. DRY RUN until config.js TS_CLAMP.apply is true. Reads ~ the documents
// changed that day; needs the `_m` collection-group indexes in firestore.indexes.json (deployed by hand: the deploy
// workflow ships functions and rules only). Without them it logs the missing index and does nothing.
const { TS_CLAMP } = require('./config');
const tsClamp = require('./lib/tsClamp');
const clampFutureStamps = onSchedule({ schedule: '45 3 * * *', timeZone: 'America/Chicago', region: REGION,
  timeoutSeconds: 540 }, async () => {
  const { Timestamp, FieldPath, FieldValue: FV } = require('firebase-admin/firestore');
  const now = Date.now();
  const res = await tsClamp.clampFutureStamps(db, { Timestamp, FieldPath, FieldValue: FV }, {
    nowMs: now, aheadMs: TS_CLAMP.aheadMs, sinceMs: now - TS_CLAMP.lookbackMs, apply: TS_CLAMP.apply, maxDocs: TS_CLAMP.maxDocs,
  });
  console.log('future sync stamps', JSON.stringify(res));
});

// ------------------------------------------------------------- Tidy in the background (Todd, 2026-12-02)
// A Tidy everything, Clean up or Organize run over TIDY_BATCH.minRecipes (50) recipes goes through Anthropic's Message
// Batches API at half the token price (tidyBatch.js, lib/tidyJobs.js). Held and given back with aiRequest's own
// takeUses / giveBackHeld; its cost goes on the same spend counters and cost ledger (recordHeldSpend).

/** Books what a held request cost, as aiRequest's addSpend does: the starter pool, the paid counters (month + this
 *  person's day) or the free/family month, by where its hold was paid from; and the cost ledger (as a batch call). */
async function recordHeldSpend(uid, held, { kind, micros, usages, units, now, savedMicros, source }) {
  if (!(micros > 0) || !held) return;
  const fail = (e) => console.error('tidyBatch spend not recorded', micros, e && e.code);
  const usage = db.collection(PATHS.usageCollection);
  const logged = costLog.recordCost(db, FieldValue, { uid, kind,
    source: held.spendTo === 'paid' ? 'paid' : held.spendTo === 'starter' ? 'starter' : String(source || 'none'),
    micros, usages, units, now, batch: { savedMicros } });
  if (held.spendTo === 'starter') {
    return Promise.all([counters.add(usage.doc(ledger.starterUsageId(quota.monthKey(now))), { spentMicros: FieldValue.increment(micros),
      month: quota.monthKey(now), updatedAt: FieldValue.serverTimestamp() }).catch(fail), logged]);
  }
  if (held.spendTo === 'paid') {
    const refs = { month: usage.doc(ledger.paidUsageId(quota.monthKey(now))), user: usage.doc(ledger.paidUserUsageId(uid, quota.dayKey(now))),
      monthCapMicros: held.monthCapMicros };
    return Promise.all([recordPaidSpend(refs, micros).catch(fail), logged]);
  }
  return Promise.all([counters.add(usage.doc(quota.globalUsageId(now)), { spentMicros: FieldValue.increment(micros) }).catch(fail), logged]);
}

const tidyBatchLib = require('./tidyBatch').makeTidyBatch({
  db, FieldValue, HttpsError, requireUser, takeUses, giveBackHeld, recordHeldSpend, resolvePlus,
  advancedOff: (uid) => require('./families').advancedOffByOwner(uid),
  clientFactory: () => require('./lib/model').defaultClientFactory(),
  inEmulator,
  // A deleted account's batch: its cost goes on the month's free/family spend and the ledger, with no uid.
  recordOrphanSpend: ({ micros, usages, now, savedMicros }) => Promise.all([
    counters.add(db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now)), { spentMicros: FieldValue.increment(micros) }),
    costLog.recordCost(db, FieldValue, { uid: null, kind: 'tidyjob', source: 'deleted', micros, usages, units: usages.length, now,
      batch: { savedMicros } })]),
});
// The website's origins may call it too (CORS), as aiRequest. App Check monitor and the build gate: lib/appCheck.js onCall.
const tidyBatch = onCall({ ...aiCallableOptions(), timeoutSeconds: 300, memory: '512MiB', cors: require('./config').WEB_ORIGINS },
  (request) => tidyBatchLib.handle(request));
const tidyBatchPoll = onSchedule({ schedule: require('./config').TIDY_BATCH.pollSchedule, region: REGION, timeoutSeconds: 540,
  memory: '512MiB', retryCount: 0 }, async () => {
  await tidyBatchLib.poll();
});

// ------------------------------------------------------------- Deleted documents (privacy, 2026-12-02)
// Every night: any deleted document (isDeleted tombstone) that still holds content is cleared down to the tombstone
// shape (lib/tombstones.js): older app builds and tombstones written before 2026-12-02 still carry the recipe, item or
// entry. Once Todd sets config/tombstonePurge {enabled: true} (after the app's OTA with the 90-day re-read is out),
// tombstones deleted more than PURGE_AFTER_DAYS ago are hard-deleted too, with a purged recipe's backed-up photo folder.
// Reads only documents with isDeleted == true; logs counts only.
const tombstones = require('./lib/tombstones');
const tombstoneCleanup = onSchedule({ schedule: '45 3 * * *', timeZone: 'America/Chicago', region: REGION,
  timeoutSeconds: 540, memory: '512MiB' }, async () => {
  const cfg = await db.doc('config/tombstonePurge').get();
  const purge = cfg.exists && cfg.get('enabled') === true;
  const counts = await tombstones.cleanTombstones(db, { write: true, purge, bucket: photoBucket() });
  console.log('tombstone cleanup', JSON.stringify({ purge, ...counts }));
});

module.exports = { setBoxMarks, boxMarks, krogerToken, aiRequest, getQuota, deleteAccount, joinGroup, inviteToGroup, familyRecipe, addToFamilyBox, removeFromFamilyBox, updateFamilyBoxRecipe, markFamilyBoxTidy, familyBoxRecipe, familyBoxPhotos, familyBoxExport, familyBoxPending, decideFamilyBoxPending, createFamily, familyInvite, joinFamily, leaveFamily,
  familyStatus, switchFamily, setMemberAdvanced, familyInviteTo, inviteByEmail, transferGroupOwner, saveImportFormat, onIdeaCreated, moderateIdeas, cleanFeedbackImages,
  stopBilling, onFamilyGroceryAdded, speak, onGroupVoteWritten, groupSoundsGood, onFamilyRecipeWritten, onFamilyWishWritten, photoThumbnails, photoThumbnailsCleanup, clampFutureStamps, tombstoneCleanup, tidyBatch, tidyBatchPoll };
if (revenueCatWebhook) module.exports.revenueCatWebhook = revenueCatWebhook;
// Daily scale reminders (docs/SCALE.md): its own file, so the busy lines above stay untouched.
module.exports.scaleWatch = require('./scaleWatch').scaleWatch;
// The nightly feedback digest (Todd 2026-12-02): the scheduled job and Todd's owner-only callable, in their own file.
Object.assign(module.exports, require('./feedbackDigest').deployed());
// The mockup gallery (2026-12-03): owner + named reviewers only, server-only storage (mockups.js, lib/mockups.js).
Object.assign(module.exports, require('./mockups').deployed());
// The daily store-review digest (Todd 2026-12-04): reads Play + App Store reviews, drafts replies, posts nothing.
Object.assign(module.exports, require('./storeReviewDigest').deployed());
// The morning brief page (Todd 2026-12-04, https://coquina.cooking/admin/brief): owner-only callables (reviewAdmin.js).
Object.assign(module.exports, require('./reviewAdmin').deployed());
