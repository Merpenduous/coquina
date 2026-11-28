#!/usr/bin/env node
// Writes config/familyAllowlist {emails, uids, updatedAt} from tools/family-allowlist.local.json (git-ignored).
//
//   node tools/seed-allowlist.js                       emulator (demo-coquina, Firestore on 127.0.0.1:8080)
//   node tools/seed-allowlist.js --dry-run             print what would be written (count only), write nothing
//   node tools/seed-allowlist.js --project recipe-14bb2 --confirm
//                                                      the REAL project. Only with Todd's OK. Uses his gcloud
//                                                      application-default credentials; nothing else is accepted.
//
// Any other project id is refused. A real-project run without --confirm is refused. The emails are never printed
// (only how many), so the output is safe to paste into a chat or a log.
// Runs firebase-admin from functions/node_modules: `npm --prefix functions install` first.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_PROJECT = 'demo-coquina';
const DEFAULT_EMULATOR = '127.0.0.1:8080';
const LIST_FILE = path.join(__dirname, 'family-allowlist.local.json');

/** Pure: decides where to write, or why not. Exported for unit tests. */
function decideTarget(argv, env = {}) {
  const args = argv.slice();
  const flag = (name) => args.includes(name);
  const projectIdx = args.indexOf('--project');
  const project = projectIdx >= 0 ? args[projectIdx + 1] : DEFAULT_PROJECT;
  const dryRun = flag('--dry-run');
  if (!project || project.startsWith('--')) return { ok: false, reason: '--project needs a project id.' };
  if (project.startsWith('demo-')) {
    return { ok: true, project, emulatorHost: env.FIRESTORE_EMULATOR_HOST || DEFAULT_EMULATOR, real: false, dryRun };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only demo-* (emulator) or ${REAL_PROJECT} are allowed.` };
  }
  if (!flag('--confirm')) {
    return { ok: false, reason: `Refusing to write the REAL project ${REAL_PROJECT} without --confirm (needs Todd's OK).` };
  }
  if (env.FIRESTORE_EMULATOR_HOST) {
    return { ok: false, reason: 'FIRESTORE_EMULATOR_HOST is set: unset it for a real-project run, so it is unambiguous.' };
  }
  return { ok: true, project, emulatorHost: null, real: true, dryRun };
}

/** Pure: validates and normalises the list file's contents (an array of emails, or {emails, uids}). */
function parseList(raw) {
  const data = JSON.parse(raw);
  const emails = Array.isArray(data) ? data : data.emails;
  const uids = Array.isArray(data) ? [] : (data.uids || []);
  if (!Array.isArray(emails) || !Array.isArray(uids)) throw new Error('Expected an array of emails or {emails, uids}.');
  const clean = [...new Set(emails.map((e) => String(e).trim().toLowerCase()).filter(Boolean))];
  const bad = clean.filter((e) => !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e));
  if (bad.length) throw new Error(`${bad.length} entr${bad.length === 1 ? 'y is' : 'ies are'} not an email address.`);
  return { emails: clean, uids: [...new Set(uids.map(String).filter(Boolean))] };
}

async function main() {
  const target = decideTarget(process.argv.slice(2), process.env);
  if (!target.ok) {
    console.error(target.reason);
    process.exit(1);
  }
  if (!fs.existsSync(LIST_FILE)) {
    console.error(`Missing ${LIST_FILE} (a JSON array of emails; git-ignored).`);
    process.exit(1);
  }
  const list = parseList(fs.readFileSync(LIST_FILE, 'utf8'));
  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  if (target.dryRun) {
    console.log(`Dry run: would write ${list.emails.length} email(s) and ${list.uids.length} uid(s) to config/familyAllowlist on ${where}.`);
    return;
  }
  if (!target.real) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;

  const functionsDir = path.join(__dirname, '..', 'functions');
  const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
  const { initializeApp } = fromFunctions('firebase-admin/app');
  const { getFirestore, FieldValue } = fromFunctions('firebase-admin/firestore');
  const app = initializeApp({ projectId: target.project }, 'seed-allowlist');
  await getFirestore(app).doc('config/familyAllowlist').set({
    emails: list.emails, uids: list.uids, updatedAt: FieldValue.serverTimestamp(),
  });
  console.log(`Wrote ${list.emails.length} email(s) and ${list.uids.length} uid(s) to config/familyAllowlist on ${where}.`);
}

if (require.main === module) {
  main().catch((e) => {
    console.error(`seed-allowlist failed: ${e && e.message}`);
    process.exit(1);
  });
}

module.exports = { decideTarget, parseList, REAL_PROJECT };
