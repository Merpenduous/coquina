#!/usr/bin/env node
// One-time, idempotent ops setup for project recipe-14bb2 (DB review RO-1, RO-6, CP-2). Todd runs it; CI never does.
// DRY RUN BY DEFAULT: it reads the live settings and prints what it WOULD change. Nothing changes without --apply.
// Re-running is safe: it creates what is missing, updates what differs, and never deletes anything except a
// restore-drill database you name (drill-cleanup), never (default).
//
// Where: Google Cloud Shell (console > Activate Cloud Shell; gcloud is already signed in as you, node is installed),
// or any shell with gcloud signed in as a project Owner. Run from the repo root. Every gcloud call names the project
// itself (--project=recipe-14bb2); the script refuses to touch any other project.
//
//   node firebase/tools/ops-setup.js status                          read-only: PITR, backup schedules, latest
//                                                                    backups, the ops metric and alert policies
//   node firebase/tools/ops-setup.js backups [--apply]               PITR on (7 days) + daily backup kept 30 days
//   OPS_ALERT_EMAIL=you@example.com node firebase/tools/ops-setup.js alerts [--apply]
//   node firebase/tools/ops-setup.js alerts --channel <id> [--apply] log metric + alert policies, mailed to an
//                                                                    EXISTING notification channel (found by its
//                                                                    email, or given by id). The address is never
//                                                                    written to the repo or a file.
//   node firebase/tools/ops-setup.js restore-drill [--backup <name>] [--to restore-drill-YYYYMMDD] [--apply]
//                                                                    restores a backup into a NEW database (never
//                                                                    (default)); see docs/BACKUPS.md
//   node firebase/tools/ops-setup.js drill-cleanup --db restore-drill-YYYYMMDD [--apply]
//                                                                    deletes that drill database (only restore-drill-*)
//
// IAM: as a project Owner it needs nothing more. To run it as another account it needs roles/datastore.owner
// (PITR, schedules, restore, drill delete), roles/logging.configWriter (the metric), roles/monitoring.alertPolicyEditor
// and roles/monitoring.notificationChannelViewer (policies, channel lookup). This repo grants none of them.
'use strict';

const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { ALERTS, MARKER } = require('../functions/lib/opsLog');

const PROJECT = 'recipe-14bb2';
const DATABASE = '(default)';
/** 30 days: the privacy policy promises deleted data leaves backups within 30 days (hosting/public/privacy). */
const RETENTION = '30d';
const RETENTION_SECONDS = 30 * 24 * 3600;
const METRIC = 'coquina_ops_events';
const MANAGED_LABEL = 'coquina-ops-setup';
const DRILL_PREFIX = 'restore-drill-';

// ------------------------------------------------------------------------------------------------- pure (tested)

function parseArgs(argv) {
  const out = { cmd: argv[0] || 'help', apply: false };
  for (let i = 1; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--apply') out.apply = true;
    else if (['--channel', '--backup', '--to', '--db'].includes(a)) out[a.slice(2)] = argv[++i];
    else throw new Error(`unknown argument ${a}`);
  }
  return out;
}

const seconds = (d) => (typeof d === 'string' && /^\d+(\.\d+)?s$/.test(d) ? Math.round(parseFloat(d)) : null);

/** The gcloud argument lists that bring PITR and the daily schedule to the target. [] = nothing to do. */
function planBackups(db, schedules) {
  const steps = [];
  if (!db || db.pointInTimeRecoveryEnablement !== 'POINT_IN_TIME_RECOVERY_ENABLED') {
    steps.push({ why: 'turn on point-in-time recovery (7 days of versions)',
      args: ['firestore', 'databases', 'update', `--database=${DATABASE}`, '--enable-pitr'] });
  }
  const daily = (schedules || []).filter((s) => s && s.dailyRecurrence);
  if (!daily.length) {
    steps.push({ why: `create a daily backup schedule kept ${RETENTION}`,
      args: ['firestore', 'backups', 'schedules', 'create', `--database=${DATABASE}`, '--recurrence=daily', `--retention=${RETENTION}`] });
  } else {
    for (const s of daily) {
      if (seconds(s.retention) !== RETENTION_SECONDS) {
        steps.push({ why: `set the daily schedule's retention to ${RETENTION} (was ${s.retention})`,
          args: ['firestore', 'backups', 'schedules', 'update', `--database=${DATABASE}`,
            `--backup-schedule=${String(s.name).split('/').pop()}`, `--retention=${RETENTION}`] });
      }
    }
  }
  return steps;
}

/** Schedules whose backups outlive the privacy promise (kept more than 30 days): reported, never changed. */
function longSchedules(schedules) {
  return (schedules || []).filter((s) => (seconds(s.retention) || 0) > RETENTION_SECONDS);
}

