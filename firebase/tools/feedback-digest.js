#!/usr/bin/env node
// READ-ONLY digest of the in-app feedback (Firestore feedback/*) and, since app 1.0.13, the reports (reports/*) as Markdown, grouped by status then type, newest
// first, with doc IDs. Never writes, updates or deletes anything in Firestore.
//
//   REAL project (Admin SDK + Application Default Credentials, i.e. the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/feedback-digest.js --project recipe-14bb2
//   Emulator (no credentials; --emulator [host:port], or FIRESTORE_EMULATOR_HOST set by `firebase emulators:exec`):
//     node tools/feedback-digest.js --project demo-coquina --emulator 127.0.0.1:8080
//
// Options: --project <id> (required)  --emulator [host:port]  --all (include archived)  --out <file> (default Recipe\Outputs\feedback\feedback.md)
// Real runs accept ONLY --project recipe-14bb2 (anything else is refused, and so is a real run while
// FIRESTORE_EMULATOR_HOST is set without --emulator, which would silently read the emulator instead). Emulator runs
// accept recipe-14bb2 or a demo-* id. Prints counts only, never message text or emails.
// Runs firebase-admin from functions/node_modules: `npm --prefix functions install` first.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_EMULATOR = '127.0.0.1:8080';
const DEFAULT_OUT = path.join(__dirname, '..', '..', '..', 'Outputs', 'feedback', 'feedback.md');
const TYPE_ORDER = ['bug', 'idea', 'other'];
const STATUS_ORDER = ['new'];

/** Pure: where to read from, or why not. Exported for unit tests. */
function decideTarget(argv, env = {}) {
  const args = argv.slice();
  const valueOf = (name) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = args[i + 1];
    return v && !v.startsWith('--') ? v : null;
  };
  const project = valueOf('--project');
  if (project === undefined || project === null) return { ok: false, reason: '--project is required (recipe-14bb2).' };
  const out = valueOf('--out');
  if (out === null) return { ok: false, reason: '--out needs a file path.' };
  const emulatorFlag = args.includes('--emulator');
  const emulatorHost = emulatorFlag ? (valueOf('--emulator') || env.FIRESTORE_EMULATOR_HOST || DEFAULT_EMULATOR) : null;
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  if (emulatorHost) {
    if (project !== REAL_PROJECT && !project.startsWith('demo-')) {
      return { ok: false, reason: `Refusing project "${project}": emulator runs take ${REAL_PROJECT} or a demo-* id.` };
    }
    return { ok: true, project, emulatorHost, real: false, out: out || DEFAULT_OUT };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only ${REAL_PROJECT} is allowed (add --emulator for the emulator).` };
  }
  if (env.FIRESTORE_EMULATOR_HOST) {
    return { ok: false, reason: 'FIRESTORE_EMULATOR_HOST is set: pass --emulator to read the emulator, or unset it for the real project.' };
  }
  return { ok: true, project, emulatorHost: null, real: true, out: out || DEFAULT_OUT };
}

/** Pure: makes any text safe inside Markdown (no HTML, no links, no formatting, no headings or list markers). */
function escapeMd(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/([\\`*_[\]|~!])/g, '\\$1')
    .replace(/\r\n?/g, '\n')
    // Block markers only matter at the start of a line: heading, list, numbered list, quote (already &gt;), rule.
    .replace(/^(\s*)([#+=-])/gm, '$1\\$2')
    .replace(/^(\s*\d+)([.)])/gm, '$1\\$2');
}

/** createdAt (Admin Timestamp, Date, millis or missing) -> millis, or null. */
function millisOf(v) {
  if (v == null) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  if (typeof v === 'number') return v;
  return null;
}

function orderKey(list, value) {
  const i = list.indexOf(value);
  return i >= 0 ? `0${String(i).padStart(3, '0')}` : `1${value}`;
}

function isoUtc(ms) {
  return ms == null ? 'no time yet' : `${new Date(ms).toISOString().replace('T', ' ').slice(0, 16)} UTC`;
}

/** Pure: archived by tools/feedback-mark.js (shipped or closed). */
function isArchived(data) {
  return Boolean(data && data.archived === true);
}

/** Pure: docs = [{id, data}] -> Markdown. Grouped by status (new first), then type (bug, idea, other), newest first. */
function renderDigest(docs, { project, generatedAt = new Date() } = {}) {
  const groups = new Map();
  for (const d of docs) {
    const data = d.data || {};
    const status = typeof data.status === 'string' && data.status ? data.status : '(no status)';
    const type = typeof data.type === 'string' && data.type ? data.type : '(no type)';
    if (!groups.has(status)) groups.set(status, new Map());
    const byType = groups.get(status);
    if (!byType.has(type)) byType.set(type, []);
    byType.get(type).push({ id: d.id, data, ms: millisOf(data.createdAt) });
  }
  const lines = [];
  lines.push('# Coquina feedback');
  lines.push('');
  lines.push(`${docs.length} item(s) from ${escapeMd(project)}, generated ${isoUtc(generatedAt.getTime())}. Read-only digest: nothing was changed.`);
  if (docs.length === 0) lines.push('', 'No feedback yet.');
  const statuses = [...groups.keys()].sort((a, b) => orderKey(STATUS_ORDER, a).localeCompare(orderKey(STATUS_ORDER, b)));
  for (const status of statuses) {
    const byType = groups.get(status);
    const total = [...byType.values()].reduce((n, l) => n + l.length, 0);
    lines.push('', `## Status: ${escapeMd(status)} (${total})`);
    const types = [...byType.keys()].sort((a, b) => orderKey(TYPE_ORDER, a).localeCompare(orderKey(TYPE_ORDER, b)));
    for (const type of types) {
      const items = byType.get(type).sort((a, b) => (b.ms ?? -Infinity) - (a.ms ?? -Infinity) || a.id.localeCompare(b.id));
      lines.push('', `### ${escapeMd(type)} (${items.length})`, '');
      for (const it of items) {
        const x = it.data;
        const who = x.uid ? `${escapeMd(x.uid)}${x.email ? ` / ${escapeMd(x.email)}` : ''}` : 'signed out';
        const meta = [
          `screen: ${x.screen ? escapeMd(x.screen) : '(not shared)'}`,
          `app ${escapeMd(x.appVersion)}`,
          escapeMd(x.device),
          escapeMd(x.os),
          who,
        ].join(' · ');
        lines.push(`- **${isoUtc(it.ms)}** · id \`${String(it.id).replace(/[`\u0000-\u001f\u007f]/g, '')}\` · ${meta}`);
        for (const l of escapeMd(x.message).split('\n')) lines.push(`  > ${l}`);
      }
    }
  }
  lines.push('');
  return lines.join('\n');
}

