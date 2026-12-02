// Tidy up on the website (views/tidy.js over tidy_core.js) runs the app's own core. These check the parts the website
// wires together, with the server mocked: which recipes a tool skips (the synced per-recipe flags), "Redo recipes already
// tidied", the question before a run of more than 50, the family box's approval routing, and what goes to aiRequest /
// getQuota (so the server meters it as a phone's request) and back to Firestore.
import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import { coreDir, tidyBundle } from './tidy_bundle.js';

const skip = coreDir === null ? "the app's core (coquina-app packages/core) isn't here" : false;
let T;
let SQL;
before(async () => {
  if (skip) return;
  T = await tidyBundle();
  SQL = await T.loadSql();
});

const tick = () => new Promise((r) => setTimeout(r, 0));
async function until(f, ms = 5000) {
  const end = Date.now() + ms;
  while (!f()) {
    if (Date.now() > end) throw new Error('timed out');
    await new Promise((r) => setTimeout(r, 5));
  }
}

/** A recipe as Firestore holds it (the app's sync fields), with Tidy up flags [tidy]. */
function docOf(r, tidy = null) {
  const out = {};
  for (const [k, v] of T.SyncMappers.recipeFields(r)) out[k] = T.jsonToFirestoreValue(v);
  if (tidy) out.tidy = tidy;
  return out;
}
const soup = (id, title, f = {}) => T.recipe(id, title, {
  ingredients: [T.ingredient('2 cups stock', { name: 'stock' }), T.ingredient('1 onion', { name: 'onion' })],
  steps: [T.step('Chop the onion.'), T.step('Simmer in the stock for 20 minutes.')],
  createdAt: 1, updatedAt: 1, ...f,
});
const box = (list) => new Map(list.map(([r, tidy]) => [r.id, { ...docOf(r, tidy), id: r.id }]));

const LEDGER = { used: 0, limit: 500, remaining: 500, plus: false, source: null, resetsOn: '2026-12-31', ledger: true, balance: 500 };
const FAMILY = { used: 0, limit: 1000, remaining: 1000, plus: true, source: 'family', resetsOn: '2026-12-31' };

/** The server, mocked: getQuota answers [quota]; aiRequest answers organize with Dinner for every recipe sent. */
function fakeServer({ quota = LEDGER, extra = {} } = {}) {
  const calls = [];
  const call = async (name, data, timeoutMs) => {
    calls.push({ name, data, timeoutMs });
    if (extra[name]) return extra[name](data);
    if (name === 'getQuota') return quota;
    if (name === 'aiRequest') {
      if (data.kind === 'organize') {
        const sent = JSON.parse(data.payload).recipes;
        return { ok: true, text: JSON.stringify({ recipes: sent.map((x) => ({ id: x.id, courses: ['Dinner'], tags: [], cuisine: '' })) }), remaining: 499 };
      }
      return { ok: false, reason: 'other', message: 'not mocked' };
    }
    throw Object.assign(new Error('unknown'), { code: 'functions/not-found' });
  };
  return { calls, call };
}

/** The website's AI client (ai_core.js makeWebAi, the recipe page's), as views/recipe_ai.js makes it: one for the single
 *  tools and Tidy everything's own with bulk: 'everything'. */
function aiOn(server, { consent = true, consented = true } = {}) {
  const make = (bulk) => T.makeWebAi({
    raw: server.call, uid: () => 'me', askConsent: async () => consent, retryDelays: [],
    agreementsRemote: { read: async () => (consented ? { aiConsentVersion: 1 } : null), write: async () => {} },
    ...(bulk ? { bulk } : {}),
  });
  const one = make(null);
  const all = make('everything');
  return { gate: one.gate, tidyAi: T.tidyAiOn(one.gate, () => 'me'), everythingAi: T.tidyAiOn(all.gate, () => 'me') };
}

function runsOn(data, server, o = {}) {
  const ai = aiOn(server, o);
  const auth = { signedInUser: new T.MutableStateFlow({ uid: 'me' }) };
  return T.makeRuns(data, { auth, tidyAi: ai.tidyAi, everythingAi: ai.everythingAi });
}

function myBox(list, o = {}) {
  return T.openMyBox({ SQL, uid: 'me', recipes: box(list), settings: T.settingsFor({ advancedDoc: o.advanced ?? null }), ...o });
}

test('a recipe a tool already did is skipped: not in "all new", not picked by Select all, marked in the list', { skip }, async () => {
  const data = myBox([[soup('a1', 'Apple soup')], [soup('b1', 'Bean soup'), { organize: 1700000000000 }], [soup('c1', 'Corn soup'), { cleanup: 5 }]]);
  const server = fakeServer();
  const { organize, cleanUp } = runsOn(data, server);
  assert.deepEqual([...organize.doneCounts.value], [2, 1]);
  assert.deepEqual(organize.allNew().map((r) => r.title).sort(), ['Apple soup', 'Corn soup']);
  organize.selectOnly(organize.state.value.recipes);
  assert.deepEqual([...organize.state.value.selected].sort(), ['a1', 'c1']);
  assert.deepEqual([...organize.state.value.doneIds], ['b1']);
  // Each tool has its own flag: Clean up skips Corn soup, not Bean soup.
  assert.deepEqual(cleanUp.allNew().map((r) => r.title).sort(), ['Apple soup', 'Bean soup']);
});

