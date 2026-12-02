// Scale reminders (Todd 2026-12-02: "remind me on how to migrate up as we gain users"). Once a day the scaleWatch job
// (scaleWatch.js) reads the app-wide month counters the server already keeps, compares each with the limit it runs
// into, and writes:
//
//   one line per metric        jsonPayload.message = "coquina.scale"
//                              {metric, value, limit, pct, unit, tier, nextStep, month}
//   one extra line, rarely     jsonPayload.message = "coquina.scale.alert"   (same fields + level: 70 | 90)
//                              the first time this month a metric passes 70% or 90% of its limit. The log-based metric
//                              coquina_scale_alerts and its alert policy (tools/ops-setup.js alerts) email it to Todd.
//
// What it reads (about 60 document reads a day, whatever the number of users; never users/ or any per-person doc):
//   usage/_global_YYYY-MM (+ shards)   spentMicros (free + family AI), packNetMicros (net pack revenue)
//   usage/_paid_YYYY-MM (+ shards)     spentMicros (AI paid for with bought actions)
//   usage/_tts_YYYY-MM (+ shards)      chars (natural voice characters synthesized)
//   usage/_starter_YYYY-MM (+ shards)  spentMicros (starter actions), only once the starter pool exists in ledger.js
//   aiCosts/YYYY-MM (+ shards)         micros (every model call: our estimate of the Anthropic bill)
//   aiCosts/YYYY-MM/people  count()    accounts that used an advanced feature or natural voice this month: an
//                                      aggregation query (1 read per 1,000 accounts), not a read of those documents
//   ops/scaleWatch                     which reminders were already sent this month (written only when that changes)
//
// Monthly active users (MAU) are counted nowhere on the server. The honest stand-in is mau_floor: the accounts above.
// Everyone in it opened the app or the website this month, but many people who did never used AI, so the real MAU is
// higher. docs/SCALE.md says where the real numbers are (Expo, Firebase Analytics, Play Console, Cloudflare).
//
// Months are UTC months, like the counters. Only numbers and our own words are logged: no uid, email or payload.
'use strict';

const { AI_LIMITS, PAID_LIMITS } = require('../config');
const ledger = require('./ledger');
const speakLib = require('./speak');
const quota = require('./quota');
const costLog = require('./costLog');
const counters = require('./shardedCounter');
const { SCALE_WATCH, SCALE_TIERS } = require('../scaleConfig');

const MARKER = 'coquina.scale';
const ALERT_MARKER = 'coquina.scale.alert';

// ------------------------------------------------------------------------------------------------- pure (tested)

const dollarsOf = (micros) => Math.round((Number(micros) || 0) / 1e4) / 100;

