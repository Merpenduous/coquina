// Phase 8 billing (app 1.0.13): advanced feature actions, sold as packs. Pure helpers (no Firebase) for unit tests.
//
// Todd, 2026-11-26: "Free with feature packs. Billing from day 1" and then "No free actions. Do a demo of a recipe".
// So: nobody gets free actions; only bought packs and the family allowlist run advanced features. The app shows a
// made-ahead example instead (assets, no AI).
//
//   users/{uid}/entitlements/actions  {balance, bought, used, refunded, updatedAt}  the person's ledger; clients read it
//                                     (rules: entitlements are readable by their owner) and NEVER write it.
//                                     Also {testBought, testRefunded} (Todd 2026-12-01, "add a $5 limit to testers"):
//                                     the share of bought/refunded that came from test (SANDBOX, e.g. TestFlight)
//                                     purchases, which Apple does not charge for. bought/refunded still include them.
//   purchases/{store}_{transaction}   {uid, productId, actions, store, environment, refunded, ...}: one per store
//                                     transaction, so a repeated webhook never credits twice. No client access.
//   usage/_global_YYYY-MM             also {packActions, bonusMicros}: packs sold this month raise the month's caps.
//                                     And {packNetMicros} (DB review CP-1, 2026-12-02): the month's net revenue from
//                                     real (not SANDBOX) packs, refunds taken off, which raises the paid month cap.
//   purchases/{id}                    also {netMicros}: what that purchase added to packNetMicros (a refund takes
//                                     exactly this back off, whatever the refund event says).
'use strict';

const { ACTION_PACKS, ACTION_COSTS, AI_LIMITS, PAID_LIMITS, PACK_REVENUE } = require('../config');
const { testerCapReached } = require('./quota');
const { modelFor } = require('./aiConfig');

/** Actions a product credits, or 0 for an unknown product. */
function packActions(productId) {
  return Number(ACTION_PACKS[String(productId || '')] || 0);
}

/** True for an Opus model id (the dearest tier; ACTION_COSTS.onOpus prices kinds that run on it). */
function isOpus(model) {
  return /^claude-opus-/.test(String(model || ''));
}

/**
 * What one request costs, in actions. organize = 3 for every started 20 recipes in the payload; scan = 2 (handwritten
 * card); learnformat = 0; everything else 1. An organize payload that cannot be read counts as one batch.
 * AI economics review (Todd 2026-12-02): [model] is the model the request ACTUALLY runs on (lib/aiConfig.js modelFor,
 * config/ai override included; that kind's default when not given). A kind in ACTION_COSTS.onOpus costs that much
 * while on Opus (Adapt: 2), its usual price on any other model (Adapt: 1).
 */
function actionCost(kind, payload, model = null) {
  if (kind === 'tidybatch') return batchSize(payload);
  if (kind === 'organize' || kind === 'filecollections') {
    let n = 0;
    try {
      const p = JSON.parse(String(payload || ''));
      n = Array.isArray(p && p.recipes) ? p.recipes.length : 0;
    } catch (_) {
      n = 0;
    }
    const batches = Math.max(1, Math.ceil(n / ACTION_COSTS.organizeBatch));
    return batches * ACTION_COSTS.organizePerBatch;
  }
  const onOpus = ACTION_COSTS.onOpus ? ACTION_COSTS.onOpus[kind] : undefined;
  if (onOpus !== undefined && isOpus(model || modelFor(kind))) return Number(onOpus);
  if (kind === 'scan' && isOpus(model || modelFor(kind))) return scanCostOnOpus(photosIn(payload));
  const own = Object.prototype.hasOwnProperty.call(ACTION_COSTS, kind) ? Number(ACTION_COSTS[kind]) : NaN;
  return Number.isFinite(own) && own >= 0 ? own : Number(ACTION_COSTS.default);
}

/** Photos in a scan payload ({images: [...]}, as lib/model.js scanPayloadProblem reads it); 0 when unreadable. */
function photosIn(payload) {
  try {
    const p = JSON.parse(String(payload || ''));
    return p && Array.isArray(p.images) ? p.images.length : 0;
  } catch (_) {
    return 0;
  }
}

/** Packs-only economics (2026-12-02): Snap on Opus by photo count (ACTION_COSTS.scanOnOpusByPhotos; more = the last). */
function scanCostOnOpus(photos) {
  const t = ACTION_COSTS.scanOnOpusByPhotos;
  return Number(t[Math.max(0, Math.min(t.length - 1, Number(photos) || 0))]);
}

