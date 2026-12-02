// Phase 8 ledger helpers (no Firebase): node --test (from functions/).
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const ledger = require('../lib/ledger');
const { AI_LIMITS, ACTION_PACKS } = require('../config');

describe('ledger', () => {
  it('packs: the three products and nothing else', () => {
    assert.deepEqual(ACTION_PACKS, { coquina_pack_75: 75, coquina_pack_175: 175, coquina_pack_400: 400 });
    assert.equal(ledger.packActions('coquina_pack_175'), 175);
    assert.equal(ledger.packActions('coquina_plus'), 0);
    assert.equal(ledger.packActions(undefined), 0);
  });

  it('costs: 1 per help, scan 2, organize 3 for every started 20 recipes', () => {
    for (const k of ['simplify', 'tidy', 'standardize', 'compare']) {
      assert.equal(ledger.actionCost(k, '{}'), 1, k);
    }
    assert.equal(ledger.actionCost('scan', '{}'), 2);
    const org = (n) => JSON.stringify({ recipes: Array.from({ length: n }, (_, i) => ({ id: String(i) })) });
    assert.equal(ledger.actionCost('organize', org(1)), 3);
    assert.equal(ledger.actionCost('organize', org(20)), 3);
    assert.equal(ledger.actionCost('organize', org(21)), 6);
    assert.equal(ledger.actionCost('organize', org(40)), 6);
    assert.equal(ledger.actionCost('organize', 'not json'), 3);
    // Todd's change (1.0.38): a batch Clean up is one action per recipe; an unreadable one counts as 1.
    assert.equal(ledger.actionCost('tidybatch', org(4)), 4);
    assert.equal(ledger.actionCost('tidybatch', org(0)), 1);
    assert.equal(ledger.actionCost('tidybatch', 'not json'), 1);
  });

  // AI economics review (Todd 2026-12-02, "your recommendations").
  it('costs follow the model a request runs on: Adapt 2 on Opus, 1 on Sonnet or Haiku; learnformat free', () => {
    const { AI_MODELS, ACTION_COSTS } = require('../config');
    assert.equal(AI_MODELS.adapt, 'claude-opus-5-5', 'Adapt stays on Opus until its side-by-side passes');
    assert.equal(ledger.actionCost('adapt', '{}'), 2, 'its default model (Opus) = 2 actions');
    assert.equal(ledger.actionCost('adapt', '{}', 'claude-opus-5-5'), 2);
    assert.equal(ledger.actionCost('adapt', '{}', 'claude-sonnet-5-5'), 1, 'config/ai models.adapt = Sonnet: 1 action');
    assert.equal(ledger.actionCost('adapt', '{}', 'claude-haiku-5-5'), 1);
    assert.equal(ledger.actionCost('learnformat', '{}'), 0);
    assert.equal(ledger.actionCost('learnformat', '{}', 'claude-sonnet-5-5'), 0);
    assert.equal(ledger.actionCost('scan', '{}', 'claude-sonnet-5-5'), 2);
    // Packs-only economics (Todd 2026-12-02): Snap on Opus by photo count, 0-2 photos 2 actions, 3 photos 3.
    const photos = (n) => JSON.stringify({ mode: 'handwritten', text: '', images: Array.from({ length: n }, () => ({ data: 'x' })) });
    assert.deepEqual([0, 1, 2, 3].map((n) => ledger.actionCost('scan', photos(n))), [2, 2, 2, 3]);
    assert.deepEqual([0, 1, 2, 3].map((n) => ledger.actionCost('scan', photos(n), 'claude-sonnet-5-5')), [2, 2, 2, 2]);
    assert.equal(ledger.actionCost('scan', photos(5)), 3, 'more than 3 (refused later) prices as 3');
    assert.equal(ledger.actionCost('scan', 'not json'), 2);
    assert.deepEqual(ACTION_COSTS.scanOnOpusByPhotos, [2, 2, 2, 3]);
    assert.equal(ledger.actionCost('simplify', '{}', 'claude-opus-5-5'), 1, 'only kinds in ACTION_COSTS.onOpus change');
    assert.deepEqual(Object.keys(ACTION_COSTS.onOpus), ['adapt']);
    assert.equal(ledger.actionCost('voice', ''), ACTION_COSTS.voice);
    assert.equal(ACTION_COSTS.voice, 1, 'natural voice stays 1 action on WaveNet');
    assert.equal(ledger.isOpus('claude-opus-5-5'), true);
    assert.equal(ledger.isOpus('claude-sonnet-5-5'), false);
    assert.equal(ledger.isOpus(null), false);
  });

  it('kindCosts (getQuota costs) follows config/ai: no override = today, an Adapt switch to Sonnet = 1', () => {
    assert.deepEqual(ledger.kindCosts(null),
      { simplify: 1, standardize: 1, compare: 1, tidy: 1, adapt: 2, scan: 2, learnformat: 0, organize: 3, filecollections: 3,
        scan3: 3 });
    // Todd 2026-12-02: Organize and File these for me per request of up to 20 recipes, the price actionCost charges.
    assert.equal(ledger.kindCosts(null).organize, ledger.actionCost('organize', JSON.stringify({ recipes: Array(20).fill({}) })));
    assert.equal(ledger.kindCosts(null).organize, require('../config').ACTION_COSTS.organizePerBatch);
    assert.equal(ledger.kindCosts(null).filecollections, ledger.actionCost('filecollections', JSON.stringify({ recipes: [{}] })));
    assert.deepEqual(ledger.kindCosts({ off: false, models: {} }), ledger.kindCosts(null));
    const sonnet = ledger.kindCosts({ off: false, models: { adapt: 'claude-sonnet-5-5', scan: 'claude-sonnet-5-5' } });
    assert.equal(sonnet.adapt, 1);
    assert.equal(sonnet.scan, 2);
    assert.equal(sonnet.scan3, 2, 'Snap on Sonnet: today\'s price whatever the photo count');
    // and back: an incident that routes Adapt to Opus again prices it at 2 at once
    assert.equal(ledger.kindCosts({ models: { adapt: 'claude-opus-5-5' } }).adapt, 2);
  });

  it('decide: no actions = balance (no free tier); then the month caps, raised by packs sold', () => {
    assert.deepEqual(ledger.decideLedger({ balance: 0, cost: 1, globalCount: 0, spentMicros: 0 }),
      { allowed: false, reason: 'balance' });
    assert.deepEqual(ledger.decideLedger({ balance: 2, cost: 3, globalCount: 0, spentMicros: 0 }),
      { allowed: false, reason: 'balance' });
    assert.deepEqual(ledger.decideLedger({ balance: 3, cost: 3, globalCount: 0, spentMicros: 0 }), { allowed: true });
    const cap = Math.round(AI_LIMITS.monthlySpendDollars * 1e6);
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 0, spentMicros: cap }).reason, 'global');
    // a month doc that holds bonusMicros (from before 2026-12-02) still raises the cap by it
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 0, spentMicros: cap,
      globalData: { bonusMicros: 1575000 } }).allowed, true);
    // Packs-only economics (Todd 2026-12-02): pack sales no longer grow the free/family ceiling.
    assert.equal(AI_LIMITS.packSpendPerActionDollars, 0);
    assert.equal(ledger.bonusMicrosFor(75), 0);
    assert.equal(AI_LIMITS.monthlySpendDollars, 175);
    // Todd's change (2026-12-01): no app-wide count cap (globalPerMonth null), so any count passes; spend still stops.
    assert.equal(AI_LIMITS.globalPerMonth, null);
    assert.equal(ledger.caps({ packActions: 75 }).count, null);
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 1000000, spentMicros: 0 }).allowed, true);
  });

  it('messages', () => {
    assert.match(ledger.balanceMessage(0, 1), /See an example or get a pack/);
    assert.equal(ledger.balanceMessage(2, 6), 'This needs 6 actions and you have 2. Get a pack in Settings > Advanced features.');
    // AI economics review (2026-12-02): an Adapt on Opus with 1 action left (what an older app that thinks it costs 1 sees)
    assert.equal(ledger.balanceMessage(1, 2), 'This needs 2 actions and you have 1. Get a pack in Settings > Advanced features.');
    // a free kind (learnformat) for someone holding actions that were never bought
    assert.match(ledger.balanceMessage(5, 0), /comes with any pack/);
    assert.match(ledger.balanceMessage(0, 0), /See an example or get a pack/);
  });

  it('who bought: the first non-anonymous id', () => {
    assert.deepEqual(ledger.candidateUids({ app_user_id: '$RCAnonymousID:1', original_app_user_id: 'uid1', aliases: ['uid1', 'uid2', 'bad id'] }),
      ['uid1', 'uid2']);
    assert.deepEqual(ledger.candidateUids({}), []);
  });

  it('purchase ids are per store transaction and safe as doc ids', () => {
    assert.equal(ledger.purchaseId({ store: 'PLAY_STORE', transaction_id: 'GPA.12-34/56' }), 'PLAY_STORE_GPA.12-34-56');
    assert.equal(ledger.purchaseId({ store: 'APP_STORE', original_transaction_id: '2000' }), 'APP_STORE_2000');
    assert.equal(ledger.purchaseId({}), null);
  });

  it('events: purchase credits once, refund takes back once, reversal gives again', () => {
    assert.equal(ledger.eventAction({ type: 'NON_RENEWING_PURCHASE' }), 'credit');
    assert.equal(ledger.eventAction({ type: 'CANCELLATION' }), 'refund');
    assert.equal(ledger.eventAction({ type: 'REFUND_REVERSED' }), 'unrefund');
    assert.equal(ledger.eventAction({ type: 'TEST' }), 'ignore');
    assert.equal(ledger.eventAction({ type: 'RENEWAL' }), 'ignore');
    assert.deepEqual(ledger.planPurchase('credit', null, 75), { record: { refunded: false, credited: true }, delta: 75 });
    assert.equal(ledger.planPurchase('credit', { actions: 75 }, 75), null);
    assert.deepEqual(ledger.planPurchase('refund', { actions: 75, credited: true, refunded: false }, 75),
      { record: { refunded: true }, delta: -75 });
    assert.equal(ledger.planPurchase('refund', { actions: 75, refunded: true }, 75), null);
    assert.deepEqual(ledger.planPurchase('refund', null, 75), { record: { refunded: true, credited: false }, delta: 0 });
    assert.equal(ledger.planPurchase('credit', { refunded: true, credited: false }, 75), null);
    assert.deepEqual(ledger.planPurchase('unrefund', { actions: 75, refunded: true, credited: true }, 75),
      { record: { refunded: false }, delta: 75 });
    assert.equal(ledger.planPurchase('unrefund', { actions: 75, refunded: true, credited: false }, 75), null);
  });
});