/** "$1,234" / "$12.50". */
function usd(d) {
  const r = Math.round((Number(d) || 0) * 100) / 100;
  return `$${Number.isInteger(r) ? r.toLocaleString('en-US')
    : r.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}
const count = (n) => Math.round(Number(n) || 0).toLocaleString('en-US');

/** [value] as a percentage of [limit], to one decimal; null when there is no limit. */
function pctOf(value, limit) {
  const l = Number(limit);
  if (!(l > 0)) return null;
  return Math.round((Math.max(0, Number(value) || 0) / l) * 1000) / 10;
}

/** The alert levels (70, 90: whole percents) that [pct] has reached, lowest first. */
function levelsReached(pct, levels = SCALE_WATCH.alertLevels) {
  if (pct == null) return [];
  return levels.map((l) => Math.round(l * 100)).filter((l) => pct >= l).sort((a, b) => a - b);
}

/** The playbook tier [n] monthly users are heading for: the first whose MAU is above n (the last one past it). */
function nextTier(n, tiers = SCALE_TIERS) {
  return tiers.find((t) => t.mau > (Number(n) || 0)) || tiers[tiers.length - 1];
}

function voiceStep(limit) {
  if (limit < 4000000) {
    return 'Raise speak.js LIMITS.globalMonthlyChars to 4,000,000 once the voices are WaveNet (Google\'s free tier, $0); '
      + 'on Neural2 every million over 1M costs $16, so that needs Todd\'s OK.';
  }
  if (limit < 12000000) {
    return 'Todd\'s OK: raise speak.js LIMITS.globalMonthlyChars to 12,000,000 (WaveNet: at most about $32 a month over '
      + 'the free 4 million).';
  }
  return 'Todd\'s OK: raise speak.js LIMITS.globalMonthlyChars again (WaveNet costs about $4 per extra million characters).';
}

/**
 * Every metric row from the month's counter totals (plain objects, {} when missing) and the count of accounts that used
 * AI or voice this month (null when the count failed). Rows: {metric, value, limit, pct, unit, tier, nextStep, ...}.
 */
function buildMetrics({ global = {}, paid = {}, tts = {}, starter = null, aiMonth = {}, activeAccounts = null } = {}) {
  const rows = [];
  const add = ({ metric, unit, value, limit, tier, nextStep, ...extra }) => rows.push({
    metric, value, limit, pct: pctOf(value, limit), unit, tier, nextStep, ...extra });

  // Free and family AI against its month ceiling ($175 + pack bonus; ledger.caps).
  const freeCap = dollarsOf(ledger.caps(global).spendMicros);
  const freeSpent = dollarsOf(global.spentMicros);
  add({ metric: 'free_family_ai', unit: 'usd', value: freeSpent, limit: freeCap, tier: 'now',
    nextStep: `Free and family AI has cost ${usd(freeSpent)} of this month's ${usd(freeCap)} ceiling `
      + '(config.js AI_LIMITS.monthlySpendDollars plus any pack bonus). At 100% family and starter AI rest until the 1st; '
      + 'bought packs keep working. First look for one heavy account (node firebase/tools/ai-costs.js). If it is real '
      + 'growth: move Sonnet kinds to Haiku in config/ai, or Todd raises monthlySpendDollars.' });

  // The starter pool (AI_LIMITS.starterPool), once it exists.
  let starterCap = 0;
  if (starter && AI_LIMITS.starterPool && typeof ledger.starterCapMicros === 'function') {
    starterCap = dollarsOf(ledger.starterCapMicros(global));
    const s = dollarsOf(starter.spentMicros);
    add({ metric: 'starter_pool', unit: 'usd', value: s, limit: starterCap, tier: 'now',
      nextStep: `Starter actions have cost ${usd(s)} of this month's ${usd(starterCap)} starter pool `
        + '(AI_LIMITS.starterPool: base + 5% of net pack revenue). At 100% new people see the example until the 1st. '
        + 'If starters turn into pack buyers, Todd can raise starterPool.baseDollars; if not, leave it.' });
  }

  // Paid AI against the paid backstop's CEILING (the month cap grows with sales up to it; ledger.paidCapMicros).
  const ceiling = Number(PAID_LIMITS.monthlyCeilingDollars) || 0;
  const paidSpent = dollarsOf(paid.spentMicros);
  const paidCap = dollarsOf(ledger.paidCapMicros(global));
  const nextCeiling = ceiling < 2500 ? 2500 : Math.ceil((paidSpent * 2.5) / 500) * 500;
  add({ metric: 'paid_ai_ceiling', unit: 'usd', value: paidSpent, limit: ceiling, tier: '25k', monthCap: paidCap,
    nextStep: `Paid AI has cost ${usd(paidSpent)} this month against the ${usd(ceiling)} ceiling `
      + `(config.js PAID_LIMITS.monthlyCeilingDollars; this month's cap is ${usd(paidCap)}). Todd's OK: once a month passes `
      + `$600, raise it to ${nextCeiling}, after raising the Anthropic limit by the same amount. At the cap paying `
      + 'customers see "paused" (their actions are safe).' });

  // Natural voice characters against the app-wide month cap (lib/speak.js).
  const voiceLimit = Number(speakLib.LIMITS.globalMonthlyChars) || 0;
  const chars = Math.max(0, Number(tts.chars) || 0);
  add({ metric: 'voice_chars', unit: 'chars', value: chars, limit: voiceLimit,
    tier: voiceLimit < 4000000 ? '3.5k' : voiceLimit < 12000000 ? '10k' : '50k',
    nextStep: `Natural voice has read ${count(chars)} of its ${count(voiceLimit)} characters this month. At 100% Cook `
      + `mode uses the phone's own voice until the 1st. ${voiceStep(voiceLimit)}` });

  // Every model call this month (our estimate) against the Anthropic limit Todd set (scaleConfig.js).
  const orgLimit = Number(SCALE_WATCH.anthropicOrgLimitDollars) || 0;
  const aiAll = dollarsOf(aiMonth.micros);
  const suggested = Math.ceil((ceiling + dollarsOf(ledger.caps(global).spendMicros) + starterCap
    + SCALE_WATCH.anthropicSlackDollars) / 50) * 50;
  add({ metric: 'anthropic_month', unit: 'usd', value: aiAll, limit: orgLimit, tier: '10k', suggestedLimit: suggested,
    nextStep: `AI has cost about ${usd(aiAll)} this month (our estimate; Claude Console > Usage is the real bill) against `
      + `the ${usd(orgLimit)} Anthropic limit. At the limit Anthropic refuses every AI call until the 1st. Todd: raise it `
      + `in the Claude Console (Settings > Limits) to about ${usd(suggested)}, above the app's own ceilings, then set `
      + 'anthropicOrgLimitDollars in firebase/functions/scaleConfig.js to match.' });

  // Todd 2026-12-02 ("build caches"): what the answer and barcode caches saved this month (lib/answerCache.js). For
  // the record only: no limit, so it never sends a reminder. Shown once the cache has answered anything.
  const cache = aiMonth.cache || {};
  const hits = Math.max(0, Number(cache.hits) || 0);
  if (hits > 0 || Number(cache.misses) > 0) {
    const saved = dollarsOf(cache.savedMicros);
    const misses = Math.max(0, Number(cache.misses) || 0);
    add({ metric: 'ai_cache_saved', unit: 'usd', value: saved, limit: null, tier: 'info', hits, misses,
      nextStep: `The AI caches answered ${count(hits)} requests without a model call this month, saving about `
        + `${usd(saved)} (${count(misses)} paid calls were not in the cache). Nothing to do; node firebase/tools/ai-costs.js `
        + 'shows it by feature. config/ai {cache: {off: true}} switches the caches off.' });
  }

  // What buyers paid this month (net / (1 - commission), an estimate) against RevenueCat's free allowance.
  const net = dollarsOf(Math.max(0, Number(global.packNetMicros) || 0));
  const gross = Math.round((net / (1 - SCALE_WATCH.assumedStoreCommission)) * 100) / 100;
  add({ metric: 'revenuecat_free', unit: 'usd', value: gross, limit: SCALE_WATCH.revenueCatFreeDollars, tier: '10k',
    packNet: net,
    nextStep: `Packs brought in about ${usd(gross)} this month before store fees (${usd(net)} net). RevenueCat is free `
      + `under ${usd(SCALE_WATCH.revenueCatFreeDollars)} a month, then charges 1% of all of it to the card on file. `
      + 'Nothing to change in code: check RevenueCat > Billing and add it to the running costs.' });

  // Monthly users: the honest floor (accounts that used AI or voice), against the next playbook tier.
  if (activeAccounts != null) {
    const t = nextTier(activeAccounts);
    add({ metric: 'mau_floor', unit: 'accounts', value: activeAccounts, limit: t.mau, tier: t.id,
      nextStep: `At least ${count(activeAccounts)} accounts used an advanced feature or natural voice this month (the `
        + `real monthly users are more: check Expo > Usage). Next tier ${t.id}: ${t.todo} Steps: docs/SCALE.md, ${t.id}.` });
  }
  return rows;
}

