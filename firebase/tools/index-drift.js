#!/usr/bin/env node
// Read-only: compares the LIVE Firestore indexes with firebase/firestore.indexes.json (review finding RO-2).
// It never calls Google itself: give it the output of `firebase firestore:indexes` (plain or --json), saved to a file.
//
//   npx firebase-tools@14 firestore:indexes --project recipe-14bb2 --json > live-indexes.json
//   node firebase/tools/index-drift.js live-indexes.json firebase/firestore.indexes.json           # report
//   node firebase/tools/index-drift.js live-indexes.json firebase/firestore.indexes.json --guard   # deploy gate
//
// What `firebase deploy --only firestore:indexes --non-interactive` (WITHOUT --force, as deploy.yml runs it) does
// with each kind of difference (firebase-tools 14, lib/firestore/api.js):
//   only in the file        created (a field override listed with "indexes": [] is an exemption: it switches that
//                           field's automatic single-field indexes off, which is what the file asks for)
//   in both, different      the live field override is REPLACED by the file's, so a live-only entry on that field
//                           would be removed. --guard refuses the deploy in that case.
//   only live               KEPT. Without --force the CLI only logs "there are N indexes defined in your project
//                           that are not present in your firestore indexes file". Add them to the file (or delete
//                           them by hand in the console) so the two agree.
// Exit codes: report mode 0 = same, 1 = differences; --guard 0 = safe to deploy, 1 = a deploy would remove a live
// entry; 2 = the input could not be read.
'use strict';

const fs = require('node:fs');

/** The index spec inside either output shape: {indexes, fieldOverrides} or the --json wrapper {status, result}. */
function specOf(raw) {
  const d = raw && typeof raw === 'object' && raw.result && typeof raw.result === 'object' ? raw.result : raw;
  if (!d || typeof d !== 'object' || (!Array.isArray(d.indexes) && !Array.isArray(d.fieldOverrides))) {
    throw new Error('not a Firestore index spec (expected {indexes, fieldOverrides})');
  }
  return { indexes: Array.isArray(d.indexes) ? d.indexes : [], fieldOverrides: Array.isArray(d.fieldOverrides) ? d.fieldOverrides : [] };
}

/** Parses text that may have log lines around the JSON (the plain CLI output), taking the outermost {...}. */
function parseLoose(text) {
  const s = String(text || '');
  try {
    return JSON.parse(s);
  } catch (err) {
    const a = s.indexOf('{');
    const b = s.lastIndexOf('}');
    if (a < 0 || b <= a) throw new Error('no JSON found', { cause: err });
    return JSON.parse(s.slice(a, b + 1));
  }
}

const fieldKey = (f) => `${f.fieldPath}:${f.order || (f.arrayConfig ? `array-${f.arrayConfig}` : (f.vectorConfig ? 'vector' : '?'))}`;

/** A composite index as one comparable string (a trailing __name__ the API adds is dropped). */
function indexKey(ix) {
  const fields = (ix.fields || []).slice();
  while (fields.length > 1 && fields[fields.length - 1].fieldPath === '__name__') fields.pop();
  return `${ix.collectionGroup}|${ix.queryScope || 'COLLECTION'}|${fields.map(fieldKey).join(',')}`;
}

/** One single-field index entry of an override, e.g. "ASCENDING@COLLECTION_GROUP". */
const entryKey = (e) => `${e.order || (e.arrayConfig ? `array-${e.arrayConfig}` : '?')}@${e.queryScope || 'COLLECTION'}`;

const overrideKey = (o) => `${o.collectionGroup}.${o.fieldPath}`;

