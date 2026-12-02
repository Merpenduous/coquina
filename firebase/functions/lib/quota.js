// Pure quota helpers (no Firebase), so they can be unit tested without the emulator.
'use strict';

const crypto = require('node:crypto');
const { AI_LIMITS, MODEL_PRICES } = require('../config');

/** The dearest MODEL_PRICES row, field by field (for unknown models and fallback answers). */
function dearestPrices() {
  const rows = Object.values(MODEL_PRICES);
  const max = (f) => Math.max(...rows.map((r) => r[f]));
  return { input: max('input'), output: max('output'), cacheRead: max('cacheRead'), cacheWrite: max('cacheWrite') };
}

/**
 * What one call cost, in whole micro-dollars (rounded up), from the API's usage and the model that answered. A
 * fallback answer may have run on more than one model, so it is priced at the dearest row.
 */
function costMicros(usage, model, fallback = false) {
  const u = usage || {};
  const p = (!fallback && MODEL_PRICES[model]) || dearestPrices();
  const n = (x) => (Number.isFinite(Number(x)) && Number(x) > 0 ? Number(x) : 0);
  // $/MTok x tokens = micro-dollars.
  const micros = n(u.input_tokens) * p.input + n(u.output_tokens) * p.output
    + n(u.cache_read_input_tokens) * p.cacheRead + n(u.cache_creation_input_tokens) * p.cacheWrite;
  return Math.ceil(micros);
}

/** The monthly spend cap in micro-dollars. */
function spendCapMicros() {
  return Math.round(AI_LIMITS.monthlySpendDollars * 1e6);
}

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December'];

/** "2026-11" for the UTC month containing [now]. */
function monthKey(now = new Date()) {
  return `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, '0')}`;
}

/** First day of the next UTC month. */
function resetDate(now = new Date()) {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));
}

/** "2026-12-01". */
function isoDate(d) {
  return d.toISOString().slice(0, 10);
}

function userUsageId(uid, now = new Date()) {
  return `${uid}_${monthKey(now)}`;
}

/** "2026-11-23" for the UTC day containing [now] (the daily soft cap's key). */
function dayKey(now = new Date()) {
  return isoDate(new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())));
}

/**
 * A stable, non-personal key for the PERSON behind a sign-in, so deleting the account and signing in again (new
 * uid) does not hand out a fresh month of AI help. sha256 of the verified email (trimmed, lowercase); without a
 * verified email, the Google account id (`firebase.identities['google.com'][0]`). Null when neither is known
 * (then only the uid counter applies). The hash is all that is stored: no email, no uid.
 */
function identityKey(token) {
  const t = token || {};
  let basis = null;
  if (typeof t.email === 'string' && t.email.trim() && t.email_verified === true) {
    basis = `email:${t.email.trim().toLowerCase()}`;
  } else {
    const google = t.firebase && t.firebase.identities && t.firebase.identities['google.com'];
    if (Array.isArray(google) && typeof google[0] === 'string' && google[0]) basis = `google:${google[0]}`;
  }
  return basis ? crypto.createHash('sha256').update(basis).digest('hex') : null;
}

/** usage/id_<sha256>_YYYY-MM: the identity's monthly counter. Never deleted by deleteAccount (see there). */
function identityUsageId(key, now = new Date()) {
  return `id_${key}_${monthKey(now)}`;
}

/** The daily cap, or null for none (Plus since 2026-12-01). */
function dailyLimitFor(plus) {
  const d = plus ? AI_LIMITS.plusPerDay : AI_LIMITS.freePerDay;
  return d == null ? null : d;
}

/** Uses the month's spend ceiling still allows at the estimated cost of a use (for "uses left" with no count cap). */
function usesLeftBySpend(spentMicros, capMicros) {
  return Math.max(0, Math.floor((capMicros - (Number(spentMicros) || 0)) / Math.round(AI_LIMITS.useEstimateDollars * 1e6)));
}

/** Today's count stored on a usage doc ({day, dayCount}); 0 when the doc's day is not today. */
function dayCountOf(docData, now = new Date()) {
  if (!docData || docData.day !== dayKey(now)) return 0;
  return Number(docData.dayCount) || 0;
}

/** "That's all 15 advanced feature uses for today. More tomorrow." (Todd's change, app 1.0.6: no "AI" labels.) */
function dailyMessage(dailyLimit) {
  return `That's all ${dailyLimit} advanced feature uses for today. More tomorrow.`;
}

function globalUsageId(now = new Date()) {
  return `_global_${monthKey(now)}`;
}

/** usage/_global_free_YYYY-MM: every free (not Plus) help this month, app-wide. */
function freeGlobalUsageId(now = new Date()) {
  return `_global_free_${monthKey(now)}`;
}

/**
 * The person's monthly cap, or null for none. [source] is resolvePlus's 'FAMILY' | 'NONE'. Plus is only ever the family
 * allowlist (the dormant Play-subscription path went on 2026-12-02), which takes AI_LIMITS.familyPerMonth (null = no
 * monthly cap, since 2026-11-30); everyone else freePerMonth (only read by decide(), which only Plus requests reach).
 */
function limitFor(plus, source) {
  void source;
  if (plus) return AI_LIMITS.familyPerMonth == null ? null : AI_LIMITS.familyPerMonth;
  return AI_LIMITS.freePerMonth;
}

/** "You've used all 30 advanced feature uses for November. They reset on December 1." */
function limitMessage(limit, now = new Date()) {
  const reset = resetDate(now);
  return `You've used all ${limit} advanced feature uses for ${MONTHS[now.getUTCMonth()]}. ` +
    `They reset on ${MONTHS[reset.getUTCMonth()]} ${reset.getUTCDate()}.`;
}