// Todd's change (1.0.25 server): paid pack actions keep working past the $50 free/family cap.
describe('paid backstops', () => {
  const { PAID_LIMITS, PAID_MONTHLY_CAP_USD } = require('../config');
  const month = Math.round(PAID_LIMITS.monthlyCapDollars * 1e6);
  const day = Math.round(PAID_LIMITS.perUserDailyDollars * 1e6);

  it('defaults: $200 a month for all paid use, $5 a day per account, warn at 80%', () => {
    assert.equal(PAID_MONTHLY_CAP_USD, 200);
    assert.equal(PAID_LIMITS.perUserDailyDollars, 5);
    assert.equal(PAID_LIMITS.warnAt, 0.8);
  });

  it('the $50 cap never stops a paid request; the balance still comes first', () => {
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1 }), { allowed: true });
    assert.equal(ledger.decidePaid({ balance: 0, cost: 1 }).reason, 'balance');
    assert.equal(ledger.decidePaid({ balance: 2, cost: 3, paidSpentMicros: month }).reason, 'balance');
  });

  it('the paid month cap and the per-account day cap pause it, with nothing charged', () => {
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: month }),
      { allowed: false, reason: 'paused', which: 'month' });
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, userDaySpentMicros: day }),
      { allowed: false, reason: 'paused', which: 'day' });
    assert.equal(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: month - 1, userDaySpentMicros: day - 1 }).allowed,
      true);
    assert.match(ledger.PAUSED_MESSAGE, /actions are safe/);
  });

  it('warns once, when a counter crosses 80%', () => {
    assert.equal(ledger.crossesWarning(0, 100, 1000), false);
    assert.equal(ledger.crossesWarning(790, 20, 1000), true);
    assert.equal(ledger.crossesWarning(800, 20, 1000), false);
  });

  it('counter ids', () => {
    assert.equal(ledger.paidUsageId('2026-11'), '_paid_2026-11');
    assert.equal(ledger.paidUserUsageId('u1', '2026-11-27'), '_paiduser_u1_2026-11-27');
  });

  it('index.js: paid requests use decidePaid and count on the paid counters', () => {
    const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'index.js'), 'utf8');
    assert.match(src, /ledger\.decidePaid\(/);
    assert.match(src, /recordPaidSpend\(taken\.paidRefs, spend\)/);
    assert.doesNotMatch(src, /ledger\.decideLedger\(/);
  });
});

