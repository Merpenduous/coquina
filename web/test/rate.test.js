// Rate on the website (views/rate.js, src/rate.js, src/rate_writes.js) against the app's own core (coquina-app
// packages/core at coquina-core.ref, bundled here with esbuild as build.mjs does): the same dealing, the same day doc
// write as the app's FoodCourtRemote, and the family's Sounds good on a thumbs up in a family.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import * as esbuild from 'esbuild';
import { foodCourtWrite, familyWish, wishWaiting } from '../src/rate_writes.js';
import { fromRate } from '../src/sounds_good.js';
import { recipeSnapshot } from '../src/model.js';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');
const coreDir = [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core'), join(web, '..', '..', 'coquina-app', 'packages', 'core')]
  .filter(Boolean).find((d) => existsSync(join(d, 'src', 'foodcourt', 'foodCourt.ts')));
const skip = coreDir ? false : 'the app core (coquina-core.ref) is not here; CI fetches it';

/** src/rate.js and the core modules it is compared with, bundled once. */
let loaded = null;
async function load() {
  if (loaded) return loaded;
  const out = mkdtempSync(join(tmpdir(), 'coquina-rate-'));
  const file = join(out, 'bundle.mjs');
  await esbuild.build({
    stdin: {
      contents: [
        "export * as web from './src/rate.js';",
        "export * as core from '@coquina/core-src/foodcourt/foodCourt';",
        "export { mealWish, MealWishes } from '@coquina/core-src/family/family';",
        "export { LocalDate } from '@coquina/core-src/kotlin/time';",
      ].join('\n'),
      resolveDir: web, loader: 'js',
    },
    plugins: [{
      name: 'coquina-core',
      setup(b) {
        b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) }));
      },
    }],
    nodePaths: [join(web, 'node_modules')], bundle: true, format: 'esm', platform: 'node', outfile: file, logLevel: 'silent',
  });
  loaded = await import(pathToFileURL(file).href);
  rmSync(out, { recursive: true, force: true });
  return loaded;
}

// The app test's seeded random (mulberry32), so dealing is repeatable.
const seeded = (seed) => {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
};
const doc = (id, o = {}) => ({ id, title: `Meal ${id}`, ingredients: [{ raw: '1 onion', name: 'onion' }], tags: [], ...o });
const keys = (cards) => cards.map((c) => c.key);

/** A core FoodCourt on the website's remote, with the writes it makes. */
function courtWith(W, { uid = 'u1', days = [], failPut = false } = {}) {
  const writes = [];
  let push = null;
  const remote = W.webFoodCourtRemote(
    (u, since, onDays) => { push = onDays; queueMicrotask(() => onDays(days)); return () => { push = null; }; },
    async (u, dayId, key, verdict) => {
      writes.push(foodCourtWrite(u, dayId, key, verdict, 1234, '<deleteField>'));
      if (failPut) throw new Error('offline');
    },
  );
  const court = new W.FoodCourt(remote, new W.MutableStateFlow(uid));
  return { court, writes, push: (d) => push?.(d) };
}
const settle = () => new Promise((r) => setTimeout(r, 0));

// ------------------------------------------------------------------ dealing

test('a round is dealt as the app deals it', { skip }, async () => {
  const { web: W, core } = await load();
  const own = (r) => W.FoodCourtCards.own(W.courtRecipe(r));
  if (typeof core.FoodCourtRound.deal === 'function') {
    // App #161: photos in order, now and then (1 in 15, at most one a round) one without.
    const deck = [
      ...Array.from({ length: 40 }, (_, i) => own(doc(`p${i}`, { photo: `https://example.com/${i}.jpg` }))),
      ...Array.from({ length: 30 }, (_, i) => own(doc(`n${i}`))),
    ];
    for (let s = 1; s <= 200; s++) assert.deepEqual(keys(W.dealRound(deck, seeded(s))), keys(core.FoodCourtRound.deal(deck, seeded(s))));
    assert.equal(W.dealsPhotoless, true);
  } else {
    assert.equal(W.dealsPhotoless, false);
  }
  // Every deck size: the cards a round shows are the ones the app's screen shows before FoodCourtRound.over ends it
  // (on main, one by one from the top of the deck; with #161, the dealt round, which keeps the same size rule).
  for (let n = 0; n <= 40; n++) {
    const deck = Array.from({ length: n }, (_, i) => own(doc(`r${i}`, { photo: `https://example.com/${i}.jpg` })));
    const shown = [];
    while (!core.FoodCourtRound.over(shown.length, n - shown.length)) shown.push(deck[shown.length]);
    assert.deepEqual(keys(W.dealRound(deck, seeded(n + 1))), keys(shown), `deck of ${n}`);
    assert.equal(W.roundSize(n), shown.length);
  }
});

