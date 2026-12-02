#!/usr/bin/env node
// ONE-TIME (safe to run again): thumbnails for the photos uploaded before the photoThumbnails trigger existed (Todd,
// 2026-12-02, photos ready for scale). New photos get theirs from the trigger within seconds; this catches the older
// ones, and any the trigger missed. The apps show the original until a thumbnail exists, so nothing waits on this.
//
// DRY RUN by default: lists users/ and families/ in the default bucket and prints COUNTS ONLY (original photos, how
// many lack a thumbnail). Never prints object names, uids or family ids.
//
//   Dry run, REAL project (Admin SDK + Application Default Credentials, i.e. the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/backfill-photo-thumbs.js --project recipe-14bb2
//   Write the missing thumbnails:
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/backfill-photo-thumbs.js --project recipe-14bb2 --write --confirm recipe-14bb2
//   One half only: add --prefix users/ (or families/). Emulator: --project demo-coquina --emulator [host:port].
//
// --write makes them with the trigger's own code (functions/lib/photoThumbs.js), 4 at a time: the same names, sizes,
// caching and download tokens, and it never replaces a thumbnail that is already there. Each original is downloaded
// once (about 150 KB; run it from Cloud Shell in us-central1 to keep that inside Google). Idempotent. Runs
// firebase-admin and sharp from functions/node_modules: `npm --prefix functions ci` first.
'use strict';

const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const REAL_BUCKET = 'recipe-14bb2.firebasestorage.app';
const DEFAULT_EMULATOR = '127.0.0.1:9199';
const PREFIXES = ['users/', 'families/'];
const PARALLEL = 4;

/** Pure: where to run and whether to write, or why not. */
function decideTarget(argv, env = {}) {
  const args = argv.slice();
  const valueOf = (name) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = args[i + 1];
    return v && !v.startsWith('--') ? v : null;
  };
  const project = valueOf('--project');
  if (!project) return { ok: false, reason: `--project is required (${REAL_PROJECT}).` };
  const write = args.includes('--write');
  const confirm = valueOf('--confirm');
  if (write && confirm !== project) return { ok: false, reason: `--write needs --confirm ${project} (the same project id).` };
  if (!write && args.includes('--confirm')) return { ok: false, reason: '--confirm only goes with --write.' };
  const prefix = valueOf('--prefix');
  if (prefix !== undefined && !(typeof prefix === 'string' && PREFIXES.some((p) => prefix.startsWith(p)) && !prefix.includes('..'))) {
    return { ok: false, reason: `--prefix must start with ${PREFIXES.join(' or ')}.` };
  }
  const prefixes = prefix ? [prefix] : PREFIXES;
  if (args.includes('--emulator')) {
    if (project !== REAL_PROJECT && !project.startsWith('demo-')) {
      return { ok: false, reason: `Refusing project "${project}": emulator runs take ${REAL_PROJECT} or a demo-* id.` };
    }
    const host = valueOf('--emulator') || env.FIREBASE_STORAGE_EMULATOR_HOST || DEFAULT_EMULATOR;
    return { ok: true, project, emulatorHost: host, bucket: `${project}.appspot.com`, write, prefixes };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only ${REAL_PROJECT} is allowed (add --emulator for the emulator).` };
  }
  if (env.FIREBASE_STORAGE_EMULATOR_HOST) {
    return { ok: false, reason: 'FIREBASE_STORAGE_EMULATOR_HOST is set: pass --emulator to use the emulator, or unset it for the real project.' };
  }
  return { ok: true, project, emulatorHost: null, bucket: REAL_BUCKET, write, prefixes };
}

/** Pure: from every object name under a prefix, the originals that lack at least one thumbnail. */
function missingOf(names, thumbs) {
  const all = new Set(names);
  const originals = names.filter((n) => thumbs.originalOf(n));
  const missing = originals.filter((n) => thumbs.thumbsOf(n).some((t) => !all.has(t.name)));
  return { originals: originals.length, missing };
}

async function listAll(bucket, prefix) {
  const out = [];
  let query = { prefix, maxResults: 1000, autoPaginate: false };
  while (query) {
    const [files, next] = await bucket.getFiles(query);
    for (const f of files) out.push({ name: f.name, size: f.metadata && f.metadata.size, contentType: f.metadata && f.metadata.contentType });
    query = next || null;
  }
  return out;
}

async function main() {
  const t = decideTarget(process.argv.slice(2), process.env);
  if (!t.ok) {
    console.error(t.reason);
    process.exit(2);
  }
  const fnDir = path.join(__dirname, '..', 'functions');
  const need = (m) => require(require.resolve(m, { paths: [fnDir] }));
  if (t.emulatorHost) process.env.FIREBASE_STORAGE_EMULATOR_HOST = t.emulatorHost;
  const { initializeApp } = need('firebase-admin/app');
  const { getStorage } = need('firebase-admin/storage');
  const thumbs = require(path.join(fnDir, 'lib', 'photoThumbs'));
  initializeApp({ projectId: t.project, storageBucket: t.bucket });
  const bucket = getStorage().bucket();
  const counts = { objects: 0, originals: 0, missing: 0, made: 0, skipped: {} };
  for (const prefix of t.prefixes) {
    const objects = await listAll(bucket, prefix);
    counts.objects += objects.length;
    const { originals, missing } = missingOf(objects.map((o) => o.name), thumbs);
    counts.originals += originals;
    counts.missing += missing.length;
    if (!t.write) continue;
    const byName = new Map(objects.map((o) => [o.name, o]));
    const sharp = need('sharp');
    for (let i = 0; i < missing.length; i += PARALLEL) {
      await Promise.all(missing.slice(i, i + PARALLEL).map(async (name) => {
        try {
          const r = await thumbs.makeThumbnails(bucket, byName.get(name), { sharp });
          counts.made += r.made;
          if (r.skipped) counts.skipped[r.skipped] = (counts.skipped[r.skipped] || 0) + 1;
        } catch (e) {
          counts.skipped.error = (counts.skipped.error || 0) + 1;
          if (counts.skipped.error <= 3) console.error('error code', e && e.code); // codes only: messages name objects
        }
      }));
    }
  }
  // Only the top folder of each prefix: a narrower --prefix can name an account or a family.
  const where = [...new Set(t.prefixes.map((p) => p.split('/')[0] + '/'))].join(' + ');
  console.log(`${t.write ? 'WROTE' : 'DRY RUN (nothing written)'} on ${t.emulatorHost ? `the emulator ${t.emulatorHost}` : t.project}, ${where}`);
  console.log(`objects listed:          ${counts.objects}`);
  console.log(`originals:               ${counts.originals}`);
  console.log(`missing a thumbnail:     ${counts.missing}`);
  if (t.write) {
    console.log(`thumbnails made:         ${counts.made}`);
    for (const [why, n] of Object.entries(counts.skipped)) console.log(`skipped (${why}): ${n}`);
  }
}

if (require.main === module) main().catch((e) => { console.error(e && (e.code || e.message)); process.exit(1); });

module.exports = { decideTarget, missingOf, REAL_BUCKET };