// DB review CP-1 (2026-12-02): the paid month cap grows with the month's real (PRODUCTION) net pack revenue.
//   cap = min(monthlyCeilingDollars, monthlyCapDollars + revenueShare x max(0, packNetMicros))
describe('paid month cap scales with net pack revenue', () => {
  const { PAID_LIMITS, PACK_REVENUE, AI_LIMITS } = require('../config');
  const $ = (d) => Math.round(d * 1e6);
  const base = $(PAID_LIMITS.monthlyCapDollars);
  const ceiling = $(PAID_LIMITS.monthlyCeilingDollars);
  // Net revenue at which the cap reaches the ceiling: ($1,000 - $200) / 0.75 = $1,066.67.
  const atCeiling = Math.ceil((ceiling - base) / PAID_LIMITS.revenueShare);

  it('defaults Todd signs off on: $200 base, 75% of net revenue, $1,000 ceiling', () => {
    assert.equal(PAID_LIMITS.monthlyCapDollars, 200);
    assert.equal(PAID_LIMITS.revenueShare, 0.75);
    assert.equal(PAID_LIMITS.monthlyCeilingDollars, 1000);
    assert.ok(PAID_LIMITS.revenueShare > 0 && PAID_LIMITS.revenueShare < 1, 'paid AI never costs more than packs bring in');
    assert.ok(PAID_LIMITS.monthlyCeilingDollars >= PAID_LIMITS.monthlyCapDollars);
    assert.equal(PAID_LIMITS.perUserDailyDollars, 5, 'the per-account day backstop is unchanged');
  });

  it('no doc, no sales, junk or negative revenue (more refunds than sales): exactly the old $200', () => {
    for (const d of [null, undefined, {}, { packNetMicros: 0 }, { packNetMicros: -$(50) }, { packNetMicros: 'x' },
      { packNetMicros: NaN }, { packActions: 400, bonusMicros: $(12) }]) {
      assert.equal(ledger.paidCapMicros(d), base, JSON.stringify(d));
    }
  });

  it('adds 75 cents of room per net revenue dollar', () => {
    assert.equal(ledger.paidCapMicros({ packNetMicros: $(1) }), base + $(0.75));
    assert.equal(ledger.paidCapMicros({ packNetMicros: $(100) }), $(275));
    assert.equal(ledger.paidCapMicros({ packNetMicros: $(400) }), $(500));
  });

  it('stops at the ceiling: just below, at, and far above it', () => {
    assert.ok(ledger.paidCapMicros({ packNetMicros: atCeiling - 2 }) < ceiling);
    assert.equal(ledger.paidCapMicros({ packNetMicros: atCeiling }), ceiling);
    assert.equal(ledger.paidCapMicros({ packNetMicros: $(1e6) }), ceiling);
  });

  it('decidePaid pauses at the scaled cap, not at $200, and keeps every other backstop', () => {
    const cap = ledger.paidCapMicros({ packNetMicros: $(400) }); // $500
    assert.equal(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: base, monthCapMicros: cap }).allowed, true);
    assert.equal(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: cap - 1, monthCapMicros: cap }).allowed, true);
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: cap, monthCapMicros: cap }),
      { allowed: false, reason: 'paused', which: 'month' });
    // The order is unchanged: balance, then the tester cap, then month, then the account's day.
    assert.equal(ledger.decidePaid({ balance: 0, cost: 1, paidSpentMicros: cap, monthCapMicros: cap }).reason, 'balance');
    assert.equal(ledger.decidePaid({ balance: 9, cost: 1, monthCapMicros: cap, tester: true,
      accountSpentMicros: $(AI_LIMITS.testerMonthlyDollars) }).reason, 'tester');
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, monthCapMicros: cap, userDaySpentMicros: $(PAID_LIMITS.perUserDailyDollars) }),
      { allowed: false, reason: 'paused', which: 'day' });
  });

  it('decidePaid without a cap, or with a junk one, uses the base $200 (older callers, a missing doc)', () => {
    for (const monthCapMicros of [undefined, null, NaN, 'x']) {
      assert.equal(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: base - 1, monthCapMicros }).allowed, true);
      assert.equal(ledger.decidePaid({ balance: 9, cost: 1, paidSpentMicros: base, monthCapMicros }).reason, 'paused');
    }
  });

  it('net revenue: RevenueCat price minus tax and commission', () => {
    assert.equal(ledger.netRevenueMicros({ product_id: 'coquina_pack_75', price: 4.99, tax_percentage: 0, commission_percentage: 0.15 }),
      Math.round(4.99 * 0.85 * 1e6));
    assert.equal(ledger.netRevenueMicros({ price: 19.99, tax_percentage: 0.1, commission_percentage: 0.15 }),
      Math.round(19.99 * 0.75 * 1e6));
    // Shares sent as percentages are read as such.
    assert.equal(ledger.netRevenueMicros({ price: 10, tax_percentage: 10, commission_percentage: 15 }), $(7.5));
  });

  it('net revenue: missing price uses the list price; missing commission assumes the highest (30%)', () => {
    assert.equal(PACK_REVENUE.fallbackCommission, 0.3);
    assert.equal(ledger.netRevenueMicros({ product_id: 'coquina_pack_400' }), Math.round(19.99 * 0.7 * 1e6));
    assert.equal(ledger.netRevenueMicros({ product_id: 'coquina_pack_175', price: null, commission_percentage: 0.15 }),
      Math.round(9.99 * 0.85 * 1e6));
    for (const p of Object.keys(PACK_REVENUE.listPriceUsd)) assert.ok(ledger.packActions(p) > 0, `${p} is a pack`);
  });

  it('net revenue is never negative and never from nothing', () => {
    assert.equal(ledger.netRevenueMicros({ product_id: 'nope' }), 0);
    assert.equal(ledger.netRevenueMicros({ price: -4.99, product_id: 'coquina_pack_75', commission_percentage: 0.15 }),
      Math.round(4.99 * 0.85 * 1e6), 'a negative (refund) price falls back to the list price; refunds use netMicros');
    assert.equal(ledger.netRevenueMicros({ price: 5, tax_percentage: 0.8, commission_percentage: 0.5 }), 0);
    assert.equal(ledger.netRevenueMicros(null), 0);
  });

  it('index.js: the paid path reads the month doc and passes the scaled cap to decidePaid and the 80% warning', () => {
    const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'index.js'), 'utf8');
    // DM-4 (#142): read as the shard total outside the transaction (the pack fields stay on the base doc it includes).
    // (2026-12-02: the same total is kept as globalNow, which the starter's free-ceiling check reads too.)
    assert.match(src, /const globalNow = await counters\.total\(db, globalRef\);\n\s*const monthCapMicros = ledger\.paidCapMicros\(globalNow\)/);
    assert.match(src, /accountSpentMicros: [^\n]*monthCapMicros \}\)/);
    assert.match(src, /const month = Number\(refs\.monthCapMicros\) > 0/);
    assert.doesNotMatch(src, /PAID_LIMITS\.monthlyCapDollars/);
  });
});
