#!/usr/bin/env node
// READ-ONLY report: is it safe to enforce App Check on the callables yet? (docs/APP_CHECK.md, "Switch sequence").
// Reads the callables' App Check log lines (marker `coquina.appcheck`, functions/lib/appCheck.js; and
// `coquina.appversion`, builds refused by the version switch) for the last N hours and prints counts by
// callable x client x platform x build x status x action. Valid requests are not logged (Cloud Logging cost), so the
// lines are the requests that would be REFUSED under enforcement; --totals also counts every POST each callable got
// (Cloud Run's own request log, already kept) to show what share that is.
//
// Todd runs it; CI never does. It changes nothing: it reads logs (Logging API entries.list, with gcloud's access token).
//
//   node firebase/tools/appcheck-report.js                       last 24 hours, project recipe-14bb2
//   node firebase/tools/appcheck-report.js --hours 72 --totals   3 days, with each callable's total requests
//   node firebase/tools/appcheck-report.js --json                the rows as JSON (for a spreadsheet)
//
// Options: --hours N (1-720, default 24)  --project <id> (default recipe-14bb2)  --limit N (most log lines read, per
// query; default 100000)  --totals  --json
// Where: any shell with Node 22 and gcloud signed in as someone who can read logs (roles/logging.viewer; a project
// Owner can), or Google Cloud Shell. On Windows it calls gcloud.cmd (for the token only).
'use strict';

const { spawnSync } = require('node:child_process');

const DEFAULT_PROJECT = 'recipe-14bb2';
const MARKERS = Object.freeze(['coquina.appcheck', 'coquina.appversion']);
/** The first callables to enforce (docs/APP_CHECK.md): shown first. */
const FIRST = Object.freeze(['aiRequest', 'getQuota']);

/** Pure: the options from argv, or {error}. */
function parseArgs(argv) {
  const out = { hours: 24, project: DEFAULT_PROJECT, limit: 100000, totals: false, json: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => {
      const v = argv[i + 1];
      i++;
      return v === undefined || String(v).startsWith('--') ? null : String(v);
    };
    if (a === '--hours') {
      const n = Number(next());
      if (!Number.isInteger(n) || n < 1 || n > 720) return { error: '--hours needs a whole number from 1 to 720.' };
      out.hours = n;
    } else if (a === '--limit') {
      const n = Number(next());
      if (!Number.isInteger(n) || n < 1 || n > 5000000) return { error: '--limit needs a whole number from 1 to 5000000.' };
      out.limit = n;
    } else if (a === '--project') {
      const p = next();
      if (!p || !/^[a-z][a-z0-9-]{4,29}$/.test(p)) return { error: '--project needs a project id.' };
      if (/life-ring/i.test(p)) return { error: `Refusing project "${p}".` };
      out.project = p;
    } else if (a === '--totals') out.totals = true;
    else if (a === '--json') out.json = true;
    else if (a === '--help' || a === '-h') return { help: true };
    else return { error: `Unknown option ${a}.` };
  }
  return out;
}

/** Pure: the oldest timestamp read, as RFC 3339. */
function since(hours, now = new Date()) {
  return new Date(now.getTime() - hours * 3600 * 1000).toISOString();
}

/** Pure: the Logging filter for the marker lines. */
function markerFilter(hours, now = new Date()) {
  const m = MARKERS.map((x) => `"${x}"`).join(' OR ');
  return `resource.type="cloud_run_revision" AND jsonPayload.message=(${m}) AND timestamp>="${since(hours, now)}"`;
}

/** Pure: the Logging filter for every callable POST (Cloud Run's request log), for --totals. */
function totalsFilter(hours, now = new Date()) {
  return `resource.type="cloud_run_revision" AND log_id("run.googleapis.com/requests") AND httpRequest.requestMethod="POST" `
    + `AND timestamp>="${since(hours, now)}"`;
}

const text = (v) => (v === null || v === undefined || v === '' ? 'unknown' : String(v));

