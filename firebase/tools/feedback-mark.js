// Marks in-app feedback (Firestore feedback/*) as shipped and archives it (Todd, 2026-11-26: "When a feedback is
// shipped, mark it as such and archive it."). Writes ONLY these fields with merge, never deletes anything:
//   status: "shipped", shippedIn: "<app version>", shippedAt: <server timestamp>, archived: true
// and, for a doc that needs no change in the app, status "closed" with closedReason instead of shippedIn.
//
//   powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 ^
//     node tools/feedback-mark.js --project recipe-14bb2 --shipped 1.0.2 <id> <id> ...
//   ... --closed "no action: jailbroken phones fail App Check by design" <id>
//   --note "<text>" adds a note field. Add --dry-run to print what would change without writing. Emulator: --emulator [host:port] with a demo-* project.
// Uses the same project guard as feedback-digest.js (real runs: recipe-14bb2 only). A doc id that does not exist is
// reported and skipped (never created).
const path = require('node:path');
const { decideTarget } = require('./feedback-digest');

/** Pure: what to write, or why not. Exported for unit tests. */
function parseMark(argv) {
  const args = argv.slice();
  const drop = (name, takesValue) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = takesValue ? args[i + 1] : true;
    args.splice(i, takesValue ? 2 : 1);
    return v;
  };
  drop('--project', true);
  drop('--out', true);
  const emu = args.indexOf('--emulator');
  if (emu >= 0) args.splice(emu, args[emu + 1] && !args[emu + 1].startsWith('--') ? 2 : 1);
  const dryRun = drop('--dry-run', false) === true;
  const shipped = drop('--shipped', true);
  const closed = drop('--closed', true);
  const note = drop('--note', true);
  if ((shipped === undefined) === (closed === undefined)) return { ok: false, reason: 'Give exactly one of --shipped <version> or --closed "<reason>".' };
  if (shipped !== undefined && !/^\d+\.\d+\.\d+( \+ [A-Za-z0-9 .-]{1,40})?$/.test(String(shipped || ''))) return { ok: false, reason: '--shipped needs a version like 1.0.16 (optionally "1.0.20 + website").' };
  if (note !== undefined && !String(note || '').trim()) return { ok: false, reason: '--note needs text.' };
  if (closed !== undefined && !String(closed || '').trim()) return { ok: false, reason: '--closed needs a reason.' };
  const ids = args.filter((a) => !a.startsWith('--'));
  if (!ids.length) return { ok: false, reason: 'No feedback doc ids given.' };
  if (ids.some((id) => !/^[A-Za-z0-9_-]{1,64}$/.test(id))) return { ok: false, reason: 'A doc id has unexpected characters.' };
  const fields = shipped !== undefined
    ? { status: 'shipped', shippedIn: String(shipped), archived: true }
    : { status: 'closed', closedReason: String(closed).trim(), archived: true };
  if (note !== undefined) fields.note = String(note).trim();
  return { ok: true, ids, fields, stampField: shipped !== undefined ? 'shippedAt' : 'closedAt', dryRun };
}

async function main() {
  const argv = process.argv.slice(2);
  const target = decideTarget(argv, process.env);
  if (!target.ok) { console.error(target.reason); process.exit(1); }
  const mark = parseMark(argv);
  if (!mark.ok) { console.error(mark.reason); process.exit(1); }
  if (target.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;
  const functionsDir = path.join(__dirname, '..', 'functions');
  const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
  const { initializeApp, applicationDefault } = fromFunctions('firebase-admin/app');
  const { getFirestore, FieldValue } = fromFunctions('firebase-admin/firestore');
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const db = getFirestore(initializeApp(options, 'feedback-mark'));
  let done = 0;
  for (const id of mark.ids) {
    const ref = db.collection('feedback').doc(id);
    const snap = await ref.get();
    if (!snap.exists) { console.log(`skip ${id}: no such feedback doc`); continue; }
    if (mark.dryRun) { console.log(`would mark ${id}: ${JSON.stringify(mark.fields)}`); continue; }
    await ref.set({ ...mark.fields, [mark.stampField]: FieldValue.serverTimestamp() }, { merge: true });
    done++;
    console.log(`marked ${id}: ${mark.fields.status}${mark.fields.shippedIn ? ` in ${mark.fields.shippedIn}` : ''}`);
  }
  const where = target.real ? `REAL project ${target.project}` : `emulator (${target.project})`;
  console.log(`${mark.dryRun ? 'Dry run, nothing written' : `Marked ${done} doc(s)`} in ${where}.`);
}

if (require.main === module) {
  main().catch((e) => { console.error(`feedback-mark failed: ${e && e.message}`); process.exit(1); });
}

module.exports = { parseMark };