test('"Redo recipes already tidied": on takes them too; off again drops the ones a bulk pick took, not ones ticked by hand', { skip }, async () => {
  const data = myBox([[soup('a1', 'Apple soup')], [soup('b1', 'Bean soup'), { organize: 1 }], [soup('c1', 'Corn soup'), { organize: 1 }]]);
  const { organize } = runsOn(data, fakeServer());
  organize.setRedo(true);
  assert.equal(organize.allNew().length, 3);
  organize.selectOnly(organize.state.value.recipes);
  assert.equal(organize.state.value.selected.size, 3);
  organize.toggle('c1');
  organize.toggle('c1'); // ticked again by hand
  organize.setRedo(false);
  assert.deepEqual([...organize.state.value.selected].sort(), ['a1', 'c1']);
  assert.equal(organize.allNew().length, 1);
});

test('more than 50 recipes asks first, with the count and the actions it uses (the count only on a family account)', { skip }, async () => {
  const list = Array.from({ length: 51 }, (_, i) => [soup(`r${i}`, `Soup ${String(i).padStart(2, '0')}`)]);
  const server = fakeServer();
  const { organize } = runsOn(myBox(list), server);
  await until(() => organize.state.value.readiness !== null);
  // Todd 2026-12-02: Organize is 3 actions for every 20 recipes (the server's price), so 51 recipes are 9, not 3.
  assert.equal(organize.confirmText(organize.allNew()), 'Tidy 51 recipes? This uses about 9 actions.');
  assert.equal(organize.confirmText(organize.allNew().slice(0, 50)), null);
  // Without the yes nothing starts and nothing is sent.
  assert.equal(organize.runAllNew(false), false);
  await tick();
  assert.equal(server.calls.filter((c) => c.name === 'aiRequest').length, 0);
  assert.equal(organize.state.value.stage, 'PICK');
  assert.equal(organize.runAllNew(true), true);
  await until(() => organize.state.value.stage === 'REVIEW');
  assert.equal(server.calls.filter((c) => c.name === 'aiRequest').length, 3);

  const fam = fakeServer({ quota: FAMILY });
  const runs = runsOn(myBox(list), fam);
  await until(() => runs.organize.state.value.readiness !== null);
  assert.equal(runs.organize.confirmText(runs.organize.allNew()), 'Tidy 51 recipes?');
  assert.equal(runs.everything.confirmText(), 'Tidy 51 recipes?');
});

// Todd 2026-12-02: the instant Organize page said "1 use per 20" while the server takes 3 actions per 20 recipes. The
// price is getQuota's `costs.organize` (3 when the server doesn't say); a family account counts its own uses, 1 per 20.
test('Organize and Tidy everything price Organize at the server price, in actions; a family account in its own uses', { skip }, async () => {
  const list = Array.from({ length: 45 }, (_, i) => [soup(`r${i}`, `Soup ${String(i).padStart(2, '0')}`)]);
  const priced = runsOn(myBox(list), fakeServer({ quota: { ...LEDGER, costs: { organize: 4 } } }));
  await until(() => priced.organize.state.value.readiness !== null && priced.everything.state.value.readiness !== null);
  priced.organize.selectOnly(priced.organize.state.value.recipes);
  const needed = priced.organize.needed(priced.organize.state.value);
  assert.equal(needed, 12); // 3 groups of up to 20, 4 actions each
  assert.equal(T.TidyCostWords.price(priced.organize.state.value.readiness, needed), 'Uses 12 actions.');
  assert.equal(T.runSizeLabel(45, needed), '45 recipes, about 12 actions');
  assert.equal(priced.everything.organizePerGroup, 4);
  assert.equal(T.EverythingPlans.organizeUses(priced.everything.state.value.plan, 4), 12);
  const words = T.TidyUpWords.forQuota(priced.organize.state.value.readiness.quota);
  assert.equal(words.organize.cost, '4 actions per 20 recipes');
  assert.equal(T.TidyUpWords.organize.cost, '3 actions per 20 recipes');
  assert.equal(T.TidyUpWords.cleanUp.cost, '1 action per recipe');
  assert.equal(T.TidyCostWords.organizeIntro(4), 'Suggests courses, tags and cuisine (saved as a tag). 4 actions per 20 recipes.');
  assert.equal(T.TidyCostWords.cleanUpIntro(), 'Or pick recipes to clean up. 1 action per recipe.');

  const fam = runsOn(myBox(list), fakeServer({ quota: FAMILY }));
  await until(() => fam.organize.state.value.readiness !== null);
  fam.organize.selectOnly(fam.organize.state.value.recipes);
  assert.equal(fam.organize.needed(fam.organize.state.value), 3);
  assert.equal(T.TidyCostWords.price(fam.organize.state.value.readiness, 3), 'Uses 3 advanced feature uses.');
  assert.equal(T.TidyUpWords.forQuota(fam.organize.state.value.readiness.quota).organize.cost, '1 advanced feature use per 20 recipes');

  // The page writes none of the old "use" prices itself.
  const { readFileSync } = await import('node:fs');
  const page = readFileSync(new URL('../src/views/tidy.js', import.meta.url), 'utf8');
  for (const old of ['20 recipes per advanced feature use', '1 advanced feature use per recipe', 'advanced feature uses you have']) {
    assert.ok(!page.includes(old), `views/tidy.js still says "${old}"`);
  }
});

