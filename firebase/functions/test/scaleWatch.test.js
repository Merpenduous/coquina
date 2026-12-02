// Scale reminders (Todd 2026-12-02, "remind me on how to migrate up as we gain users"): the threshold math and the
// once-a-month reminder state in lib/scaleWatch.js, the scale alert policy in tools/ops-setup.js, and the playbook
// (docs/SCALE.md) naming every metric and tier. Pure: nothing here calls Google or Firestore.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const sw = require('../lib/scaleWatch');
const ledger = require('../lib/ledger');
const speakLib = require('../lib/speak');
const { AI_LIMITS, PAID_LIMITS } = require('../config');
const { SCALE_WATCH, SCALE_TIERS } = require('../scaleConfig');
const ops = require('../../tools/ops-setup');

const M = 1e6;
const byMetric = (rows) => Object.fromEntries(rows.map((r) => [r.metric, r]));
const read = (...p) => fs.readFileSync(path.join(__dirname, '..', ...p), 'utf8');

describe('lib/scaleWatch.js: threshold math', () => {
  it('percent of a limit, to one decimal; no limit = null', () => {
    assert.equal(sw.pctOf(70, 100), 70);
    assert.equal(sw.pctOf(1, 3), 33.3);
    assert.equal(sw.pctOf(5, 0), null);
    assert.equal(sw.pctOf(-4, 10), 0);
    assert.equal(sw.pctOf(150, 100), 150);
  });

  it('levels reached: 70 and 90 by default, lowest first', () => {
    assert.deepEqual(sw.levelsReached(69.9), []);
    assert.deepEqual(sw.levelsReached(70), [70]);
    assert.deepEqual(sw.levelsReached(89.9), [70]);
    assert.deepEqual(sw.levelsReached(90), [70, 90]);
    assert.deepEqual(sw.levelsReached(250), [70, 90]);
    assert.deepEqual(sw.levelsReached(null), []);
    assert.deepEqual(SCALE_WATCH.alertLevels, [0.7, 0.9]);
  });

  it('the next playbook tier above a user count', () => {
    assert.equal(sw.nextTier(0).id, '1k');
    assert.equal(sw.nextTier(999).id, '1k');
    assert.equal(sw.nextTier(1000).id, '3.5k');
    assert.equal(sw.nextTier(9000).id, '10k');
    assert.equal(sw.nextTier(2e6).id, '500k');
    assert.deepEqual(SCALE_TIERS.map((t) => t.id), ['1k', '3.5k', '10k', '25k', '50k', '100k', '500k']);
  });

  it('a quiet month: every metric logged, all far from their limits', () => {
    const rows = sw.buildMetrics({ activeAccounts: 0 });
    const m = byMetric(rows);
    for (const k of ['free_family_ai', 'paid_ai_ceiling', 'voice_chars', 'anthropic_month', 'revenuecat_free', 'mau_floor']) {
      assert.ok(m[k], k);
      assert.equal(m[k].pct, 0, k);
    }
    assert.equal(m.free_family_ai.limit, AI_LIMITS.monthlySpendDollars);
    assert.equal(m.paid_ai_ceiling.limit, PAID_LIMITS.monthlyCeilingDollars);
    assert.equal(m.voice_chars.limit, speakLib.LIMITS.globalMonthlyChars, 'follows speak.js, whatever its cap is');
    assert.equal(m.anthropic_month.limit, SCALE_WATCH.anthropicOrgLimitDollars);
    assert.equal(m.mau_floor.limit, 1000);
    assert.equal(m.mau_floor.tier, '1k');
    for (const r of rows) {
      for (const f of ['metric', 'value', 'limit', 'pct', 'tier', 'nextStep', 'unit']) assert.ok(f in r, `${r.metric}.${f}`);
    }
  });

  it('reads the month counters: spend in dollars, voice in characters, revenue net -> before store fees', () => {
    const global = { spentMicros: 140 * M, packNetMicros: 1700 * M };
    const rows = sw.buildMetrics({ global, paid: { spentMicros: 650 * M }, tts: { chars: 3_000_000 },
      aiMonth: { micros: 420 * M }, activeAccounts: 2600 });
    const m = byMetric(rows);
    const freeCap = ledger.caps(global).spendMicros / M;
    assert.equal(m.free_family_ai.value, 140);
    assert.equal(m.free_family_ai.limit, freeCap);
    assert.equal(m.paid_ai_ceiling.value, 650);
    assert.equal(m.paid_ai_ceiling.pct, 65);
    assert.equal(m.paid_ai_ceiling.monthCap, ledger.paidCapMicros(global) / M);
    assert.equal(m.voice_chars.value, 3_000_000);
    assert.equal(m.anthropic_month.pct, Math.round((420 / SCALE_WATCH.anthropicOrgLimitDollars) * 1000) / 10);
    assert.equal(m.revenuecat_free.packNet, 1700);
    assert.equal(m.revenuecat_free.value, 2000, '1,700 net / 0.85');
    assert.equal(m.revenuecat_free.pct, 80);
    assert.equal(m.mau_floor.tier, '3.5k');
    assert.equal(m.mau_floor.limit, 3500);
    assert.match(m.mau_floor.nextStep, /At least 2,600 accounts/);
    assert.match(m.mau_floor.nextStep, /docs\/SCALE\.md, 3\.5k/);
  });

  it('the Anthropic suggestion stays above every app ceiling (paid ceiling + free/family + starter + slack)', () => {
    const m = byMetric(sw.buildMetrics({ global: {}, starter: {} }));
    const starter = typeof ledger.starterCapMicros === 'function' && AI_LIMITS.starterPool
      ? ledger.starterCapMicros({}) / M : 0;
    const floor = PAID_LIMITS.monthlyCeilingDollars + AI_LIMITS.monthlySpendDollars + starter + SCALE_WATCH.anthropicSlackDollars;
    assert.ok(m.anthropic_month.suggestedLimit >= floor);
    assert.ok(m.anthropic_month.suggestedLimit < floor + 50);
    assert.match(m.anthropic_month.nextStep, new RegExp(`about \\$${m.anthropic_month.suggestedLimit.toLocaleString('en-US')}`));
  });

  it('the starter pool is watched only once ledger.js has it', () => {
    const has = typeof ledger.starterCapMicros === 'function' && Boolean(AI_LIMITS.starterPool);
    const m = byMetric(sw.buildMetrics({ starter: { spentMicros: 10 * M } }));
    assert.equal(Boolean(m.starter_pool), has);
    assert.equal(byMetric(sw.buildMetrics({ starter: null })).starter_pool, undefined);
  });

  it('the cache row: only once the caches answered anything, never a limit, so never a reminder', () => {
    assert.equal(byMetric(sw.buildMetrics({ aiMonth: {} })).ai_cache_saved, undefined);
    const rows = sw.buildMetrics({ aiMonth: { cache: { hits: 40, misses: 10, savedMicros: 2.5 * M } } });
    const r = byMetric(rows).ai_cache_saved;
    assert.deepEqual({ value: r.value, limit: r.limit, pct: r.pct, hits: r.hits, misses: r.misses }, { value: 2.5, limit: null, pct: null, hits: 40, misses: 10 });
    assert.match(r.nextStep, /answered 40 requests without a model call this month, saving about \$2\.50/);
    assert.equal(sw.planAlerts(rows, null, '2026-12', '02').alerts.some((a) => a.metric === 'ai_cache_saved'), false);
  });

  it('the voice step follows the cap: 4M on WaveNet, then 12M with Todd\'s OK', () => {
    const m = byMetric(sw.buildMetrics({ tts: { chars: 1 } }));
    const limit = speakLib.LIMITS.globalMonthlyChars;
    if (limit < 4e6) assert.match(m.voice_chars.nextStep, /4,000,000 once the voices are WaveNet/);
    else if (limit < 12e6) assert.match(m.voice_chars.nextStep, /Todd's OK: raise .* to 12,000,000/);
    assert.equal(m.voice_chars.tier, limit < 4e6 ? '3.5k' : limit < 12e6 ? '10k' : '50k');
  });

  it('next steps are plain, honest and short enough for a metric label: no "unlimited", no address', () => {
    const rows = sw.buildMetrics({ global: { spentMicros: 1e9, packNetMicros: 9e9 }, paid: { spentMicros: 9e9 },
      tts: { chars: 9e9 }, starter: { spentMicros: 9e9 }, aiMonth: { micros: 9e9 }, activeAccounts: 9e5 });
    for (const r of rows) {
      assert.doesNotMatch(r.nextStep, /unlimited/i, r.metric);
      assert.doesNotMatch(r.nextStep, /@/, r.metric);
      assert.ok(r.nextStep.length < 1000, `${r.metric} nextStep is ${r.nextStep.length} chars`);
    }
  });
});

describe('lib/scaleWatch.js: one reminder per metric, level and month', () => {
  const row = (metric, pct, tier = 'now') => ({ metric, pct, tier, value: pct, limit: 100, nextStep: 'x' });

  it('below 70%: nothing sent, and the state is written once for a new month', () => {
    const p = sw.planAlerts([row('voice_chars', 50)], null, '2026-12', '2026-12-03');
    assert.deepEqual(p.alerts, []);
    assert.deepEqual(p.state, { month: '2026-12', sent: {} });
    assert.equal(p.changed, true);
    assert.equal(sw.planAlerts([row('voice_chars', 50)], p.state, '2026-12', '2026-12-04').changed, false, 'no write');
  });

  it('70% once, then 90% once, then nothing more this month', () => {
    let state = null;
    const day = (n) => `2026-12-${String(n).padStart(2, '0')}`;
    const at = (pct, n) => {
      const p = sw.planAlerts([row('paid_ai_ceiling', pct, '25k')], state, '2026-12', day(n));
      state = p.state;
      return p.alerts.map((a) => a.level);
    };
    assert.deepEqual(at(71, 3), [70]);
    assert.deepEqual(at(75, 4), []);
    assert.deepEqual(at(91, 5), [90]);
    assert.deepEqual(at(99, 6), []);
    assert.deepEqual(at(80, 7), [], 'falling back under 90 does not re-send 70');
    assert.deepEqual(state.sent, { 'paid_ai_ceiling_25k_70': day(3), 'paid_ai_ceiling_25k_90': day(5) });
  });

  it('straight past 90%: one 90% reminder, and no stale 70% later', () => {
    const p = sw.planAlerts([row('voice_chars', 95, '10k')], null, '2026-12', '2026-12-03');
    assert.deepEqual(p.alerts.map((a) => a.level), [90]);
    assert.ok(p.state.sent.voice_chars_10k_70 && p.state.sent.voice_chars_10k_90);
    assert.deepEqual(sw.planAlerts([row('voice_chars', 72, '10k')], p.state, '2026-12', '2026-12-04').alerts, []);
  });

  it('a new month starts over', () => {
    const dec = sw.planAlerts([row('anthropic_month', 92, '10k')], null, '2026-12', '2026-12-20');
    const jan = sw.planAlerts([row('anthropic_month', 92, '10k')], dec.state, '2027-01', '2027-01-02');
    assert.deepEqual(jan.alerts.map((a) => a.level), [90]);
    assert.deepEqual(Object.keys(jan.state.sent).sort(), ['anthropic_month_10k_70', 'anthropic_month_10k_90']);
  });

  it('metrics are independent, and a new tier (a raised cap, the next user tier) is a new reminder', () => {
    let p = sw.planAlerts([row('voice_chars', 75, '10k'), row('mau_floor', 80, '1k')], null, '2026-12', '2026-12-03');
    assert.deepEqual(p.alerts.map((a) => `${a.metric}:${a.level}`), ['voice_chars:70', 'mau_floor:70']);
    p = sw.planAlerts([row('voice_chars', 75, '50k'), row('mau_floor', 72, '3.5k')], p.state, '2026-12', '2026-12-09');
    assert.deepEqual(p.alerts.map((a) => `${a.metric}:${a.tier}:${a.level}`), ['voice_chars:50k:70', 'mau_floor:3.5k:70']);
    assert.ok('mau_floor_3-5k_70' in p.state.sent, 'state keys are Firestore-safe (no dots)');
    for (const k of Object.keys(p.state.sent)) assert.match(k, /^[A-Za-z0-9_-]+$/);
  });

  it('a broken state doc is treated as a new month', () => {
    const p = sw.planAlerts([row('free_family_ai', 70)], { month: '2026-12', sent: 'oops' }, '2026-12', '2026-12-03');
    assert.deepEqual(p.alerts.map((a) => a.level), [70]);
  });
});

describe('scaleWatch wiring', () => {
  it('is exported by index.js as a daily scheduled job', () => {
    assert.match(read('index.js'), /module\.exports\.scaleWatch = require\('\.\/scaleWatch'\)\.scaleWatch;/);
    assert.match(read('scaleWatch.js'), /onSchedule\(\{ schedule: SCALE_WATCH\.schedule/);
    assert.match(SCALE_WATCH.schedule, /^\d+ \d+ \* \* \*$/, 'once a day');
  });

  it('never reads users/ or any per-person document', () => {
    const src = read('lib', 'scaleWatch.js').split('// ----').slice(-1)[0];
    assert.doesNotMatch(src, /collection\('users'\)|doc\(`users|paidUserUsageId|userUsageId|identityUsageId/);
    assert.match(src, /collection\('people'\)\.count\(\)\.get\(\)/, 'people are counted, not read');
  });
});

describe('tools/ops-setup.js: the scale reminder', () => {
  const ch = 'projects/recipe-14bb2/notificationChannels/77';

  it('a log metric on coquina.scale.alert, labelled so the email can name the metric and its next step', () => {
    const m = ops.scaleMetricConfig();
    assert.equal(m.filter, 'resource.type="cloud_run_revision" AND jsonPayload.message="coquina.scale.alert"');
    assert.equal(m.labelExtractors.next_step, 'EXTRACT(jsonPayload.nextStep)');
    assert.equal(m.labelExtractors.metric, 'EXTRACT(jsonPayload.metric)');
    assert.deepEqual(m.metricDescriptor.labels.map((l) => l.key).sort(), Object.keys(m.labelExtractors).sort());
    assert.equal(sw.ALERT_MARKER, 'coquina.scale.alert');
  });

  it('a policy mailed to the existing channel; its text carries the next step and the playbook section', () => {
    const steps = ops.planScaleAlerts({ scaleMetricExists: false, policies: [], channel: ch });
    assert.deepEqual(steps.map((s) => `${s.kind}:${s.op}:${s.name || ''}`), ['metric:create:coquina_scale_alerts', 'policy:create:']);
    const body = steps[1].body;
    assert.deepEqual(body.notificationChannels, [ch]);
    assert.match(body.documentation.content, /\$\{metric\.label\.next_step\}/);
    assert.match(body.documentation.content, /docs\/SCALE\.md/);
    assert.match(body.conditions[0].conditionThreshold.filter, /logging\.googleapis\.com\/user\/coquina_scale_alerts/);
    assert.equal(body.conditions[0].conditionThreshold.aggregations[0].crossSeriesReducer, undefined,
      'per-series, so ${metric.label.*} resolve in the email');
    assert.doesNotMatch(JSON.stringify(body), /@/, 'no email address in a policy');
  });

  it('re-running updates instead of duplicating, and the old ops alerts are untouched', () => {
    const policies = [{ name: 'projects/recipe-14bb2/alertPolicies/5', displayName: 'x',
      userLabels: { managed_by: ops.MANAGED_LABEL, alert: ops.SCALE_ALERT_ID } }];
    const steps = ops.planScaleAlerts({ scaleMetricExists: true, policies, channel: ch });
    assert.deepEqual(steps.map((s) => [s.op, s.id]), [['update', undefined], ['update', policies[0].name]]);
    assert.ok(ops.planAlerts({ metricExists: true, policies, channel: ch }).every((s) => !s.name));
    assert.throws(() => ops.planScaleAlerts({ scaleMetricExists: true, policies, channel: '' }));
  });
});

describe('docs/SCALE.md: the playbook', () => {
  const doc = read('..', '..', 'docs', 'SCALE.md');

  it('has a section for every tier and names every metric scaleWatch logs', () => {
    for (const t of SCALE_TIERS) assert.match(doc, new RegExp(`^## ${t.id.replace('.', '\\.')}\\b`, 'm'), t.id);
    const rows = sw.buildMetrics({ starter: {}, activeAccounts: 1 });
    for (const r of rows) assert.ok(doc.includes(`\`${r.metric}\``), r.metric);
    assert.ok(doc.includes('node firebase/tools/ops-setup.js alerts'));
  });

  it('never says "unlimited"', () => {
    assert.doesNotMatch(doc, /unlimited/i);
  });
});
