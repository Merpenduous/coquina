// DB review RO-1 / RO-6 / CP-2: the structured ops lines (lib/opsLog.js) and the idempotent ops setup script
// (tools/ops-setup.js) that turns them into a log metric + alert policies, and sets up PITR and daily backups.
// Pure: nothing here calls Google.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { MARKER, OPS_EVENTS, ALERTS, entryOf, opsLog } = require('../lib/opsLog');
const ops = require('../../tools/ops-setup');

const read = (...p) => fs.readFileSync(path.join(__dirname, '..', ...p), 'utf8');

describe('lib/opsLog.js', () => {
  it('writes one JSON line with severity, the old message and the stable marker', () => {
    const lines = { warn: [], error: [] };
    const orig = { warn: console.warn, error: console.error };
    console.warn = (l) => lines.warn.push(l);
    console.error = (l) => lines.error.push(l);
    try {
      opsLog('WARNING', OPS_EVENTS.PAID_80, 'aiRequest paid month spend passed 80% of its cap', { which: 'month' });
      opsLog('ERROR', OPS_EVENTS.STOP_BILLING, 'stopBilling: BUDGET REACHED', { phase: 'detaching' });
      const circular = {};
      circular.self = circular;
      opsLog('ERROR', OPS_EVENTS.STOP_BILLING, 'still logged', { circular });
    } finally {
      Object.assign(console, orig);
    }
    assert.deepEqual(JSON.parse(lines.warn[0]), { which: 'month', severity: 'WARNING',
      message: 'aiRequest paid month spend passed 80% of its cap', [MARKER]: 'paid_backstop_80' });
    assert.equal(JSON.parse(lines.error[0])[MARKER], 'stop_billing');
    assert.equal(lines.error[1], 'still logged', 'a field that cannot be serialized never hides the line');
  });

  it('fields can never overwrite the marker or the severity', () => {
    const e = entryOf('WARNING', 'cost_day_warning', 'm', { [MARKER]: 'other', severity: 'DEBUG' });
    assert.equal(e[MARKER], 'cost_day_warning');
    assert.equal(e.severity, 'WARNING');
  });

  it('every event has exactly one alert, and every alert event is a real event', () => {
    const inAlerts = ALERTS.flatMap((a) => a.events);
    assert.deepEqual([...inAlerts].sort(), Object.values(OPS_EVENTS).sort());
    for (const v of Object.values(OPS_EVENTS)) assert.match(v, /^[a-z0-9_]+$/);
    assert.equal(new Set(ALERTS.map((a) => a.id)).size, ALERTS.length);
  });

  it('the code logs every event (and no alert-worthy line is left as a bare console call)', () => {
    const code = read('index.js') + read('lib', 'costLog.js');
    for (const k of Object.keys(OPS_EVENTS)) assert.match(code, new RegExp(`opsLog\\('(WARNING|ERROR)', OPS_EVENTS\\.${k}\\b`), k);
    for (const old of ["console.warn('aiRequest paid backstop reached'", "console.warn('aiRequest paid month", "console.error('stopBilling: BUDGET",
      "console.error('deleteAccount failed'", "console.warn('aiCosts: "]) {
      assert.ok(!code.includes(old), `${old} should be an opsLog line`);
    }
  });
});

