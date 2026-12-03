// One-time starter actions (lib/starter.js): which requests it covers, how a request is split, and that the doc
// fields it uses are never the ones cloud sync reads. Pure (no emulator); the callables are in firebase/test.
'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const starter = require('../lib/starter');
const { STARTER, AI_KINDS } = require('../config');
const { modelFor } = require('../lib/aiConfig');
const { memberEntitled } = require('../families');

test('the starter is 10 actions on Haiku and Sonnet only', () => {
  assert.equal(STARTER.actions, 10);
  assert.deepEqual([...STARTER.tiers], ['haiku', 'sonnet']);
  assert.equal(starter.modelTier('claude-haiku-5-5'), 'haiku');
  assert.equal(starter.modelTier('claude-sonnet-5-5'), 'sonnet');
  assert.equal(starter.modelTier('claude-opus-5-5'), 'opus');
  assert.equal(starter.modelTier('something-else'), null);
  assert.equal(starter.modelTier(undefined), null);
});

test('covers follows the model a kind actually runs on, not a list of kinds', () => {
  const none = { models: {} };
  for (const kind of AI_KINDS) {
    const model = modelFor(kind, null);
    const cheap = /^claude-(haiku|sonnet)/.test(model) && !starter.PACK_ONLY_KINDS.includes(kind);
    assert.equal(starter.covers(kind, none), cheap, `${kind} on ${model}`);
  }
  // Today: Clean up, Organize, File, Simplify, Standardize, Compare yes; Snap and Adapt (Opus) no.
  assert.equal(starter.covers('tidy', none), true);
  assert.equal(starter.covers('tidybatch', none), true);
  assert.equal(starter.covers('simplify', none), true);
  assert.equal(starter.covers('compare', none), true);
  assert.equal(starter.covers('scan', none), false);
  assert.equal(starter.covers('adapt', none), false);
  assert.equal(starter.covers('adaptsave', none), false, 'a Save pays as Adapt');
  // config/ai moves a kind: the starter follows it both ways.
  assert.equal(starter.covers('adapt', { models: { adapt: 'claude-sonnet-5-5' } }), true);
  assert.equal(starter.covers('adaptsave', { models: { adapt: 'claude-sonnet-5-5' } }), true);
  assert.equal(starter.covers('tidy', { models: { tidy: 'claude-opus-5-5' } }), false);
  // Pack features whatever the model.
  assert.equal(starter.covers('label', none), false, 'label reads need a bought pack');
  assert.equal(starter.covers('voice', none), false, 'the natural voice is not a model call');
  assert.deepEqual(starter.coveredKinds(['tidy', 'scan', 'label'], none), ['tidy']);
  assert.equal(starter.covers('tidy', undefined), true, 'no settings = config.js defaults');
});

test('split: the starter pays first when it covers the request, pack actions pay the rest', () => {
  assert.deepEqual(starter.split({ cost: 1, starterBalance: 10, covered: true }), { fromStarter: 1, fromPack: 0 });
  assert.deepEqual(starter.split({ cost: 6, starterBalance: 4, covered: true }), { fromStarter: 4, fromPack: 2 });
  assert.deepEqual(starter.split({ cost: 2, starterBalance: 10, covered: false }), { fromStarter: 0, fromPack: 2 });
  assert.deepEqual(starter.split({ cost: 0, starterBalance: 10, covered: true }), { fromStarter: 0, fromPack: 0 });
  assert.deepEqual(starter.split({ cost: 3, starterBalance: 0, covered: true }), { fromStarter: 0, fromPack: 3 });
});

test('giveBackSplit: given-back actions go to the pack first, then the starter, never more than was paid', () => {
  const paid = { fromStarter: 4, fromPack: 2 };
  assert.deepEqual(starter.giveBackSplit(6, paid), { toPack: 2, toStarter: 4 });
  assert.deepEqual(starter.giveBackSplit(1, paid), { toPack: 1, toStarter: 0 });
  assert.deepEqual(starter.giveBackSplit(3, paid), { toPack: 2, toStarter: 1 });
  assert.deepEqual(starter.giveBackSplit(99, paid), { toPack: 2, toStarter: 4 });
  assert.deepEqual(starter.giveBackSplit(1, { fromStarter: 1, fromPack: 0 }), { toPack: 0, toStarter: 1 });
});

