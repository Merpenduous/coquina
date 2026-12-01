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
    for (const k of ['simplify', 'ask', 'substitute', 'tags', 'remix', 'mealplan', 'cleanup', 'mealtrain', 'tidy', 'learnformat']) {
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

  it('decide: no actions = balance (no free tier); then the month caps, raised by packs sold', () => {
    assert.deepEqual(ledger.decideLedger({ balance: 0, cost: 1, globalCount: 0, spentMicros: 0 }),
      { allowed: false, reason: 'balance' });
    assert.deepEqual(ledger.decideLedger({ balance: 2, cost: 3, globalCount: 0, spentMicros: 0 }),
      { allowed: false, reason: 'balance' });
    assert.deepEqual(ledger.decideLedger({ balance: 3, cost: 3, globalCount: 0, spentMicros: 0 }), { allowed: true });
    const cap = Math.round(AI_LIMITS.monthlySpendDollars * 1e6);
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 0, spentMicros: cap }).reason, 'global');
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 0, spentMicros: cap,
      globalData: { bonusMicros: ledger.bonusMicrosFor(75) } }).allowed, true);
    // Todd's change (2026-12-01): no app-wide count cap (globalPerMonth null), so any count passes; spend still stops.
    assert.equal(AI_LIMITS.globalPerMonth, null);
    assert.equal(ledger.caps({ packActions: 75 }).count, null);
    assert.equal(ledger.decideLedger({ balance: 9, cost: 1, globalCount: 1000000, spentMicros: 0 }).allowed, true);
  });

  it('messages', () => {
    assert.match(ledger.balanceMessage(0, 1), /See an example or get a pack/);
    assert.equal(ledger.balanceMessage(2, 6), 'This needs 6 actions and you have 2. Get a pack in Settings > Advanced features.');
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
