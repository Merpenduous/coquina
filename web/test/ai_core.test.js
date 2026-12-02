// The website's recipe-page advanced features (ai_core.js) on the app's own core, with the server mocked: the requests
// are the app's (aiRequest, same kinds, payloads, requestId and deadline), the gate is the app's (no actions left, the
// AI consent first), refusals read as in the app, and what gets saved is what the app saves. Needs the app's core
// (coquina-core.ref; CI clones it into web/.core); skipped without it locally.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { importWithCore } from './core_bundle.js';

const AI = await importWithCore('src/ai_core.js');
const skip = AI === null ? 'the app core (coquina-core.ref) is not here' : false;

const LEDGER = { used: 0, limit: 10, remaining: 10, plus: false, source: null, ledger: true, balance: 10 };
const ing = (raw, name, o = {}) => ({ raw, name, amount: null, unit: null, unitText: null, note: null, section: null, ...o });

/** A mocked server: getQuota answers [quota]; aiRequest answers by kind from [answers] (a function or a value). */
function server({ quota = LEDGER, answers = {} } = {}) {
  const calls = [];
  const raw = async (name, data, ms) => {
    calls.push({ name, data, ms });
    if (name === 'getQuota') return quota;
    const a = answers[data.kind];
    if (a === undefined) throw Object.assign(new Error('unexpected'), { code: 'functions/internal' });
    return typeof a === 'function' ? a(data) : a;
  };
  return { raw, calls, asks: () => calls.filter((c) => c.name === 'aiRequest') };
}

/** The web's AI, already agreed to (users/{uid} aiConsentVersion 1), unless [consented] is false. */
function webAi(srv, { consented = true, askConsent = null, onOutOfActions = null, writes = [] } = {}) {
  let n = 0;
  return AI.makeWebAi({
    raw: srv.raw,
    uid: () => 'u1',
    agreementsRemote: { read: async () => (consented ? { aiConsentVersion: 1 } : {}), write: async (uid, a) => { writes.push([uid, a.versionField, a.version, a.atField]); } },
    askConsent,
    onOutOfActions,
    retryDelays: [],
    newRequestId: () => `req-${++n}`,
  });
}

const soup = {
  id: 'r1', title: 'Onion soup', _ts: { title: 1 }, _m: 5, tidy: { cleanup: 7 },
  ingredients: [ing('2 cups stock', 'stock', { amount: { min: 2, max: null }, unit: 'CUP' }), ing('Advertisement', 'Advertisement'), ing('1 onion', 'onion')],
  steps: [{ text: 'Chop the onion.' }, { text: 'Jump to Recipe' }, { text: 'Simmer with the stock for 20 minutes.' }, { text: 'Serve.' }],
};
const SOUP_PAYLOAD = '{"title":"Onion soup","ingredients":["2 cups stock","1 onion"],"steps":["Chop the onion.","Simmer with the stock for 20 minutes.","Serve."]}';
const ONE_STEP = { ok: true, text: JSON.stringify({ steps: ['Chop the onion and simmer it in the stock for 20 minutes.'] }), remaining: 9 };

test('Simplify asks aiRequest exactly as the app: kind simplify, the cleaned copy, a requestId, 190 s', { skip }, async () => {
  const srv = server({ answers: { simplify: ONE_STEP } });
  const steps = await AI.simplifyRecipe(webAi(srv).recipeAi, soup, 'simplify');
  assert.deepEqual(srv.calls.map((c) => c.name), ['getQuota', 'aiRequest']);
  assert.deepEqual(srv.asks()[0], { name: 'aiRequest', data: { kind: 'simplify', payload: SOUP_PAYLOAD, requestId: 'req-1' }, ms: 190000 });
  // Linked back to the recipe's own ingredients (by position in the recipe, junk line included), every field written.
  assert.deepEqual(steps, [{ text: 'Chop the onion and simmer it in the stock for 20 minutes.', section: null, ingredientRefs: [0, 2], detail: 'stock, onion', highlights: [] }]);
});

