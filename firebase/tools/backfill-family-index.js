// One-off: rebuilds every family box index (families/*/familyBoxIndex) from the box docs so existing boxes get the
// fields the Recipes filters need (courses, ease, protein, more tags and ingredient names; index v3).
// Dry run by default (reads, prints counts, writes nothing). Add --write to write. Needs application-default credentials
// for project recipe-14bb2 (gcloud auth application-default login). The same rebuild also happens by itself the next time
// anyone adds, edits or removes a recipe in a box, so this only speeds up boxes nobody touches.
//   node tools/backfill-family-index.js            (dry run)
//   node tools/backfill-family-index.js --write
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const R = require('../functions/familyRecipes');

(async () => {
  const write = process.argv.includes('--write');
  initializeApp({ projectId: 'recipe-14bb2' });
  const db = getFirestore();
  const fams = await db.collection('families').listDocuments();
  let boxes = 0, entries = 0;
  for (const fam of fams) {
    const box = await fam.collection(R.BOX).get();
    if (box.empty) continue;
    const all = [];
    for (const d of box.docs) {
      const f = d.get('fields');
      if (f && typeof f.title === 'string') all.push(R.entryOf(d.id, f, d.get('addedBy') || null, !!d.get('photoPath'), d.get('addedAt')));
    }
    boxes++; entries += all.length;
    console.log(`${fam.id}: ${all.length} recipes`);
    if (!write) continue;
    const old = await fam.collection(R.INDEX).get();
    const parts = R.chunk(all);
    const batch = db.batch();
    parts.forEach((es, part) => batch.set(fam.collection(R.INDEX).doc(String(part)), { part, entries: es, at: Date.now(), v: R.INDEX_VERSION }));
    for (const d of old.docs) if (Number(d.id) >= parts.length) batch.delete(d.ref);
    await batch.commit();
  }
  console.log(`${write ? 'Wrote' : 'Would write'} ${boxes} boxes, ${entries} recipes.`);
})().catch((e) => { console.error(e); process.exit(1); });