test('a run goes through aiRequest with the app kinds and a requestId; each recipe is flagged once the AI answers, and the flag syncs', { skip }, async () => {
  const data = myBox([[soup('a1', 'Apple soup')], [soup('b1', 'Bean soup', { courses: ['DINNER'] })]]);
  const server = fakeServer();
  const pushed = [];
  const sender = new T.OutboxSender(data, { push: async (owner, segment, id, fields) => { pushed.push({ owner, segment, id, fields }); }, quietMs: 1 });
  const { organize } = runsOn(data, server);
  await until(() => organize.state.value.readiness?.kind === 'Ready');
  assert.equal(organize.runAllNew(), true);
  await until(() => organize.state.value.stage === 'REVIEW');
  const asks = server.calls.filter((c) => c.name === 'aiRequest');
  assert.equal(asks.length, 1);
  assert.equal(asks[0].data.kind, 'organize');
  assert.equal(typeof asks[0].data.requestId, 'string');
  assert.equal(asks[0].data.bulk, undefined);
  assert.equal(asks[0].timeoutMs, 190000);
  assert.ok(server.calls.some((c) => c.name === 'getQuota'));
  // Both are flagged now, the one that needed nothing as well, before anything is applied.
  assert.deepEqual([...organize.doneCounts.value], [0, 2]);
  assert.deepEqual(organize.state.value.rows.map((r) => r.recipe.title), ['Apple soup']);
  organize.applyAccepted();
  assert.equal(organize.state.value.stage, 'DONE');
  await until(() => pushed.length >= 2 && sender.state.value.waiting === 0);
  const a1 = Object.assign({}, ...pushed.filter((p) => p.id === 'a1').map((p) => p.fields));
  assert.deepEqual(a1.courses, ['DINNER']);
  assert.equal(typeof a1.tidy.organize, 'number');
  assert.ok(pushed.every((p) => p.owner === 'users/me' && p.segment === 'recipes'));
  const b1 = Object.assign({}, ...pushed.filter((p) => p.id === 'b1').map((p) => p.fields));
  assert.deepEqual(Object.keys(b1), ['tidy']);
  // Undo (Recent changes): the courses go back, as a new write.
  assert.equal(data.tidy.undoable().length, 1);
  assert.equal(data.tidy.undoable()[0].label, 'Organized 1 recipe');
  pushed.length = 0;
  assert.deepEqual(data.tidy.undo(data.tidy.undoable()[0].id), { restored: 1, leftAlone: 0 });
  await until(() => pushed.some((p) => p.id === 'a1' && Array.isArray(p.fields.courses)));
  assert.deepEqual(pushed.find((p) => p.id === 'a1' && p.fields.courses).fields.courses, []);
  await sender.close();
});

test('Tidy everything asks with bulk: everything, leaves out what Advanced features has switched off, and flags shared with the single tools', { skip }, async () => {
  const data = myBox([[soup('a1', 'Apple soup')]], { advanced: { enabled: true, off: 'cleanUp,simplify' } });
  const server = fakeServer();
  const { everything, organize } = runsOn(data, server);
  await until(() => everything.canStart);
  assert.equal(everything.state.value.plan.cleanUp.length, 0);
  assert.equal(everything.state.value.plan.level, 'off');
  assert.equal(everything.state.value.plan.organize.length, 1);
  await everything.run();
  await until(() => everything.state.value.stage === 'REVIEW');
  const asks = server.calls.filter((c) => c.name === 'aiRequest');
  assert.deepEqual(asks.map((c) => [c.data.kind, c.data.bulk]), [['organize', 'everything']]);
  assert.ok(server.calls.some((c) => c.name === 'getQuota' && c.data?.bulk === 'everything'));
  assert.deepEqual([...organize.doneCounts.value], [0, 1]);
});

