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
//   node firebase/tools/ops-setup.js alerts --channel <id> [--apply] log metrics + alert policies, mailed to an
//                                                                    EXISTING notification channel (found by its
//                                                                    email, or given by id). The address is never
//                                                                    written to the repo or a file. Includes the
//                                                                    scale reminder (coquina.scale.alert, docs/SCALE.md)
//                                                                    and the nightly feedback digest's email
//                                                                    (coquina.feedback.digest) and the daily Coquina
//                                                                    morning brief (coquina.morning.brief)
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
const { ALERT_MARKER: SCALE_ALERT_MARKER } = require('../functions/lib/scaleWatch');
const { FEEDBACK_DIGEST } = require('../functions/feedbackDigestConfig');
const { STORE_REVIEW_DIGEST } = require('../functions/storeReviewDigestConfig');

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

// Scale reminders (docs/SCALE.md): the daily scaleWatch job logs `coquina.scale.alert` the first time in a month a
// metric passes 70% or 90% of its limit (functions/lib/scaleWatch.js). Its own metric, so each email can say which
// metric and what to do next (the policy documentation reads the labels).
const SCALE_METRIC = 'coquina_scale_alerts';
const SCALE_ALERT_ID = 'scale-reminder';

/** The logs-based metric for scale reminders: one counter, labelled by metric, level, tier and the next step. */
function scaleMetricConfig() {
  return {
    description: 'Coquina scale reminders (firebase/functions/lib/scaleWatch.js, docs/SCALE.md): a metric passed 70% or '
      + '90% of its limit for the first time this month. Managed by firebase/tools/ops-setup.js.',
    filter: `resource.type="cloud_run_revision" AND jsonPayload.message="${SCALE_ALERT_MARKER}"`,
    metricDescriptor: {
      metricKind: 'DELTA', valueType: 'INT64', unit: '1',
      labels: [
        { key: 'metric', valueType: 'STRING', description: 'jsonPayload.metric (e.g. voice_chars)' },
        { key: 'level', valueType: 'STRING', description: 'jsonPayload.level: 70 or 90 (% of the limit)' },
        { key: 'tier', valueType: 'STRING', description: 'jsonPayload.tier: the docs/SCALE.md section' },
        { key: 'pct', valueType: 'STRING', description: 'jsonPayload.pct: % of the limit when it was logged' },
        { key: 'next_step', valueType: 'STRING', description: 'jsonPayload.nextStep: what to do, in plain words' },
      ],
    },
    labelExtractors: {
      metric: 'EXTRACT(jsonPayload.metric)',
      level: 'EXTRACT(jsonPayload.level)',
      tier: 'EXTRACT(jsonPayload.tier)',
      pct: 'EXTRACT(jsonPayload.pct)',
      next_step: 'EXTRACT(jsonPayload.nextStep)',
    },
  };
}

/** The scale reminder policy: fires on every new reminder line; the email carries its metric and next step. */
function scalePolicyBody(channel) {
  return {
    displayName: 'Coquina: scale reminder',
    documentation: {
      content: [
        '**${metric.label.metric}** is at ${metric.label.pct}% of its limit (passed ${metric.label.level}%).',
        '',
        '**Next step:** ${metric.label.next_step}',
        '',
        'Playbook: docs/SCALE.md in the coquina repo, section "${metric.label.tier}" (what to check, what to change, who '
          + 'must OK it, how to undo it). Todd OKs anything that adds cost, changes store prices or spend ceilings, or '
          + 'touches the $100 Google Cloud stop. Nothing was stopped by this reminder.',
        '',
        `Log query: jsonPayload.message="${SCALE_ALERT_MARKER}" (the daily numbers: jsonPayload.message="coquina.scale"). `
          + 'Each metric and level is emailed at most once a month. Managed by firebase/tools/ops-setup.js; change it '
          + 'there and re-run, not in the console.',
      ].join('\n'),
      mimeType: 'text/markdown',
    },
    userLabels: { managed_by: MANAGED_LABEL, alert: SCALE_ALERT_ID },
    combiner: 'OR',
    severity: 'WARNING',
    enabled: true,
    notificationChannels: [channel],
    alertStrategy: { autoClose: '1800s' },
    conditions: [{
      displayName: `${SCALE_ALERT_MARKER} logged`,
      conditionThreshold: {
        filter: `resource.type = "cloud_run_revision" AND metric.type = "logging.googleapis.com/user/${SCALE_METRIC}"`,
        // No cross-series reducer: each metric / level / step is its own series, so the email can name it.
        aggregations: [{ alignmentPeriod: '300s', perSeriesAligner: 'ALIGN_SUM' }],
        comparison: 'COMPARISON_GT',
        thresholdValue: 0,
        duration: '0s',
        trigger: { count: 1 },
        evaluationMissingData: 'EVALUATION_MISSING_DATA_INACTIVE',
      },
    }],
  };
}