/** The kinds getQuota prices for the app and the website (the cost shown before the tap), each for one request.
 *  Todd 2026-12-02: organize and filecollections too (one request = up to 20 recipes: ACTION_COSTS.organizePerBatch),
 *  so the instant Organize screens show the real "3 actions per 20 recipes", not the old "1 use per 20". */
const PRICED_KINDS = Object.freeze(['simplify', 'standardize', 'compare', 'tidy', 'adapt', 'scan', 'learnformat', 'organize',
  'filecollections']);

/**
 * getQuota's `costs` (AI economics review, 2026-12-02): {kind: actions} for PRICED_KINDS, from the models the kinds run
 * on right now ([settings] = lib/aiConfig.js aiSettings, so a config/ai switch shows up without a deploy).
 */
function kindCosts(settings = null) {
  const out = {};
  for (const kind of PRICED_KINDS) out[kind] = actionCost(kind, '', modelFor(kind, settings));
  // Snap with three photos (2026-12-02: 3 actions on Opus, the same as `scan` on any other model).
  out.scan3 = actionCost('scan', JSON.stringify({ images: [1, 2, 3] }), modelFor('scan', settings));
  return out;
}

/** Todd's change (1.0.38): recipes in a tidybatch payload (1 action / use each); an unreadable payload counts as 1. */
function batchSize(payload) {
  try {
    const p = JSON.parse(String(payload || ''));
    return Math.max(1, Array.isArray(p && p.recipes) ? p.recipes.length : 0);
  } catch (_) {
    return 1;
  }
}

/**
 * This month's caps, raised by packs sold this month (Phase 8: "globalPerMonth scaled with packs sold").
 * count is null when there is no count cap (globalPerMonth null since 2026-12-01): only spendMicros stops it then.
 */
function caps(globalSnapData) {
  const d = globalSnapData || {};
  const packActionsSold = Math.max(0, Number(d.packActions) || 0);
  const bonusMicros = Math.max(0, Number(d.bonusMicros) || 0);
  return {
    count: AI_LIMITS.globalPerMonth == null ? null : AI_LIMITS.globalPerMonth + packActionsSold,
    spendMicros: Math.round(AI_LIMITS.monthlySpendDollars * 1e6) + bonusMicros,
  };
}

/** Pack spend allowance for [actions] actions, in micro-dollars (cost per action x the safety factor). */
function bonusMicrosFor(actions) {
  return Math.round(actions * AI_LIMITS.packSpendPerActionDollars * 1e6);
}

/** A RevenueCat share (0.15, or 15 meaning 15%) as a fraction in [0, 1]; null when missing or not a number. */
function shareOf(x) {
  if (x === null || x === undefined || x === '') return null;
  const n = Number(x);
  if (!Number.isFinite(n) || n < 0) return null;
  return Math.min(1, n > 1 ? n / 100 : n);
}

/**
 * DB review CP-1: what one purchase event brings in after store commission and tax, in micro-dollars (0 or more).
 * RevenueCat's USD `price` when it is a positive number, else the product's US list price (PACK_REVENUE); minus its
 * `tax_percentage` (none assumed when missing) and `commission_percentage` (PACK_REVENUE.fallbackCommission when
 * missing). Only called for real (not SANDBOX) purchases.
 */
function netRevenueMicros(event) {
  const e = event || {};
  const p = Number(e.price);
  const price = Number.isFinite(p) && p > 0 ? p : Number(PACK_REVENUE.listPriceUsd[String(e.product_id || '')] || 0);
  const tax = shareOf(e.tax_percentage) ?? 0;
  const commission = shareOf(e.commission_percentage) ?? PACK_REVENUE.fallbackCommission;
  return Math.max(0, Math.round(price * Math.max(0, 1 - tax - commission) * 1e6));
}

/**
 * DB review CP-1: the paid month cap in micro-dollars, from usage/_global_YYYY-MM:
 *   min(monthlyCeilingDollars, monthlyCapDollars + revenueShare x max(0, packNetMicros)).
 * No doc or no sales = the old fixed cap. A month with more refunds than sales never goes below it.
 */