/** The logs-based metric: one counter, label `event` = the marker's value (lib/opsLog.js). */
function metricConfig() {
  return {
    description: 'Coquina ops events (firebase/functions/lib/opsLog.js): cost warnings, paid AI backstop, billing kill '
      + 'switch, failed account deletions. Managed by firebase/tools/ops-setup.js.',
    filter: `resource.type="cloud_run_revision" AND jsonPayload.${MARKER}:*`,
    metricDescriptor: {
      metricKind: 'DELTA', valueType: 'INT64', unit: '1',
      labels: [{ key: 'event', valueType: 'STRING', description: `jsonPayload.${MARKER}` }],
    },
    labelExtractors: { event: `EXTRACT(jsonPayload.${MARKER})` },
  };
}

/** One alert policy: fires when any of [alert.events] is logged at least once in 5 minutes. */
function policyBody(alert, channel) {
  const events = alert.events.map((e) => `"${e}"`).join(', ');
  return {
    displayName: alert.title,
    documentation: {
      content: `${alert.doc}\n\nLog query: jsonPayload.${MARKER}=(${alert.events.join(' OR ')}). `
        + 'Managed by firebase/tools/ops-setup.js in the coquina repo; change it there and re-run, not in the console.',
      mimeType: 'text/markdown',
    },
    userLabels: { managed_by: MANAGED_LABEL, alert: alert.id },
    combiner: 'OR',
    severity: alert.severity,
    enabled: true,
    notificationChannels: [channel],
    alertStrategy: { autoClose: '1800s' },
    conditions: [{
      displayName: `${alert.events.join(' or ')} logged`,
      conditionThreshold: {
        filter: `resource.type = "cloud_run_revision" AND metric.type = "logging.googleapis.com/user/${METRIC}" `
          + `AND metric.label.event = one_of(${events})`,
        aggregations: [{ alignmentPeriod: '300s', perSeriesAligner: 'ALIGN_SUM', crossSeriesReducer: 'REDUCE_SUM' }],
        comparison: 'COMPARISON_GT',
        thresholdValue: 0,
        duration: '0s',
        trigger: { count: 1 },
        evaluationMissingData: 'EVALUATION_MISSING_DATA_INACTIVE',
      },
    }],
  };
}

/** What to do for the metric and each policy, given what exists: [{kind, op: 'create'|'update', id?, body}]. */
function planAlerts({ metricExists, policies, channel }) {
  if (!channel) throw new Error('no notification channel');
  const steps = [{ kind: 'metric', op: metricExists ? 'update' : 'create', body: metricConfig() }];
  for (const alert of ALERTS) {
    const found = (policies || []).find((p) => p.userLabels && p.userLabels.managed_by === MANAGED_LABEL
      && p.userLabels.alert === alert.id) || (policies || []).find((p) => p.displayName === alert.title);
    steps.push({ kind: 'policy', op: found ? 'update' : 'create', id: found ? found.name : undefined, body: policyBody(alert, channel) });
  }
  return steps;
}

/** The existing email channel whose address is [email] (case-insensitive), or null. */
function findEmailChannel(channels, email) {
  const want = String(email || '').trim().toLowerCase();
  if (!want) return null;
  return (channels || []).find((c) => c && c.type === 'email' && c.enabled !== false
    && String((c.labels || {}).email_address || '').toLowerCase() === want) || null;
}

/** A channel given by id or full name, as the full resource name. */
function channelName(idOrName) {
  const s = String(idOrName || '').trim();
  if (/^projects\/[^/]+\/notificationChannels\/\d+$/.test(s)) {
    if (s.split('/')[1] !== PROJECT) throw new Error(`channel ${s} is not in ${PROJECT}`);
    return s;
  }
  if (/^\d+$/.test(s)) return `projects/${PROJECT}/notificationChannels/${s}`;
  throw new Error('--channel takes a notification channel id (digits) or projects/recipe-14bb2/notificationChannels/<id>');
}

/** A drill database id, or an error: never (default), always restore-drill-<lowercase/digits/->. */
function checkDrillTarget(id) {
  const s = String(id || '');
  if (s === DATABASE || s === 'default' || !s.startsWith(DRILL_PREFIX) || !/^[a-z][a-z0-9-]{2,61}[a-z0-9]$/.test(s)) {
    throw new Error(`the drill database must be a NEW id starting ${DRILL_PREFIX} (lowercase, digits, -), never ${DATABASE}`);
  }
  return s;
}

const drillId = (now = new Date()) => `${DRILL_PREFIX}${now.toISOString().slice(0, 10).replace(/-/g, '')}`;