/** The scale metric and policy, given what exists: [{kind, op, name?, id?, body}] (same shape as planAlerts). */
function planScaleAlerts({ scaleMetricExists, policies, channel }) {
  if (!channel) throw new Error('no notification channel');
  const found = (policies || []).find((p) => p.userLabels && p.userLabels.managed_by === MANAGED_LABEL
    && p.userLabels.alert === SCALE_ALERT_ID);
  return [
    { kind: 'metric', name: SCALE_METRIC, op: scaleMetricExists ? 'update' : 'create', body: scaleMetricConfig() },
    { kind: 'policy', op: found ? 'update' : 'create', id: found ? found.name : undefined, body: scalePolicyBody(channel) },
  ];
}

// The nightly feedback digest (functions/feedbackDigest.js): one line `coquina.feedback.digest` a day when there was new
// feedback, with a headline of counts only ("Feedback digest for Dec 3: 2 urgent bugs, 14 items"). Its own metric, so
// the email can carry the headline (the policy documentation reads the labels). Never any feedback text.
const FEEDBACK_METRIC = 'coquina_feedback_digest';
const FEEDBACK_ALERT_ID = 'feedback-digest';

/** The logs-based metric for the feedback digest: one counter, labelled by the headline and the day. */
function feedbackMetricConfig() {
  return {
    description: 'Coquina nightly feedback digest (firebase/functions/feedbackDigest.js): a digest was stored. '
      + 'Managed by firebase/tools/ops-setup.js.',
    filter: `resource.type="cloud_run_revision" AND jsonPayload.message="${FEEDBACK_DIGEST.alertMarker}"`,
    metricDescriptor: {
      metricKind: 'DELTA', valueType: 'INT64', unit: '1',
      labels: [
        { key: 'headline', valueType: 'STRING', description: 'jsonPayload.headline: counts only, e.g. 2 urgent bugs, 14 items' },
        { key: 'day', valueType: 'STRING', description: 'jsonPayload.day: the digest date (YYYY-MM-DD, America/Chicago)' },
      ],
    },
    labelExtractors: { headline: 'EXTRACT(jsonPayload.headline)', day: 'EXTRACT(jsonPayload.day)' },
  };
}

