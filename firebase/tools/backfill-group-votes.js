// One-off (db review CP-3): builds every group's vote copy (groups/{g}/recipeVotes, functions/groupVotes.js) from the
// ratings, so members read a group's votes with one listener from the start instead of waiting for the next vote in
// that group (the trigger builds a group's copy by itself on its first vote after the deploy).
// Dry run by default (reads, prints per group, writes nothing). Add --write to write. Needs application-default
// credentials for project recipe-14bb2 (gcloud auth application-default login).
//   node tools/backfill-group-votes.js                 (dry run, every group)
//   node tools/backfill-group-votes.js --group <id>    (dry run, one group)
//   node tools/backfill-group-votes.js --write
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const V = require('../functions/groupVotes');

(async () => {
  const write = process.argv.includes('--write');
  const one = process.argv.includes('--group') ? process.argv[process.argv.indexOf('--group') + 1] : null;
  initializeApp({ projectId: 'recipe-14bb2' });
  const db = getFirestore();
  const groups = one ? [db.collection('groups').doc(one)] : await db.collection('groups').listDocuments();
  let built = 0, recipes = 0, votes = 0;
  for (const g of groups) {
    const r = await V.rebuildGroup(db, FieldValue, g.id, { write });
    if (r.recipes === 0) continue;
    built++; recipes += r.recipes; votes += r.votes;
    console.log(`${g.id}: ${r.recipes} shared recipes, ${r.votes} votes`);
  }
  console.log(`${write ? 'Built' : 'Would build (dry run; add --write)'} ${built} groups, ${recipes} recipes, ${votes} votes.`);
})().catch((e) => { console.error(e); process.exit(1); });