test("the server's refusals reach the page in the app's words: the family owner's switch, out of actions, no consent", { skip }, async () => {
  const off = fakeServer({ extra: { aiRequest: () => ({ ok: false, reason: 'familyOff', message: "Your family's owner has turned advanced features off for you.", counted: false }) } });
  const a = runsOn(myBox([[soup('a1', 'Apple soup')]]), off).organize;
  await until(() => a.state.value.readiness?.kind === 'Ready');
  a.runAllNew();
  await until(() => a.state.value.stage === 'REVIEW');
  assert.match(a.state.value.stopped, /owner has turned advanced features off/);

  const none = fakeServer({ quota: { ...LEDGER, limit: 0, remaining: 0, balance: 0 } });
  const b = runsOn(myBox([[soup('a1', 'Apple soup')]]), none).organize;
  await until(() => b.state.value.readiness?.kind === 'Ready');
  assert.equal(b.runAllNew(), true);
  await tick();
  assert.equal(b.state.value.stage, 'PICK'); // run() refuses with no uses left: nothing sent
  assert.equal(none.calls.filter((c) => c.name === 'aiRequest').length, 0);

  const notNow = fakeServer();
  const r = await aiOn(notNow, { consent: false, consented: false }).gate.ask('ORGANIZE', '{}');
  assert.equal(r.message, T.FunctionsAiGateway.notAllowedMessage);
  assert.equal(notNow.calls.filter((c) => c.name === 'aiRequest').length, 0);
});

test('the Advanced features switch: off for the person, or a family owner turning it off, turns Tidy up\'s AI tools off', { skip }, () => {
  assert.equal(T.settingsFor({ advancedDoc: null }).advancedFeaturesEnabled.value, true);
  assert.equal(T.settingsFor({ advancedDoc: { enabled: false } }).advancedFeaturesEnabled.value, false);
  const fam = { createdBy: 'owner', members: { owner: {}, me: {} }, advancedOffUids: ['me'] };
  assert.equal(T.settingsFor({ advancedDoc: { enabled: true }, families: [fam], uid: 'me' }).advancedFeaturesEnabled.value, false);
  assert.equal(T.settingsFor({ advancedDoc: { enabled: true }, families: [fam], uid: 'owner' }).advancedFeaturesEnabled.value, true);
  assert.equal(T.settingsFor({ families: [{ ...fam, advancedOffUids: [], advancedOff: true }], uid: 'owner' }).advancedFeaturesEnabled.value, false);
});

/** The family box's callables, mocked: the index, the export pages and the edit / flags callables. */
function familyServer(entries, recipes, outcome) {
  const updates = [];
  const marks = [];
  const server = fakeServer({ extra: {
    familyBoxExport: () => ({ recipes: recipes.map(([r, tidy]) => ({ id: r.id, fields: docOf(r), tidy })), next: null }),
    updateFamilyBoxRecipe: (d) => { updates.push(d); return { outcome }; },
    markFamilyBoxTidy: (d) => { marks.push(d); return { ok: true }; },
  } });
  return { server, updates, marks, entries };
}

async function familyRun({ owner, outcome }) {
  const mine = soup('aaaaaaaaaaaaaaaaaaaaaaa1', 'Apple soup');
  const theirs = soup('bbbbbbbbbbbbbbbbbbbbbbb2', 'Bean soup');
  const done = soup('ccccccccccccccccccccccc3', 'Corn soup');
  const f = familyServer([{ i: mine.id, by: 'me' }, { i: theirs.id, by: 'ann' }, { i: done.id, by: 'me' }], [[mine], [theirs], [done, { organize: 9 }]], outcome);
  const source = T.familySource({ fid: 'fam1', call: f.server.call, me: 'me', isOwner: () => owner, indexEntries: async () => f.entries });
  const ai = aiOn(f.server);
  const opened = T.openSharedBox({ SQL, source, settings: T.settingsFor(), auth: { signedInUser: new T.MutableStateFlow({ uid: 'me' }) },
    tidyAi: ai.tidyAi, everythingAi: ai.everythingAi, quietMs: 1 });
  await opened.started;
  return { ...opened, ...f, source };
}