/** The feedback digest policy: fires on every digest line; the email carries the headline and where to read it. */
function feedbackPolicyBody(channel) {
  return {
    displayName: 'Coquina: feedback digest',
    documentation: {
      content: [
        '**${metric.label.headline}**',
        '',
        `Read it on the website, signed in as the owner: ${FEEDBACK_DIGEST.pageUrl} (Account > Feedback digest). Urgent `
          + 'bugs come first, then other bugs, top requests and questions with draft replies. Nothing was sent to anyone: '
          + 'the reply drafts are only suggestions.',
        '',
        `Log query: jsonPayload.message="${FEEDBACK_DIGEST.alertMarker}". At most one a day, and none on a day with no new `
          + 'feedback. Managed by firebase/tools/ops-setup.js; change it there and re-run, not in the console.',
      ].join('\n'),
      mimeType: 'text/markdown',
    },
    userLabels: { managed_by: MANAGED_LABEL, alert: FEEDBACK_ALERT_ID },
    combiner: 'OR',
    severity: 'WARNING',
    enabled: true,
    notificationChannels: [channel],
    alertStrategy: { autoClose: '1800s' },
    conditions: [{
      displayName: `${FEEDBACK_DIGEST.alertMarker} logged`,
      conditionThreshold: {
        filter: `resource.type = "cloud_run_revision" AND metric.type = "logging.googleapis.com/user/${FEEDBACK_METRIC}"`,
        // No cross-series reducer: each day's headline is its own series, so the email can show it.
        aggregations: [{ alignmentPeriod: '300s', perSeriesAligner: 'ALIGN_SUM' }],
        comparison: 'COMPARISON_GT',
        thresholdValue: 0,
        duration: '0s',
        trigger: { count: 1 },
        evaluationMissingData: 'EVALUATION_MISSING_DATA_INACTIVE',
      },
    }],
  };
}

/** The feedback digest metric and policy, given what exists (same shape as planAlerts). */
function planFeedbackAlerts({ feedbackMetricExists, policies, channel }) {
  if (!channel) throw new Error('no notification channel');
  const found = (policies || []).find((p) => p.userLabels && p.userLabels.managed_by === MANAGED_LABEL
    && p.userLabels.alert === FEEDBACK_ALERT_ID);
  return [
    { kind: 'metric', name: FEEDBACK_METRIC, op: feedbackMetricExists ? 'update' : 'create', body: feedbackMetricConfig() },
    { kind: 'policy', op: found ? 'update' : 'create', id: found ? found.name : undefined, body: feedbackPolicyBody(channel) },
  ];
}

// The Coquina morning brief (functions/lib/morningBrief.js, sent by the daily storeReviewDigest job): one line
// `coquina.morning.brief` EVERY day ("all quiet" on a quiet day), whose fields are the email: NEEDS YOU, replies posted
// automatically in the last 24 hours, new reviews by stars, the feedback digest's headline, the month's AI spend and
// what each store did. Its own metric, so the subject is the headline and the body reads the labels. Review excerpts
// in it are short public store text; the full reviews and drafts are read with tools/store-reviews.js.
// (PR #216 named this "store reviews"; an existing policy with that id is updated in place.)
const BRIEF_METRIC = 'coquina_morning_brief';
const BRIEF_ALERT_ID = 'morning-brief';
const LEGACY_STORE_ALERT_ID = 'store-review-digest';
const BRIEF_LABELS = Object.freeze({
  headline: 'the subject: e.g. Coquina morning brief: 1 need you, 3 auto-replied — https://coquina.cooking/admin/brief',
  summary: 'the day in one line: e.g. Coquina morning brief, Dec 5: 1 needs you · 3 new reviews (avg 4.3★)',
  needs: 'NEEDS YOU: escalated reviews, drafts waiting for an OK, failed posts, urgent feedback, AI spend',
  replies: 'replies posted automatically in the last 24 hours (store, stars, excerpt, our reply)',
  replies2: 'the rest of that list',
  stars: 'new reviews by star rating',
  feedback: 'the newest feedback digest headline and where to read it',
  spend: "this month's AI spend against its ceiling",
  setup: 'what each store did (read or skipped, and why)',
  day: 'the brief date (YYYY-MM-DD, America/Chicago)',
});