/** The newest READY backup of (default), or null. */
function latestBackup(backups) {
  return (backups || []).filter((b) => b && b.state === 'READY' && String(b.database || '').endsWith(`/databases/${DATABASE}`))
    .sort((a, b) => String(b.snapshotTime).localeCompare(String(a.snapshotTime)))[0] || null;
}

// --------------------------------------------------------------------------------------------- gcloud (side effects)

function gcloud(args, { json = false, allowFail = false } = {}) {
  const full = [...args, `--project=${PROJECT}`, ...(json ? ['--format=json'] : []), '--quiet'];
  const win = process.platform === 'win32';
  const r = spawnSync(win ? 'gcloud.cmd' : 'gcloud', win ? full.map((a) => `"${a}"`) : full,
    { encoding: 'utf8', shell: win, maxBuffer: 64 * 1024 * 1024 });
  if (r.status !== 0) {
    if (allowFail) return null;
    throw new Error(`gcloud ${args.slice(0, 4).join(' ')} failed:\n${(r.stderr || r.error || '').toString().trim()}`);
  }
  return json ? JSON.parse(r.stdout || 'null') : r.stdout;
}

const show = (args) => `gcloud ${args.join(' ')} --project=${PROJECT}`;

function tmpJson(name, body) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'coquina-ops-'));
  const f = path.join(dir, name);
  fs.writeFileSync(f, JSON.stringify(body, null, 2));
  return f;
}

async function listChannels() {
  const token = gcloud(['auth', 'print-access-token']).trim();
  const out = [];
  let page = '';
  do {
    const url = `https://monitoring.googleapis.com/v3/projects/${PROJECT}/notificationChannels?pageSize=200${page ? `&pageToken=${encodeURIComponent(page)}` : ''}`;
    const res = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
    if (!res.ok) throw new Error(`listing notification channels failed: HTTP ${res.status}`);
    const body = await res.json();
    out.push(...(body.notificationChannels || []));
    page = body.nextPageToken || '';
  } while (page);
  return out;
}

function describeDb() {
  return gcloud(['firestore', 'databases', 'describe', `--database=${DATABASE}`], { json: true });
}

function listSchedules() {
  return gcloud(['firestore', 'backups', 'schedules', 'list', `--database=${DATABASE}`], { json: true }) || [];
}

async function cmdStatus() {
  const db = describeDb();
  console.log(`Database ${DATABASE} in ${db.locationId}: PITR ${db.pointInTimeRecoveryEnablement || 'unknown'}`
    + `, version retention ${db.versionRetentionPeriod || '-'}, earliest version ${db.earliestVersionTime || '-'}`
    + `, delete protection ${db.deleteProtectionState || '-'}`);
  const schedules = listSchedules();
  if (!schedules.length) console.log('Backup schedules: NONE');
  for (const s of schedules) {
    console.log(`Backup schedule ${String(s.name).split('/').pop()}: ${s.dailyRecurrence ? 'daily' : `weekly ${(s.weeklyRecurrence || {}).day || ''}`}, retention ${s.retention}`);
  }
  for (const s of longSchedules(schedules)) console.log(`  WARNING: ${s.name} keeps backups longer than 30 days (privacy policy)`);
  const backups = gcloud(['firestore', 'backups', 'list'], { json: true, allowFail: true }) || [];
  const latest = latestBackup(backups);
  console.log(`Backups: ${backups.length}; latest READY of ${DATABASE}: ${latest ? `${latest.name} (snapshot ${latest.snapshotTime})` : 'none'}`);
  const metric = gcloud(['logging', 'metrics', 'describe', METRIC], { json: true, allowFail: true });
  console.log(`Log metric ${METRIC}: ${metric ? 'present' : 'MISSING'}`);
  const policies = gcloud(['monitoring', 'policies', 'list'], { json: true, allowFail: true }) || [];
  for (const a of ALERTS) {
    const p = policies.find((x) => x.userLabels && x.userLabels.alert === a.id && x.userLabels.managed_by === MANAGED_LABEL);
    console.log(`Alert "${a.title}": ${p ? `${p.enabled === false ? 'DISABLED' : 'on'}, ${(p.notificationChannels || []).length} channel(s)` : 'MISSING'}`);
  }
}

function cmdBackups(apply) {
  const steps = planBackups(describeDb(), listSchedules());
  for (const s of longSchedules(listSchedules())) {
    console.log(`WARNING: ${s.name} keeps backups ${s.retention}; the privacy policy promises 30 days. Not changed here.`);
  }
  if (!steps.length) return console.log('Backups: already as wanted (PITR on, daily schedule kept 30 days). Nothing to do.');
  for (const s of steps) {
    console.log(`${apply ? 'Running' : 'Would run'}: ${show(s.args)}   # ${s.why}`);
    if (apply) console.log(gcloud(s.args));
  }
  if (!apply) console.log('Dry run: nothing changed. Re-run with --apply.');
}