/** Pure: marker log entries -> rows {fn, client, platform, build, status, action, count}, biggest first. */
function aggregate(entries) {
  const counts = new Map();
  for (const e of entries || []) {
    const p = (e && e.jsonPayload) || {};
    if (!MARKERS.includes(p.message)) continue;
    const row = {
      fn: text(p.fn),
      client: text(p.client),
      platform: text(p.platform),
      build: text(p.build),
      // coquina.appversion lines are builds the version switch refused (whatever their App Check status).
      status: p.message === 'coquina.appversion' ? 'below-min' : text(p.appcheck),
      action: text(p.action),
    };
    const key = JSON.stringify(row);
    counts.set(key, (counts.get(key) || 0) + 1);
  }
  const rows = [...counts].map(([k, count]) => ({ ...JSON.parse(k), count }));
  const rank = (fn) => (FIRST.includes(fn) ? FIRST.indexOf(fn) : FIRST.length);
  rows.sort((a, b) => rank(a.fn) - rank(b.fn) || a.fn.localeCompare(b.fn) || b.count - a.count
    || a.platform.localeCompare(b.platform) || a.build.localeCompare(b.build));
  return rows;
}

/** Pure: Cloud Run request log entries -> Map service name (lower case, as Cloud Run names it) -> POST count. */
function aggregateTotals(entries) {
  const m = new Map();
  for (const e of entries || []) {
    const s = e && e.resource && e.resource.labels && e.resource.labels.service_name;
    if (s) m.set(s, (m.get(s) || 0) + 1);
  }
  return m;
}

function table(header, rows) {
  const all = [header, ...rows].map((r) => r.map(String));
  const w = header.map((_, i) => Math.max(...all.map((r) => r[i].length)));
  return all.map((r, j) => {
    const line = r.map((c, i) => (i === r.length - 1 ? c.padStart(w[i]) : c.padEnd(w[i]))).join('  ');
    return j === 0 ? `${line}\n${w.map((n) => '-'.repeat(n)).join('  ')}` : line;
  }).join('\n');
}

/** Pure: the printed report. [totals]: Map from aggregateTotals, or null. [capped]: a query hit --limit. */
function render(rows, { hours, project, totals = null, capped = [] }) {
  const out = [];
  out.push(`App Check report, ${project}, last ${hours} hour${hours === 1 ? '' : 's'}`);
  out.push('Requests WITHOUT a valid App Check token (these are what enforcement would refuse). Valid ones are not logged.');
  out.push('');
  if (rows.length === 0) {
    out.push('No marker lines in this window: every callable request carried a valid token (or nothing called the');
    out.push('callables, or the server with the marker is not deployed yet). Check --totals to tell them apart.');
  } else {
    out.push(table(['callable', 'client', 'platform', 'build', 'status', 'action', 'count'],
      rows.map((r) => [r.fn, r.client, r.platform, r.build, r.status, r.action, r.count])));
  }
  // By build: which builds still lack tokens, whatever the callable.
  const byBuild = new Map();
  for (const r of rows) {
    if (r.status === 'below-min') continue;
    const k = `${r.platform} ${r.build}`;
    byBuild.set(k, (byBuild.get(k) || 0) + r.count);
  }
  if (byBuild.size > 0) {
    out.push('', 'Without a valid token, by build:');
    out.push(table(['platform build', 'count'], [...byBuild].sort((a, b) => b[1] - a[1])));
  }
  if (totals) {
    out.push('', 'Share of each callable\'s requests without a valid token (POSTs from Cloud Run\'s request log):');
    const unverified = new Map();
    for (const r of rows) if (r.status !== 'below-min') unverified.set(r.fn, (unverified.get(r.fn) || 0) + r.count);
    const names = new Set([...unverified.keys()]);
    for (const s of totals.keys()) if (![...names].some((n) => n.toLowerCase() === s)) names.add(s);
    const lines = [...names].map((n) => {
      const total = totals.get(n.toLowerCase()) || 0;
      const bad = unverified.get(n) || 0;
      return [n, total, bad, total > 0 ? `${((100 * bad) / total).toFixed(1)}%` : '-'];
    }).sort((a, b) => b[1] - a[1]);
    out.push(table(['callable', 'requests', 'no valid token', 'share'], lines));
  }
  if (capped.length > 0) out.push('', `! Stopped at --limit for: ${capped.join(', ')}. Counts are a lower bound; raise --limit or shorten --hours.`);
  out.push('', 'Reading it (docs/APP_CHECK.md, "Switch sequence"):');
  out.push('- platform unknown / build unknown, client app: builds before the version gate (store build 1012 without its');
  out.push('  over-the-air update) or something calling the endpoints by hand.');
  out.push('- client web, status missing: the website build has no reCAPTCHA site key yet (appCheckSiteKey).');
  out.push('- A current store build (the App Check one) with status missing or invalid: do NOT enforce; find out why first');
  out.push('  (Play Integrity / App Attest registration, GrapheneOS or sandboxed Play phones, quota).');
  out.push('- Safe to enforce a callable when its rows are only old builds you are happy to send to the update screen');
  out.push('  (set config/app minBuild to the App Check build first) and nothing from current builds or the website.');
  return out.join('\n');
}