test('the deck is the app\'s: the box in its order, no stars, not answered lately, one card per recipe', { skip }, async () => {
  const { web: W, LocalDate } = await load();
  const today = LocalDate.now().toString();
  const list = [doc('a'), doc('b', { rating: 4 }), doc('c', { rating: undefined }), doc('d'), doc('a'), doc('e', { rating: 0 })];
  const { cards } = W.rateCards(W.rateBox('me'), list);
  assert.deepEqual(keys(cards), ['m_a', 'm_b', 'm_c', 'm_d', 'm_a', 'm_e']);
  const { court } = courtWith(W, { days: [[today, { votes: { m_d: 'down' } }]] });
  const h = court.open();
  await settle();
  // b is rated (0 counts as a rating, as on the phone), d was answered today, a is there once; c has no stars.
  assert.deepEqual(keys(court.deck(cards)), ['m_a', 'm_c']);
  h.close();
});

test('family and group cards: the app\'s keys, box names and who added them; family box photos count', { skip }, async () => {
  const { web: W } = await load();
  const item = { key: 'k1', entry: { i: 'k1', t: 'Soup', by: 'ann', ph: true, m: 25, s: 4, tg: ['Winter'], g: ['leek', 'potato'] }, addedByName: 'Ann' };
  const tile = { id: 'k1', title: 'Soup', tags: ['Winter'], totalMinutes: 25, servings: 4, ingredients: [{ raw: 'leek', name: 'leek' }], rating: null, _item: item };
  const fam = W.rateCards(W.rateBox('family', { familyId: 'F1' }), [tile]);
  assert.equal(fam.cards[0].key, 'f_F1_k1');
  assert.equal(fam.cards[0].from, 'Family box');
  assert.equal(fam.cards[0].by, 'Ann');
  assert.ok(fam.cards[0].recipe.photoRef, 'a family box photo is a stored one');
  assert.deepEqual(W.FoodCourtCards.facts(fam.cards[0].recipe), ['25 min', 'Serves 4', 'Winter']);
  assert.equal(W.hrefOf(W.rateBox('family', { familyId: 'F1' }), fam.cards[0]), '#/familybox/k1');
  const friends = W.rateBox('friends:G9', { friendName: 'Supper club' });
  assert.equal(friends.name, 'Supper club');
  assert.equal(W.rateCards(friends, [tile]).cards[0].key, 'f_G9_k1');
  assert.equal(W.hrefOf(friends, W.rateCards(friends, [tile]).cards[0]), '#/friends/G9/k1');

  const shared = doc('r7', { ownerUid: 'bob', ownerName: 'Bob', photo: 'https://example.com/r7.jpg' });
  const box = W.rateBox('grp1', { groupName: 'Cooking class' });
  const g = W.rateCards(box, [{ ...shared, rating: 5, _doc: shared }, { ...shared, id: 'r8', rating: null, _doc: { ...shared, id: 'r8' } }]);
  assert.deepEqual(keys(g.cards), ['g_grp1_r7', 'g_grp1_r8']);
  assert.equal(g.cards[0].recipe.rating, 5, 'your own vote is the stars');
  assert.equal(g.cards[1].from, 'Cooking class');
  assert.equal(g.cards[1].by, 'Bob');
  assert.equal(g.origin.get('g_grp1_r8').id, 'r8');
  assert.equal(W.hrefOf(box, g.cards[1]), '#/groups/grp1/recipe/r8');
});

// ------------------------------------------------------------------ what a vote writes

test('a vote writes the app\'s day doc, which Plan my meals reads as Sounds good', { skip }, async () => {
  const { web: W, LocalDate } = await load();
  const { court, writes } = courtWith(W);
  const h = court.open();
  await settle();
  const cast = court.vote('m_r1', 'up');
  await cast.saved;
  court.vote('f_F1_k1', 'down');
  const today = LocalDate.now().toString();
  assert.equal(cast.day, today, 'the local date, as the phone (LocalDate.now)');
  // The app's FoodCourtRemote.put: setDoc(users/{uid}/foodCourt/{day}, {votes: {[key]: verdict}, at: Date.now()}, {merge: true}).
  const app = (uid, day, key, verdict, at) => ({ path: `users/${uid}/foodCourt/${day}`, data: { votes: { [key]: verdict }, at }, merge: true });
  assert.deepEqual(writes, [app('u1', today, 'm_r1', 'up', 1234), app('u1', today, 'f_F1_k1', 'down', 1234)]);
  // What the rules allow (firestore.rules foodCourtOk): an id like 2026-12-02, only votes and at, at a number.
  for (const w of writes) {
    assert.match(w.path.split('/').pop(), /^\d{4}-\d{2}-\d{2}$/);
    assert.deepEqual(Object.keys(w.data).sort(), ['at', 'votes']);
  }
  // Taking one back deletes the field.
  await court.undo('m_r1', today);
  assert.deepEqual(writes[2].data.votes, { m_r1: '<deleteField>' });
  // The merged day doc reads back through the core, and Plan my meals' Sounds good list takes the thumbs up.
  const day = W.CourtDays.from(today, { votes: { m_r1: 'up', f_F1_k1: 'down' }, at: 1 });
  assert.equal(day.votes.get('m_r1'), 'up');
  assert.deepEqual(fromRate([[today, { votes: { m_r1: 'up', f_F1_k1: 'down' } }]]).map((m) => m.recipeId), ['r1']);
  h.close();
});