/** A Firestore-safe state key: metric, tier and level ("voice_chars_10k_70"). */
const stateKey = (row, level) => `${row.metric}_${String(row.tier).replace(/[^A-Za-z0-9]/g, '-')}_${level}`;

/**
 * Which rows to send a reminder for, given what was sent this month ([state] = ops/scaleWatch data or null). A row
 * gets ONE reminder for the highest level it has reached, unless that level (for that metric and tier) was already
 * sent this month; every level it has reached is then marked sent, so a jump straight to 90% never sends a stale 70%
 * later. A new month starts with nothing sent. Returns {alerts: [{...row, level}], state, changed}.
 */
function planAlerts(rows, state, month, day) {
  const fresh = !state || state.month !== month || !state.sent || typeof state.sent !== 'object';
  const sent = fresh ? {} : { ...state.sent };
  const alerts = [];
  for (const row of rows) {
    const reached = levelsReached(row.pct);
    if (!reached.length) continue;
    const top = reached[reached.length - 1];
    if (!sent[stateKey(row, top)]) alerts.push({ ...row, level: top });
    for (const l of reached) if (!sent[stateKey(row, l)]) sent[stateKey(row, l)] = day;
  }
  const changed = fresh || Object.keys(sent).length !== Object.keys(state.sent).length;
  return { alerts, state: { month, sent }, changed };
}

