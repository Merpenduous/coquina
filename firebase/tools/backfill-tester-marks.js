#!/usr/bin/env node
// ONE-TIME backfill (Todd, 2026-12-01: "do your recommendations"): PR #100 marks NEW sandbox (TestFlight) purchases on the
// person's ledger (users/{uid}/entitlements/actions: testBought / testRefunded) so testers get the $5/month AI cap.
// Sandbox purchases credited BEFORE #100 have no marker, so those accounts are not capped. This recomputes the marks
// from the purchase records (purchases/*, environment SANDBOX) and, with --apply, writes them.
//
//   DRY RUN (default, writes nothing), real project via the deployer key:
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\coquina_flutter\firebase\tools\with-deployer.ps1 node tools/backfill-tester-marks.js --project recipe-14bb2
//   APPLY (after reading the dry run):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\coquina_flutter\firebase\tools\with-deployer.ps1 node tools/backfill-tester-marks.js --project recipe-14bb2 --apply --confirm recipe-14bb2
//   Emulator (no credentials; --emulator [host:port], or FIRESTORE_EMULATOR_HOST set by `firebase emulators:exec`):
//     node tools/backfill-tester-marks.js --project demo-coquina --emulator 127.0.0.1:8080 [--apply --confirm demo-coquina]
//
// What it computes, per uid, from credited SANDBOX purchases (environment compared case-insensitively, like
// functions/lib/revenueCat.js): testBought = sum of actions; testRefunded = sum of actions of those that are refunded
// now. A purchase with credited === false (refunded before its purchase event, never credited) counts for nothing.
// PRODUCTION, missing or unknown environments and purchases without a uid are never counted.
// --apply writes ONLY testBought and testRefunded, in one transaction per uid, and only up to max(current, computed):
// a purchase credited after #100 already incremented them, so the field is raised to the full total from the records,
// never incremented by it again. balance, bought, used, refunded and updatedAt are never touched. Re-running changes nothing.
// --apply also needs --confirm <the same project id>.
// Real runs accept ONLY --project recipe-14bb2 (a real run while FIRESTORE_EMULATOR_HOST is set is refused). Emulator runs
// accept recipe-14bb2 or a demo-* id. Output: uids as the first 6 characters + "…", never emails. Exit 1 on any error.
// Runs firebase-admin from functions/node_modules: `npm --prefix functions install` first.
'use strict';

const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_EMULATOR = '127.0.0.1:8080';

