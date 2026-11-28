// Seeds the public Ideas board with ideas drawn ONLY from Todd's own past feedback (Todd, 2026-11-27: the board
// "looked blank"). Each is posted as "Coquina team", already approved (moderation: 'approved', hidden: false), so
// the moderation trigger leaves it alone and it shows as soon as the moderation rules are live.
//
// PROD DATA WRITE: run only with Todd's typed OK. Dry run by default (prints what it would write); --write writes.
// Refuses to add an idea whose title is already on the board, so running it twice adds nothing.
//
//   powershell -NoProfile -File tools\with-deployer.ps1 node tools\seed-ideas.js --project recipe-14bb2 [--write]
'use strict';

const path = require('node:path');
const M = path.join(__dirname, '..', 'functions');
const { initializeApp } = require(require.resolve('firebase-admin/app', { paths: [M] }));
const { getFirestore, FieldValue } = require(require.resolve('firebase-admin/firestore', { paths: [M] }));

const IDEAS = [
  { title: 'Send the whole grocery list to a Kroger cart',
    detail: "A best guess for each item, take out what you don't want, and search the rest one by one.", status: 'considering' },
  { title: 'Filter recipes by lifestyle', detail: 'Gluten free, sugar free and more.', status: 'shipped' },
  { title: 'Fill my week with a mix', detail: 'Balance favorites and new recipes when filling the plan.', status: 'shipped' },
  { title: 'Adapt a recipe to my preferences', detail: 'Swap ingredients for a diet or for what you have, saved as a copy.',
    status: 'shipped' },
  { title: 'Print a cookbook of my recipes', detail: 'A PDF cookbook made from your recipe box.', status: 'considering' },
  { title: 'Clean up recipes in the background', detail: 'Keep working while you leave the screen.', status: 'shipped' },
];

async function main() {
  const args = process.argv.slice(2);
  const at = args.indexOf('--project');
  const project = at >= 0 ? args[at + 1] : '';
  if (project !== 'recipe-14bb2') throw new Error('Pass --project recipe-14bb2');
  const write = args.includes('--write');
  initializeApp({ projectId: project });
  const db = getFirestore();
  const existing = new Set((await db.collection('ideas').get()).docs.map((d) => String(d.get('title') || '').toLowerCase()));
  for (const it of IDEAS) {
    if (existing.has(it.title.toLowerCase())) {
      console.log('skip (already there):', it.title);
      continue;
    }
    const doc = { title: it.title, detail: it.detail, uid: 'coquina-team', firstName: 'Coquina team',
      createdAt: FieldValue.serverTimestamp(), votes: 0, up: 0, down: 0, score: 0, status: it.status, hidden: false,
      moderation: 'approved', moderationReason: 'seed', moderatedAt: FieldValue.serverTimestamp() };
    if (write) {
      const ref = await db.collection('ideas').add(doc);
      console.log('added', ref.id, it.title);
    } else {
      console.log('would add:', it.title, `(${it.status})`);
    }
  }
  if (!write) console.log('Dry run: nothing written. Add --write to write.');
}

main().then(() => process.exit(0), (e) => { console.error(e.message || e); process.exit(1); });