test('Aggressive and Ruthless are the server\'s pass 2 and 3 on the original steps, one ask each', { skip }, async () => {
  for (const [s, pass] of [['aggressive', 2], ['ruthless', 3]]) {
    const srv = server({ answers: { simplify: ONE_STEP } });
    await AI.simplifyRecipe(webAi(srv).recipeAi, soup, s);
    assert.equal(srv.asks().length, 1);
    assert.equal(srv.asks()[0].data.payload, `${SOUP_PAYLOAD.slice(0, -1)},"pass":${pass}}`);
  }
  // A pass that changed nothing gives null (the page says it couldn't, and nothing is saved).
  const same = server({ answers: { simplify: { ok: true, text: JSON.stringify({ steps: ['Chop the onion.', 'Simmer with the stock for 20 minutes.', 'Serve.'] }) } } });
  assert.equal(await AI.simplifyRecipe(webAi(same).recipeAi, soup, 'ruthless'), null);
});

test('the AI consent comes first: Not now sends nothing; Allow is kept on the account and then asks', { skip }, async () => {
  const srv = server({ answers: { standardize: { ok: true, text: '{"unchanged":true}', counted: false } } });
  let asked = 0;
  const no = webAi(srv, { consented: false, askConsent: async () => { asked++; return false; } });
  const a = await AI.standardizeRecipe(no.recipeAi, soup);
  assert.deepEqual(a, { kind: 'failed', message: 'Advanced features are off until you allow them. Nothing was sent.' });
  assert.equal(asked, 1);
  assert.equal(srv.asks().length, 0);

  const writes = [];
  const yes = webAi(srv, { consented: false, askConsent: async () => true, writes });
  assert.deepEqual(await AI.standardizeRecipe(yes.recipeAi, soup), { kind: 'unchanged' });
  assert.deepEqual(writes, [['u1', 'aiConsentVersion', 1, 'aiConsentAt']]);
  assert.equal(srv.asks().length, 1);
});

test('no actions left: nothing is sent and Your actions is offered (the family allowlist is never stopped here)', { skip }, async () => {
  const empty = server({ quota: { ...LEDGER, remaining: 0, limit: 0, balance: 0 }, answers: { standardize: { ok: true, text: '{"unchanged":true}' } } });
  let out = 0;
  const a = await AI.standardizeRecipe(webAi(empty, { onOutOfActions: () => { out++; } }).recipeAi, soup);
  assert.equal(a.kind, 'failed');
  assert.match(a.message, /need actions/);
  assert.equal(out, 1);
  assert.equal(empty.asks().length, 0);
  const family = server({ quota: { used: 3, limit: 50, plus: true, source: 'family', ledger: true, balance: 0 }, answers: { standardize: { ok: true, text: '{"unchanged":true}' } } });
  assert.deepEqual(await AI.standardizeRecipe(webAi(family).recipeAi, soup), { kind: 'unchanged' });
  assert.equal(family.asks().length, 1);
});