describe('tools/ops-setup.js', () => {
  const enabledDb = { pointInTimeRecoveryEnablement: 'POINT_IN_TIME_RECOVERY_ENABLED' };
  const daily30 = { name: 'projects/recipe-14bb2/databases/(default)/backupSchedules/abc', retention: '2592000s', dailyRecurrence: {} };

  it('only ever talks to recipe-14bb2 and (default); keeps backups exactly 30 days (privacy policy)', () => {
    assert.equal(ops.PROJECT, 'recipe-14bb2');
    assert.equal(ops.DATABASE, '(default)');
    assert.equal(ops.RETENTION, '30d');
    assert.match(read('..', '..', 'hosting', 'public', 'privacy', 'index.html'), /within 30 days, including from backups/);
  });

  it('backups: nothing set up = PITR on + a daily 30-day schedule', () => {
    const steps = ops.planBackups({ pointInTimeRecoveryEnablement: 'POINT_IN_TIME_RECOVERY_DISABLED' }, []);
    assert.deepEqual(steps.map((s) => s.args.join(' ')), [
      'firestore databases update --database=(default) --enable-pitr',
      'firestore backups schedules create --database=(default) --recurrence=daily --retention=30d',
    ]);
  });

  it('backups: already done = nothing to do (idempotent)', () => {
    assert.deepEqual(ops.planBackups(enabledDb, [daily30]), []);
  });

  it('backups: a daily schedule with other retention is updated, a weekly one is left alone, and longer ones are flagged', () => {
    const steps = ops.planBackups(enabledDb, [{ ...daily30, retention: '604800s' }]);
    assert.deepEqual(steps.map((s) => s.args.join(' ')), [
      'firestore backups schedules update --database=(default) --backup-schedule=abc --retention=30d']);
    const weekly = { name: 'x/weekly1', retention: '7776000s', weeklyRecurrence: { day: 'MONDAY' } };
    assert.equal(ops.planBackups(enabledDb, [daily30, weekly]).length, 0);
    assert.deepEqual(ops.longSchedules([daily30, weekly]).map((s) => s.name), ['x/weekly1']);
  });

  it('no plan ever deletes, restores or disables anything', () => {
    const all = [...ops.planBackups(null, []), ...ops.planBackups(enabledDb, [{ ...daily30, retention: '1s' }])];
    for (const s of all) assert.doesNotMatch(s.args.join(' '), /\b(delete|restore|clone)\b|--no-enable/);
  });

  it('the metric counts every marked line by event', () => {
    const m = ops.metricConfig();
    assert.equal(m.filter, `resource.type="cloud_run_revision" AND jsonPayload.${MARKER}:*`);
    assert.equal(m.labelExtractors.event, `EXTRACT(jsonPayload.${MARKER})`);
    assert.equal(m.metricDescriptor.metricKind, 'DELTA');
  });

  it('a policy per alert, mailed to the given channel, firing on any of its events', () => {
    const ch = 'projects/recipe-14bb2/notificationChannels/123';
    const steps = ops.planAlerts({ metricExists: false, policies: [], channel: ch });
    assert.deepEqual(steps.map((s) => `${s.kind}:${s.op}`), ['metric:create', ...ALERTS.map(() => 'policy:create')]);
    const cost = steps.find((s) => s.body.userLabels && s.body.userLabels.alert === 'cost-warning').body;
    assert.deepEqual(cost.notificationChannels, [ch]);
    assert.match(cost.conditions[0].conditionThreshold.filter,
      /metric.type = "logging.googleapis.com\/user\/coquina_ops_events" AND metric.label.event = one_of\("paid_backstop_80", "cost_day_warning", "cost_account_warning"\)/);
    assert.equal(steps.find((s) => s.body.userLabels && s.body.userLabels.alert === 'stop-billing').body.severity, 'CRITICAL');
    for (const s of steps.slice(1)) assert.doesNotMatch(JSON.stringify(s.body), /@/, 'no email address in a policy');
  });

  it('existing policies (by label, or by title) and the metric are updated, not duplicated', () => {
    const ch = 'projects/recipe-14bb2/notificationChannels/9';
    const policies = [
      { name: 'projects/recipe-14bb2/alertPolicies/1', displayName: 'renamed', userLabels: { managed_by: ops.MANAGED_LABEL, alert: 'stop-billing' } },
      { name: 'projects/recipe-14bb2/alertPolicies/2', displayName: ALERTS[1].title },
    ];
    const steps = ops.planAlerts({ metricExists: true, policies, channel: ch });
    assert.equal(steps[0].op, 'update');
    assert.deepEqual(steps.slice(1, 3).map((s) => [s.op, s.id]), [['update', policies[0].name], ['update', policies[1].name]]);
    assert.ok(steps.slice(3).every((s) => s.op === 'create'));
    assert.throws(() => ops.planAlerts({ metricExists: true, policies, channel: '' }));
  });

  it('finds the existing email channel by address, case-insensitively; never a disabled or other kind', () => {
    const chans = [
      { name: 'a', type: 'sms', labels: { number: '1' } },
      { name: 'b', type: 'email', enabled: false, labels: { email_address: 'Ops@Example.com' } },
      { name: 'c', type: 'email', labels: { email_address: 'ops@example.com' } },
    ];
    assert.equal(ops.findEmailChannel(chans, ' OPS@example.com ').name, 'c');
    assert.equal(ops.findEmailChannel(chans, 'nobody@example.com'), null);
    assert.equal(ops.findEmailChannel(chans, ''), null);
    assert.equal(ops.channelName('123'), 'projects/recipe-14bb2/notificationChannels/123');
    assert.throws(() => ops.channelName('projects/other/notificationChannels/1'));
    assert.throws(() => ops.channelName('ops@example.com'));
  });

  it('a restore drill only ever goes into a NEW restore-drill-* database, never (default)', () => {
    assert.equal(ops.drillId(new Date('2026-12-02T10:00:00Z')), 'restore-drill-20261202');
    assert.equal(ops.checkDrillTarget('restore-drill-20261202'), 'restore-drill-20261202');
    for (const bad of ['(default)', 'default', 'prod', 'restore-drill-', 'Restore-Drill-1', 'restore-drill-x_', '', null]) {
      assert.throws(() => ops.checkDrillTarget(bad), String(bad));
    }
  });

  it('picks the newest READY backup of (default)', () => {
    const b = (n, t, state = 'READY', db = 'projects/recipe-14bb2/databases/(default)') => ({ name: n, snapshotTime: t, state, database: db });
    assert.equal(ops.latestBackup([b('old', '2026-12-01T00:00:00Z'), b('new', '2026-12-02T00:00:00Z'),
      b('creating', '2026-12-03T00:00:00Z', 'CREATING'), b('drill', '2026-12-04T00:00:00Z', 'READY', 'projects/recipe-14bb2/databases/restore-drill-1')]).name, 'new');
    assert.equal(ops.latestBackup([]), null);
  });

  it('arguments: dry run unless --apply', () => {
    assert.deepEqual(ops.parseArgs(['backups']), { cmd: 'backups', apply: false });
    assert.deepEqual(ops.parseArgs(['alerts', '--channel', '5', '--apply']), { cmd: 'alerts', apply: true, channel: '5' });
    assert.throws(() => ops.parseArgs(['backups', '--force']));
  });
});