function paidCapMicros(globalSnapData) {
  const d = globalSnapData || {};
  const base = Math.round(PAID_LIMITS.monthlyCapDollars * 1e6);
  const ceiling = Math.round(PAID_LIMITS.monthlyCeilingDollars * 1e6);
  const net = Math.max(0, Number(d.packNetMicros) || 0);
  const share = Math.max(0, Number(PAID_LIMITS.revenueShare) || 0);
  return Math.min(ceiling, base + Math.round(share * net));
}

/**
 * Packs-only economics review (2026-12-02): the starter pool's month cap in micro-dollars (AI_LIMITS.starterPool), from
 * usage/_global_YYYY-MM: min(ceilingDollars, baseDollars + revenueShare x max(0, packNetMicros)). No sales = the base.
 */
function starterCapMicros(globalSnapData) {
  const p = AI_LIMITS.starterPool;
  const net = Math.max(0, Number((globalSnapData || {}).packNetMicros) || 0);
  return Math.min(Math.round(p.ceilingDollars * 1e6), Math.round(p.baseDollars * 1e6) + Math.round(Math.max(0, p.revenueShare) * net));
}

/** usage/_starter_YYYY-MM: what starter actions cost this month (spentMicros). */
const starterUsageId = (month) => `_starter_${month}`;

/**
 * A non-family request: {allowed:true} or {allowed:false, reason:'balance'|'global'}. The balance is checked first
 * (that is the person's own answer: buy a pack); then the month's caps for the whole app.
 */
function decideLedger({ balance, cost, globalCount, spentMicros, globalData }) {
  const b = Number(balance) || 0;
  if (b < cost) return { allowed: false, reason: 'balance' };
  const c = caps(globalData);
  if ((c.count != null && (Number(globalCount) || 0) + cost > c.count) || (Number(spentMicros) || 0) >= c.spendMicros) {
    return { allowed: false, reason: 'global' };
  }
  return { allowed: true };
}

/**
 * Todd's change (1.0.25 server): a request paid with actions. The balance first (buy a pack); then the paid backstops
 * (config PAID_LIMITS), never the $50 free/family cap. {allowed:true} or {allowed:false, reason:'balance'|'paused'}.
 * Todd 2026-12-01: with [tester] (ledger.isTesterOnly) also 'tester' once [accountSpentMicros] (this account's month in
 * aiCosts/{YYYY-MM}/people/{uid}) reaches AI_LIMITS.testerMonthlyDollars.
 * DB review CP-1: [monthCapMicros] is this month's paid cap (paidCapMicros), which grows with pack revenue.
 */
function decidePaid({ balance, cost, paidSpentMicros = 0, userDaySpentMicros = 0, tester = false, accountSpentMicros = 0,
  monthCapMicros = paidCapMicros(null) }) {
  const b = Number(balance) || 0;
  if (b < cost) return { allowed: false, reason: 'balance' };
  // Todd 2026-12-01: an account with only test packs stops at AI_LIMITS.testerMonthlyDollars this month.
  if (tester && testerCapReached(accountSpentMicros)) return { allowed: false, reason: 'tester' };
  // DB review CP-1: [monthCapMicros] is paidCapMicros(this month's usage/_global doc); without it, the base cap.
  const cap = Number.isFinite(Number(monthCapMicros)) && monthCapMicros !== null ? Number(monthCapMicros) : paidCapMicros(null);
  if ((Number(paidSpentMicros) || 0) >= cap) {
    return { allowed: false, reason: 'paused', which: 'month' };
  }
  if ((Number(userDaySpentMicros) || 0) >= Math.round(PAID_LIMITS.perUserDailyDollars * 1e6)) {
    return { allowed: false, reason: 'paused', which: 'day' };
  }
  return { allowed: true };
}

/** True for a test purchase: RevenueCat's environment SANDBOX (TestFlight, sandbox testers; nobody is charged). */
function isTestEnvironment(environment) {
  return String(environment || '').trim().toUpperCase() === 'SANDBOX';
}

/**
 * Todd 2026-12-01 ("add a $5 limit to testers"): true when every pack this ledger holds came from test purchases: some
 * test pack bought, and real (non-test) packs bought minus real packs refunded is 0 or less. A ledger without
 * testBought (no test pack, or one credited before testBought existed) is never a tester's.
 */
function isTesterOnly(actionsData) {
  const d = actionsData || {};
  const n = (k) => Math.max(0, Number(d[k]) || 0);
  if (n('testBought') <= 0) return false;
  const realNet = (n('bought') - n('testBought')) - (n('refunded') - n('testRefunded'));
  return realNet <= 0;
}