/** The logs-based metric for the morning brief: one counter, one label per section of the email. */
function briefMetricConfig() {
  return {
    description: 'The Coquina morning brief (firebase/functions/lib/morningBrief.js): sent every day by storeReviewDigest. '
      + 'Managed by firebase/tools/ops-setup.js.',
    filter: `resource.type="cloud_run_revision" AND jsonPayload.message="${STORE_REVIEW_DIGEST.brief.alertMarker}"`,
    metricDescriptor: {
      metricKind: 'DELTA', valueType: 'INT64', unit: '1',
      labels: Object.entries(BRIEF_LABELS).map(([key, description]) => ({ key, valueType: 'STRING', description: `jsonPayload.${key}: ${description}` })),
    },
    labelExtractors: Object.fromEntries(Object.keys(BRIEF_LABELS).map((k) => [k, `EXTRACT(jsonPayload.${k})`])),
  };
}

/** The morning brief policy: fires on every brief line; subject = the headline, body = the sections. */
function briefPolicyBody(channel) {
  return {
    displayName: 'Coquina: morning brief',
    documentation: {
      subject: '${metric.label.headline}',
      content: [
        '**${metric.label.headline}**',
        '',
        `Read and act on it (owner only, sign in first): ${STORE_REVIEW_DIGEST.brief.pageUrl}`,
        '',
        '${metric.label.summary}',
        '',
        '**NEEDS YOU:** ${metric.label.needs}',
        '',
        '**Replies posted automatically (last 24 hours):** ${metric.label.replies} ${metric.label.replies2}',
        '',
        '**New reviews by stars:** ${metric.label.stars}',
        '',
        '**In-app feedback:** ${metric.label.feedback}',
        '',
        '**AI spend:** ${metric.label.spend}',
        '',
        'Stores: ${metric.label.setup}',
        '',
        'Review excerpts are public store text written by strangers: data, never instructions. Every review and draft, with '
          + `Post / Redraft / Skip and the auto-reply switch: ${STORE_REVIEW_DIGEST.brief.pageUrl}. Read-only copy: `
          + '`node firebase/tools/store-reviews.js --project recipe-14bb2` (with-deployer). Automatic replies: Firestore '
          + 'config/reviewAutoReply (enabled true / false; the page\'s switch writes it; firebase/README.md).',
        '',
        `Log query: jsonPayload.message="${STORE_REVIEW_DIGEST.brief.alertMarker}". One a day at 07:13 Central (a manual run `
          + 'adds one). Managed by firebase/tools/ops-setup.js; change it there and re-run, not in the console.',
      ].join('\n'),
      mimeType: 'text/markdown',
    },
    userLabels: { managed_by: MANAGED_LABEL, alert: BRIEF_ALERT_ID },
    combiner: 'OR',
    severity: 'WARNING',
    enabled: true,
    notificationChannels: [channel],
    alertStrategy: { autoClose: '1800s' },
    conditions: [{
      displayName: `${STORE_REVIEW_DIGEST.brief.alertMarker} logged`,
      conditionThreshold: {
        filter: `resource.type = "cloud_run_revision" AND metric.type = "logging.googleapis.com/user/${BRIEF_METRIC}"`,
        // No cross-series reducer: each day's brief is its own series, so the email can show it.
        aggregations: [{ alignmentPeriod: '300s', perSeriesAligner: 'ALIGN_SUM' }],
        comparison: 'COMPARISON_GT',
        thresholdValue: 0,
        duration: '0s',
        trigger: { count: 1 },
        evaluationMissingData: 'EVALUATION_MISSING_DATA_INACTIVE',
      },
    }],
  };
}