test('the server decides the rest: the family owner\'s switch, the tester cap, a down model read as in the app', { skip }, async () => {
  const off = server({ answers: { standardize: { ok: false, reason: 'familyOff', message: "Your family's owner has turned advanced features off for you.", counted: false } } });
  assert.deepEqual(await AI.standardizeRecipe(webAi(off).recipeAi, soup), { kind: 'failed', message: "Your family's owner has turned advanced features off for you." });
  const cap = server({ answers: { standardize: { ok: false, reason: 'limit', message: 'Testing is paused until December 1.', counted: false, resetsOn: '2026-12-01' } } });
  assert.deepEqual(await AI.standardizeRecipe(webAi(cap).recipeAi, soup), { kind: 'failed', message: 'Testing is paused until December 1.' });
  const down = server({ answers: { standardize: () => { throw Object.assign(new Error('x'), { code: 'functions/unavailable', details: { reason: 'model' } }); } } });
  const a = await AI.standardizeRecipe(webAi(down).recipeAi, soup);
  assert.match(a.message, /aren't answering right now/);
  // Simplify falls back to the kitchen rules when the server can't help, as the app's AiBackedRecipeAi does.
  const s = await AI.simplifyRecipe(webAi(off).recipeAi, soup, 'simplify');
  assert.ok(Array.isArray(s) && s.length > 0);
});

test('a connection blip is tried again with the same requestId (never charged twice)', { skip }, async () => {
  let n = 0;
  const srv = server({ answers: { simplify: () => { if (++n === 1) throw Object.assign(new Error('x'), { code: 'functions/unavailable' }); return ONE_STEP; } } });
  const ai = AI.makeWebAi({ raw: srv.raw, uid: () => 'u1', agreementsRemote: { read: async () => ({ aiConsentVersion: 1 }), write: async () => {} }, retryDelays: [0], newRequestId: () => 'same' });
  await AI.simplifyRecipe(ai.recipeAi, soup, 'simplify');
  assert.deepEqual(srv.asks().map((c) => c.data.requestId), ['same', 'same']);
});

test('Standardize: kind standardize, the review, then the saved fields (and Undo puts the list back)', { skip }, async () => {
  const doc = { id: 'r2', title: 'Soup', ingredients: [ing('1 onion', 'onion'), ing('2 c. stock', 'stock')], steps: [{ text: 'Simmer stock.' }, { text: 'Add onion.' }], simplifiedSteps: [{ text: 'Simmer stock, add onion.' }] };
  const srv = server({ answers: { standardize: { ok: true, text: JSON.stringify({ ingredients: [{ from: 1, line: '2 cups stock' }, { from: 0, line: '1 onion' }], changes: ['Put in step order'] }), remaining: 8 } } });
  const a = await AI.standardizeRecipe(webAi(srv).recipeAi, doc);
  assert.deepEqual(srv.asks()[0].data, { kind: 'standardize', payload: '{"title":"Soup","ingredients":["1 onion","2 c. stock"],"steps":["Simmer stock.","Add onion."]}', requestId: 'req-1' });
  assert.deepEqual(a, { kind: 'ok', lines: [{ before: '2 c. stock', after: '2 cups stock', from: 1 }, { before: '1 onion', after: '1 onion', from: 0 }], changes: ['Put in step order'] });
  const f = AI.standardizedFields(doc, a.lines);
  assert.deepEqual(Object.keys(f), ['ingredients', 'steps', 'simplifiedSteps']);
  assert.deepEqual(f.ingredients.map((i) => [i.raw, i.amount, i.unit]), [['2 cups stock', { min: 2, max: null }, 'CUP'], ['1 onion', null, null]]);
  assert.deepEqual(f.steps.map((s) => s.ingredientRefs), [[0], [1]]); // links redone against the new order
  assert.deepEqual(f.simplifiedSteps.map((s) => s.ingredientRefs), [[0, 1]]);
  const back = AI.restoredFields({ ...doc, ...f }, doc.ingredients);
  assert.deepEqual(back.ingredients.map((i) => i.raw), ['1 onion', '2 c. stock']);
  assert.deepEqual(back.steps.map((s) => s.ingredientRefs), [[1], [0]]);
});

test('Adapt: kind adapt with the preferences, a "partly" answer paid on Save (adaptsave + its token), a NEW copy', { skip }, async () => {
  const doc = { id: 'r3', title: 'Beef chili', notes: 'Family favourite.', tags: ['Chili', 'Gluten-free'], servings: 6, photoRef: null,
    ingredients: [ing('1 lb ground beef', 'ground beef'), ing('1 can beans', 'beans')], steps: [{ text: 'Brown the beef.' }, { text: 'Add the beans.' }] };
  const partly = { verdict: 'partly', title: 'Turkey chili', ingredients: ['1 lb ground turkey', '1 can beans'], steps: ['Brown the turkey.', 'Add the beans.'], changes: ['Beef became turkey'], unmetPreferences: ['No beans'], reason: 'Beans are the base.', saveToken: 'tok-9' };
  const srv = server({ answers: { adapt: { ok: true, text: JSON.stringify(partly), counted: false, remaining: 10 }, adaptsave: { ok: true, text: '{"kind":"adaptsave","saved":true}', remaining: 9 } } });
  const ai = webAi(srv);
  const prefs = ['Use turkey instead of beef', 'No beans'];
  const out = await AI.adaptAsk(ai.gate, doc, prefs);
  assert.deepEqual(srv.asks()[0].data, { kind: 'adapt', payload: '{"title":"Beef chili","ingredients":["1 lb ground beef","1 can beans"],"steps":["Brown the beef.","Add the beans."],"preferences":["Use turkey instead of beef","No beans"]}', requestId: 'req-1' });
  assert.equal(out.kind, 'review');
  assert.equal(AI.paysOnSave(out.answer), true);
  assert.equal(await AI.adaptPay(ai.gate, out.answer), null);
  assert.deepEqual(srv.asks()[1].data, { kind: 'adaptsave', payload: '{"token":"tok-9"}', requestId: 'req-2' });
  const f = AI.adaptCopyFields(doc, out.sent, out.answer, 1700000000000);
  assert.equal(f.id, undefined);
  assert.equal(f.title, 'Turkey chili (adapted)');
  assert.deepEqual(f.tags, ['Chili']); // diet tags are not carried over
  assert.equal(f.isDeleted, false);
  assert.equal(f.createdAt, 1700000000000);
  assert.equal(f.simplifiedSteps, null);
  assert.ok(f.notes.startsWith('Auto-adapted. Not for allergies or medical diets. Check every ingredient.'));
  assert.match(f.notes, /Not changed: No beans\./);
  assert.deepEqual(AI.adaptDiff(doc, out.answer).map((c) => c.after), ['Turkey chili', '1 lb ground turkey', 'Brown the turkey.']);
});

test('Adapt: "not", the consent refusal and the pre-check read as the app reads them; nothing paid', { skip }, async () => {
  const doc = { id: 'r4', title: 'Classic cheesecake', ingredients: [ing('2 lb cream cheese', 'cream cheese')], steps: [{ text: 'Bake.' }] };
  assert.equal(AI.adaptPreFlag(doc, ['No dairy']), 'No dairy');
  assert.equal(AI.adaptPreFlag(doc, ['Less spicy']), null);
  const not = server({ answers: { adapt: { ok: false, reason: 'notAdaptable', message: 'x', why: 'Cheese is the dish.', counted: false } } });
  assert.deepEqual(await AI.adaptAsk(webAi(not).gate, doc, ['No dairy']), { kind: 'notAdaptable', why: 'Cheese is the dish.' });
  const consent = server({ answers: { adapt: { ok: false, reason: 'consent', message: 'x', counted: false } } });
  assert.deepEqual(await AI.adaptAsk(webAi(consent).gate, doc, ['Less sugar']), { kind: 'consentAgain' });
  // An adaptable answer has no token: Save pays nothing more.
  assert.equal(await AI.adaptPay(webAi(not).gate, { verdict: 'adaptable', saveToken: null }), null);
});

test('the Adapt disclaimer record is the app\'s: users/{uid}/consents/adapt_v1 from this browser, once', { skip }, async () => {
  const docs = new Map();
  const storage = { m: new Map(), getItem(k) { return this.m.get(k) ?? null; }, setItem(k, v) { this.m.set(k, v); }, removeItem(k) { this.m.delete(k); } };
  const files = AI.browserFiles(storage);
  const consentRemote = { exists: async (u, id) => docs.has(`${u}/${id}`), create: async (u, id, f) => { docs.set(`${u}/${id}`, f); } };
  const ai = AI.makeWebAi({ raw: async () => ({}), uid: () => 'u1', files, consentRemote });
  assert.equal(await ai.consent.acceptedHere('u1'), false);
  await ai.consent.accept('u1');
  const rec = docs.get('u1/adapt_v1');
  assert.deepEqual(Object.keys(rec).sort(), ['appVersion', 'disclaimerVersion', 'platform', 'textHash']);
  assert.equal(rec.platform, 'other');
  assert.equal(rec.disclaimerVersion, 1);
  assert.match(rec.textHash, /^[0-9a-f]{64}$/);
  assert.equal(rec.appVersion, 'web');
  // With the site's build stamp (views/recipe_ai.js passes feedback.js webVersionText(webBuild)).
  const stamped = new Map();
  const stampedAi = AI.makeWebAi({ raw: async () => ({}), uid: () => 'u2', files: AI.browserFiles({ m: new Map(), getItem(k) { return this.m.get(k) ?? null; }, setItem(k, v) { this.m.set(k, v); }, removeItem(k) { this.m.delete(k); } }),
    consentRemote: { exists: async (u, id) => stamped.has(`${u}/${id}`), create: async (u, id, f) => { stamped.set(`${u}/${id}`, f); } }, version: 'web · build 202612021530' });
  await stampedAi.consent.accept('u2');
  assert.equal(stamped.get('u2/adapt_v1').appVersion, 'web · build 202612021530');
  // Remembered in this browser: a new page (a new store over the same storage) does not ask again.
  const again = AI.makeWebAi({ raw: async () => ({}), uid: () => 'u1', files, consentRemote });
  assert.equal(await again.consent.acceptedHere('u1'), true);
});

test('no Tidy up flags are written by these tools (the app\'s single-recipe Simplify / Standardize / Adapt set none)', { skip }, async () => {
  const srv = server({ answers: { simplify: ONE_STEP } });
  const steps = await AI.simplifyRecipe(webAi(srv).recipeAi, soup, 'simplify');
  // What the page writes for each: none carries `tidy`, and the recipe's own flags are left as they were.
  const doc = { id: 'r2', title: 'Soup', tidy: { cleanup: 1 }, ingredients: [ing('1 onion', 'onion')], steps: [{ text: 'Cook.' }] };
  const writes = [{ simplifiedSteps: steps }, AI.standardizedFields(doc, [{ before: '1 onion', after: '1 large onion', from: 0 }]),
    AI.adaptCopyFields(doc, ['Less salt'], { text: { title: 'Soup', ingredients: ['1 onion'], steps: ['Cook.'], changes: [] }, unmet: [] }, 1)];
  for (const w of writes) assert.equal('tidy' in w, false);
});

test('switches: the account\'s own, the family owner\'s per-member switch and the family-wide one; Adapt and Standardize are your own recipe\'s', { skip }, () => {
  const fam = { ownerUid: 'own', members: { own: {}, kid: {} }, advancedOffUids: ['kid'] };
  assert.equal(AI.advancedOn(null, [], 'kid'), true);
  assert.equal(AI.advancedOn({ enabled: false }, [], 'kid'), false);
  assert.equal(AI.advancedOn(null, [fam], 'kid'), false);
  assert.equal(AI.advancedOn(null, [fam], 'own'), true); // never the owner themself
  assert.equal(AI.advancedOn(null, [{ members: { own: {} }, advancedOff: true }], 'own'), false);
  const off = AI.advancedOffSet({ off: 'adapt,snap' });
  assert.equal(AI.adaptOffered({ advanced: true, off, own: true }), false);
  assert.equal(AI.adaptOffered({ advanced: true, off: AI.advancedOffSet(null), own: true }), true);
  assert.equal(AI.adaptOffered({ advanced: true, off: AI.advancedOffSet(null), own: false }), false);
  assert.equal(AI.standardizeOffered({ advanced: true, own: true, doc: { ingredients: [] } }), false);
  assert.equal(AI.standardizeOffered({ advanced: true, own: false, doc: soup }), false);
  assert.equal(AI.standardizeOffered({ advanced: true, own: true, doc: soup }), true);
  // Experience > Advanced features > "Simplify and standardize" off (coquina-app#176): no Simplify card, no Standardize.
  const simplifyOff = AI.advancedOffSet({ off: 'simplify' });
  assert.equal(AI.simplifyOffered({ advanced: true, off: simplifyOff }), false);
  assert.equal(AI.simplifyOffered({ advanced: true, off: AI.advancedOffSet(null) }), true);
  assert.equal(AI.simplifyOffered({ advanced: false, off: AI.advancedOffSet(null) }), false);
  assert.equal(AI.simplifyOffered({ advanced: true, off }), true, 'adapt and snap off leave Simplify on');
  assert.equal(AI.standardizeOffered({ advanced: true, off: simplifyOff, own: true, doc: soup }), false);
  assert.equal(AI.standardizeOffered({ advanced: true, off, own: true, doc: soup }), true);
  assert.equal(AI.adaptOffered({ advanced: true, off: simplifyOff, own: true }), true, 'Adapt has its own switch');
  assert.equal(AI.getActionsLink(null), null);
  assert.equal(AI.getActionsLink({ used: 0, limit: 0, plus: false, plusSource: 'NONE', usedToday: null, dailyLimit: null, balance: 0 }), 'button');
  assert.equal(AI.getActionsLink({ used: 0, limit: 5, plus: false, plusSource: 'NONE', usedToday: null, dailyLimit: null, balance: 5 }), 'link');
  assert.equal(AI.getActionsLink({ used: 0, limit: 5, plus: true, plusSource: 'FAMILY', usedToday: null, dailyLimit: null, balance: 0 }), null);
});

test('the card\'s words are the app\'s: "6 steps, down from 11", the strength that made them, Clearer steps', { skip }, () => {
  const doc = { id: 'r9', steps: Array.from({ length: 11 }, (_, i) => ({ text: `s${i}` })), simplifiedSteps: Array.from({ length: 6 }, (_, i) => ({ text: `t${i}` })) };
  assert.equal(AI.simplifyCardLine({ simplifying: false, simplified: true, doc, madeBy: null }), '6 steps, down from 11 · Original is one tap away');
  assert.equal(AI.simplifyCardLine({ simplifying: false, simplified: true, doc, madeBy: 'ruthless' }), 'Ruthless · 6 steps, down from 11 · Original is one tap away');
  assert.equal(AI.simplifyCardLine({ simplifying: true, simplified: true, doc, madeBy: null }), 'Working on it. This can take a minute or two.');
  assert.equal(AI.simplifyCardLine({ simplifying: false, simplified: false, doc, madeBy: null }), 'Fewest steps, same result');
  assert.equal(AI.simplifiedStepsLine(4, 4), 'Clearer steps · Original is one tap away');
  const json = AI.withSimplifiedBy('', 'r9', 'aggressive', doc.simplifiedSteps);
  assert.equal(AI.madeByOf(json, doc), 'aggressive');
  assert.equal(AI.madeByOf(json, { ...doc, simplifiedSteps: [{ text: 'other' }] }), null); // steps changed since
  assert.equal(AI.compareTitle(doc, 'aggressive'), 'Aggressive Simplify · 6 steps, from 11');
  assert.equal(AI.savedUsable(doc), true);
  assert.equal(AI.savedUsable({ steps: doc.steps, simplifiedSteps: doc.steps }), false); // stale: redone once
  assert.deepEqual(AI.SIMPLIFY_STRENGTHS.map((s) => s.label), ['Simplify', 'Aggressive Simplify', 'Ruthless Simplify']);
});

// AI economics review (Todd 2026-12-02): the Adapt price shown before the click is the server's (getQuota `costs`):
// 2 actions while Adapt runs on Opus, 1 once config/ai moves it to Sonnet; the app's words.
test('Adapt shows the server\'s price before the click (Opus 2, Sonnet 1, older server 2)', { skip }, async () => {
  const opus = await webAi(server({ quota: { ...LEDGER, costs: { adapt: 2, scan: 2, learnformat: 0 } } })).gate.remaining();
  assert.equal(AI.ActionCosts.of(opus, 'adapt'), 2);
  assert.equal(AI.AdaptWords.intro(AI.ActionCosts.of(opus, 'adapt')),
    "Pick what to change, or type your own. Coquina rewrites the ingredients and steps and saves a new copy. The original stays as it is. Adapt: 2 actions, none if it can't be adapted.");
  assert.equal(AI.AdaptWords.paysOnSave(2), 'Saving uses 2 actions. Cancel costs nothing.');
  const sonnet = await webAi(server({ quota: { ...LEDGER, costs: { adapt: 1 } } })).gate.remaining();
  assert.match(AI.AdaptWords.intro(AI.ActionCosts.of(sonnet, 'adapt')), /Adapt: 1 action, none/);
  const old = await webAi(server()).gate.remaining();
  assert.equal(AI.ActionCosts.of(old, 'adapt'), 2);
  assert.equal(AI.ActionCosts.of(null, 'adapt'), 2);
});

// Packs-only economics (Todd 2026-12-02): Snap is 2 actions, 3 for three photos while it runs on Opus; the app's words.
test('Snap shows the server\'s price before the click', { skip }, async () => {
  const opus = await webAi(server({ quota: { ...LEDGER, costs: { scan: 2, scan3: 3 } } })).gate.remaining();
  assert.equal(AI.SnapWords.handwritten(AI.ActionCosts.snapWords(opus)),
    'Claude reads the handwriting: 2 actions (3 for three photos). Up to 3 photos: front and back.');
  const sonnet = await webAi(server({ quota: { ...LEDGER, costs: { scan: 2, scan3: 2 } } })).gate.remaining();
  assert.equal(AI.SnapWords.cookbook(AI.ActionCosts.snapWords(sonnet)),
    'Claude reads the page and lays out the recipe: 2 actions. Up to 3 photos: two pages is fine.');
});