const PAUSED_MESSAGE = 'Advanced features are paused for a little while. Your actions are safe: nothing was used. '
  + 'Try again later.';

/** usage/_paid_YYYY-MM and usage/_paiduser_<uid>_<YYYY-MM-DD> document ids. */
const paidUsageId = (month) => `_paid_${month}`;
const paidUserUsageId = (uid, day) => `_paiduser_${uid}_${day}`;

/** True when adding [addMicros] to [beforeMicros] crosses PAID_LIMITS.warnAt of [capMicros] (log it once). */
function crossesWarning(beforeMicros, addMicros, capMicros) {
  const line = capMicros * PAID_LIMITS.warnAt;
  return beforeMicros < line && beforeMicros + addMicros >= line;
}

function balanceMessage(balance, cost) {
  const b = Math.max(0, Number(balance) || 0);
  // AI economics review (2026-12-02): a free kind (learnformat) still needs a bought pack.
  if (b > 0 && Number(cost) <= 0) return 'This comes with any pack. Get one in Settings > Advanced features. Nothing was used.';
  if (b <= 0) {
    return 'Advanced features need actions. See an example or get a pack in Settings > Advanced features.';
  }
  return `This needs ${cost} actions and you have ${b}. Get a pack in Settings > Advanced features.`;
}

/** The person behind a RevenueCat event: the first id that is not anonymous (app user id = Firebase uid). */
function candidateUids(event) {
  const e = event || {};
  const ids = [e.app_user_id, e.original_app_user_id, ...(Array.isArray(e.aliases) ? e.aliases : [])];
  const out = [];
  for (const id of ids) {
    if (typeof id === 'string' && id && !id.startsWith('$RCAnonymousID') && /^[A-Za-z0-9_-]{1,128}$/.test(id)
      && !out.includes(id)) out.push(id);
  }
  return out;
}

/** purchases/{id}: one per store transaction ('_' joins; anything outside [A-Za-z0-9_.-] becomes '-'). */
function purchaseId(event) {
  const e = event || {};
  const tx = e.transaction_id || e.original_transaction_id || e.id;
  if (!tx) return null;
  const clean = (s) => String(s).replace(/[^A-Za-z0-9_.-]/g, '-').slice(0, 200);
  return `${clean(e.store || 'store')}_${clean(tx)}`;
}

/** What an event means for the ledger: 'credit' | 'refund' | 'unrefund' | 'ignore'. */
function eventAction(event) {
  const type = String((event && event.type) || '');
  if (type === 'NON_RENEWING_PURCHASE' || type === 'INITIAL_PURCHASE') return 'credit';
  // RevenueCat sends CANCELLATION when a non-subscription purchase is refunded.
  if (type === 'CANCELLATION') return 'refund';
  if (type === 'REFUND_REVERSED') return 'unrefund';
  return 'ignore';
}

/**
 * The ledger change for [action] given the purchase record that is already there (or null). Returns null for no
 * change (a repeat), or {record, delta} where record is what the purchase doc becomes and delta the balance change.
 */
function planPurchase(action, existing, actions) {
  if (action === 'credit') {
    if (existing) return null; // already credited (or refunded before the purchase event arrived)
    return { record: { refunded: false, credited: true }, delta: actions };
  }
  if (action === 'refund') {
    if (!existing) return { record: { refunded: true, credited: false }, delta: 0 };
    if (existing.refunded) return null;
    return { record: { refunded: true }, delta: existing.credited === false ? 0 : -Number(existing.actions || actions) };
  }
  if (action === 'unrefund') {
    if (!existing || !existing.refunded || existing.credited === false) return null;
    return { record: { refunded: false }, delta: Number(existing.actions || actions) };
  }
  return null;
}

module.exports = { packActions, actionCost, isOpus, kindCosts, PRICED_KINDS, photosIn, scanCostOnOpus, batchSize, caps, bonusMicrosFor, decideLedger, decidePaid, PAUSED_MESSAGE, paidUsageId,
  netRevenueMicros, paidCapMicros, starterCapMicros, starterUsageId,
  isTestEnvironment, isTesterOnly,
  paidUserUsageId, crossesWarning, balanceMessage, candidateUids,
  purchaseId, eventAction, planPurchase };
