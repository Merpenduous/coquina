// Add a recipe on the website, against the app's core (coquina-core.ref; CI clones it into web/.core; skipped without):
//   - Snap a cookbook page / Scan a handwritten card ask aiRequest exactly as the app's SnapScreen (kind scan, the core's
//     SnapText payload, a requestId, the app's deadline), through the same gate (the AI consent first, no actions left,
//     the server's refusals), and the answer reads as the app reads it;
//   - the duplicate warning before saving is the core's DuplicateChecker, on the website's own recipe fields.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { importWithCore } from './core_bundle.js';
import { newRecipeFields, ingredientsFromText, stepsFromText } from '../src/model.js';

const AI = await importWithCore('src/ai_core.js');
const ADD = await importWithCore('src/add_core.js');
const skip = AI === null || ADD === null ? 'the app core (coquina-core.ref) is not here' : false;

const LEDGER = { used: 0, limit: 10, remaining: 10, plus: false, source: null, ledger: true, balance: 10 };
const PHOTO = 'A'.repeat(400); // a base64 JPEG as the page makes it (snap_photo.js)
const ANSWER = {
  title: 'GRANDMA\'S BISCUITS', servings: 'Makes 8', prepTime: '10 minutes', cookTime: '12 minutes', source: 'Recipe by: June',
  ingredients: [{ text: '2 cups flour' }, { text: '1 tbsp baking powder', unsure: true }, { text: '3/4 cup milk' }],
  steps: [{ text: 'Heat the oven to 450F.' }, { text: 'Mix, cut out and bake 12 minutes.' }],
  notes: 'Best warm.', unclear: ['the oven temperature'], tags: ['Breads', 'V'],
};

function server(answer) {
  const calls = [];
  const raw = async (name, data, ms) => {
    calls.push({ name, data, ms });
    if (name === 'getQuota') return LEDGER;
    return typeof answer === 'function' ? answer(data) : answer;
  };
  return { raw, calls, asks: () => calls.filter((c) => c.name === 'aiRequest') };
}
function webAi(srv, { consented = true, askConsent = null } = {}) {
  let n = 0;
  return AI.makeWebAi({
    raw: srv.raw, uid: () => 'u1', retryDelays: [], newRequestId: () => `req-${++n}`, askConsent,
    agreementsRemote: { read: async () => (consented ? { aiConsentVersion: 1 } : {}), write: async () => {} },
  });
}

test('Snap asks aiRequest exactly as the app: kind scan, the SnapText payload, a requestId, the app\'s deadline', { skip }, async () => {
  for (const mode of ['cookbook', 'handwritten']) {
    const web = server({ ok: true, text: JSON.stringify(ANSWER), remaining: 8 });
    const r = await ADD.snapAsk(webAi(web).gate, mode, [PHOTO, PHOTO]);
    assert.equal(r.kind, 'draft');
    // The app's own request: its FunctionsAiGateway (services/cloud.ts) asked SCAN with SnapText.payload. The website
    // has no on-device reader, so the text beside the photos is empty (the server reads the photos themselves).
    const app = [];
    const gw = new AI.FunctionsAiGateway(async (name, data, secs) => { app.push({ name, data, ms: secs * 1000 }); return { ok: true, text: '{}' }; },
      () => true, { retryDelays: [], newRequestId: () => 'req-1' });
    await gw.ask('SCAN', ADD.SnapText.payload(mode, '', [PHOTO, PHOTO]));
    assert.deepEqual(web.asks(), app);
    assert.equal(web.asks()[0].data.kind, 'scan');
    assert.deepEqual(JSON.parse(web.asks()[0].data.payload), { mode, text: '', images: [{ mediaType: 'image/jpeg', data: PHOTO }, { mediaType: 'image/jpeg', data: PHOTO }] });
  }
});