test('a round: one card at a time, 3 of 15, then Nice, that\'s a round, then Rate a few more', { skip }, async () => {
  const { web: W } = await load();
  const { court, writes } = courtWith(W);
  const { cards } = W.rateCards(W.rateBox('me'), Array.from({ length: 20 }, (_, i) => doc(`r${i}`, { photo: `https://example.com/${i}.jpg` })));
  const s = new W.RateSession({ court, cards, boxName: 'My box', random: () => 0.99 });
  assert.equal(s.view().kind, 'loading');
  await settle();
  let v = s.view();
  assert.equal(v.kind, 'card');
  assert.deepEqual([v.card.key, v.at, v.of, v.next.key], ['m_r0', 1, 15, 'm_r1']);
  s.vote('down');
  s.vote('up');
  v = s.view();
  assert.deepEqual([v.card.key, v.at, v.of], ['m_r2', 3, 15]);
  for (let i = 0; i < 13; i++) s.vote('up');
  assert.deepEqual(s.view(), { kind: 'round', done: 15 });
  assert.equal(writes.length, 15);
  s.nextRound();
  v = s.view();
  assert.deepEqual([v.card.key, v.at, v.of], ['m_r15', 1, 5]);
  for (let i = 0; i < 5; i++) s.vote('down');
  assert.deepEqual(s.view(), {
    kind: 'empty', title: 'That’s the lot for now',
    body: "Every recipe in My box has a star rating, or you've answered on it lately. New ones show up here as they're added.",
  });
  s.close();
  const empty = new W.RateSession({ court: courtWith(W).court, cards: [], boxName: 'the family box' });
  await settle();
  assert.equal(empty.view().title, 'Nothing in the family box yet');
  const rated = new W.RateSession({ court: courtWith(W).court, cards: W.rateCards(W.rateBox('me'), [doc('x', { rating: 3 })]).cards, boxName: 'My box' });
  await settle();
  assert.equal(rated.view().title, 'All caught up');
});

test('a vote that didn\'t save says so, as the app does', { skip }, async () => {
  const { web: W } = await load();
  const { court } = courtWith(W, { failPut: true });
  const s = new W.RateSession({ court, cards: W.rateCards(W.rateBox('me'), [doc('a'), doc('b')]).cards, boxName: 'My box' });
  await settle();
  s.vote('down');
  await settle();
  assert.equal(s.note, "Your answer didn't save. Check your connection; it will try again.");
});

// ------------------------------------------------------------------ the family's Sounds good

test('in a family, thumbs up also sends the family\'s Sounds good; thumbs down and outside a family do not', { skip }, async () => {
  const { web: W } = await load();
  const cards = W.rateCards(W.rateBox('me'), [doc('a'), doc('b'), doc('c')]).cards;
  const sent = [];
  let family = true;
  const s = new W.RateSession({ court: courtWith(W).court, cards, boxName: 'My box', inFamily: () => family, wish: async (c) => { sent.push(c.key); } });
  await settle();
  s.vote('up');
  s.vote('down');
  family = false;
  s.vote('up');
  await settle();
  assert.deepEqual(sent, ['m_a']);
  assert.equal(s.note, null);

  const failing = new W.RateSession({ court: courtWith(W).court, cards, boxName: 'My box', inFamily: () => true, wish: async () => { throw new Error('offline'); } });
  await settle();
  failing.vote('up');
  await settle();
  assert.equal(failing.note, "Your answer counted, but Sounds good didn't reach your family. Try it from the recipe page.");
});