/** Pure: the differences between [live] and [file] (both index specs). */
function diffIndexes(live, file) {
  const L = specOf(live);
  const F = specOf(file);
  const liveIx = new Set(L.indexes.map(indexKey));
  const fileIx = new Set(F.indexes.map(indexKey));
  const liveOv = new Map(L.fieldOverrides.map((o) => [overrideKey(o), o]));
  const fileOv = new Map(F.fieldOverrides.map((o) => [overrideKey(o), o]));
  const entries = (o) => new Set((o.indexes || []).map(entryKey));
  const out = {
    indexesOnlyLive: [...liveIx].filter((k) => !fileIx.has(k)).sort(),
    indexesOnlyFile: [...fileIx].filter((k) => !liveIx.has(k)).sort(),
    overridesOnlyLive: [...liveOv.keys()].filter((k) => !fileOv.has(k)).sort(),
    overridesOnlyFile: [...fileOv.keys()].filter((k) => !liveOv.has(k)).sort(),
    overridesDiffer: [],
  };
  for (const [k, f] of fileOv) {
    const l = liveOv.get(k);
    if (!l) continue;
    const le = entries(l);
    const fe = entries(f);
    const removed = [...le].filter((e) => !fe.has(e)).sort();
    const added = [...fe].filter((e) => !le.has(e)).sort();
    const ttl = Boolean(l.ttl) !== Boolean(f.ttl);
    if (removed.length || added.length || ttl) out.overridesDiffer.push({ override: k, removed, added, ttlDiffers: ttl });
  }
  out.overridesDiffer.sort((a, b) => a.override.localeCompare(b.override));
  out.same = !out.indexesOnlyLive.length && !out.indexesOnlyFile.length && !out.overridesOnlyLive.length
    && !out.overridesOnlyFile.length && !out.overridesDiffer.length;
  // What a deploy WITHOUT --force would take away from the live project: entries of a field override that exists
  // live and in the file, where the file lacks them (the override is replaced as a whole).
  out.wouldRemove = out.overridesDiffer.filter((d) => d.removed.length).map((d) => ({ override: d.override, removed: d.removed }));
  return out;
}

function report(d) {
  const lines = [];
  const list = (title, xs, note) => {
    if (!xs.length) return;
    lines.push(`${title} (${xs.length})${note ? `: ${note}` : ''}`);
    for (const x of xs) lines.push(`  - ${typeof x === 'string' ? x : JSON.stringify(x)}`);
  };
  if (d.same) return 'Live Firestore indexes match firestore.indexes.json.';
  list('Composite indexes only LIVE', d.indexesOnlyLive, 'kept by CI (no --force); add to the file or delete by hand');
  list('Composite indexes only in the FILE', d.indexesOnlyFile, 'CI creates them on the next firebase/ deploy');
  list('Field overrides only LIVE', d.overridesOnlyLive, 'kept by CI (no --force); add to the file or delete by hand');
  list('Field overrides only in the FILE', d.overridesOnlyFile, 'CI applies them on the next firebase/ deploy ("indexes": [] = exemption)');
  list('Field overrides that DIFFER', d.overridesDiffer, 'CI replaces the live override with the file\'s');
  return lines.join('\n');
}

function main(argv) {
  const args = argv.filter((a) => !a.startsWith('--'));
  const guard = argv.includes('--guard');
  if (args.length !== 2) {
    console.error('usage: node index-drift.js <live-indexes.json> <firestore.indexes.json> [--guard]');
    return 2;
  }
  let d;
  try {
    d = diffIndexes(parseLoose(fs.readFileSync(args[0], 'utf8')), parseLoose(fs.readFileSync(args[1], 'utf8')));
  } catch (e) {
    console.error(`index-drift: ${e.message}`);
    return 2;
  }
  console.log(report(d));
  if (guard) {
    if (d.wouldRemove.length) {
      console.log(`::error::Deploying firestore.indexes.json would REMOVE live index entries: ${JSON.stringify(d.wouldRemove)}. `
        + 'Add them to the file (or remove them by hand on purpose) first.');
      return 1;
    }
    if (d.indexesOnlyLive.length || d.overridesOnlyLive.length) {
      console.log('::warning::Live-only indexes or field overrides exist; the deploy keeps them (no --force). See the list above.');
    }
    return 0;
  }
  return d.same ? 0 : 1;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { specOf, parseLoose, indexKey, entryKey, diffIndexes, report, main };