test('at most three photos are sent, as the app (and the server) allow', { skip }, async () => {
  const srv = server({ ok: true, text: JSON.stringify(ANSWER) });
  await ADD.snapAsk(webAi(srv).gate, 'cookbook', [PHOTO, PHOTO, PHOTO, PHOTO]);
  assert.equal(JSON.parse(srv.asks()[0].data.payload).images.length, 3);
});

test('the scan answer fills the Add form as the app\'s check screen: [?] marks, Check notes, credit, tags, courses', { skip }, async () => {
  const r = await ADD.snapAsk(webAi(server({ ok: true, text: JSON.stringify(ANSWER) })).gate, 'cookbook', [PHOTO]);
  const want = ADD.SnapText.fromAnswer(JSON.stringify(ANSWER));
  assert.equal(r.src.title, "Grandma's Biscuits");
  assert.deepEqual(r.src.ingredients, want.draft.ingredients);
  assert.equal(r.src.ingredients[1], '1 tbsp baking powder [?]');
  assert.deepEqual(r.src.steps.map((s) => s.text), want.draft.steps);
  assert.equal(r.src.servings, 8);
  assert.equal(r.src.prepMinutes, 10);
  assert.equal(r.src.cookMinutes, 12);
  assert.equal(r.src.notes, want.notes);
  assert.match(r.src.notes, /^Best warm\.\n\nCheck: the oven temperature; the line marked \[\?\]\.$/);
  assert.equal(r.src.sourceName, 'June');
  assert.deepEqual(r.src.tags, want.tags);
  assert.deepEqual(r.src.courses, want.courses);
});

test('the gate is the app\'s: the AI consent first (Not now sends nothing); refusals and odd answers in the app\'s words', { skip }, async () => {
  const srv = server({ ok: true, text: JSON.stringify(ANSWER) });
  let asked = 0;
  const no = await ADD.snapAsk(webAi(srv, { consented: false, askConsent: async () => { asked++; return false; } }).gate, 'cookbook', [PHOTO]);
  assert.equal(asked, 1);
  assert.equal(srv.asks().length, 0);
  assert.deepEqual(no, { kind: 'message', text: 'Advanced features are off until you allow them. Nothing was sent.' });

  const notJson = await ADD.snapAsk(webAi(server({ ok: true, text: 'not json' })).gate, 'cookbook', [PHOTO]);
  assert.deepEqual(notJson, { kind: 'message', text: "Couldn't make a recipe from that. Try a clearer photo." });
  const empty = await ADD.snapAsk(webAi(server({ ok: true, text: '{"title":"x","ingredients":[],"steps":[]}' })).gate, 'cookbook', [PHOTO]);
  assert.deepEqual(empty, { kind: 'message', text: 'No recipe found in the photo. Try a closer, brighter photo.' });
  const limit = await ADD.snapAsk(webAi(server(() => { throw Object.assign(new Error('x'), { code: 'functions/resource-exhausted', details: { reason: 'daily' } }); })).gate, 'cookbook', [PHOTO]);
  assert.equal(limit.kind, 'message');
  assert.ok(limit.text.length > 0);
});

// ------------------------------------------------------------------------------------------------ duplicates

const NOW = 1700000000000;
/** A recipe as the website's Add form saves it (model.js newRecipeFields), with an id when it is in the box. */
const saved = (id, o) => ({ id, ...newRecipeFields({ ingredients: ingredientsFromText(o.ings || ''), steps: stepsFromText('Cook.'), ...o }, NOW) });