// ----------------------------------------------------------------------------------------------- Firestore (reads)

/** Accounts with a cost-ledger entry this month (count() aggregation), or null when the count fails. */
async function activeAccountsOf(db, month) {
  try {
    const snap = await db.collection(costLog.COLLECTION).doc(month).collection('people').count().get();
    return Number(snap.data().count) || 0;
  } catch (e) {
    console.error('scaleWatch: active account count failed', (e && e.code) || 'error');
    return null;
  }
}

/**
 * The daily job: reads the counters, logs one coquina.scale line per metric and a coquina.scale.alert line for each new
 * crossing, and records the crossings in ops/scaleWatch. [log] = firebase-functions/logger (or a test double with
 * info / warn). Returns {rows, alerts}.
 */
async function runScaleWatch(db, { now = new Date(), log = require('firebase-functions/logger') } = {}) {
  const month = quota.monthKey(now);
  const usage = db.collection('usage');
  const starterOn = Boolean(AI_LIMITS.starterPool && typeof ledger.starterUsageId === 'function');
  const stateRef = db.doc(SCALE_WATCH.stateDoc);
  const [global, paid, tts, starter, aiMonth, activeAccounts, stateSnap] = await Promise.all([
    counters.total(db, usage.doc(quota.globalUsageId(now))),
    counters.total(db, usage.doc(ledger.paidUsageId(month))),
    counters.total(db, usage.doc(speakLib.globalMonthId(month))),
    starterOn ? counters.total(db, usage.doc(ledger.starterUsageId(month))) : Promise.resolve(null),
    counters.total(db, db.collection(costLog.COLLECTION).doc(month)),
    activeAccountsOf(db, month),
    stateRef.get(),
  ]);
  const rows = buildMetrics({ global, paid, tts, starter, aiMonth, activeAccounts });
  for (const r of rows) log.info(MARKER, { ...r, month });
  const plan = planAlerts(rows, stateSnap.exists ? stateSnap.data() : null, month, quota.dayKey(now));
  if (plan.changed) {
    try {
      await stateRef.set({ ...plan.state, updatedAt: now }, { merge: false });
    } catch (e) {
      console.error('scaleWatch: state not saved', (e && e.code) || 'error'); // tomorrow may repeat a reminder
    }
  }
  for (const a of plan.alerts) log.warn(ALERT_MARKER, { ...a, month });
  return { rows, alerts: plan.alerts };
}

module.exports = { MARKER, ALERT_MARKER, dollarsOf, usd, pctOf, levelsReached, nextTier, buildMetrics, stateKey, planAlerts,
  activeAccountsOf, runScaleWatch };