test('the family\'s Sounds good is the app\'s meal wish (FamilyService.wish), once per person per recipe', { skip }, async () => {
  const { mealWish, MealWishes } = await load();
  const recipe = { id: 'r1', title: 'Leek soup', ingredients: [{ raw: '2 leeks', name: 'leeks' }], steps: [{ text: 'Cook.' }], servings: 4 };
  const w = familyWish({ recipe, me: 'u1', name: 'Todd', now: 5000 });
  const app = MealWishes.fields(mealWish('ID', 'r1', 'Leek soup', 'u1', { wishedByName: 'Todd', wishedAt: 5000 }));
  // Every field the app writes (the id is the document's own id on the web, as with every web write), not deleted.
  const { id, ...rest } = app;
  assert.equal(id, 'ID');
  assert.deepEqual(w.wish, { ...rest, isDeleted: false });
  assert.equal(w.recipeId, 'r1');
  // The snapshot is the recipe page's own (model.js recipeSnapshot), so every member can open and plan it.
  assert.deepEqual(w.snapshot, recipeSnapshot(recipe));
  assert.equal(w.snapshot.title, 'Leek soup');
  assert.deepEqual(w.snapshot.ingredients, ['2 leeks']);
  // A second thumbs up adds nothing, planned or not (round 4: planning never takes a Sounds good off).
  const waiting = [{ recipeId: 'r1', wishedBy: 'u1', plannedFor: null }];
  assert.equal(wishWaiting(waiting, 'r1', 'u1'), true);
  assert.equal(wishWaiting(waiting, 'r1', 'u2'), false);
  assert.equal(wishWaiting([{ recipeId: 'r1', wishedBy: 'u1', plannedFor: 20000 }], 'r1', 'u1'), true);
});

test('the one-line note and what the chevron opens, in and out of a family, and in a group', { skip }, async () => {
  const { web: W } = await load();
  assert.equal(W.RATE_LINE, 'Just for you. It won’t change the recipe.');
  assert.match(W.rateMore(true), /Your family sees your Sounds good on the Plan tab and in the Sounds good filter\. Thumbs down stays private\./);
  assert.match(W.rateMore(false), /Nobody else sees your answers\./);
  for (const inFamily of [true, false]) assert.match(W.rateMore(inFamily), /^Thumbs up adds a recipe to your Sounds good list/);
  for (const inFamily of [true, false]) assert.match(W.rateMore(inFamily), /until you change your answer/);
  // Todd (2026-12-02): a friend group or a Cooking Class sees who said it.
  assert.match(W.rateMore(true, 'friends', 'Pals'), /Everyone in Pals can see your Sounds good/);
  assert.match(W.rateMore(false, 'group', 'Supper Club'), /Everyone in Supper Club can see your Sounds good/);
  assert.equal(W.rateBoxKind({ kind: 'own' }), 'own');
  assert.equal(W.rateBoxKind({ kind: 'family', friends: false }), 'family');
  assert.equal(W.rateBoxKind({ kind: 'family', friends: true }), 'friends');
  assert.equal(W.rateBoxKind({ kind: 'group' }), 'group');
});

test('a thumbs up in a friend group or a Cooking Class is that group\'s Sounds good; a friend group\'s is not the family\'s', { skip }, async () => {
  const { web: W } = await load();
  const { FoodCourt, MutableStateFlow: Flow } = W;
  const remote = { listen: (u, s, cb) => { cb([]); return { close() {} }; }, put: async () => {} };
  for (const [kind, family, group] of [['friends', 0, 1], ['group', 1, 1], ['family', 1, 0], ['own', 1, 0]]) {
    const court = new FoodCourt(remote, new Flow('u1'));
    const card = { key: 'k', recipe: { id: 'r', title: 'T' }, source: { kind: 'own' } };
    const calls = { family: 0, group: 0 };
    const s = new W.RateSession({ court, cards: [], boxName: 'Pals', inFamily: () => true, kind,
      wish: async () => { calls.family++; }, share: async () => { calls.group++; } });
    s.view = () => ({ kind: 'card', card });
    s.vote('up');
    s.vote('down');
    await settle();
    assert.deepEqual([calls.family, calls.group], [family, group], kind);
    s.close();
  }
  // a share that didn't reach says so
  const court = new FoodCourt(remote, new Flow('u1'));
  const bad = new W.RateSession({ court, cards: [], boxName: 'Supper Club', kind: 'group', share: async () => { throw new Error('x'); } });
  bad.view = () => ({ kind: 'card', card: { key: 'k', recipe: { id: 'r' }, source: { kind: 'group' } } });
  bad.vote('up');
  await settle();
  assert.equal(bad.note, "Your answer counted, but Sounds good didn't reach Supper Club. Try again later.");
  bad.close();
});