test('duplicates: the same page (scheme, www, query, trailing slash ignored), the same title, a near title with the same ingredients', { skip }, () => {
  const box = [
    saved('a', { title: 'Lemon Bars', sourceUrl: 'https://www.bakes.test/lemon-bars/', ings: '1 cup flour\n2 lemons\n1 cup sugar' }),
    saved('b', { title: 'Chicken Soup', ings: '1 chicken\n2 carrots\n1 onion\n6 cups water' }),
    saved('c', { title: 'Grandma\'s Pancakes', ings: '2 cups flour\n2 eggs\n1 cup milk' }),
    { ...saved('d', { title: 'Deleted Pie', ings: '1 crust' }), isDeleted: true },
  ];
  const ask = (o) => ADD.duplicateOf(newRecipeFields({ ingredients: ingredientsFromText(o.ings || ''), steps: [], ...o }, NOW), box);
  assert.deepEqual(ask({ title: 'Lemon squares', sourceUrl: 'http://bakes.test/lemon-bars?utm=x' }), { id: 'a', title: 'Lemon Bars', reason: 'SAME_SOURCE_URL' });
  assert.deepEqual(ask({ title: '  chicken   SOUP!! ' }), { id: 'b', title: 'Chicken Soup', reason: 'SAME_TITLE' });
  assert.deepEqual(ask({ title: 'Pancakes Grandma', ings: '2 cups flour\n3 eggs\n1 cup milk' }), { id: 'c', title: 'Grandma\'s Pancakes', reason: 'SIMILAR_TITLE_AND_INGREDIENTS' });
  assert.equal(ask({ title: 'Pancakes Grandma', ings: '1 cup rice' }), null);
  assert.equal(ask({ title: 'Deleted Pie', ings: '1 crust' }), null, 'a deleted recipe is not in the box');
  assert.equal(ADD.duplicateLine({ title: 'Lemon Bars', reason: 'SAME_SOURCE_URL' }), 'You already saved this page as “Lemon Bars”. Save it anyway?');
  assert.equal(ADD.duplicateLine({ title: 'Chicken Soup', reason: 'SAME_TITLE' }), 'This looks like “Chicken Soup”. Save it anyway?');
});

test('duplicates match the core\'s DuplicateChecker.find on the recipe the app itself builds (draftToRecipe), case by case', { skip }, () => {
  const { DuplicateChecker, draftToRecipe } = ADD;
  const box = [
    saved('a', { title: 'Lemon Bars', sourceUrl: 'https://www.bakes.test/lemon-bars/', ings: '1 cup flour\n2 lemons\n1 cup sugar' }),
    saved('b', { title: 'Chicken Soup', ings: '1 chicken\n2 carrots\n1 onion\n6 cups water' }),
    saved('c', { title: 'Beef stew', sourceUrl: 'https://stew.test/recipe?id=1', ings: '1 lb beef\n2 potatoes\n1 onion' }),
    { id: 'e', title: 'Old app recipe', sourceUrl: null, ingredients: [{ raw: '1 cup rice', name: 'rice' }] }, // a sparse doc
  ];
  const cands = [
    { title: 'Lemon bars', sourceUrl: 'https://bakes.test/lemon-bars' }, { title: 'Soup, chicken' }, { title: 'Chicken soup' },
    { title: 'Beef stew', sourceUrl: 'https://stew.test/recipe?id=2' }, { title: 'Stew', sourceUrl: 'https://stew.test/recipe?id=2' },
    { title: 'Beef Stew Classic', ings: '1 lb beef\n2 potatoes\n1 onion' }, { title: 'Old App Recipe' }, { title: 'Brand new' },
  ];
  for (const o of cands) {
    const fields = newRecipeFields({ ingredients: ingredientsFromText(o.ings || ''), steps: [], ...o }, NOW);
    // The app's Check screen: DuplicateChecker.find(base, data.recipes.all()) with base = draftToRecipe(draft, extras).
    const lines = (o.ings || '').split('\n').filter(Boolean);
    const base = draftToRecipe({ title: o.title, description: '', servings: null, yieldText: null, prepMinutes: null, cookMinutes: null,
      totalMinutes: null, ingredients: lines, steps: [] }, { sourceUrl: o.sourceUrl ?? null });
    const core = DuplicateChecker.find(base, box.map((d) => ADD.coreRecipeOf(d)));
    const web = ADD.duplicateOf(fields, box);
    assert.deepEqual(web, core && { id: core.existing.id, title: core.existing.title, reason: core.reason }, o.title);
  }
});