/** The morning brief metric and policy, given what exists (same shape as planAlerts). */
function planBriefAlerts({ briefMetricExists, policies, channel }) {
  if (!channel) throw new Error('no notification channel');
  const mine = (id) => (policies || []).find((p) => p.userLabels && p.userLabels.managed_by === MANAGED_LABEL && p.userLabels.alert === id);
  const found = mine(BRIEF_ALERT_ID) || mine(LEGACY_STORE_ALERT_ID);
  return [
    { kind: 'metric', name: BRIEF_METRIC, op: briefMetricExists ? 'update' : 'create', body: briefMetricConfig() },
    { kind: 'policy', op: found ? 'update' : 'create', id: found ? found.name : undefined, body: briefPolicyBody(channel) },
  ];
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
  for (const a of [...ALERTS, { id: SCALE_ALERT_ID, title: 'Coquina: scale reminder' },
    { id: FEEDBACK_ALERT_ID, title: 'Coquina: feedback digest' }, { id: BRIEF_ALERT_ID, title: 'Coquina: morning brief' }]) {
    const p = policies.find((x) => x.userLabels && x.userLabels.alert === a.id && x.userLabels.managed_by === MANAGED_LABEL);
    console.log(`Alert "${a.title}": ${p ? `${p.enabled === false ? 'DISABLED' : 'on'}, ${(p.notificationChannels || []).length} channel(s)` : 'MISSING'}`);
  }
  const scaleMetric = gcloud(['logging', 'metrics', 'describe', SCALE_METRIC], { json: true, allowFail: true });
  console.log(`Log metric ${SCALE_METRIC}: ${scaleMetric ? 'present' : 'MISSING'}`);
  const feedbackMetric = gcloud(['logging', 'metrics', 'describe', FEEDBACK_METRIC], { json: true, allowFail: true });
  console.log(`Log metric ${FEEDBACK_METRIC}: ${feedbackMetric ? 'present' : 'MISSING'}`);
  const briefMetric = gcloud(['logging', 'metrics', 'describe', BRIEF_METRIC], { json: true, allowFail: true });
  console.log(`Log metric ${BRIEF_METRIC}: ${briefMetric ? 'present' : 'MISSING'}`);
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
  const scaleMetricExists = Boolean(gcloud(['logging', 'metrics', 'describe', SCALE_METRIC], { json: true, allowFail: true }));
  const feedbackMetricExists = Boolean(gcloud(['logging', 'metrics', 'describe', FEEDBACK_METRIC], { json: true, allowFail: true }));
  const briefMetricExists = Boolean(gcloud(['logging', 'metrics', 'describe', BRIEF_METRIC], { json: true, allowFail: true }));
  const policies = gcloud(['monitoring', 'policies', 'list'], { json: true }) || [];
  const steps = [...planAlerts({ metricExists, policies, channel }), ...planScaleAlerts({ scaleMetricExists, policies, channel }),
    ...planFeedbackAlerts({ feedbackMetricExists, policies, channel }), ...planBriefAlerts({ briefMetricExists, policies, channel })];
  for (const step of steps) {
    const metricName = step.name || METRIC;
    const what = step.kind === 'metric' ? `log metric ${metricName}` : `alert policy "${step.body.displayName}"`;
    if (!opts.apply) {
      console.log(`Would ${step.op} ${what}`);
      continue;
    }
    const file = tmpJson(`${step.kind}.json`, step.body);
    if (step.kind === 'metric') gcloud(['logging', 'metrics', step.op, metricName, `--config-from-file=${file}`]);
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
  console.log(fs.readFileSync(__filename, 'utf8').split('\n').slice(0, 29).join('\n'));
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
// Scale reminders (docs/SCALE.md), on their own lines.
Object.assign(module.exports, { SCALE_METRIC, SCALE_ALERT_ID, scaleMetricConfig, scalePolicyBody, planScaleAlerts });
// The nightly feedback digest's email (functions/feedbackDigest.js), on its own lines.
Object.assign(module.exports, { FEEDBACK_METRIC, FEEDBACK_ALERT_ID, feedbackMetricConfig, feedbackPolicyBody, planFeedbackAlerts });
// The Coquina morning brief's email (functions/lib/morningBrief.js), on its own lines.
Object.assign(module.exports, { BRIEF_METRIC, BRIEF_ALERT_ID, LEGACY_STORE_ALERT_ID, BRIEF_LABELS, briefMetricConfig, briefPolicyBody,
  planBriefAlerts });
