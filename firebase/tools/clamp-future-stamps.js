#!/usr/bin/env node
// ONE-TIME pass (SY-2, Todd 2026-12-02: "build all your recommendations"): per-field sync stamps (`_ts`) more than a
// day in the future, on EVERY synced document (users/{uid}/recipes|pantry|plan|grocery, families/{fid}/plan|grocery|
// pantry), set back to now with `_m` stamped so phones re-read them. The nightly clampFutureStamps function only looks
// at documents written since its last run; this catches the ones written before. Same code: functions/lib/tsClamp.js.
//
//   DRY RUN (default, writes nothing), real project via the deployer key:
//     powershell -NoProfile -File <repo>\firebase\tools\with-deployer.ps1 node tools/clamp-future-stamps.js --project recipe-14bb2
//   APPLY (after reading the dry run):
//     powershell -NoProfile -File <repo>\firebase\tools\with-deployer.ps1 node tools/clamp-future-stamps.js --project recipe-14bb2 --apply --confirm recipe-14bb2
//   Emulator (no credentials):
//     node tools/clamp-future-stamps.js --project demo-coquina --emulator 127.0.0.1:8080 [--apply --confirm demo-coquina]
//
// Cost: one read per synced document (it reads them all), plus one write per document it changes. Output: counts and
// up to 20 document paths with the field names (never field values). Exit 1 on any error.
// Runs firebase-admin from functions/node_modules: `npm --prefix functions install` first.
'use strict';

const path = require('node:path');
const { decideTarget } = require('./backfill-tester-marks');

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
  const { getFirestore, Timestamp, FieldPath, FieldValue } = fromFunctions('firebase-admin/firestore');
  const { TS_CLAMP } = require(path.join(functionsDir, 'config.js'));
  const { clampFutureStamps } = require(path.join(functionsDir, 'lib', 'tsClamp.js'));
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, 'clamp-future-stamps');
  const db = getFirestore(app);

  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  console.log(`${target.apply ? 'APPLY' : 'DRY RUN (writes nothing)'} on ${where}`);
  const res = await clampFutureStamps(db, { Timestamp, FieldPath, FieldValue }, {
    aheadMs: TS_CLAMP.aheadMs, sinceMs: null, apply: target.apply, maxDocs: Number.MAX_SAFE_INTEGER,
  });
  for (const e of res.examples) console.log(`  ${e}`);
  console.log(`Summary: ${res.scanned} document(s) read; ${res.future} with ${res.stamps} future stamp(s); `
    + `${target.apply ? `${res.clamped} clamped, ${res.skipped} skipped (changed meanwhile: run again)` : 'nothing written (dry run; add --apply --confirm to write)'}.`);
  if (res.errors.length) {
    console.error(`Errors: ${res.errors.join('; ')}`);
    process.exit(1);
  }
}

if (require.main === module) {
  main().catch((e) => {
    console.error(`clamp-future-stamps failed: ${e && e.message}`);
    process.exit(1);
  });
}