function globalMessage(now = new Date()) {
  const reset = resetDate(now);
  return `Advanced features are taking a rest until ${MONTHS[reset.getUTCMonth()]} ${reset.getUTCDate()}. ` +
    'Everything else in Coquina still works.';
}

/**
 * The whole limit decision, given the counts read inside the transaction.
 * [userCount]/[dayCount] are the larger of the uid's and the identity's counters.
 * [freeGlobalCount] is the app-wide free pool's count (ignored with Plus); [spentMicros] is this month's real AI spend.
 * [source] picks the monthly cap (limitFor): a family account has none, so its `limit` comes back null.
 * Returns {allowed:true} or {allowed:false, reason:'limit'|'daily'|'global'}; monthly first, then daily, then the free
 * pool (reported as 'global': the same "taking a rest" message), then the global count and the monthly spend cap.
 */
function decide({ userCount, globalCount, plus, source, dayCount = 0, freeGlobalCount = 0, spentMicros = 0 }) {
  const limit = limitFor(plus, source);
  const dailyLimit = dailyLimitFor(plus);
  if (limit != null && userCount >= limit) return { allowed: false, reason: 'limit', limit, dailyLimit };
  if (dailyLimit != null && dayCount >= dailyLimit) return { allowed: false, reason: 'daily', limit, dailyLimit };
  if (!plus && freeGlobalCount >= AI_LIMITS.freeGlobalPerMonth) return { allowed: false, reason: 'global', limit, dailyLimit };
  const countFull = AI_LIMITS.globalPerMonth != null && globalCount >= AI_LIMITS.globalPerMonth;
  if (countFull || spentMicros >= spendCapMicros()) return { allowed: false, reason: 'global', limit, dailyLimit };
  return { allowed: true, limit, dailyLimit };
}

/**
 * Todd's change (2026-12-01): is this a Tidy everything ("fix everything in one go") request that skips the daily cap
 * and the app-wide monthly count? Only a family account's, only marked bulk: 'everything', only a Tidy kind.
 */
function isBulk(data, kind, plus, source) {
  return !!(data && data.bulk === 'everything' && plus === true && source === 'FAMILY' && AI_LIMITS.bulkKinds.includes(kind));
}

/** Uses a bulk run can still expect this month: what is left under the spend ceiling at the estimated cost a use. */
function bulkUsesLeft(spentMicros, capMicros) {
  return Math.max(0, Math.floor((capMicros - (Number(spentMicros) || 0)) / Math.round(AI_LIMITS.useEstimateDollars * 1e6)));
}

/** Todd 2026-12-01: one account's month spend cap in micro-dollars, or null for none (AI_LIMITS.accountMonthlyDollars). */
function accountCapMicros() {
  return AI_LIMITS.accountMonthlyDollars == null ? null : Math.round(AI_LIMITS.accountMonthlyDollars * 1e6);
}

/** Uses this account's own cap still allows (Infinity with no cap). */
function accountUsesLeft(accountSpentMicros) {
  const cap = accountCapMicros();
  return cap == null ? Infinity : usesLeftBySpend(accountSpentMicros, cap);
}

/** True when this account has spent its month. */
function accountCapReached(accountSpentMicros) {
  const cap = accountCapMicros();
  return cap != null && (Number(accountSpentMicros) || 0) >= cap;
}

/** "You've used this month's advanced features on your account. They come back on January 1." */
function accountMessage(now = new Date()) {
  const reset = resetDate(now);
  return "You've used this month's advanced features on your account. "
    + `They come back on ${MONTHS[reset.getUTCMonth()]} ${reset.getUTCDate()}.`;
}

/** Todd 2026-12-01 ("add a $5 limit to testers"): a test-packs-only account's month cap in micro-dollars, or null. */
function testerCapMicros() {
  return AI_LIMITS.testerMonthlyDollars == null ? null : Math.round(AI_LIMITS.testerMonthlyDollars * 1e6);
}

/** True when a test-packs-only account has spent its month (aiCosts/{YYYY-MM}/people/{uid} micros). */
function testerCapReached(accountSpentMicros) {
  const cap = testerCapMicros();
  return cap != null && (Number(accountSpentMicros) || 0) >= cap;
}

/** Uses the tester cap still allows (Infinity with no cap), at the estimated cost of a use. */
function testerUsesLeft(accountSpentMicros) {
  const cap = testerCapMicros();
  return cap == null ? Infinity : usesLeftBySpend(accountSpentMicros, cap);
}

/** "Test packs include up to $5 of advanced features a month. This resets on January 1." */
function testerMessage(now = new Date()) {
  const reset = resetDate(now);
  return `Test packs include up to $${AI_LIMITS.testerMonthlyDollars} of advanced features a month. `
    + `This resets on ${MONTHS[reset.getUTCMonth()]} ${reset.getUTCDate()}.`;
}

module.exports = {
  testerCapMicros, testerCapReached, testerUsesLeft, testerMessage,
  accountCapMicros, accountUsesLeft, accountCapReached, accountMessage,
  isBulk, bulkUsesLeft,
  monthKey, resetDate, isoDate, userUsageId, globalUsageId, freeGlobalUsageId, costMicros, spendCapMicros, limitFor, limitMessage, globalMessage, decide, MONTHS,
  dayKey, identityKey, identityUsageId, dailyLimitFor, dayCountOf, dailyMessage, usesLeftBySpend,
};
