#!/usr/bin/env node
// ONE-TIME move of brands and package sizes out of pantry notes into their own fields, for every account (Todd
// 2026-12-01: "once you build the database, can you just migrate everything over to the new setup for everyone?").
// Before coquina-app#150 the phone's scanner folded both into the note ("8 oz pack · Lawry's"); now a pantry doc has
// optional `brand` and `quantity` ("8 oz") fields and `note` is the person's own words. The rule is the phone's own
// (coquina-app packages/core/src/pantry/brand.ts detailsFromNote, ported in tools/lib/pantry-note-split.js with a
// parity test); the phone runs the same move once on its local copy, and both skip a doc that already has a brand or a
// size, so running both is harmless. Ambiguous notes ("Opened", "use by Thu") are left exactly as they are.
//
// DRY RUN by default: reads users/*/pantry/* and the grocery lists (users/*/grocery, families/*/grocery) and prints
// COUNTS ONLY per collection (docs scanned / would change / left alone as ambiguous / already moved / no note). Never
// prints names, notes, brands, uids or emails.
//
//   Dry run, REAL project (Admin SDK + Application Default Credentials, i.e. the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/migrate-brand-field.js --project recipe-14bb2
//   Apply (writes):
//     powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 node tools/migrate-brand-field.js --project recipe-14bb2 --apply --confirm recipe-14bb2
//   Emulator (no credentials; --emulator [host:port], or FIRESTORE_EMULATOR_HOST set by `firebase emulators:exec`):
//     node tools/migrate-brand-field.js --project demo-coquina --emulator 127.0.0.1:8080 [--apply --confirm demo-coquina]
//
// What --apply writes, per changed pantry doc, exactly as a phone edit of those fields does (coquina-app
// syncOutboxWriter / FieldMerge / firestoreRemote.push): `brand` and / or `quantity` (only when found), `note` (the
// rest, or null when nothing is left), each with its own `_ts.<field>` stamp = max(now, its old stamp + 1), and `_m` =
// the server time (delta sync), in batches of 200 with a precondition on each doc's update time (a doc edited since it
// was read fails its batch: run again; it is idempotent). No other field is touched. Grocery docs never held a brand or
// a size in a note (they have amount / unit, and no note field before #150), so they are only counted.
//
// Real runs accept ONLY --project recipe-14bb2 (anything else is refused, and so is a real run while
// FIRESTORE_EMULATOR_HOST is set without --emulator). Emulator runs accept recipe-14bb2 or a demo-* id. --apply also
// needs --confirm <the same project id>. Runs firebase-admin from functions/node_modules: `npm --prefix functions install`
// first.
'use strict';

const path = require('node:path');
const { detailsFromNote, knownBrandSet } = require('./lib/pantry-note-split');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_EMULATOR = '127.0.0.1:8080';
const BATCH = 200;
const TS = '_ts';
const MODIFIED = '_m';
const DELETED = 'isDeleted';

/** Pure: where to run and whether to write, or why not. Exported for unit tests. */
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
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  const apply = args.includes('--apply');
  const confirm = valueOf('--confirm');
  if (apply && confirm !== project) return { ok: false, reason: `--apply needs --confirm ${project} (the same project id).` };
  if (!apply && args.includes('--confirm')) return { ok: false, reason: '--confirm only goes with --apply.' };
  const emulatorFlag = args.includes('--emulator');
  const emulatorHost = emulatorFlag ? (valueOf('--emulator') || env.FIRESTORE_EMULATOR_HOST || DEFAULT_EMULATOR) : null;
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

const text = (v) => (typeof v === 'string' && v.replace(/\s+/g, ' ').trim() !== '' ? v : null);

/**
 * Pure: one pantry doc's write, or why it is left alone. data: the doc as stored; known: knownBrandSet for its account;
 * now: epoch millis. Returns { kind: 'change', write } (field values plus a `_ts` map of their stamps; the caller adds
 * `_m`), or { kind: 'deleted' | 'already' | 'noNote' | 'ambiguous' }.
 */
