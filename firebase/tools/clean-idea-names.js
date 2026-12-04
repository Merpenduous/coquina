#!/usr/bin/env node
// ONE-TIME clean-up of the names stored on Ideas board ideas (Todd 2026-12-04: "your recommendations... fix anything
// that needs fixing", after coquina-app#228 / coquina#217). Between 2026-11-30 and 2026-12-04 the app and the website
// posted an idea (and feedback posted as an idea, which is the same ideas/{id} doc) with a label made from the email
// address in its `firstName` field: the first two and last two characters of the part before the @ ("ab...yz", the
// retired IdeaLimits.maskedName), or "Anon" when that part was five characters or fewer. The board no longer SHOWS it
// (core IdeaLimits.shownName), but any signed-in person can read the field straight from the database. This sets that
// one field to "A Coquina cook" (core IDEA_NO_NAME) on every idea whose stored name is email-derived:
//   - the mask: two characters, "...", two characters (counted as code points; the same test as shownName)
//   - exactly "Anon"
//   - anything containing "@"
// A blank or missing name, a real first name and "Coquina team" (the seed) are left alone.
//
// Writes ONLY ideas/{id}.firstName: no other field (createdAt, moderatedAt, votes, status... stay as they are), no
// other collection (votes, ideaPosts and feedback are not read or written), no server timestamps. Each update carries
// a precondition on the doc's update time, so an idea that changed since it was read (a vote) fails alone: run again.
// Idempotent: a second run finds nothing to change.
//
// DRY RUN by default: prints COUNTS and up to three examples per kind with the SHAPE only ("··...··", "Anon",
// "…@…") and a shortened doc id. Never prints a stored name, a title, a uid or an email.
//
//   Dry run, REAL project (Admin SDK + Application Default Credentials, i.e. the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File <path-to-repo>\firebase\tools\with-deployer.ps1 node tools/clean-idea-names.js --project recipe-14bb2
//   Apply (writes; PROD DATA WRITE, Todd's typed OK):
//     powershell -NoProfile -File <path-to-repo>\firebase\tools\with-deployer.ps1 node tools/clean-idea-names.js --project recipe-14bb2 --apply --confirm recipe-14bb2
//   Emulator (no credentials; --emulator [host:port], or FIRESTORE_EMULATOR_HOST set by `firebase emulators:exec`):
//     node tools/clean-idea-names.js --project demo-coquina --emulator 127.0.0.1:8080 [--apply --confirm demo-coquina]
//
// After --apply it reads the ideas again and prints how many email-derived names remain (0 when done).
// Real runs accept ONLY --project recipe-14bb2 (anything else is refused, and so is a real run while
// FIRESTORE_EMULATOR_HOST is set without --emulator). Emulator runs accept recipe-14bb2 or a demo-* id. --apply also
// needs --confirm <the same project id>. Runs firebase-admin from functions/node_modules: `npm --prefix functions install`
// first. Tests: test/cleanIdeaNames.test.js.
'use strict';

const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_EMULATOR = '127.0.0.1:8080';
const COLLECTION = 'ideas';
const FIELD = 'firstName';
/** core IDEA_NO_NAME / NO_NAME (coquina-app packages/core/src/account/personName.ts). */
const NO_NAME = 'A Coquina cook';
/** core ideas.ts EMAIL_DERIVED: the retired maskedName's "ab...yz" (two code points, "...", two code points). */
const EMAIL_DERIVED = /^.{2}\.\.\..{2}$/su;
const EXAMPLES = 3;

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
  if (project === undefined || project === null) return { ok: false, reason: `--project is required (${REAL_PROJECT}).` };
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  if (args.includes('--dry-run') && args.includes('--apply')) return { ok: false, reason: '--dry-run and --apply together: pick one.' };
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

/**
 * Pure: what kind of name an idea stores. 'mask' | 'anon' | 'at' are email-derived (to be replaced); 'clean' is
 * already NO_NAME; 'blank' is missing, not a string or empty (left alone: the board shows NO_NAME for it anyway);
 * 'name' is anything else (a real first name, "Coquina team").
 */
function kindOf(stored) {
  if (typeof stored !== 'string' || stored.trim() === '') return 'blank';
  const n = stored.trim();
  if (n === NO_NAME) return 'clean';
  if (n.includes('@')) return 'at';
  if (n === 'Anon') return 'anon';
  if (EMAIL_DERIVED.test(n)) return 'mask';
  return 'name';
}