// --------------------------------------------------------------------------------------------- reading (read only)
// gcloud gives the access token; the entries come from the Logging API's entries.list (read only), so the filter never
// goes through a shell (Windows quoting) and long windows page through cleanly.

function accessToken() {
  const win = process.platform === 'win32';
  const r = spawnSync(win ? 'gcloud.cmd' : 'gcloud', ['auth', 'print-access-token', '--quiet'], { encoding: 'utf8', shell: win });
  const token = (r.stdout || '').trim();
  if (r.status !== 0 || !token) {
    throw new Error(`gcloud auth print-access-token failed (is gcloud installed and signed in?):\n${(r.stderr || r.error || '').toString().trim()}`);
  }
  return token;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Up to [limit] entries matching [filter], newest first. Returns {entries, capped}. */
async function readEntries(filter, project, limit, token, fetchImpl = fetch) {
  const entries = [];
  let pageToken;
  let tries = 0;
  while (entries.length < limit) {
    const body = { resourceNames: [`projects/${project}`], filter, orderBy: 'timestamp desc',
      pageSize: Math.min(1000, limit - entries.length), ...(pageToken ? { pageToken } : {}) };
    const res = await fetchImpl('https://logging.googleapis.com/v2/entries:list', {
      method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    if (res.status === 429 && tries < 8) { // entries.list allows about 60 reads a minute
      tries++;
      await sleep(10000);
      continue;
    }
    if (!res.ok) throw new Error(`Logging API ${res.status} (needs logs access on ${project}): ${(await res.text()).slice(0, 500)}`);
    tries = 0;
    const page = await res.json();
    for (const e of page.entries || []) entries.push(e);
    pageToken = page.nextPageToken;
    if (!pageToken) return { entries, capped: false };
  }
  return { entries, capped: true };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    console.log('node firebase/tools/appcheck-report.js [--hours 24] [--totals] [--json] [--limit 100000] [--project recipe-14bb2]');
    return;
  }
  if (opts.error) {
    console.error(opts.error);
    process.exit(2);
  }
  const now = new Date();
  const capped = [];
  const token = accessToken();
  console.error(`Reading App Check log lines for the last ${opts.hours} h from ${opts.project} (read-only) ...`);
  const marks = await readEntries(markerFilter(opts.hours, now), opts.project, opts.limit, token);
  if (marks.capped) capped.push('marker lines');
  let totals = null;
  if (opts.totals) {
    console.error('Reading Cloud Run request counts (read-only; slow on a busy project: about 60,000 lines a minute) ...');
    const reqs = await readEntries(totalsFilter(opts.hours, now), opts.project, opts.limit, token);
    if (reqs.capped) capped.push('request totals');
    totals = aggregateTotals(reqs.entries);
  }
  const rows = aggregate(marks.entries);
  if (opts.json) {
    console.log(JSON.stringify({ project: opts.project, hours: opts.hours, rows, totals: totals ? Object.fromEntries(totals) : null, capped }, null, 2));
    return;
  }
  console.log(render(rows, { hours: opts.hours, project: opts.project, totals, capped }));
}

if (require.main === module) {
  main().catch((e) => {
    console.error(e && e.message ? e.message : e);
    process.exit(1);
  });
}

module.exports = { MARKERS, DEFAULT_PROJECT, parseArgs, since, markerFilter, totalsFilter, aggregate, aggregateTotals, render, readEntries };