// 2026-12-03: getQuota's numbers. The app (PacksUi.bought, coquina-app #224) and the website (actionsLine) show a
// family account "Covered by your family · N bought actions saved for later" with N = balance - starterBalance, and
// every build since the starter shows "free actions to try" whenever starterBalance > 0 (no family check there).
const bought = (q) => Math.max(0, (q.balance || 0) - Math.max(0, q.starterBalance || 0));

test('quotaActions, family: balance is the bought actions only, no starterBalance (starter before allowlisting)', () => {
  const q = starter.quotaActions({ balance: 75, starterBalance: 10, starterGranted: 10, starterAt: 1 }, true);
  assert.deepEqual(q, { balance: 75, packBalance: 75 });
  assert.equal('starterBalance' in q, false, 'no "free actions to try" line under "Covered by your family"');
  assert.equal(bought(q), 75, 'the app and website say 75 bought actions saved for later, not 85');
});

test('quotaActions, family with only a starter: nothing bought, so just "Covered by your family"', () => {
  const q = starter.quotaActions({ starterBalance: 10, starterGranted: 10, starterUsed: 0, starterAt: 1 }, true);
  assert.deepEqual(q, { balance: 0, packBalance: 0 });
  assert.equal(bought(q), 0, 'not "10 bought actions saved for later" (the App Review account)');
  assert.deepEqual(starter.quotaActions(null, true), { balance: 0, packBalance: 0 });
  assert.deepEqual(starter.quotaActions({ balance: -4, starterBalance: 3 }, true), { balance: 0, packBalance: 0 });
});

test('quotaActions, not family: unchanged (balance = pack + starter, the split apart)', () => {
  assert.deepEqual(starter.quotaActions({ balance: 5, starterBalance: 10 }, false), { balance: 15, packBalance: 5, starterBalance: 10 });
  assert.deepEqual(starter.quotaActions({ starterBalance: 10 }, false), { balance: 10, packBalance: 0, starterBalance: 10 });
  assert.deepEqual(starter.quotaActions({ balance: 7 }, false), { balance: 7, packBalance: 7, starterBalance: 0 });
  assert.deepEqual(starter.quotaActions(null, false), { balance: 0, packBalance: 0, starterBalance: 0 });
  assert.deepEqual(starter.quotaActions({ balance: 'x', starterBalance: -2 }, false), { balance: 0, packBalance: 0, starterBalance: 0 });
});

test('a starter never counts as a pack: cloud sync, families and label reads still need one', () => {
  const starterOnly = { starterBalance: 10, starterGranted: 10, starterUsed: 0, starterAt: 1 };
  assert.equal(memberEntitled({ uid: 'x', actions: starterOnly, allowlist: null }), false);
  assert.equal(memberEntitled({ uid: 'x', actions: { ...starterOnly, starterBalance: 2, starterUsed: 8 }, allowlist: null }), false);
  assert.equal(require('../lib/label').neverPaid(starterOnly), true);
  assert.equal(starter.starterBalanceOf(starterOnly), 10);
  assert.equal(starter.starterBalanceOf(null), 0);
  assert.equal(starter.starterBalanceOf({ starterBalance: -3 }), 0);
  assert.equal(starter.decided(null), false);
  assert.equal(starter.decided({ starterAt: 1 }), true);
  assert.equal(starter.claimId('abc'), 'starter_abc');
});

test('the starter pool: $50 plus 5% of net real pack revenue a month, at most $5,000', () => {
  const ledger = require('../lib/ledger');
  const { AI_LIMITS } = require('../config');
  assert.deepEqual({ ...AI_LIMITS.starterPool }, { baseDollars: 50, revenueShare: 0.05, ceilingDollars: 5000 });
  assert.equal(ledger.starterCapMicros(null), 50e6);
  assert.equal(ledger.starterCapMicros({ packNetMicros: 1000e6 }), 100e6);
  assert.equal(ledger.starterCapMicros({ packNetMicros: -5 }), 50e6, 'refunds never take it below the base');
  assert.equal(ledger.starterCapMicros({ packNetMicros: 1e15 }), 5000e6);
  assert.equal(ledger.starterUsageId('2026-12'), '_starter_2026-12');
  assert.equal(starter.poolMessage(new Date(Date.UTC(2026, 11, 15))),
    "Free starter actions are resting until January 1: this month's free allowance is used up. Yours don't expire. Packs work as usual: Settings > Advanced features.");
});

test('the not-covered message is honest and never says unlimited', () => {
  assert.match(starter.NOT_COVERED_MESSAGE, /starter actions don't cover this feature/);
  assert.doesNotMatch(starter.NOT_COVERED_MESSAGE, /unlimited/i);
});