async function cmdAlerts(opts) {
  let channel;
  if (opts.channel) {
    channel = channelName(opts.channel);
  } else {
    const email = process.env.OPS_ALERT_EMAIL;
    if (!email) throw new Error('give --channel <id>, or set OPS_ALERT_EMAIL to the address of an EXISTING email channel');
    const found = findEmailChannel(await listChannels(), email);
    if (!found) {
      throw new Error('no enabled email notification channel with that address in recipe-14bb2. Use the one the budget '
        + 'alerts already mail (Monitoring > Alerting > Edit notification channels) or create it there, then re-run.');
    }
    channel = found.name;
  }
  console.log(`Notification channel: ${channel}`);
  const metricExists = Boolean(gcloud(['logging', 'metrics', 'describe', METRIC], { json: true, allowFail: true }));
  const policies = gcloud(['monitoring', 'policies', 'list'], { json: true }) || [];
  for (const step of planAlerts({ metricExists, policies, channel })) {
    const what = step.kind === 'metric' ? `log metric ${METRIC}` : `alert policy "${step.body.displayName}"`;
    if (!opts.apply) {
      console.log(`Would ${step.op} ${what}`);
      continue;
    }
    const file = tmpJson(`${step.kind}.json`, step.body);
    if (step.kind === 'metric') gcloud(['logging', 'metrics', step.op, METRIC, `--config-from-file=${file}`]);
    else if (step.op === 'create') gcloud(['monitoring', 'policies', 'create', `--policy-from-file=${file}`]);
    else gcloud(['monitoring', 'policies', 'update', step.id, `--policy-from-file=${file}`]);
    console.log(`${step.op === 'create' ? 'Created' : 'Updated'} ${what}`);
  }
  if (!opts.apply) console.log('Dry run: nothing changed. Re-run with --apply.');
}

function cmdRestoreDrill(opts) {
  const to = checkDrillTarget(opts.to || drillId());
  let backup = opts.backup;
  if (!backup) {
    const latest = latestBackup(gcloud(['firestore', 'backups', 'list'], { json: true }) || []);
    if (!latest) throw new Error('no READY backup of (default) yet: run `backups --apply` and wait for the first daily backup');
    backup = latest.name;
  }
  if (!/^projects\/recipe-14bb2\/locations\/[^/]+\/backups\/[^/]+$/.test(backup)) throw new Error(`not a recipe-14bb2 backup: ${backup}`);
  const args = ['firestore', 'databases', 'restore', `--source-backup=${backup}`, `--destination-database=${checkDrillTarget(to)}`];
  console.log(`${opts.apply ? 'Running' : 'Would run'}: ${show(args)}`);
  if (!opts.apply) return console.log('Dry run: nothing changed. Re-run with --apply. Then follow docs/BACKUPS.md (check, then drill-cleanup).');
  console.log(gcloud(args));
  console.log(`Restore started into ${to}. Check it in the console (Firestore > database ${to}), then: node firebase/tools/ops-setup.js drill-cleanup --db ${to} --apply`);
}

function cmdDrillCleanup(opts) {
  const db = checkDrillTarget(opts.db);
  const args = ['firestore', 'databases', 'delete', `--database=${db}`];
  console.log(`${opts.apply ? 'Running' : 'Would run'}: ${show(args)}`);
  if (opts.apply) console.log(gcloud(args));
  else console.log('Dry run: nothing changed. Re-run with --apply.');
}

async function main(argv) {
  const opts = parseArgs(argv);
  if (opts.cmd === 'status') return cmdStatus();
  if (opts.cmd === 'backups') return cmdBackups(opts.apply);
  if (opts.cmd === 'alerts') return cmdAlerts(opts);
  if (opts.cmd === 'restore-drill') return cmdRestoreDrill(opts);
  if (opts.cmd === 'drill-cleanup') return cmdDrillCleanup(opts);
  console.log(fs.readFileSync(__filename, 'utf8').split('\n').slice(0, 27).join('\n'));
  return undefined;
}

if (require.main === module) {
  main(process.argv.slice(2)).catch((e) => {
    console.error(`ops-setup: ${e.message}`);
    process.exitCode = 1;
  });
}

module.exports = { PROJECT, DATABASE, RETENTION, METRIC, MANAGED_LABEL, parseArgs, planBackups, longSchedules, metricConfig,
  policyBody, planAlerts, findEmailChannel, channelName, checkDrillTarget, drillId, latestBackup };
