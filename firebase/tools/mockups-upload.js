#!/usr/bin/env node
// Uploads screen mockups to the website's hidden gallery (#/mockups; docs/MOCKUPS.md). Todd runs it; nothing in CI does.
//
// A folder holds the images and a manifest, mockups.json:
//   [ { "screen": "Recipes tab", "version": "v2", "title": "Bigger cards", "notes": "What changed", "file": "recipes-v2.png" } ]
// (or { "mockups": [ ... ] }). screen + version name the mockup: the same pair again replaces that image. "file" is a
// PNG, JPEG or WebP inside the folder, at most 3 MB. A new version of an approved screen reopens it for feedback.
//
// DRY RUN by default: reads the manifest and the images and prints what it would upload. Nothing is written.
//   Real project (Admin SDK + Application Default Credentials: the coquina-deployer key via with-deployer, or
//   `gcloud auth application-default login` as Todd):
//     node tools/mockups-upload.js <folder> --project recipe-14bb2
//     node tools/mockups-upload.js <folder> --project recipe-14bb2 --write --confirm recipe-14bb2
//   Take one version down (its image and entry; its feedback stays in Firestore, unlisted):
//     node tools/mockups-upload.js --remove recipes-tab--v1 --project recipe-14bb2 --write --confirm recipe-14bb2
//   Emulator: --project demo-coquina --emulator (FIRESTORE_EMULATOR_HOST / FIREBASE_STORAGE_EMULATOR_HOST, else the
//   default ports).
//
// Where it writes: Storage mockups/{screen}/{version}.{png|jpg|webp} and Firestore ops/mockups/versions + screens. No
// rule lets a client read either; only the mockupReview callable (owner and named reviewers) shows them.
// Runs firebase-admin from functions/node_modules: `npm --prefix functions ci` first.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const REAL_BUCKET = 'recipe-14bb2.firebasestorage.app';
const DEFAULTS = { firestore: '127.0.0.1:8080', storage: '127.0.0.1:9199', auth: '127.0.0.1:9099' };
const fnDir = path.join(__dirname, '..', 'functions');
const lib = require(path.join(fnDir, 'lib', 'mockups'));

/** Pure: where to run and whether to write, or why not. [positional] = the args that are not flags or flag values. */
function decideTarget(argv, env = {}, { valueFlags = [] } = {}) {
  const args = argv.slice();
  const taking = new Set(['--project', '--confirm', ...valueFlags]);
  const valueOf = (name) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = args[i + 1];
    return v && !v.startsWith('--') ? v : null;
  };
  const positional = args.filter((a, i) => !a.startsWith('--') && !(i > 0 && taking.has(args[i - 1]))
    && !(i > 0 && args[i - 1] === '--emulator' && /:\d+$/.test(a)));
  const project = valueOf('--project');
  if (!project) return { ok: false, reason: `--project is required (${REAL_PROJECT}).` };
  const write = args.includes('--write');
  const confirm = valueOf('--confirm');
  if (write && confirm !== project) return { ok: false, reason: `--write needs --confirm ${project} (the same project id).` };
  if (!write && args.includes('--confirm')) return { ok: false, reason: '--confirm only goes with --write.' };
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  if (args.includes('--emulator')) {
    if (project !== REAL_PROJECT && !project.startsWith('demo-')) {
      return { ok: false, reason: `Refusing project "${project}": emulator runs take ${REAL_PROJECT} or a demo-* id.` };
    }
    return { ok: true, project, write, positional, real: false, bucket: `${project}.appspot.com`,
      emulator: { firestore: env.FIRESTORE_EMULATOR_HOST || DEFAULTS.firestore,
        storage: env.FIREBASE_STORAGE_EMULATOR_HOST || DEFAULTS.storage, auth: env.FIREBASE_AUTH_EMULATOR_HOST || DEFAULTS.auth } };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only ${REAL_PROJECT} is allowed (add --emulator for the emulator).` };
  }
  if (env.FIRESTORE_EMULATOR_HOST || env.FIREBASE_STORAGE_EMULATOR_HOST || env.FIREBASE_AUTH_EMULATOR_HOST) {
    return { ok: false, reason: 'An *_EMULATOR_HOST variable is set: pass --emulator to use the emulator, or unset it for the real project.' };
  }
  return { ok: true, project, write, positional, real: true, bucket: REAL_BUCKET, emulator: null };
}

/**
 * Pure apart from reading files: the manifest in [folder], checked. {items: [{entry, file, bytes, mime}], problems}.
 * A file must be inside the folder; an item with any problem is left out (and named in problems).
 */
function readManifest(folder, { readFile = fs.readFileSync } = {}) {
  const problems = [];
  const items = [];
  let raw;
  try {
    raw = JSON.parse(readFile(path.join(folder, 'mockups.json'), 'utf8'));
  } catch (e) {
    return { items, problems: [`Can't read ${path.join(folder, 'mockups.json')}: ${e.code === 'ENOENT' ? 'no such file' : 'not valid JSON'}.`] };
  }
  const list = Array.isArray(raw) ? raw : Array.isArray(raw?.mockups) ? raw.mockups : null;
  if (!list) return { items, problems: ['mockups.json must be a list, or {"mockups": [...]}.'] };
  const root = path.resolve(folder);
  const seen = new Set();
  list.forEach((r, i) => {
    const where = `#${i + 1}`;
    const e = lib.entryOf(r);
    if (!e.ok) return problems.push(`${where}: ${e.reason}`);
    if (seen.has(e.entry.id)) return problems.push(`${where}: ${e.entry.screen} ${e.entry.version} is listed twice.`);
    const file = typeof r.file === 'string' ? r.file : '';
    const full = path.resolve(root, file);
    if (!file || !full.startsWith(root + path.sep)) return problems.push(`${where}: "file" must name an image inside the folder.`);
    let bytes;
    try {
      bytes = readFile(full);
    } catch {
      return problems.push(`${where}: can't read ${file}.`);
    }
    const problem = lib.imageProblem(bytes);
    if (problem) return problems.push(`${where} (${file}): ${problem}`);
    seen.add(e.entry.id);
    items.push({ entry: e.entry, file, bytes, mime: lib.sniffMime(bytes) });
    return null;
  });
  return { items, problems };
}