function planPantryDoc(data, known, now) {
  if (!data || data[DELETED] === true) return { kind: 'deleted' };
  if (text(data.brand) !== null || text(data.quantity) !== null) return { kind: 'already' };
  const note = typeof data.note === 'string' ? data.note : null;
  if (note === null || note.trim() === '') return { kind: 'noNote' };
  const d = detailsFromNote(note, known);
  if (d === null) return { kind: 'ambiguous' };
  const fields = {};
  if (d.brand !== null) fields.brand = d.brand;
  if (d.quantity !== null) fields.quantity = d.quantity;
  if (d.note !== note) fields.note = d.note;
  const oldTs = data[TS] && typeof data[TS] === 'object' ? data[TS] : {};
  const ts = {};
  for (const k of Object.keys(fields)) ts[k] = Math.max(now, Number(oldTs[k] ?? 0) + 1);
  return { kind: 'change', write: { ...fields, [TS]: ts } };
}

/** Pure: the plans for one account's pantry docs ([{id, data}]); the account's own brands count as known. */
function planAccount(docs, now) {
  const known = knownBrandSet(docs.map((d) => (d.data && d.data[DELETED] !== true ? text(d.data.brand) : null)));
  return docs.map((d) => ({ id: d.id, ...planPantryDoc(d.data, known, now) }));
}

const emptyCounts = () => ({ scanned: 0, change: 0, ambiguous: 0, already: 0, noNote: 0, deleted: 0 });

function addCount(counts, kind) {
  counts.scanned += 1;
  counts[kind] += 1;
}

/** Pure: the summary lines (counts only). */
function renderCounts(pantry, grocery, { apply, where }) {
  const verb = apply ? 'changed' : 'would change';
  return [
    `${apply ? 'APPLIED' : 'DRY RUN (nothing written)'} on ${where}`,
    `pantry (users/*/pantry): ${pantry.scanned} scanned, ${pantry.change} ${verb}, ${pantry.ambiguous} left alone as ambiguous, ` +
      `${pantry.already} already moved, ${pantry.noNote} with no note, ${pantry.deleted} deleted (skipped)`,
    `grocery (users/*/grocery, families/*/grocery): ${grocery.scanned} scanned, 0 ${verb} (grocery items never held a brand or size in a note)`,
  ].join('\n');
}

/** For an update(): the write's fields plus `_ts.<field>` paths, so other stamps stay. */
function updateData(write, serverTime) {
  const out = {};
  for (const [k, v] of Object.entries(write)) if (k !== TS) out[k] = v;
  for (const [k, v] of Object.entries(write[TS])) out[`${TS}.${k}`] = v;
  out[MODIFIED] = serverTime;
  return out;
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
  const { getFirestore, FieldValue } = fromFunctions('firebase-admin/firestore');
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, 'migrate-brand-field');
  const db = getFirestore(app);

  // Pantry: users/{uid}/pantry/{id} only (a collection group, kept to that shape).
  const byAccount = new Map();
  for (const d of (await db.collectionGroup('pantry').get()).docs) {
    const parent = d.ref.parent.parent;
    if (!parent || parent.parent.id !== 'users' || d.ref.parent.id !== 'pantry') continue;
    if (!byAccount.has(parent.id)) byAccount.set(parent.id, []);
    byAccount.get(parent.id).push({ id: d.id, ref: d.ref, data: d.data(), updateTime: d.updateTime });
  }
  const pantry = emptyCounts();
  const writes = [];
  const now = Date.now();
  for (const docs of byAccount.values()) {
    const plans = planAccount(docs, now);
    plans.forEach((p, i) => {
      addCount(pantry, p.kind);
      if (p.kind === 'change') writes.push({ doc: docs[i], write: p.write });
    });
  }

  // Grocery: personal and family lists, counted only.
  const grocery = emptyCounts();
  for (const d of (await db.collectionGroup('grocery').get()).docs) {
    const top = d.ref.parent.parent?.parent?.id;
    if (top === 'users' || top === 'families') addCount(grocery, 'noNote');
  }

  if (target.apply) {
    for (let i = 0; i < writes.length; i += BATCH) {
      const batch = db.batch();
      for (const { doc, write } of writes.slice(i, i + BATCH)) {
        batch.update(doc.ref, updateData(write, FieldValue.serverTimestamp()), { lastUpdateTime: doc.updateTime });
      }
      await batch.commit();
    }
  }
  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  console.log(renderCounts(pantry, grocery, { apply: target.apply, where }));
  await app.delete();
}

if (require.main === module) {
  main().catch((e) => {
    // The code only: a message could quote document data.
    console.error(`migrate-brand-field failed: ${e && (e.code || e.name || 'error')}. Nothing more was written; run it again (it is idempotent).`);
    process.exit(1);
  });
}

module.exports = { decideTarget, planPantryDoc, planAccount, renderCounts, updateData, REAL_PROJECT, BATCH };
