// One-off: rebuilds every family box index (families/*/familyBoxIndex) from the box docs, in the v 4 bucket layout
// (functions/lib/boxIndex.js, db review DM-2): buckets by id prefix, so later edits rewrite one bucket. It also gives
// older boxes the fields the Recipes filters need (courses, ease, protein, more tags and ingredient names).
// Dry run by default (reads, prints what it would write per family, writes nothing). Add --write to write. Needs
// application-default credentials for project recipe-14bb2 (gcloud auth application-default login). The first add,
// edit or removal in a box converts its index by itself too, so this only moves that one-time read out of a member's
// request (and rebuilds boxes whose index is older than v 3 from the box, outside any member's request).
//   node tools/backfill-family-index.js                  (dry run, every family)
//   node tools/backfill-family-index.js --family <id>    (dry run, one family)
//   node tools/backfill-family-index.js --write
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const R = require('../functions/familyRecipes');
const BI = require('../functions/lib/boxIndex');
const ENTRY_FIELDS = ['title', 'tags', 'totalMinutes', 'prepMinutes', 'cookMinutes', 'servings', 'photo', 'ingredients', 'courses', 'protein', 'easeRating'];

(async () => {
  const write = process.argv.includes('--write');
  const one = process.argv.includes('--family') ? process.argv[process.argv.indexOf('--family') + 1] : null;
  initializeApp({ projectId: 'recipe-14bb2' });
  const db = getFirestore();
  const fams = one ? [db.collection('families').doc(one)] : await db.collection('families').listDocuments();
  let boxes = 0, entries = 0, docs = 0, maxBytes = 0;
  for (const fam of fams) {
    // Each family in its own transaction, so a member's add at the same moment either lands first or retries after.
    const res = await db.runTransaction(async (tx) => {
      // Only the fields an index entry is made of (entryOf), not whole recipes.
      const box = await tx.get(fam.collection(R.BOX).select('addedBy', 'photoPath', 'addedAt', ...ENTRY_FIELDS.map((k) => `fields.${k}`)));
      const old = await tx.get(fam.collection(R.INDEX));
      const all = [];
      for (const d of box.docs) {
        const f = d.get('fields');
        if (f && typeof f.title === 'string') all.push(R.entryOf(d.id, f, d.get('addedBy') || null, !!d.get('photoPath'), d.get('addedAt')));
      }
      const tree = all.length ? BI.buildTree('', all, Date.now(), R.INDEX_VERSION) : new Map();
      const drop = old.docs.filter((d) => !tree.has(d.id));
      if (write) {
        for (const [id, d] of tree) tx.set(fam.collection(R.INDEX).doc(id), d);
        for (const d of drop) tx.delete(d.ref);
      }
      const biggest = Math.max(0, ...[...tree.values()].map(BI.bucketBytes));
      return { recipes: all.length, sets: tree.size, drops: drop.length, biggest };
    });
    if (res.recipes === 0 && res.drops === 0) continue;
    boxes++; entries += res.recipes; docs += res.sets; maxBytes = Math.max(maxBytes, res.biggest);
    console.log(`${fam.id}: ${res.recipes} recipes -> ${res.sets} index docs (largest ${res.biggest} bytes), ${res.drops} old docs removed`);
  }
  console.log(`${write ? 'Wrote' : 'Would write (dry run; add --write)'} ${boxes} boxes, ${entries} recipes, ${docs} index docs; largest ${maxBytes} bytes.`);
})().catch((e) => { console.error(e); process.exit(1); });