/**
 * Pure (app 1.0.13): reports/* (content and advanced features answers people reported) -> Markdown, newest first.
 * Todd's promise in the Terms of Use: every report is looked at within 24 hours.
 */
function renderReports(docs) {
  const lines = ['', `## Reports (${docs.length})`, ''];
  if (docs.length === 0) {
    lines.push('No reports.');
    return lines.join('\n');
  }
  const items = docs.map((d) => ({ id: d.id, data: d.data || {}, ms: millisOf((d.data || {}).createdAt) }))
    .sort((a, b) => (b.ms ?? -Infinity) - (a.ms ?? -Infinity) || a.id.localeCompare(b.id));
  for (const it of items) {
    const x = it.data;
    const meta = [
      `${escapeMd(x.targetType)} ${escapeMd(x.targetPath)}`,
      `reason: ${escapeMd(x.reason)}`,
      `status: ${escapeMd(x.status)}`,
      `by ${escapeMd(x.reporterUid)}`,
      x.targetOwnerUid ? `about ${escapeMd(x.targetOwnerUid)}` : 'owner unknown',
      x.kind ? `kind ${escapeMd(x.kind)}` : '',
    ].filter(Boolean).join(' · ');
    lines.push(`- **${isoUtc(it.ms)}** · id \`${String(it.id).replace(/[`\u0000-\u001f\u007f]/g, '')}\` · ${meta}`);
    if (x.note) for (const l of escapeMd(x.note).split('\n')) lines.push(`  > note: ${l}`);
    if (x.excerpt) for (const l of escapeMd(x.excerpt).split('\n').slice(0, 12)) lines.push(`  > ${l}`);
  }
  return lines.join('\n');
}

async function main() {
  const target = decideTarget(process.argv.slice(2), process.env);
  if (!target.ok) {
    console.error(target.reason);
    process.exit(1);
  }
  if (target.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;

  const functionsDir = path.join(__dirname, '..', 'functions');
  const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
  const { initializeApp, applicationDefault } = fromFunctions('firebase-admin/app');
  const { getFirestore } = fromFunctions('firebase-admin/firestore');
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, 'feedback-digest');
  const snap = await getFirestore(app).collection('feedback').get(); // read only
  const all = snap.docs.map((d) => ({ id: d.id, data: d.data() }));
  // 2026-11-26: shipped / closed feedback is archived (tools/feedback-mark.js); hidden unless --all.
  const showAll = process.argv.includes('--all');
  const docs = showAll ? all : all.filter((d) => !isArchived(d.data));
  const hidden = all.length - docs.length;
  const reports = (await getFirestore(app).collection('reports').get()).docs.map((d) => ({ id: d.id, data: d.data() }));
  const md = `${renderDigest(docs, { project: target.project })}${renderReports(reports)}\n`;
  fs.mkdirSync(path.dirname(target.out), { recursive: true });
  fs.writeFileSync(target.out, md, 'utf8');
  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  if (hidden) console.log(`${hidden} archived feedback doc(s) hidden (pass --all to include them).`);
  console.log(`Read ${docs.length} feedback doc(s) and ${reports.length} report(s) from ${where}; wrote ${target.out}`);
}

if (require.main === module) {
  main().catch((e) => {
    console.error(`feedback-digest failed: ${e && e.message}`);
    process.exit(1);
  });
}

module.exports = { decideTarget, escapeMd, isArchived, renderDigest, renderReports, REAL_PROJECT, DEFAULT_OUT };