/** Pure: where to run and in which mode, or why not. Exported for unit tests. */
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
  const apply = args.includes('--apply');
  const confirm = valueOf('--confirm');
  if (confirm === null) return { ok: false, reason: `--confirm needs a project id (--confirm ${REAL_PROJECT}).` };
  if (apply && confirm !== project) return { ok: false, reason: `--apply needs --confirm ${project}.` };
  const emulatorFlag = args.includes('--emulator');
  const emulatorHost = emulatorFlag ? (valueOf('--emulator') || env.FIRESTORE_EMULATOR_HOST || DEFAULT_EMULATOR) : null;
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  if (emulatorHost) {
    if (project !== REAL_PROJECT && !project.startsWith('demo-')) {
      return { ok: false, reason: `Refusing project "${project}": emulator runs take ${REAL_PROJECT} or a demo-* id.` };
    }
    return { ok: true, project, emulatorHost, real: false, apply };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only ${REAL_PROJECT} is allowed (add --emulator for the emulator).` };
  }
  if (env.FIRESTORE_EMULATOR_HOST) {
    return { ok: false, reason: 'FIRESTORE_EMULATOR_HOST is set: pass --emulator to use the emulator, or unset it for the real project.' };
  }
  return { ok: true, project, emulatorHost: null, real: true, apply };
}

/** Same rule as functions/lib/ledger.js isTestEnvironment (kept inline so the pure part needs no dependencies). */
const isSandbox = (environment) => String(environment || '').trim().toUpperCase() === 'SANDBOX';

/**
 * Pure: purchases = [{id, data}] -> Map uid -> {testBought, testRefunded, purchases}, the totals the ledger should hold.
 * Mirrors revenueCat.js: a credit adds testBought; a refund of a credited purchase adds testRefunded (testBought stays).
 */
function computeTotals(purchases) {
  const out = new Map();
  let skipped = 0;
  for (const p of purchases) {
    const d = p.data || {};
    if (!isSandbox(d.environment)) { skipped += 1; continue; }
    const uid = typeof d.uid === 'string' ? d.uid : '';
    const actions = Math.max(0, Number(d.actions) || 0);
    if (!uid || !actions || d.credited === false) { skipped += 1; continue; }
    const t = out.get(uid) || { testBought: 0, testRefunded: 0, purchases: 0 };
    t.testBought += actions;
    if (d.refunded === true) t.testRefunded += actions;
    t.purchases += 1;
    out.set(uid, t);
  }
  return { totals: out, skipped };
}

/** Pure: the values to write: max(current, computed) per field, and whether anything changes. */
function planFor(current, computed) {
  const cur = current || {};
  const n = (k) => Math.max(0, Number(cur[k]) || 0);
  const testBought = Math.max(n('testBought'), computed.testBought);
  const testRefunded = Math.max(n('testRefunded'), computed.testRefunded);
  return { testBought, testRefunded, changes: testBought !== n('testBought') || testRefunded !== n('testRefunded') };
}

const shortUid = (uid) => `${String(uid).slice(0, 6)}…`;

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
  const { getFirestore, FieldValue } = fromFunctions('firebase-admin/firestore');
  const { PATHS } = require(path.join(functionsDir, 'config.js'));
  const { isTesterOnly } = require(path.join(functionsDir, 'lib', 'ledger.js'));
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, 'backfill-tester-marks');
  const db = getFirestore(app);

  const snap = await db.collection(PATHS.purchases).get();
  const { totals, skipped } = computeTotals(snap.docs.map((d) => ({ id: d.id, data: d.data() })));
  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  console.log(`${target.apply ? 'APPLY' : 'DRY RUN (writes nothing)'} on ${where}`);

  const rows = [];
  let noLedger = 0;
  for (const [uid, t] of [...totals.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
    const ref = db.doc(PATHS.actions(uid));
    const cur = await ref.get();
    if (!cur.exists) { noLedger += 1; continue; } // a purchase with no ledger doc is odd: left for a person to look at
    const plan = planFor(cur.data(), t);
    const after = { ...cur.data(), testBought: plan.testBought, testRefunded: plan.testRefunded };
    rows.push({ uid, cur: cur.data(), plan, wasTester: isTesterOnly(cur.data()), willBeTester: isTesterOnly(after) });
  }

  console.log('uid      testBought (now -> new)  testRefunded (now -> new)  tester-only (now -> new)');
  for (const r of rows) {
    const n = (k) => Math.max(0, Number(r.cur[k]) || 0);
    console.log(`${shortUid(r.uid).padEnd(8)} ${String(n('testBought')).padStart(6)} -> ${String(r.plan.testBought).padEnd(6)} `
      + `${String(n('testRefunded')).padStart(8)} -> ${String(r.plan.testRefunded).padEnd(6)} `
      + `${String(r.wasTester).padEnd(5)} -> ${r.willBeTester}${r.plan.changes ? '' : '   (no change)'}`);
  }

  const todo = rows.filter((r) => r.plan.changes);
  let written = 0;
  if (target.apply) {
    for (const r of todo) {
      const ref = db.doc(PATHS.actions(r.uid));
      const did = await db.runTransaction(async (tx) => {
        const s = await tx.get(ref);
        if (!s.exists) return false;
        const p = planFor(s.data(), totals.get(r.uid));
        if (!p.changes) return false;
        // ONLY these two fields; increment by the gap so the stored value becomes max(current, computed).
        const cur = (k) => Math.max(0, Number(s.get(k)) || 0);
        const change = {};
        if (p.testBought !== cur('testBought')) change.testBought = FieldValue.increment(p.testBought - cur('testBought'));
        if (p.testRefunded !== cur('testRefunded')) change.testRefunded = FieldValue.increment(p.testRefunded - cur('testRefunded'));
        tx.set(ref, change, { merge: true });
        return true;
      });
      if (did) written += 1;
    }
  }
  const becoming = todo.filter((r) => !r.wasTester && r.willBeTester).length;
  console.log(`Summary: ${snap.size} purchase(s) read, ${skipped} not counted (non-sandbox, no uid, or never credited); `
    + `${totals.size} sandbox account(s), ${noLedger} without a ledger doc; ${todo.length} need a change, ${becoming} would become tester-only; `
    + `${target.apply ? `${written} ledger(s) written` : 'nothing written (dry run; add --apply --confirm to write)'}.`);
}

if (require.main === module) {
  main().catch((e) => {
    console.error(`backfill-tester-marks failed: ${e && e.message}`);
    process.exit(1);
  });
}

module.exports = { decideTarget, computeTotals, planFor, shortUid, REAL_PROJECT };