const EMAIL_KINDS = Object.freeze(['mask', 'anon', 'at']);
const isEmailDerived = (stored) => EMAIL_KINDS.includes(kindOf(stored));

/** Pure: the shape shown for an example, never the value. */
const SHAPES = Object.freeze({ mask: '"··...··" (two characters, "...", two characters)', anon: '"Anon"', at: '"…@…" (contains @)' });

/** Pure: a doc id cut to its first four characters (ids are random; this only tells examples apart). */
const shortId = (id) => `${String(id).slice(0, 4)}…`;

const emptyCounts = () => ({ scanned: 0, mask: 0, anon: 0, at: 0, clean: 0, blank: 0, name: 0 });

/** Pure: counts and redacted examples for [docs] ([{id, firstName}]). */
function plan(docs) {
  const counts = emptyCounts();
  const examples = { mask: [], anon: [], at: [] };
  const targets = [];
  for (const d of docs) {
    const k = kindOf(d.firstName);
    counts.scanned += 1;
    counts[k] += 1;
    if (EMAIL_KINDS.includes(k)) {
      targets.push(d.id);
      if (examples[k].length < EXAMPLES) examples[k].push(`${COLLECTION}/${shortId(d.id)} ${SHAPES[k]}`);
    }
  }
  return { counts, examples, targets };
}

/** Pure: the report (counts and shapes only). */
function render({ counts, examples, targets }, { apply, where, written = 0, changedSinceRead = 0, remaining = null }) {
  const lines = [
    `${apply ? 'APPLIED' : 'DRY RUN (nothing written)'} on ${where}`,
    `${COLLECTION}: ${counts.scanned} scanned; email-derived ${FIELD}: ${targets.length} ` +
      `(${counts.mask} "xx...yy" masks, ${counts.anon} "Anon", ${counts.at} with @); ` +
      `left alone: ${counts.clean} already "${NO_NAME}", ${counts.name} other names, ${counts.blank} blank or missing`,
  ];
  for (const k of EMAIL_KINDS) for (const e of examples[k]) lines.push(`  e.g. ${e}`);
  if (apply) {
    lines.push(`set ${FIELD} to "${NO_NAME}" on ${written}; ${changedSinceRead} changed since they were read (run again)`);
    if (remaining !== null) lines.push(`after the run: ${remaining} email-derived ${FIELD} remaining`);
  } else {
    lines.push(`would set ${FIELD} to "${NO_NAME}" on ${targets.length} (and nothing else). Add --apply --confirm <project> to write.`);
  }
  return lines.join('\n');
}

async function readNames(db) {
  // Only the one field (and the update time for the precondition): titles, uids and the rest are never read.
  const snap = await db.collection(COLLECTION).select(FIELD).get();
  return snap.docs.map((d) => ({ id: d.id, ref: d.ref, updateTime: d.updateTime, firstName: d.get(FIELD) }));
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
  const app = initializeApp(options, 'clean-idea-names');
  const db = getFirestore(app);

  const docs = await readNames(db);
  const p = plan(docs);
  let written = 0;
  let changedSinceRead = 0;
  let remaining = null;
  if (target.apply) {
    const byId = new Map(docs.map((d) => [d.id, d]));
    for (const id of p.targets) {
      const d = byId.get(id);
      try {
        await d.ref.update({ [FIELD]: NO_NAME }, { lastUpdateTime: d.updateTime });
        written += 1;
      } catch (e) {
        // FAILED_PRECONDITION (9): the idea changed since it was read (a vote); NOT_FOUND (5): it was deleted.
        if (e && (e.code === 9 || e.code === 5)) changedSinceRead += 1;
        else throw e;
      }
    }
    remaining = plan(await readNames(db)).targets.length;
  }
  const where = target.real ? `REAL project ${target.project}` : `emulator ${target.emulatorHost} (${target.project})`;
  console.log(render(p, { apply: target.apply, where, written, changedSinceRead, remaining }));
  await app.delete();
}

if (require.main === module) {
  main().catch((e) => {
    // The code only: a message could quote document data.
    console.error(`clean-idea-names failed: ${e && (e.code || e.name || 'error')}. Run it again (it is idempotent).`);
    process.exit(1);
  });
}

module.exports = { decideTarget, kindOf, isEmailDerived, plan, render, shortId, NO_NAME, EMAIL_DERIVED, REAL_PROJECT };
