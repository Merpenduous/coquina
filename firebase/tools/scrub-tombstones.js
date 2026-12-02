#!/usr/bin/env node
// ONE-TIME backfill (privacy, 2026-12-02): clears the content out of every deleted document (isDeleted tombstone) that
// still holds it: every account's recipes, pantry, plan, grocery and cook docs, every family's plan, grocery list,
// pantry and meal wishes, and every group's shared recipes. What a tombstone keeps is in functions/lib/tombstones.js
// (the same shape the apps write from now on). The nightly tombstoneCleanup function does the same scrub from then on;
// this only does it at once, for everything written before the change. Idempotent.
//
// DRY RUN by default: reads only documents with isDeleted == true and prints COUNTS ONLY (never a name, an id, a uid or
// any content). Writes nothing without --apply --confirm <project>. Each cleared field is stamped with the delete's own
// stamp (`_ts.<field>` = `_ts.isDeleted`), so the per-field merge on every phone keeps the delete and no older copy can
// bring the content back; `_m` moves by at most one microsecond (so the purge clock stays at the delete and the family
// stamp trigger leaves the write alone: lib/tombstones.js modifiedForScrub). A tombstone with an edit
// newer than its delete is really alive (the next merge revives it) and is left alone ("alive").
// --purge also hard-deletes tombstones deleted more than 180 days ago: leave it off (the nightly function purges once
// Todd sets config/tombstonePurge {enabled: true}, after the app's OTA with the 90-day re-read is out).
//
//   Dry run, REAL project (Admin SDK + Application Default Credentials, i.e. the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/scrub-tombstones.js --project recipe-14bb2
//   Apply (writes):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/scrub-tombstones.js --project recipe-14bb2 --apply --confirm recipe-14bb2
//   Emulator (no credentials):
//     node tools/scrub-tombstones.js --project demo-coquina --emulator 127.0.0.1:8080 [--apply --confirm demo-coquina]
//
// Same project guard as tools/migrate-brand-field.js: real runs accept ONLY recipe-14bb2, --apply needs --confirm with
// the same id. Runs firebase-admin from functions/node_modules: `npm --prefix functions install`.
'use strict';

const path = require('node:path');
const { decideTarget } = require('./migrate-brand-field');

async function main(argv = process.argv.slice(2), env = process.env) {
  const target = decideTarget(argv, env);
  if (!target.ok) {
    console.error(target.reason);
    process.exitCode = 1;
    return null;
  }
  if (target.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;
  const functionsDir = path.join(__dirname, '..', 'functions');
  const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
  const { initializeApp, applicationDefault } = fromFunctions('firebase-admin/app');
  const { getFirestore } = fromFunctions('firebase-admin/firestore');
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, `scrub-tombstones-${Date.now()}`);
  const db = getFirestore(app);
  const T = require('../functions/lib/tombstones');
  const purge = argv.includes('--purge');
  const counts = await T.cleanTombstones(db, { write: target.apply, purge, bucket: null });
  console.log(`${target.apply ? 'Applied' : 'DRY RUN (nothing written)'} on ${target.project}${purge ? ' with --purge' : ''}`);
  console.log(`  parent docs looked at:     ${counts.parents}`);
  console.log(`  tombstones found:          ${counts.tombstones}`);
  console.log(`  ${target.apply ? 'scrubbed' : 'would scrub'}:${target.apply ? '                 ' : '               '}${counts.scrubbed}`);
  console.log(`  already clean:             ${counts.alreadyClean}`);
  console.log(`  alive (edit after delete): ${counts.alive}`);
  if (purge) console.log(`  ${target.apply ? 'purged' : 'would purge'} (180+ days):${target.apply ? '      ' : ' '}${counts.purged} (photo folders: the nightly function removes them)`);
  if (counts.failed) console.log(`  failed batches:            ${counts.failed} (run again; it is idempotent)`);
  return counts;
}

if (require.main === module) {
  main().catch((e) => {
    // The code only: a message could quote document data.
    console.error(`scrub-tombstones failed: ${e && (e.code || e.name || 'error')}. Run it again (it is idempotent).`);
    process.exit(1);
  });
}

module.exports = { main };