test('family box, a member: only the recipes they added; a change goes to the owner for approval; the flags go to the box', { skip }, async () => {
  const { box, runs, updates, marks, source, server } = await familyRun({ owner: false, outcome: 'pending' });
  assert.match(source.note, /^Tidies only the family recipes you added\. Your changes go to the family's owner for approval/);
  assert.equal(box.state.value.count, 2);
  assert.deepEqual(runs.organize.allNew().map((r) => r.title), ['Apple soup']); // Corn soup is flagged in the box
  await until(() => runs.organize.state.value.readiness?.kind === 'Ready');
  runs.organize.runAllNew();
  await until(() => runs.organize.state.value.stage === 'REVIEW');
  runs.organize.applyAccepted();
  await until(() => box.state.value.pending === 1 && marks.length > 0);
  assert.equal(box.state.value.updated, 0);
  assert.equal(updates.length, 1);
  assert.equal(updates[0].familyId, 'fam1');
  assert.equal(updates[0].id, 'aaaaaaaaaaaaaaaaaaaaaaa1');
  assert.deepEqual(updates[0].fields.courses, ['DINNER']);
  const flagged = marks.flatMap((m) => m.marks);
  assert.ok(flagged.some((m) => m.id === 'aaaaaaaaaaaaaaaaaaaaaaa1' && typeof m.tidy.organize === 'number'));
  assert.ok(flagged.every((m) => m.id !== 'bbbbbbbbbbbbbbbbbbbbbbb2'));
  // The same aiRequest as My box: metered by the server the same way.
  assert.deepEqual(server.calls.filter((c) => c.name === 'aiRequest').map((c) => c.data.kind), ['organize']);
  await box.close();
});

test('family box, the owner: every family recipe; a change goes straight in', { skip }, async () => {
  const { box, runs, updates, source } = await familyRun({ owner: true, outcome: 'updated' });
  assert.match(source.note, /^Tidies every family recipe\. As the family owner/);
  assert.equal(box.state.value.count, 3);
  await until(() => runs.organize.state.value.readiness?.kind === 'Ready');
  runs.organize.runAllNew();
  await until(() => runs.organize.state.value.stage === 'REVIEW');
  runs.organize.applyAccepted();
  await until(() => box.state.value.updated === 2);
  assert.equal(box.state.value.pending, 0);
  assert.deepEqual(updates.map((u) => u.id).sort(), ['aaaaaaaaaaaaaaaaaaaaaaa1', 'bbbbbbbbbbbbbbbbbbbbbbb2']);
  await box.close();
});

test("a Cooking Class: only the person's own shared copies; a change shares it again; the flag is their copy's tidy field", { skip }, async () => {
  const mine = soup('m1', 'Apple soup');
  const theirs = soup('t1', 'Bean soup');
  const docs = new Map([
    ['m1', { ...docOf(mine), ownerUid: 'me', ownerName: 'Me', sharedAt: 5, id: 'm1' }],
    ['t1', { ...docOf(theirs), ownerUid: 'ann', ownerName: 'Ann', sharedAt: 5, id: 't1' }],
  ]);
  const pushed = [];
  const source = T.groupSource({ gid: 'g1', name: 'Book club', me: 'me', docs: async () => docs, push: async (owner, segment, id, fields) => { pushed.push({ owner, segment, id, fields }); } });
  const server = fakeServer();
  const ai = aiOn(server);
  const { box, runs, started } = T.openSharedBox({ SQL, source, settings: T.settingsFor(), auth: { signedInUser: new T.MutableStateFlow({ uid: 'me' }) },
    tidyAi: ai.tidyAi, everythingAi: ai.everythingAi, quietMs: 1 });
  await started;
  assert.equal(box.state.value.count, 1);
  assert.match(source.note, /^Tidies only the recipes you shared in Book club/);
  await until(() => runs.organize.state.value.readiness?.kind === 'Ready');
  runs.organize.runAllNew();
  await until(() => runs.organize.state.value.stage === 'REVIEW');
  runs.organize.applyAccepted();
  await until(() => box.state.value.updated === 1 && pushed.some((p) => p.fields.tidy && !p.fields.title));
  const share = pushed.find((p) => p.fields.title);
  assert.equal(share.owner, 'groups/g1');
  assert.equal(share.fields.ownerUid, 'me');
  assert.equal(share.fields.ownerName, 'Me');
  assert.deepEqual(share.fields.courses, ['DINNER']);
  assert.equal(share.fields.isDeleted, false);
  assert.ok(pushed.every((p) => p.id === 'm1'));
  await box.close();
});

test('Find duplicates in My box: the copy is removed as a tombstone, the plan entry moves to the kept recipe, Undo brings it back', { skip }, async () => {
  const keep = soup('k1', 'Tomato soup', { rating: 4 });
  const copy = soup('d1', 'Tomato soup', { favorite: true });
  const plan = new Map([['p1', { ...Object.fromEntries([...T.SyncMappers.planFields(T.planEntry('p1', 20000, 'RECIPE', 'Tomato soup', { recipeId: 'd1' }))].map(([k, v]) => [k, T.jsonToFirestoreValue(v)])), id: 'p1' }]]);
  const data = T.openMyBox({ SQL, uid: 'me', recipes: box([[keep], [copy]]), plan, settings: T.settingsFor() });
  const pushed = [];
  const sender = new T.OutboxSender(data, { push: async (owner, segment, id, fields) => { pushed.push({ owner, segment, id, fields }); }, planSpace: () => 'families/fam1', quietMs: 1 });
  const groups = T.DuplicateFinder.groups(data.recipes.all(), data.tidy.notDuplicates());
  assert.equal(groups.length, 1);
  const r = data.tidy.mergeDuplicates(data.recipes.get('k1'), [data.recipes.get('d1')]);
  assert.equal(r.changed, 1);
  await until(() => pushed.some((p) => p.id === 'd1') && pushed.some((p) => p.id === 'p1'));
  assert.equal(pushed.find((p) => p.id === 'd1').fields.isDeleted, true);
  const moved = pushed.find((p) => p.id === 'p1');
  assert.equal(moved.owner, 'families/fam1'); // the plan goes where the page has it
  assert.equal(moved.fields.recipeId, 'k1');
  const kept = Object.assign({}, ...pushed.filter((p) => p.id === 'k1').map((p) => p.fields));
  assert.equal(kept.favorite, true);
  pushed.length = 0;
  data.tidy.undo(r.batchId);
  await until(() => pushed.some((p) => p.id === 'd1') && pushed.some((p) => p.id === 'p1'));
  assert.equal(pushed.find((p) => p.id === 'p1').fields.recipeId, 'd1');
  assert.equal(pushed.find((p) => p.id === 'd1').fields.title, 'Tomato soup');
  await sender.close();
});

test('the saved undo list and runs live in this browser, per account (localStorage FilePort)', { skip }, () => {
  const mem = new Map();
  const storage = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
  const files = T.storageFiles(storage, 'coquina.tidy.me.');
  const data = T.openMyBox({ SQL, uid: 'me', recipes: box([[soup('a1', 'Apple soup')]]), settings: T.settingsFor(), files });
  data.tidy.markNotDuplicates([data.recipes.get('a1'), data.recipes.get('a1')]);
  assert.ok(mem.has('coquina.tidy.me.tidy-up.json'));
  const again = T.openMyBox({ SQL, uid: 'me', recipes: box([[soup('a1', 'Apple soup')]]), settings: T.settingsFor(), files });
  assert.equal(again.tidy.notDuplicates().size, 1);
});

// ------------------------------------------------------------------------------------------------ coquina-app#177

test("Tidy up's words are the core's TidyUpWords, with only the website's own three (In this browser, Free, Account)", { skip }, async () => {
  const { tidyUpSections, WEB_WORDS, forWeb } = await import('../src/tidy_home.js');
  const W = T.TidyUpWords;
  assert.deepEqual(WEB_WORDS, { 'On this phone': 'In this browser', 'Free, works offline': 'Free', Settings: 'Account' });
  assert.equal(W.free, 'Free, works offline');
  const web = (o) => ({ title: o.title, body: o.body, cost: o.cost === W.free ? 'Free' : o.cost });
  const [adv, here] = tidyUpSections(W, { mine: true, advanced: true, boxReady: true });
  assert.equal(adv.heading, 'Advanced features');
  assert.equal(here.heading, 'In this browser');
  const byKey = Object.fromEntries([...adv.items, ...here.items].map(({ key, ...o }) => [key, o]));
  assert.deepEqual(byKey.everything, web(W.everything(true)));
  assert.deepEqual(byKey.organize, web(W.organize));
  assert.deepEqual(byKey.cleanUp, web(W.cleanUp));
  assert.deepEqual(byKey.pantry, web(W.pantry));
  assert.deepEqual(byKey.duplicates, web(W.duplicates));
  assert.equal(byKey.pantry.cost, 'Free');
  assert.equal(byKey.duplicates.cost, 'Free');
  // A family or group box: no pantry, so Tidy everything says nothing about one.
  const [boxAdv] = tidyUpSections(W, { mine: false, advanced: true, boxReady: true });
  assert.deepEqual(boxAdv.items.find((o) => o.key === 'everything'), { key: 'everything', ...web(W.everything(false)) });
  assert.doesNotMatch(boxAdv.items[0].body, /pantry/);
  assert.equal(forWeb('Something else'), 'Something else');
  // The page draws these and keeps no copy of its own: neither the old words nor the core's are written in views/tidy.js.
  const { readFileSync } = await import('node:fs');
  const page = readFileSync(new URL('../src/views/tidy.js', import.meta.url), 'utf8');
  for (const o of [W.everything(true), W.everything(false), W.organize, W.cleanUp, W.pantry, W.duplicates]) {
    // As a string of its own (the Clean up page's "Or pick recipes to clean up. 1 advanced feature use per recipe." is
    // that page's sentence, as in the app).
    for (const text of [o.title, o.body, o.cost]) {
      for (const q of ["'", '"', '`']) assert.ok(!page.includes(`${q}${text}${q}`), `views/tidy.js writes out "${text}"`);
    }
  }
  for (const old of ['Tidy everything: all three in one', 'Suggests courses, tags and cuisine.', 'Merges the same item listed twice', "const FREE = 'Free'"]) {
    assert.ok(!page.includes(old), `views/tidy.js still has "${old}"`);
  }
});

test('Tidy up\'s order: Tidy pantry directly below Clean up recipes; under "In this browser" when advanced features are off', { skip }, async () => {
  const { tidyUpSections } = await import('../src/tidy_home.js');
  const order = (o) => tidyUpSections(T.TidyUpWords, o).map((s) => [s.heading, s.items.map((i) => i.key)]);
  assert.deepEqual(order({ mine: true, advanced: true, boxReady: true }), [
    ['Advanced features', ['everything', 'organize', 'cleanUp', 'pantry']],
    ['In this browser', ['duplicates']],
  ]);
  assert.deepEqual(order({ mine: true, advanced: false, boxReady: true }), [['In this browser', ['pantry', 'duplicates']]]);
  // A family or group box: the advanced features tools only, once the box is read and has recipes.
  assert.deepEqual(order({ mine: false, advanced: true, boxReady: true }), [['Advanced features', ['everything', 'organize', 'cleanUp']]]);
  assert.deepEqual(order({ mine: false, advanced: true, boxReady: false }), []);
  assert.deepEqual(order({ mine: false, advanced: false, boxReady: true }), []);
  const titles = tidyUpSections(T.TidyUpWords, { mine: true, advanced: true, boxReady: true }).flatMap((s) => s.items.map((i) => i.title));
  assert.deepEqual(titles, ['Tidy everything', 'Organize recipes', 'Clean up recipes', 'Tidy pantry', 'Find duplicates']);
});

test("Tidy everything's pantry step: only with changes, once the recipe steps are over, never on a family or group box", { skip }, async () => {
  const { everythingPantry, everythingIntro } = await import('../src/tidy_home.js');
  const messy = [
    T.pantryItem('a', 'McCormick Ground Cumin', { category: 'SPICES' }),
    T.pantryItem('b', 'Ground cumin', { category: 'SPICES', level: 'LOW', fraction: 0.2 }),
    T.pantryItem('e', 'Pepper', { category: 'SPICES' }),
  ];
  const tidy = [T.pantryItem('e', 'Pepper', { category: 'SPICES' })];
  const noPlan = { cleanUp: [], organize: [], simplifyNew: [], simplifyHave: [] };
  const st = (f) => ({ stage: 'DONE', busy: false, loaded: true, plan: noPlan, cleanRows: [], organizeRows: [], simplifyRows: [], ...f });
  const row = { recipe: soup('a1', 'Apple soup'), value: {}, accepted: true };

  // Done (applied), or a review with nothing in it, or nothing to tidy at all: the step, with the core's words.
  const plan = T.planPantryCleanUp(messy);
  const n = plan.edits.length + plan.merges.length;
  assert.ok(n > 0);
  for (const s of [st({ stage: 'DONE' }), st({ stage: 'REVIEW' }), st({ stage: 'PICK' })]) {
    const step = everythingPantry(T, s, messy);
    assert.ok(step, s.stage);
    assert.equal(step.n, n);
    assert.equal(step.line, T.EverythingPantryWords.line(n));
    assert.equal(step.line, `Pantry: ${n} changes, free`);
    assert.equal(step.heading, T.EverythingPantryWords.heading);
    assert.equal(step.review, T.EverythingPantryWords.review);
  }
  // Not while recipes are being sent, a review is waiting, or the first screen has recipes to tidy.
  assert.equal(everythingPantry(T, st({ stage: 'RUNNING', busy: true }), messy), null);
  assert.equal(everythingPantry(T, st({ stage: 'REVIEW', cleanRows: [row] }), messy), null);
  assert.equal(everythingPantry(T, st({ stage: 'DONE', busy: true }), messy), null);
  assert.equal(everythingPantry(T, st({ stage: 'PICK', plan: { ...noPlan, cleanUp: [row.recipe] } }), messy), null);
  assert.equal(everythingPantry(T, st({ stage: 'PICK', loaded: false }), messy), null);
  // A pantry with nothing to change: no step at all. A family or group box (no pantry): none either.
  assert.equal(everythingPantry(T, st({}), tidy), null);
  assert.equal(everythingPantry(T, st({}), []), null);
  assert.equal(everythingPantry(T, st({}), null), null);
  // Once applied, the step stays for its Undo even with nothing left to change.
  const after = everythingPantry(T, st({}), tidy, { n, undone: null });
  assert.equal(after.plan, null);
  assert.equal(after.line, null);
  assert.equal(after.undo, T.EverythingPantryWords.undo);
  // The first screen says the pantry comes last only where there is one.
  assert.match(everythingIntro(true).text, /Last, it offers the same clean-up for your pantry, free\.$/);
  assert.doesNotMatch(everythingIntro(false).text, /pantry/);
});

// ------------------------------------------------------------------------------------------------ in the background
// Tidy in the background (Todd 2026-12-02): 50 or more recipes go to the `tidyBatch` callable as one job, through the
// app's core (tidy/tidyBatch.ts), the website's callable and its consent sheet; fewer, or a server without tidyBatch,
// the instant aiRequest way.

/** The tidyBatch callable, mocked: a job per box; ready on the second status; Organize answers Dinner. */
function batchServer() {
  const jobs = new Map();
  let n = 0;
  return (data) => {
    const j = jobs.get(data.box);
    const summary = (x) => ({ state: x.state, jobId: x.jobId, tool: x.tool, meta: x.meta, recipes: new Set(x.items.flatMap((it) => it.recipes.map((r) => r.id))).size,
      requests: x.items.length, charged: x.items.length * 3, givenBack: 0, unit: 'actions', startedAt: '2026-12-02T12:00:00.000Z', canceled: false });
    switch (data.step) {
      case 'begin': {
        const x = { jobId: `job${++n}`, tool: data.tool, meta: data.meta, state: 'building', items: [], checks: 0 };
        jobs.set(data.box, x);
        return { ok: true, jobId: x.jobId, maxPerAdd: 40 };
      }
      case 'add':
        j.items.push(...data.items.map((it, i) => ({ id: `o${j.items.length + i}`, ...it })));
        return { ok: true, requests: j.items.length };
      case 'start':
        j.state = 'submitted';
        return { ok: true, ...summary(j) };
      case 'status':
        if (!j) return { ok: true, state: 'none' };
        if (j.state === 'submitted' && ++j.checks >= 2) j.state = 'ready';
        return { ok: true, ...summary(j) };
      case 'results':
        return { ok: true, next: null, items: j.items.map((it) => ({ id: it.id, kind: it.kind, recipes: it.recipes, status: 'ok',
          answer: JSON.stringify({ kind: 'organize', recipes: JSON.parse(it.payload).recipes.map((x) => ({ id: x.id, courses: ['Dinner'], tags: [], cuisine: '' })) }) })) };
      case 'done':
        jobs.delete(data.box);
        return { ok: true };
      default:
        return { ok: false, reason: 'gone' };
    }
  };
}

function backgroundRunsOn(data, server, box = { kind: 'me' }) {
  const ai = aiOn(server);
  const auth = { signedInUser: new T.MutableStateFlow({ uid: 'me' }) };
  const background = T.backgroundOn({ raw: server.call, uid: () => 'me', box: T.boxKeyOf(box), gate: ai.gate, pollMs: 0 });
  return T.makeRuns(data, { auth, tidyAi: ai.tidyAi, everythingAi: ai.everythingAi, background });
}

test('50 or more recipes go to tidyBatch as one job; the waiting screen, then the same review; done clears it', { skip }, async () => {
  const list = Array.from({ length: 60 }, (_, i) => [soup(`r${i}`, `Soup ${String(i).padStart(2, '0')}`)]);
  const server = fakeServer({ extra: { tidyBatch: batchServer() } });
  const { organize } = backgroundRunsOn(myBox(list), server);
  await until(() => organize.state.value.readiness?.kind === 'Ready');
  assert.equal(organize.wayFor(organize.allNew()), 'background');
  assert.equal(organize.confirmText(organize.allNew()), T.TidyBatchWords.confirm(60, 9, false));
  assert.equal(organize.runAllNew(true), true);
  await until(() => organize.state.value.stage === 'WAITING' && organize.state.value.background?.phase === 'waiting');
  assert.equal(server.calls.filter((c) => c.name === 'aiRequest').length, 0);
  const steps = server.calls.filter((c) => c.name === 'tidyBatch').map((c) => c.data.step);
  assert.deepEqual(steps.filter((x) => x !== 'status'), ['begin', 'add', 'start']);
  const add = server.calls.find((c) => c.name === 'tidyBatch' && c.data.step === 'add').data;
  assert.equal(add.box, 'mine');
  assert.deepEqual(add.items.map((it) => [it.kind, it.recipes.length]), [['organize', 20], ['organize', 20], ['organize', 20]]);
  assert.ok(add.items[0].recipes.every((r) => typeof r.fp === 'string' && r.fp.length > 0));
  await organize.checkBackground();
  assert.equal(organize.state.value.stage, 'WAITING');
  await organize.checkBackground();
  assert.equal(organize.state.value.stage, 'REVIEW');
  assert.equal(organize.state.value.rows.length, 60);
  assert.deepEqual(organize.state.value.ready, { jobId: 'job1', givenBack: 0, unit: 'actions', canceled: false });
  organize.applyAccepted();
  assert.equal(organize.state.value.stage, 'DONE');
  await until(() => server.calls.some((c) => c.name === 'tidyBatch' && c.data.step === 'done'));
});

test('a server without tidyBatch, or fewer than 50 recipes: the instant way', { skip }, async () => {
  const list = Array.from({ length: 55 }, (_, i) => [soup(`r${i}`, `Soup ${String(i).padStart(2, '0')}`)]);
  const server = fakeServer(); // tidyBatch answers not-found
  const { organize } = backgroundRunsOn(myBox(list), server);
  await until(() => organize.state.value.readiness?.kind === 'Ready');
  assert.equal(organize.runAllNew(true), true);
  await until(() => organize.state.value.stage === 'REVIEW');
  assert.equal(server.calls.filter((c) => c.name === 'aiRequest').length, 3);

  const few = fakeServer({ extra: { tidyBatch: batchServer() } });
  const small = backgroundRunsOn(myBox(list.slice(0, 49)), few).organize;
  await until(() => small.state.value.readiness?.kind === 'Ready');
  assert.equal(small.wayFor(small.allNew()), 'instant');
  small.runAllNew(true);
  await until(() => small.state.value.stage === 'REVIEW');
  assert.deepEqual(few.calls.filter((c) => c.name === 'tidyBatch').map((c) => c.data.step).filter((x) => x !== 'status'), []);
});

test('the server names boxes as the app does', { skip }, () => {
  assert.equal(T.boxKeyOf({ kind: 'me' }), 'mine');
  assert.equal(T.boxKeyOf({ kind: 'family', id: 'fam1' }), 'family_fam1');
  assert.equal(T.boxKeyOf({ kind: 'group', id: 'g/2' }), 'group_g2');
  assert.equal(T.TIDY_BATCH_MIN_RECIPES, 50);
});