/** Admin SDK pieces for [t] (emulator hosts set first). */
function admin(t) {
  if (t.emulator) {
    process.env.FIRESTORE_EMULATOR_HOST = t.emulator.firestore;
    process.env.FIREBASE_STORAGE_EMULATOR_HOST = t.emulator.storage;
    process.env.FIREBASE_AUTH_EMULATOR_HOST = t.emulator.auth;
  }
  const need = (m) => require(require.resolve(m, { paths: [fnDir] }));
  const { initializeApp, getApps } = need('firebase-admin/app');
  if (!getApps().length) initializeApp({ projectId: t.project, storageBucket: t.bucket });
  const { getFirestore, FieldValue } = need('firebase-admin/firestore');
  const { getStorage } = need('firebase-admin/storage');
  const { getAuth } = need('firebase-admin/auth');
  return { db: getFirestore(), bucket: getStorage().bucket(), FieldValue, auth: getAuth() };
}

async function main() {
  const t = decideTarget(process.argv.slice(2), process.env, { valueFlags: ['--remove'] });
  if (!t.ok) {
    console.error(t.reason);
    process.exit(2);
  }
  const where = t.emulator ? `the emulator (${t.project})` : t.project;
  const removeIdx = process.argv.indexOf('--remove');
  if (removeIdx >= 0) {
    const id = process.argv[removeIdx + 1];
    if (!lib.isMockupId(id)) { console.error('--remove needs a mockup id: <screen>--<version>, e.g. recipes-tab--v1.'); process.exit(2); }
    if (!t.write) { console.log(`DRY RUN: would remove ${id} from ${where}. Add --write --confirm ${t.project}.`); return; }
    const { removeMockup } = require(path.join(fnDir, 'mockups'));
    const r = await removeMockup(admin(t), id);
    console.log(r.removed ? `Removed ${id} from ${where}.` : `${id} was not there.`);
    return;
  }
  const folder = t.positional[0];
  if (!folder) { console.error('Name the folder that holds mockups.json and the images.'); process.exit(2); }
  const { items, problems } = readManifest(folder);
  for (const p of problems) console.error(`SKIPPED ${p}`);
  if (!items.length) { console.error('Nothing to upload.'); process.exit(problems.length ? 1 : 0); }
  console.log(`${t.write ? 'UPLOADING to' : 'DRY RUN (nothing written) for'} ${where}:`);
  for (const it of items) console.log(`  ${it.entry.screen} · ${it.entry.version} · "${it.entry.title}" · ${it.file} (${Math.round(it.bytes.length / 1024)} KB) -> ${it.entry.id}`);
  if (!t.write) { console.log(`Add --write --confirm ${t.project} to upload.`); return; }
  const { saveMockup } = require(path.join(fnDir, 'mockups'));
  const a = admin(t);
  for (const it of items) {
    const r = await saveMockup(a, it.entry, it.bytes, { by: 'Owner' });
    console.log(`  ${r.replaced ? 'replaced' : 'added'} ${r.id}${r.reopened ? ' (the screen was approved; it is open again)' : ''}`);
  }
  console.log(`Done. Open https://coquina.classical.coffee/#/mockups (${items.length} uploaded${problems.length ? `, ${problems.length} skipped` : ''}).`);
  if (problems.length) process.exitCode = 1;
}

if (require.main === module) main().catch((e) => { console.error(e && (e.code || e.message)); process.exit(1); });

module.exports = { decideTarget, readManifest, admin, REAL_BUCKET };
