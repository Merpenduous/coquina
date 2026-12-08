// Unit tests for lib/model.js: the real Claude path with a FAKE client (never the network), the stub gates and
// the WIF identity token provider. Run: npm test (in functions/).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const { AI_KINDS, ANTHROPIC, AI_FUNCTION_TIMEOUT_SECONDS, AI_MODELS, MODEL_PRICES } = require('../config');
const { KINDS } = require('../lib/aiKinds');
const model = require('../lib/model');

const { createModel, buildRequest, makeIdentityTokenProvider, realModelAllowed, METADATA_IDENTITY_URL } = model;

/** A good answer per kind, shaped as the schema requires. */
const SAMPLES = {
  simplify: { steps: [{ text: 'Heat the oven to 350°F.', detail: '', section: '' },
    { text: 'Mix the dry ingredients, then stir in the eggs.', detail: 'flour, salt, eggs', section: '' }] },
  ask: { answer: 'Rest the steak for five minutes before slicing.' },
  substitute: { substitute: 'Use plain yogurt in place of sour cream, one for one.' },
  tags: { tags: ['Dinner', 'Chicken', 'Under 30'] },
  remix: { title: 'Lemon herb version', note: 'Add lemon zest and swap parsley for basil.' },
  mealplan: { days: [{ day: 'Monday', recipe: 'Chicken soup', note: '' }] },
  cleanup: { note: 'Looks tidy already.' },
  mealtrain: { ideas: ['Baked ziti', 'Chicken and rice soup', 'Breakfast casserole'] },
  organize: { recipes: [{ id: 'r1', courses: ['Dinner'], tags: ['Soup'], cuisine: '' },
    { id: 'r2', courses: ['Breakfast', 'Snack'], tags: ['Baking'], cuisine: 'American' }] },
  tidy: { title: 'Pancakes', ingredients: ['1/2 c. flour', '2 eggs'], steps: ['Heat to 350°F.', 'Cook 10 minutes.'],
    changes: ['Fixed spelling.'] },
  tidybatch: { recipes: [{ id: 'a', title: 'Pancakes', ingredientEdits: [{ index: 1, text: '2 eggs' }], stepEdits: [],
    changes: ['Fixed spelling.'] }, { id: 'b', title: 'Toast', ingredientEdits: [], stepEdits: [], changes: [] }] },
  scan: { title: 'Gran Pie', servings: '8', prepTime: '20 minutes', cookTime: '40 minutes',
    totalTime: '', description: 'Gran made it every Sunday.', source: 'Gran', tags: ['Desserts'],
    ingredients: [{ text: '2 cups flour', unsure: false }],
    steps: [{ text: 'Bake 40 minutes.', unsure: true }], notes: '', unclear: ['the oven temperature'] },
  learnformat: { formatName: 'Cookbook Pro', container: 'json', extensions: ['ckb'], mustContain: ['"recipeList"'],
    recordsPath: 'recipeList', delimiter: '', recordStart: '', ingredientsHeading: '', stepsHeading: '',
    fields: { title: 'name', ingredients: 'items', steps: 'method', servings: '', totalMinutes: '', tags: '', photo: '',
      sourceUrl: '' }, ingredientSplit: '', stepSplit: '', recipes: [{ title: 'Soup', ingredients: ['1 onion'], steps: ['Cook.'] }] },
  // Todd's change (1.0.21): "Adapt to my preferences".
  adapt: { verdict: 'adaptable', reason: '', unmetPreferences: [], title: 'Chicken Chili', ingredients: ['1 lb ground chicken', '1 can beans'],
    steps: ['Brown the chicken to 165°F.', 'Add the beans and simmer 20 minutes.'], changes: ['Swapped the beef for chicken.'] },
  // Todd 2026-12-01 (item 8): Standardize ingredients.
  standardize: { ingredients: [{ from: 1, line: '2 eggs' }, { from: 0, line: '1/2 cup flour' }], changes: ['Wrote the units one way.'] },
  filecollections: { recipes: [{ id: 'a', path: 'Soups/Winter' }] },
  compare: { summary: 'Version 2 bakes longer.', differences: [{ point: 'Time', detail: 'Version 2 bakes 5 minutes longer.' }] },
  // Todd 2026-12-01: the barcode scanner's label read.
  label: { brand: "Hunt's", product: 'Diced Tomatoes', category: 'PANTRY' },
};

/** organize and tidy answers are checked against their payload, so they need a real one. */
const PAYLOADS = {
  organize: JSON.stringify({ courses: ['Breakfast', 'Lunch', 'Dinner', 'Snack', 'Dessert', 'Side'], recipes: [
    { id: 'r1', title: 'Chicken soup', ingredients: ['chicken'], steps: 4, tags: [], courses: [], cuisine: '' },
    { id: 'r2', title: 'Muffins', ingredients: ['flour'], steps: 3, tags: ['Baking'], courses: ['Snack'], cuisine: '' }] }),
  tidy: JSON.stringify({ title: 'pancaks', ingredients: ['1/2 c. flour', '2 egs'],
    steps: ['1. heat to 350 F', '2. cook <b>10</b> min'] }),
  tidybatch: JSON.stringify({ recipes: [{ id: 'a', title: 'Pancakes', ingredients: ['1/2 c. flour', '2 egs'],
    steps: ['Cook 10 min.'] }, { id: 'b', title: 'Toast', ingredients: ['1 slice bread'], steps: ['Toast it.'] }] }),
  scan: JSON.stringify({ mode: 'cookbook', text: 'Gran Pie 2 cups flour Bake 40 minutes' }),
  adapt: JSON.stringify({ title: 'Beef Chili', ingredients: ['1 lb ground beef', '1 can beans'],
    steps: ['Brown the beef.', 'Add the beans and simmer 20 minutes.'], preferences: ['Use chicken instead of beef'] }),
  standardize: JSON.stringify({ title: 'Pancakes', ingredients: ['½ C. flour', 'two eggs'], steps: ['Beat the eggs.', 'Stir in the flour.'] }),
  filecollections: JSON.stringify({ collections: [], recipes: [{ id: 'a', title: 'Soup', ingredients: [], tags: [], source: '' }] }),
  label: JSON.stringify({ images: [{ mediaType: 'image/jpeg', data: 'A'.repeat(200) }] }),
  compare: JSON.stringify({ recipes: [{ label: 'Version 1', title: 'Bread', ingredients: [], steps: ['Bake 30 minutes.'] }, { label: 'Version 2', title: 'Bread', ingredients: [], steps: ['Bake 35 minutes.'] }] }),
};
const payloadFor = (kind) => PAYLOADS[kind] || '{"title":"Soup"}';

function fakeClient(responder) {
  const calls = [];
  return {
    calls,
    beta: { messages: { create: async (req) => { calls.push(req); return responder(req); } } },
  };
}

function okResponse(body, extra = {}) {
  return {
    model: ANTHROPIC.model,
    stop_reason: 'end_turn',
    content: [{ type: 'thinking', thinking: '' }, { type: 'text', text: JSON.stringify(body) }],
    usage: { input_tokens: 100, output_tokens: 50 },
    ...extra,
  };
}

/** JS mirror of the app's AiBackedRecipeAi.parseSteps (ignoreUnknownKeys; stub -> null). */
function appParseSteps(text) {
  let obj;
  try { obj = JSON.parse(text); } catch { return null; }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return null;
  if (obj.stub === true) return null;
  if (!Array.isArray(obj.steps)) return null;
  const steps = obj.steps.map((el) => {
    if (typeof el === 'string') return el.trim() ? { text: el.trim() } : null;
    if (el && typeof el === 'object') {
      const t = typeof el.text === 'string' ? el.text.trim() : '';
      if (!t) return null;
      const d = typeof el.detail === 'string' && el.detail.trim() ? el.detail.trim() : null;
      return { text: t, detail: d };
    }
    return null;
  }).filter(Boolean);
  return steps.length ? steps : null;
}

test('every AI kind has a contract and a sample', () => {
  for (const kind of AI_KINDS) {
    assert.ok(KINDS[kind], kind);
    assert.ok(SAMPLES[kind], kind);
    assert.ok(model.matchesSchema(KINDS[kind].schema, SAMPLES[kind]), `${kind} sample matches its schema`);
  }
  assert.deepEqual(Object.keys(KINDS).sort(), [...AI_KINDS].sort());
});

for (const kind of AI_KINDS) {
  test(`real path (fake client): ${kind} returns the app's shape without stub`, async () => {
    const client = fakeClient(() => okResponse(SAMPLES[kind]));
    const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
    const text = await callModel(kind, payloadFor(kind));
    const body = JSON.parse(text);
    assert.equal(body.stub, undefined);
    assert.equal(body.kind, kind);
    // tidybatch answers are rebuilt into whole recipes (own tests below), so only the other kinds echo the sample.
    if (kind !== 'tidybatch') for (const [key, value] of Object.entries(SAMPLES[kind])) assert.deepEqual(body[key], value, key);
    assert.equal(client.calls.length, 1);
    if (kind === 'simplify') {
      const steps = appParseSteps(text);
      assert.equal(steps.length, 2);
      assert.equal(steps[0].detail, null); // "" detail -> no detail in the app
      assert.equal(steps[1].detail, 'flour, salt, eggs');
    }
  });
}

test('request shape follows the Opus 5.5 rules', () => {
  for (const kind of AI_KINDS) {
    const req = buildRequest(kind, '{"title":"Soup"}');
    // Todd 2026-12-01: Clean up and Organize on Haiku, Simplify and Standardize on Sonnet; 2026-12-02: Adapt, Snap and
    // learnformat on Opus by name, and anything unlisted on Sonnet.
    assert.equal(req.model, AI_MODELS[kind] || 'claude-sonnet-5-5');
    assert.equal(req.thinking, undefined, 'no thinking field: adaptive is the default');
    assert.equal(req.temperature, undefined);
    assert.equal(req.top_p, undefined);
    assert.equal(req.output_config.effort, 'low');
    assert.equal(req.output_config.format.type, 'json_schema');
    assert.deepEqual(req.output_config.format.schema, KINDS[kind].schema);
    assert.ok(req.max_tokens > 0 && req.max_tokens <= 16000, 'non-streaming: stay under ~16K');
    assert.equal(req.messages.length, 1);
    assert.equal(req.messages[0].role, 'user', 'no assistant prefill');
    if (kind === 'scan' || kind === 'label') {
      // Todd's change (app 1.0.10): a scan is content blocks (photos + the payload text); a label read too.
      assert.ok(Array.isArray(req.messages[0].content));
    } else {
      assert.match(req.messages[0].content, /^<payload>\n\{"title":"Soup"\}\n<\/payload>$/);
    }
    // 2026-12-01: one cached system block per kind (prompt caching)
    assert.equal(req.system.length, 1);
    assert.equal(req.system[0].type, 'text');
    assert.match(req.system[0].text, /data/);
    assert.deepEqual(req.system[0].cache_control, { type: 'ephemeral' });
    if (req.model === 'claude-haiku-5-5') {
      // Haiku has no server-side refusal fallback: the beta and the field are left out.
      assert.equal(req.fallbacks, undefined);
      assert.equal(req.betas, undefined);
    } else {
      assert.equal(req.fallbacks, 'default');
      assert.deepEqual(req.betas, ['server-side-fallback-2026-07-01']);
    }
  }
});

test('model routing (Todd 2026-12-01): the default per kind, an override, and every routed model is priced', () => {
  assert.equal(model.modelFor('tidy'), 'claude-haiku-5-5');
  assert.equal(model.modelFor('tidybatch'), 'claude-haiku-5-5');
  assert.equal(model.modelFor('organize'), 'claude-haiku-5-5');
  assert.equal(model.modelFor('simplify'), 'claude-sonnet-5-5');
  assert.equal(model.modelFor('standardize'), 'claude-sonnet-5-5');
  // AI economics review (Todd 2026-12-02): these stay on Opus by name; anything unlisted gets Sonnet, never Opus.
  for (const k of ['scan', 'adapt', 'learnformat']) assert.equal(model.modelFor(k), 'claude-opus-5-5');
  assert.equal(ANTHROPIC.model, 'claude-sonnet-5-5');
  assert.equal(model.modelFor('somenewkind'), 'claude-sonnet-5-5', 'a new kind cannot silently cost Opus prices');
  for (const k of AI_KINDS) assert.ok(MODEL_PRICES[model.modelFor(k)], `${k} runs on a priced model`);
  for (const id of Object.values(AI_MODELS)) assert.ok(MODEL_PRICES[id], `${id} has a price row`);
  // config/ai's override wins (lib/aiConfig.js modelFor with the settings)
  const aiConfig = require('../lib/aiConfig');
  assert.equal(aiConfig.modelFor('adapt', aiConfig.settingsFrom({ models: { adapt: 'claude-sonnet-5-5' } })), 'claude-sonnet-5-5');
  assert.equal(aiConfig.modelFor('adapt', aiConfig.settingsFrom({ models: { adapt: 'gpt-x' } })), 'claude-opus-5-5', 'unpriced ids are ignored');
  assert.equal(aiConfig.modelFor('adapt', null), 'claude-opus-5-5');
  assert.equal(buildRequest('simplify', '{"title":"Soup","steps":[]}', '', 'claude-opus-5-5').model, 'claude-opus-5-5');
});

test('callModel sends the model it is given, and onUsage reports the one that answered', async () => {
  const fake = fakeClient((req) => okResponse(SAMPLES.learnformat, { model: req.model }));
  const seen = [];
  const m = createModel({ clientFactory: () => fake, forceReal: true });
  await m.callModel('learnformat', '{}', (u) => seen.push(u.model), { model: 'claude-sonnet-5-5' });
  await m.callModel('learnformat', '{}', (u) => seen.push(u.model));
  assert.deepEqual(fake.calls.map((c) => c.model), ['claude-sonnet-5-5', 'claude-opus-5-5']);
  assert.deepEqual(seen, ['claude-sonnet-5-5', 'claude-opus-5-5']);
});

test('every schema object is closed (additionalProperties false, all keys required)', () => {
  const walk = (s) => {
    if (s.type === 'object') {
      assert.equal(s.additionalProperties, false);
      assert.deepEqual([...s.required].sort(), Object.keys(s.properties).sort());
      Object.values(s.properties).forEach(walk);
    } else if (s.type === 'array') walk(s.items);
  };
  for (const kind of AI_KINDS) walk(KINDS[kind].schema);
});

test('onUsage reports the paid tokens, also for an answer that is then refused; never for the stub', async () => {
  const seen = [];
  const ok = createModel({ clientFactory: () => fakeClient(() => okResponse(SAMPLES.learnformat)), forceReal: true });
  await ok.callModel('learnformat', '{}', (u) => seen.push(u));
  assert.deepEqual(seen, [{ model: ANTHROPIC.model, usage: { input_tokens: 100, output_tokens: 50 }, fallback: false }]);
  const refused = createModel({ clientFactory: () => fakeClient(() => ({ ...okResponse({}), stop_reason: 'refusal',
    content: [] })), forceReal: true });
  await assert.rejects(refused.callModel('learnformat', '{}', (u) => seen.push(u)));
  assert.equal(seen.length, 2, 'a refused call was still paid for');
  const stub = createModel({ clientFactory: () => { throw new Error('no client'); }, enabled: false, forceReal: true });
  await stub.callModel('learnformat', '{}', (u) => seen.push(u));
  assert.equal(seen.length, 2, 'the stub costs nothing');
});

test('refusal throws (index.js gives the help back)', async () => {
  const client = fakeClient(() => ({ ...okResponse({}), stop_reason: 'refusal', content: [],
    stop_details: { type: 'refusal', category: 'bio' } }));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('learnformat', '{}'), (e) => e.stopReason === 'refusal');
});

test('max_tokens throws', async () => {
  const client = fakeClient(() => ({ ...okResponse(SAMPLES.learnformat), stop_reason: 'max_tokens',
    content: [{ type: 'text', text: '{"answer":"Rest the st' }] }));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('learnformat', '{}'), (e) => e.stopReason === 'max_tokens');
});

test('network / API error throws', async () => {
  const client = fakeClient(() => { const e = new Error('overloaded'); e.status = 529; throw e; });
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('simplify', '{}'), /overloaded/);
});

test('answer that is not JSON, or misses a field, throws', async () => {
  let reply = { ...okResponse({}), content: [{ type: 'text', text: 'Sure! Here are the steps' }] };
  const client = fakeClient(() => reply);
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('simplify', '{}'), /not JSON/);
  reply = okResponse({ steps: [{ text: 'x' }] }); // detail missing
  await assert.rejects(callModel('simplify', '{}'), /schema/);
  reply = okResponse({ answer: 42 });
  await assert.rejects(callModel('learnformat', '{}'), /schema/);
});

test('a "stub" key in a real answer is dropped', async () => {
  const client = fakeClient(() => okResponse({ ...SAMPLES.learnformat, stub: true }));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  assert.equal(JSON.parse(await callModel('learnformat', '{}')).stub, undefined);
});

test('text after a fallback block is read by block type', async () => {
  const client = fakeClient(() => ({ ...okResponse(SAMPLES.learnformat), model: 'claude-opus-4-8',
    content: [{ type: 'fallback' }, { type: 'text', text: JSON.stringify(SAMPLES.learnformat) }] }));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  assert.equal(JSON.parse(await callModel('learnformat', '{}')).formatName, SAMPLES.learnformat.formatName);
});

test('client is created lazily, once per instance', async () => {
  let built = 0;
  const client = fakeClient(() => okResponse(SAMPLES.learnformat));
  const { callModel } = createModel({ clientFactory: () => { built += 1; return client; }, forceReal: true });
  assert.equal(built, 0);
  await callModel('learnformat', '{}');
  await callModel('learnformat', '{}');
  assert.equal(built, 1);
});

test('emulator mode returns the stub and never builds or calls the client', async () => {
  let built = 0;
  const { callModel } = createModel({ clientFactory: () => { built += 1; return fakeClient(() => okResponse({})); },
    env: { FUNCTIONS_EMULATOR: 'true', K_SERVICE: 'airequest' } });
  for (const kind of AI_KINDS) assert.equal(JSON.parse(await callModel(kind, '{}')).stub, true, kind);
  assert.equal(built, 0);
});

test('outside Cloud Functions (no K_SERVICE) returns the stub', async () => {
  let built = 0;
  const { callModel } = createModel({ clientFactory: () => { built += 1; return null; }, env: {} });
  assert.equal(JSON.parse(await callModel('learnformat', '{}')).stub, true);
  assert.equal(built, 0);
});

test('kill switch off returns the stub even in production', async () => {
  let built = 0;
  const { callModel } = createModel({ clientFactory: () => { built += 1; return null; },
    env: { K_SERVICE: 'airequest' }, enabled: false });
  assert.equal(JSON.parse(await callModel('simplify', '{}')).stub, true);
  assert.equal(built, 0);
  assert.equal(realModelAllowed({ K_SERVICE: 'x' }, true), true);
  assert.equal(realModelAllowed({ K_SERVICE: 'x', FUNCTIONS_EMULATOR: 'true' }, true), false);
  assert.equal(realModelAllowed({ K_SERVICE: 'x' }, false), false);
});

test('default callModel in this test process is the stub (no network)', async () => {
  assert.equal(JSON.parse(await model.callModel('learnformat', '{}')).stub, true);
  await assert.rejects(model.callModel('poem', '{}'), /No model route/);
});

test('identity token provider calls the metadata server with the right header and audience', async () => {
  const seen = [];
  let n = 0;
  const fakeFetch = async (url, init) => { seen.push({ url, init }); n += 1;
    return { ok: true, status: 200, text: async () => `token-${n}\n` }; };
  const provider = makeIdentityTokenProvider(fakeFetch);
  assert.equal(await provider(), 'token-1');
  assert.equal(await provider(), 'token-2', 'a fresh token per call');
  const u = new URL(seen[0].url);
  assert.equal(`${u.origin}${u.pathname}`, METADATA_IDENTITY_URL);
  assert.equal(u.searchParams.get('audience'), 'https://api.anthropic.com');
  assert.equal(u.searchParams.get('format'), 'full');
  assert.equal(seen[0].init.headers['Metadata-Flavor'], 'Google');
});

test('identity token provider throws on a non-OK or empty response', async () => {
  await assert.rejects(makeIdentityTokenProvider(async () => ({ ok: false, status: 404, text: async () => '' }))(),
    /HTTP 404/);
  await assert.rejects(makeIdentityTokenProvider(async () => ({ ok: true, status: 200, text: async () => ' ' }))(),
    /empty/);
});

test('no API key path: config holds only WIF ids, and the real client uses credentials', () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const src = fs.readFileSync(path.join(__dirname, '..', 'lib', 'model.js'), 'utf8');
  assert.doesNotMatch(src, /apiKey\s*:/);
  assert.doesNotMatch(src, /authToken\s*:/);
  assert.match(src, /credentials: oidcFederationProvider\(/);
  assert.equal(ANTHROPIC.apiKey, undefined);
  assert.match(ANTHROPIC.federationRuleId, /^fdrl_/);
  assert.match(ANTHROPIC.serviceAccountId, /^svac_/);
});

test('real SDK client builds with WIF credentials and ignores ANTHROPIC_API_KEY (no request sent)', () => {
  const Anthropic = require('@anthropic-ai/sdk');
  const { oidcFederationProvider } = require('@anthropic-ai/sdk/lib/credentials/oidc-federation');
  const saved = process.env.ANTHROPIC_API_KEY;
  process.env.ANTHROPIC_API_KEY = 'not-a-real-key';
  try {
    const c = new Anthropic({ baseURL: ANTHROPIC.baseURL, timeout: ANTHROPIC.timeoutMs, maxRetries: 2,
      credentials: oidcFederationProvider({ identityTokenProvider: async () => 'x',
        federationRuleId: ANTHROPIC.federationRuleId, organizationId: ANTHROPIC.organizationId,
        serviceAccountId: ANTHROPIC.serviceAccountId, baseURL: ANTHROPIC.baseURL, fetch }) });
    assert.equal(c.apiKey, null, 'explicit credentials win; the env key is not read');
    assert.equal(c.maxRetries, 2);
    assert.equal(typeof c.beta.messages.create, 'function');
  } finally {
    if (saved === undefined) delete process.env.ANTHROPIC_API_KEY; else process.env.ANTHROPIC_API_KEY = saved;
  }
});

test('function timeout covers the client timeout with retries', () => {
  assert.ok(AI_FUNCTION_TIMEOUT_SECONDS * 1000 > ANTHROPIC.timeoutMs * (ANTHROPIC.maxRetries + 1));
  // Worst case incl. identity fetch, token exchange and ~2 s of retry backoff still ends before the function is killed.
  assert.ok(AI_FUNCTION_TIMEOUT_SECONDS * 1000 > ANTHROPIC.timeoutMs * (ANTHROPIC.maxRetries + 1)
    + ANTHROPIC.identityTimeoutMs + ANTHROPIC.exchangeTimeoutMs + 2000);
});

test('token exchange fetch gets a timeout signal unless one is given', async () => {
  const seen = [];
  const f = model.withTimeout(async (url, init) => { seen.push(init); return { ok: true }; }, 1234);
  await f('https://api.anthropic.com/x', { method: 'POST' });
  assert.ok(seen[0].signal instanceof AbortSignal);
  assert.equal(seen[0].method, 'POST');
  const own = new AbortController().signal;
  await f('https://api.anthropic.com/x', { signal: own });
  assert.equal(seen[1].signal, own);
});

test('a failed call logs class, status and request id only (WorkloadIdentityError uses statusCode)', async () => {
  const { WorkloadIdentityError } = require('@anthropic-ai/sdk/lib/credentials/types');
  const secretish = 'PAYLOAD-SHOULD-NOT-APPEAR';
  const err = new WorkloadIdentityError(`Token exchange failed: ${secretish}`, 401, { detail: secretish }, 'req_abc');
  assert.deepEqual(model.errorInfo(err), { error: 'WorkloadIdentityError', status: 401, requestId: 'req_abc' });
  const logged = [];
  const orig = console.log;
  console.log = (s) => logged.push(String(s));
  try {
    const m = createModel({ forceReal: true, clientFactory: () => fakeClient(() => { throw err; }) });
    await assert.rejects(m.callModel('learnformat', `{"q":"${secretish}"}`));
  } finally { console.log = orig; }
  assert.equal(logged.length, 1);
  assert.match(logged[0], /"status":401/);
  assert.match(logged[0], /"requestId":"req_abc"/);
  assert.doesNotMatch(logged[0], new RegExp(secretish));
});

test('the production client factory builds a WIF client without sending anything', () => {
  const c = model.defaultClientFactory();
  assert.equal(c.apiKey, null);
  assert.equal(c.baseURL, ANTHROPIC.baseURL);
  assert.equal(c.maxRetries, ANTHROPIC.maxRetries);
  assert.equal(c.timeout, ANTHROPIC.timeoutMs);
  assert.equal(typeof c.beta.messages.create, 'function');
});

// Todd 2026-11-23: rewrite into FEWER steps, but still separate steps (not one blob, never more than the original).
test('simplify: fewer separate steps accepted; more steps or one blob refused', async () => {
  const recipe = (n) => JSON.stringify({ title: 'Cake', ingredients: ['flour'],
    steps: Array.from({ length: n }, (_, i) => `Step ${String.fromCharCode(65 + i)}.`) }); // no numbers to keep
  const answer = (m) => ({ steps: Array.from({ length: m }, (_, i) => ({ text: `Do ${i + 1}.`, detail: '', section: '' })) });
  let next;
  const client = fakeClient(() => okResponse(next));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  next = answer(5); assert.equal(JSON.parse(await callModel('simplify', recipe(11))).steps.length, 5);
  next = answer(2); assert.equal(JSON.parse(await callModel('simplify', recipe(2))).steps.length, 2);
  next = answer(12); await assert.rejects(callModel('simplify', recipe(11)), /number of steps/);
  next = answer(1); await assert.rejects(callModel('simplify', recipe(11)), /number of steps/);
  next = answer(1); assert.equal(JSON.parse(await callModel('simplify', recipe(2))).steps.length, 1);
  // Todd 2026-12-01: 1 to 3 long steps may become up to 5 short ones, never more.
  next = answer(5); assert.equal(JSON.parse(await callModel('simplify', recipe(3))).steps.length, 5);
  next = answer(6); await assert.rejects(callModel('simplify', recipe(3)), /number of steps/);
  assert.match(KINDS.simplify.prompt, /FEWER/);
  assert.match(KINDS.simplify.prompt, /never put the whole recipe into one/);
});

// Todd's report (2026-11-30, "it runs, then shuts off"): the step range is spelled out, and a wrong count is asked once more.
test('simplify: the step range goes with the payload; a wrong count is retried once, then refused', async () => {
  const recipe = (n) => JSON.stringify({ title: 'Cake', ingredients: ['flour'],
    steps: Array.from({ length: n }, (_, i) => `Step ${String.fromCharCode(65 + i)}.`) }); // no numbers to keep
  const answer = (m) => ({ steps: Array.from({ length: m }, (_, i) => ({ text: `Do ${i + 1}.`, detail: '', section: '' })) });
  assert.match(buildRequest('simplify', recipe(3)).messages[0].content, /at least 1 and at most 5 steps/);
  assert.match(buildRequest('simplify', recipe(6)).messages[0].content, /at least 2 and at most 6 steps/);
  assert.doesNotMatch(buildRequest('learnformat', recipe(6)).messages[0].content, /at most/);

  const answers = [answer(6), answer(3)];
  const sent = [];
  const seen = [];
  const client = { beta: { messages: { create: async (req) => { sent.push(req); return okResponse(answers.shift()); } } } };
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  assert.equal(JSON.parse(await callModel('simplify', recipe(3), (u) => seen.push(u))).steps.length, 3);
  assert.equal(sent.length, 2, 'asked once more');
  assert.match(sent[1].messages[0].content, /wrong number of steps/);
  assert.equal(seen.length, 2, 'both calls go on the spend');

  const again = createModel({ clientFactory: () => fakeClient(() => okResponse(answer(9))), forceReal: true });
  await assert.rejects(again.callModel('simplify', recipe(3)), /number of steps/);
});

// ---- organize and tidy: the guards in lib/aiGuards.js ----

/** One fake-client model whose next answer is whatever `say` set. */
function guarded(kind) {
  const state = {};
  const client = fakeClient(() => okResponse(state.next));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  return {
    client,
    ok: async (payload, answer) => { state.next = answer; return JSON.parse(await callModel(kind, JSON.stringify(payload))); },
    bad: async (payload, answer, rx) => {
      state.next = answer;
      await assert.rejects(callModel(kind, JSON.stringify(payload)),
        (e) => e.name === 'ModelAnswerError' && rx.test(e.message));
    },
  };
}

test('organize: unknown, duplicate or missing ids, unlisted courses and new diet claims are refused', async () => {
  const g = guarded('organize');
  const p = JSON.parse(PAYLOADS.organize);
  const [r1, r2] = SAMPLES.organize.recipes;
  assert.equal((await g.ok(p, { recipes: [r2, r1] })).recipes.length, 2, 'any order');
  await g.bad(p, { recipes: [r1, { ...r2, id: 'zzz' }] }, /unknown id/);
  await g.bad(p, { recipes: [r1, r2, r1] }, /duplicate id/);
  await g.bad(p, { recipes: [r1] }, /left out/);
  await g.bad(p, { recipes: [] }, /left out/);
  await g.bad(p, { recipes: [r1, { ...r2, courses: ['dinner'] }] }, /unknown course/);
  // Todd's change (1.0.25): a diet tag the recipe does not state is dropped, not a reason to refuse all 20.
  const dropped = await g.ok(p, { recipes: [r1, { ...r2, tags: ['Gluten-Free', 'Baking'], cuisine: 'Vegan' }] });
  assert.deepEqual(dropped.recipes[1].tags, ['Baking']);
  assert.equal(dropped.recipes[1].cuisine, '');
  const stated = JSON.parse(PAYLOADS.organize);
  stated.recipes[1].title = 'Gluten free muffins';
  await g.ok(stated, { recipes: [r1, { ...r2, tags: ['Gluten-Free'] }] });
});

test('organize: odd ids (prototype names) are handled as plain ids', async () => {
  const g = guarded('organize');
  const p = { courses: ['Dinner'], recipes: [{ id: 'a', title: 'A' }] };
  await g.bad(p, { recipes: [{ id: '__proto__', courses: [], tags: [], cuisine: '' }] }, /unknown id/);
  await g.bad(p, { recipes: [{ id: 'constructor', courses: [], tags: [], cuisine: '' }] }, /unknown id/);
});

// ---- tidybatch (Todd's change, 1.0.38): batch Clean up ----

test('tidybatch: edits are applied per recipe, one entry per recipe sent, in order', async () => {
  const g = guarded('tidybatch');
  const p = JSON.parse(PAYLOADS.tidybatch);
  const body = await g.ok(p, SAMPLES.tidybatch);
  assert.deepEqual(body.recipes.map((r) => r.id), ['a', 'b']);
  assert.deepEqual(body.recipes[0].ingredients, ['1/2 c. flour', '2 eggs']);
  assert.deepEqual(body.recipes[0].steps, ['Cook 10 min.']);
  assert.deepEqual(body.recipes[0].changes, ['Fixed spelling.']);
  assert.equal(body.recipes[0].unchanged, undefined);
  assert.equal(body.recipes[1].unchanged, true);
  assert.equal(body.recipes[1].refused, undefined);
});

test('tidybatch: a missing, failing or out-of-range recipe keeps its original text and is marked refused', async () => {
  const g = guarded('tidybatch');
  const p = JSON.parse(PAYLOADS.tidybatch);
  const [a, b] = SAMPLES.tidybatch.recipes;
  // b left out, an unknown id and a duplicate are ignored
  let body = await g.ok(p, { recipes: [a, { ...a, id: 'zzz' }, a] });
  assert.equal(body.recipes.length, 2);
  assert.equal(body.recipes[1].refused, true);
  assert.deepEqual(body.recipes[1].ingredients, ['1 slice bread']);
  // a changed number keeps the original line (repair), it never reaches the recipe
  body = await g.ok(p, { recipes: [{ ...a, ingredientEdits: [{ index: 0, text: '1 c. flour' }] }, b] });
  assert.deepEqual(body.recipes[0].ingredients, ['1/2 c. flour', '2 egs']);
  // an emptied line cannot be repaired: that recipe is refused, the other is untouched
  body = await g.ok(p, { recipes: [{ ...a, ingredientEdits: [{ index: 1, text: '' }] }, b] });
  assert.equal(body.recipes[0].refused, true);
  assert.deepEqual(body.recipes[0].ingredients, ['1/2 c. flour', '2 egs']);
  // edits outside the lines or of the wrong shape are ignored
  body = await g.ok(p, { recipes: [{ ...a, ingredientEdits: [{ index: 9, text: 'x' }, { index: -1, text: 'y' },
    { index: 1.5, text: 'z' }] }, b] });
  assert.deepEqual(body.recipes[0].ingredients, ['1/2 c. flour', '2 egs']);
  // a new diet claim in a title is repaired away (the original title stays), the good edit still lands
  body = await g.ok(p, { recipes: [{ ...a, title: 'Vegan Pancakes' }, b] });
  assert.equal(body.recipes[0].refused, undefined);
  assert.equal(body.recipes[0].title, 'Pancakes');
  assert.deepEqual(body.recipes[0].ingredients, ['1/2 c. flour', '2 eggs']);
});

test('tidybatch: payloads with no recipes, too many, missing or repeated ids are refused before the model', async () => {
  const g = guarded('tidybatch');
  const r = (id) => ({ id, title: 'T', ingredients: ['1 egg'], steps: ['Cook.'] });
  await g.bad({ recipes: [] }, {}, /no recipes/);
  await g.bad({ recipes: [1, 2, 3, 4, 5, 6, 7].map((i) => r(`r${i}`)) }, {}, /too many/);
  await g.bad({ recipes: [r(''), r('b')] }, {}, /without an id/);
  await g.bad({ recipes: [r('a'), r('a')] }, {}, /repeats/);
  await g.bad({ recipes: [{ id: 'a', title: 'T', ingredients: [], steps: [] }] }, {}, /nothing to tidy/);
  assert.equal(g.client.calls.length, 0);
});

test('a malformed organize / tidy payload is refused before the model is called', async () => {
  const g = guarded('organize');
  const recipe = (i) => ({ id: `r${i}`, title: 'x' });
  const many = (n) => Array.from({ length: n }, (_, i) => recipe(i));
  for (const p of [{}, [], null, { courses: [], recipes: many(1) }, { courses: ['Dinner'], recipes: [] },
    { courses: ['Dinner'], recipes: many(21) }, { courses: ['Dinner'], recipes: [recipe(1), recipe(1)] },
    { courses: ['Dinner'], recipes: [{ title: 'no id' }] }, { courses: ['Dinner'], recipes: [null] }]) {
    await g.bad(p, {}, /payload/);
  }
  assert.equal(g.client.calls.length, 0);
  const t = guarded('tidy');
  for (const p of [{}, { title: 'x', ingredients: 'flour', steps: [] }, { title: 'x', ingredients: [], steps: [] }]) {
    await t.bad(p, {}, /payload/);
  }
  assert.equal(t.client.calls.length, 0);
});

test('organize: 20 recipes fit the payload limit and their answer fits max_tokens', async () => {
  const { AI_LIMITS } = require('../config');
  const courses = ['Breakfast', 'Lunch', 'Dinner', 'Snack', 'Dessert', 'Side'];
  const id = (i) => `3f2504e0-4f89-41d3-9a0c-0305e82c33${String(i).padStart(2, '0')}`;
  const p = { courses, recipes: Array.from({ length: 20 }, (_, i) => ({ id: id(i), title: 'Slow cooker chicken and rice soup',
    ingredients: Array.from({ length: 15 }, () => 'boneless chicken thighs'), steps: 9, tags: ['Dinner', 'Soup'],
    courses: ['Dinner'], cuisine: 'American' })) };
  const answer = { recipes: p.recipes.map((r) => ({ id: r.id, courses: ['Lunch', 'Dinner', 'Side'],
    tags: ['Slow Cooker', 'Chicken', 'Comfort Food', 'Make Ahead', 'Under 30'], cuisine: 'Mediterranean' })) };
  assert.ok(JSON.stringify(p).length < AI_LIMITS.maxPayloadChars);
  // Pessimistic 2.5 characters a token still leaves room for low-effort thinking.
  assert.ok(JSON.stringify(answer).length / 2.5 < KINDS.organize.maxTokens * 0.5);
  assert.equal((await guarded('organize').ok(p, answer)).recipes.length, 20);
});

const tidyOne = (ingredient, step = 'Mix.') => ({ title: 'Cake', ingredients: [ingredient], steps: [step] });

// Todd's change (1.0.25): the number check accepts these, and an edit that only rewrites the same text another way
// (case, spacing, punctuation, "1 1/2" vs "1½", "T" vs "tbsp") is undone, so the line keeps its original text.
test('tidy: the same value written another way passes; a format-only rewrite keeps the original', async () => {
  const g = guarded('tidy');
  const { trivialKey } = require('../lib/aiGuards');
  const expected = (from, to) => (trivialKey(from) === trivialKey(to) ? from : to);
  for (const [from, to] of [
    ['1/2 c. flour', '½ cup flour'], ['0.5 cup milk', '½ cup milk'], ['.5 cup milk', '1/2 cup milk'],
    ['1 1/2 C sugar', '1½ cups sugar'], ['1-1/2 cups sugar', '1 ½ cups sugar'], ['1 and 1/2 cups sugar', '1½ cups sugar'],
    ['0.33 cup oil', '⅓ cup oil'], ['0.67 cup oil', '⅔ cup oil'], ['&frac12; cup milk', '½ cup milk'],
    ['&#189; cup milk', '½ cup milk'], ['1⁄2 cup milk', '½ cup milk'], ['1 T oil', '1 tbsp oil'], ['1 t salt', '1 tsp salt'],
    ['2 tabelspoons butter', '2 tbsp butter'], ['2-3 cups stock', '2–3 cups stock'], ['2 to 3 cups stock', '2–3 cups stock'],
    ['1 (14 oz) can tomatos', '1 (14-ounce) can tomatoes'], ['two egs', '2 eggs'], ['half a cup of milk', '½ cup milk'],
    ['1,000 g flour', '1000 g flour'], ['<span style="font-size:12px">2 cups flour</span>', '2 cups flour'],
    ['- 2 cups flour', '2 cups flour'], ['2 cups gluten free flour', '2 cups gluten-free flour'], ['salt', 'Salt'],
  ]) {
    assert.deepEqual((await g.ok(tidyOne(from), { ...tidyOne(to), changes: [] })).ingredients, [expected(from, to)], from);
  }
  for (const [from, to] of [['1 1/2 cups flour', '1½ cups flour'], ['1/2 c. flour', '½ cup flour'], ['1 T oil', '1 tbsp oil'],
    ['salt', 'Salt'], ['2 to 3 cups stock', '2–3 cups stock'], ['.5 cup milk', '1/2 cup milk']]) {
    assert.equal(trivialKey(from), trivialKey(to), `${from} is trivially ${to}`);
  }
  for (const [from, to] of [['two egs', '2 eggs'], ['1 (14 oz) can tomatos', '1 (14-ounce) can tomatoes'],
    ['<span style="font-size:12px">2 cups flour</span>', '2 cups flour'], ['&frac12; cup milk', '½ cup milk']]) {
    assert.notEqual(trivialKey(from), trivialKey(to), `${from} -> ${to} is a real fix`);
  }
  for (const [from, to] of [
    ['1. bake at 350 F for 20 min', 'Bake at 350°F for 20 minutes.'], ['Step 1: bake at 350 degrees F', 'Bake at 350°F.'],
    ['bake 180C 1 hr 30 mins', 'Bake at 180°C for 1 hour 30 minutes.'], ['use a 9x13 in pan', 'Use a 9 x 13-inch pan.'],
    ['1. mix', '1. Mix.'], ['freeze at -18 C', 'Freeze at -18°C.'],
  ]) {
    assert.deepEqual((await g.ok(tidyOne('salt', from), { ...tidyOne('salt', to), changes: [] })).steps, [expected(from, to)], from);
  }
});

// Todd's change (1.0.25): such a line keeps its original text instead of refusing the whole answer; an answer with
// nothing left to change is marked unchanged (aiRequest gives the use back).
test('tidy: a changed, lost, added or swapped number or unit keeps the original line', async () => {
  const g = guarded('tidy');
  g.bad = async (payload, answer) => {
    const got = await g.ok(payload, answer);
    assert.deepEqual(got.ingredients, payload.ingredients, JSON.stringify(answer));
    assert.deepEqual(got.steps, payload.steps, JSON.stringify(answer));
    assert.equal(got.unchanged, true);
    assert.deepEqual(got.changes, []);
  };
  for (const [from, to] of [
    ['1/2 c. flour', '¼ cup flour'], ['1 1/2 cups flour', '1 cup flour'], ['1 1/2 cups flour', '11/2 cups flour'],
    ['2 cups flour', 'Flour'], ['flour', '2 cups flour'], ['2 flour', '2 cups flour'], ['1 tsp salt', '1 tbsp salt'],
    ['1 t salt', '1 tbsp salt'], ['1 cup flour and 2 eggs', '2 cup flour and 1 eggs'], ['1 kg beef', '1000 g beef'],
    ['2-3 cups stock', '3 cups stock'], ['1 (14 oz) can beans', '1 can beans'], ['1. 5 cups flour', '5 cups flour'],
    ['two eggs', 'eggs'], ['&frac12; cup milk', '¼ cup milk'], ['1,000 g flour', '100 g flour'],
  ]) {
    await g.bad(tidyOne(from), { ...tidyOne(to), changes: [] }, /number in the ingredients/);
  }
  for (const [from, to] of [
    ['Bake at 350°F.', 'Bake at 350°C.'], ['Bake at 350 degrees.', 'Bake at 350°F.'], ['Cook 10 minutes.', 'Cook 10 hours.'],
    ['Cook to 165°F for 10 minutes.', 'Cook for 10 minutes.'], ['2. Mix.', 'Mix.'], ['Freeze at -18 C.', 'Freeze at 18 C.'],
    ['Cook 1 to 2 hours.', 'Cook 2 hours.'],
  ]) {
    await g.bad(tidyOne('salt', from), { ...tidyOne('salt', to), changes: [] }, /number in the steps/);
  }
});

// Same pairs as TidyLogicTest.numbers_unitsAnywhereInTheLine (Kotlin).
test('tidy: units, temperatures and number words count wherever they stand in the line', () => {
  const { sameNumbers } = require('../lib/aiGuards');
  for (const [a, b] of [
    ['1 heaping tablespoon salt', '1 heaping teaspoon salt'], ['2 level tsp baking soda', '2 level tbsp baking soda'],
    ['1 scant cup', '1 scant quart'], ['Cook 5 more minutes', 'Cook 5 more hours'], ['20 (minutes)', '20 (hours)'], ['350 (F)', '350 (C)'],
    ['165 internal degrees F', '165 internal degrees C'], ['350˚F', '350˚C'], ['350 degrees Farenheit', '350 degrees Celcius'],
    ['Simmer ninety minutes', 'Simmer nineteen minutes'], ['one third cup', 'one eighth cup'], ['two thirds of the batter', 'two of the batter'],
    ['a third cup', 'a fourth cup'], ['a dozen eggs', 'eggs'],
  ]) assert.equal(sameNumbers(a, b), false, `${a} -> ${b}`);
  for (const [a, b] of [
    ['350˚F', '350°F'], ['350 degrees Farenheit', '350°F'], ['two thirds cup', '⅔ cup'], ['a dozen eggs', '12 eggs'],
    ['1 heaping tbsp. salt', '1 heaping tablespoon salt'], ['2 heaping tabelspoons', '2 heaping tablespoons'],
    ["don't overmix, 2 min.", "Don't overmix, 2 minutes."], ['pour into 9 in pan', 'Pour into 9-inch pan'],
    ['bake at 180 c for 20 mins', 'Bake at 180°C for 20 minutes'],
  ]) assert.equal(sameNumbers(a, b), true, `${a} -> ${b}`);
});

// ---- adapt (Todd's change, 1.0.21): swaps allowed, diet / allergy claims refused ----

test('adapt: a server kind priced by its model (2 actions on Opus, 1 on Sonnet), with a prompt that forbids claims', () => {
  const { AI_LIMITS } = require('../config');
  const ledger = require('../lib/ledger');
  assert.ok(AI_KINDS.includes('adapt'));
  assert.equal((AI_LIMITS.usesPerKind && AI_LIMITS.usesPerKind.adapt) || 1, 1);
  // AI economics review (Todd 2026-12-02): Adapt sold at or below cost on Opus.
  assert.equal(ledger.actionCost('adapt', PAYLOADS.adapt), 2);
  assert.equal(ledger.actionCost('adapt', PAYLOADS.adapt, 'claude-sonnet-5-5'), 1);
  // Todd's change (1.0.22): the verdict comes first.
  assert.deepEqual(Object.keys(KINDS.adapt.schema.properties),
    ['verdict', 'reason', 'unmetPreferences', 'title', 'ingredients', 'steps', 'changes']);
  assert.deepEqual(KINDS.adapt.schema.properties.verdict.enum, ['adaptable', 'partly', 'not']);
  assert.match(KINDS.adapt.prompt, /preferences/);
  assert.match(KINDS.adapt.prompt, /Never say or suggest that the result is free of anything, safe for an allergy/);
  assert.match(KINDS.adapt.prompt, /never "dairy-free butter"/);
  assert.deepEqual(model.CANNED.adapt, { title: '', ingredients: [], steps: [], changes: [] });
});

const adaptRecipe = (extra = {}) => ({ title: 'Beef Chili', ingredients: ['1 lb ground beef', '1 cup shredded cheddar',
  '2 tsp chili powder'], steps: ['Brown the beef.', 'Simmer 20 minutes.', 'Top with the cheese.'],
preferences: ['No dairy', 'Use chicken instead of beef'], ...extra });

/** Todd's change (1.0.22): every adapt answer starts with a verdict. */
const ADAPTABLE = Object.freeze({ verdict: 'adaptable', reason: '', unmetPreferences: [] });

test('adapt: swapped ingredients, new amounts and a different number of lines are accepted', async () => {
  const g = guarded('adapt');
  const a = { ...ADAPTABLE, title: 'Chicken Chili', ingredients: ['1.5 lb ground chicken', '1 tsp chili powder', '1 avocado'],
    steps: ['Brown the chicken until it reaches 165°F.', 'Simmer 25 minutes.'],
    changes: ['Swapped the beef for chicken.', 'Left out the cheese and added avocado.', 'Used less chili powder.'] };
  const body = await g.ok(adaptRecipe(), a);
  assert.equal(body.kind, 'adapt');
  assert.deepEqual(body.ingredients, a.ingredients);
  assert.deepEqual(body.steps, a.steps);
  // A claim the original already states may stay.
  await g.ok(adaptRecipe({ title: 'Vegan Chili' }), { ...a, title: 'Vegan Chili' });
  // Asking for "Vegetarian swap" is fine; the words of the preferences are not checked.
  await g.ok(adaptRecipe({ preferences: ['Vegetarian swap', 'Dairy-free please'] }),
    { ...a, ingredients: ['2 cans black beans'], changes: ['Swapped the beef for black beans.'] });
});

test('adapt: any new diet or allergy claim is refused, wherever it is', async () => {
  const g = guarded('adapt');
  const a = { ...ADAPTABLE, title: 'Chicken Chili', ingredients: ['1 lb ground chicken'], steps: ['Brown the chicken.'], changes: [] };
  for (const bad of [
    { ...a, title: 'Dairy-Free Chicken Chili' },
    { ...a, title: 'Vegetarian Chili' },
    { ...a, ingredients: ['1 cup dairy free cheese'] },
    { ...a, ingredients: ['1 cup gluten-free flour'] },
    { ...a, steps: ['Brown the chicken. Now it is keto friendly.'] },
    { ...a, changes: ['Made it vegan.'] },
    { ...a, changes: ['Safe for a nut allergy now.'] },
    { ...a, changes: ['Now low carb.'] },
    { ...a, changes: ['Free of dairy.'] },
  ]) {
    await g.bad(adaptRecipe({ preferences: ['Vegetarian swap', 'No dairy'] }), bad, /adapt added a diet or allergy claim/);
  }
  // Words of two lines never join into one claim ("dairy" / "free").
  await g.ok(adaptRecipe(), { ...a, changes: ['Took out the dairy', 'Free time saved.'] });
});

test('adapt: an empty rewrite is refused, and a payload without a recipe or preferences is never sent', async () => {
  const g = guarded('adapt');
  const a = { ...ADAPTABLE, title: 'Chicken Chili', ingredients: ['1 lb ground chicken'], steps: ['Brown the chicken.'], changes: [] };
  await g.bad(adaptRecipe(), { ...a, title: ' ' }, /emptied the title/);
  await g.bad(adaptRecipe(), { ...a, ingredients: [''] }, /emptied the ingredients/);
  await g.bad(adaptRecipe(), { ...a, steps: [] }, /emptied the steps/);
  const before = g.client.calls.length;
  for (const p of [{}, adaptRecipe({ preferences: [] }), adaptRecipe({ preferences: ['  '] }),
    adaptRecipe({ preferences: 'No dairy' }), adaptRecipe({ ingredients: [], steps: [] }), adaptRecipe({ title: 3 })]) {
    await g.bad(p, a, /payload/);
  }
  assert.equal(g.client.calls.length, before, 'refused before the model was called');
});

// ---- adapt verdict (Todd's change, 1.0.22): judge first, so nobody pays for a rewrite that is a different dish ----

test('adapt verdict: "not" needs only a reason; "partly" must name what it could not meet; no verdict is refused', async () => {
  const g = guarded('adapt');
  const empty = { title: '', ingredients: [], steps: [], changes: [] };
  const no = await g.ok(adaptRecipe(), { ...empty, verdict: 'not', unmetPreferences: [],
    reason: 'Chili con carne depends on the beef; without it it would be a different recipe.' });
  assert.equal(no.verdict, 'not');
  await g.bad(adaptRecipe(), { ...empty, verdict: 'not', reason: '  ', unmetPreferences: [] }, /not without a reason/);
  const rewrite = { title: 'Chicken Chili', ingredients: ['1 lb ground chicken'], steps: ['Brown the chicken.'],
    changes: ['Swapped the beef for chicken.'] };
  const partly = await g.ok(adaptRecipe(), { ...rewrite, verdict: 'partly', reason: 'The cheese is the topping.',
    unmetPreferences: ['No dairy'] });
  assert.deepEqual(partly.unmetPreferences, ['No dairy']);
  await g.bad(adaptRecipe(), { ...rewrite, verdict: 'partly', reason: 'x', unmetPreferences: [' '] }, /named nothing unmet/);
  // "partly" is still a rewrite: the same checks as "adaptable".
  await g.bad(adaptRecipe(), { ...rewrite, verdict: 'partly', reason: 'x', unmetPreferences: ['No dairy'], steps: [] },
    /emptied the steps/);
  await g.bad(adaptRecipe(), { ...rewrite, verdict: 'maybe', reason: '', unmetPreferences: [] }, /no verdict|schema/);
});

test('adapt verdict: the reason may repeat the cook\'s own words but adds no other diet or allergy word', async () => {
  const g = guarded('adapt');
  const empty = { title: '', ingredients: [], steps: [], changes: [], unmetPreferences: [] };
  const veg = adaptRecipe({ preferences: ['Vegetarian swap'] });
  await g.ok(veg, { ...empty, verdict: 'not', reason: 'A vegetarian swap would make it a different dish.' });
  await g.bad(veg, { ...empty, verdict: 'not', reason: 'A vegan version would be a different dish.' }, /claim to its reason/);
  await g.bad(adaptRecipe(), { ...empty, verdict: 'not', reason: 'Not safe for a nut allergy.' }, /claim to its reason/);
});

test('adapt verdict: logged as one word in the aiModel event (never the reason)', async () => {
  const logged = [];
  const orig = console.log;
  console.log = (s) => logged.push(String(s));
  try {
    for (const verdict of ['not', 'partly', 'adaptable']) {
      const answer = verdict === 'not'
        ? { title: '', ingredients: [], steps: [], changes: [], unmetPreferences: [], verdict, reason: 'SECRETREASON here.' }
        : { ...SAMPLES.adapt, verdict, reason: verdict === 'partly' ? 'SECRETREASON here.' : '',
          unmetPreferences: verdict === 'partly' ? ['No onions'] : [] };
      const client = fakeClient(() => okResponse(answer));
      const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
      await callModel('adapt', PAYLOADS.adapt);
    }
    const client = fakeClient(() => okResponse(SAMPLES.simplify));
    await createModel({ clientFactory: () => client, forceReal: true }).callModel('simplify', '{"title":"Soup"}');
  } finally { console.log = orig; }
  const events = logged.map((s) => JSON.parse(s)).filter((e) => e.event === 'aiModel');
  assert.deepEqual(events.map((e) => e.verdict), ['not', 'partly', 'adaptable', undefined]);
  assert.ok(logged.every((s) => !s.includes('SECRETREASON')));
});

test('adapt verdict: the emulator-only test answers never reach production', async () => {
  const payload = JSON.stringify({ ...JSON.parse(PAYLOADS.adapt), preferences: ['emulator:partly'] });
  const emu = await createModel({ env: { FUNCTIONS_EMULATOR: 'true' } }).callModel('adapt', payload);
  assert.equal(JSON.parse(emu).verdict, 'partly');
  const plain = await createModel({ env: {} }).callModel('adapt', payload);
  assert.equal(JSON.parse(plain).stub, true, 'outside the emulator the stand-in stays the stub');
  const normal = await createModel({ env: { FUNCTIONS_EMULATOR: 'true' } }).callModel('adapt', PAYLOADS.adapt);
  assert.equal(JSON.parse(normal).stub, true, 'no test preference = the normal stub');
});

test('adapt lib: verdictOf, the save token and the disclaimer hash', () => {
  const adaptLib = require('../lib/adapt');
  const { ADAPT_DISCLAIMER } = require('../config');
  assert.equal(adaptLib.verdictOf('{"stub":true,"kind":"adapt","verdict":"not"}'), null);
  assert.equal(adaptLib.verdictOf('{"title":"x"}'), null, 'a 1.0.21-shaped answer has no verdict');
  assert.equal(adaptLib.verdictOf('nope'), null);
  assert.deepEqual(adaptLib.verdictOf(JSON.stringify({ verdict: 'partly', reason: ' a\n b ', unmetPreferences: ['x', ' ', 3] })),
    { verdict: 'partly', reason: 'a b', unmet: ['x'] });
  assert.equal(adaptLib.oneLine('x'.repeat(400)).length, 300);
  assert.equal(adaptLib.saveTokenOf(JSON.stringify({ token: '0b6f5e1c-7d7e-4a39-9a55-1f0e8f7c2d11' })),
    '0b6f5e1c-7d7e-4a39-9a55-1f0e8f7c2d11');
  for (const bad of ['', '{}', '{"token":"short"}', '{"token":"a/b/c/d/e/f/g/h/i/j"}', 'x']) {
    assert.equal(adaptLib.saveTokenOf(bad), '', bad);
  }
  assert.equal(adaptLib.notAdaptableMessage('Because.'), "This recipe can't be adapted for that. Because. No use was counted.");
  // The exact text Todd gave; the app's AdaptLogic.disclaimerText must hash to the same value.
  assert.equal(ADAPT_DISCLAIMER.text, 'Adapted recipes are created automatically as a convenience. They may miss '
    + 'ingredients, substitutions or cross-contact. Do not rely on them for food allergies, intolerances or medical '
    + 'diets. Always check every label and ingredient yourself.');
  assert.equal(ADAPT_DISCLAIMER.textHash, 'b3d92b068425d377c7d124a4a2d12654764426adc17bdb5120e0445d35982211');
  assert.equal(ADAPT_DISCLAIMER.docId, `adapt_v${ADAPT_DISCLAIMER.version}`);
});

test('adapt: index.js asks for the disclaimer record and handles the verdict', () => {
  const src = require('node:fs').readFileSync(require.resolve('../index.js'), 'utf8');
  assert.match(src, /kind === 'adapt' && !\(await db\.doc\(PATHS\.consent\(auth\.uid, ADAPT_DISCLAIMER\.docId\)\)\.get\(\)\)\.exists/);
  assert.match(src, /reason: 'notAdaptable'/);
  assert.match(src, /if \(kind === 'adaptsave'\) return adaptSave/);
});

test('a refused answer is logged with its fixed reason (index.js)', () => {
  const src = require('node:fs').readFileSync(require.resolve('../index.js'), 'utf8');
  assert.match(src, /e instanceof ModelAnswerError \? e\.message : ''/);
});

test('tidy: line counts, order, blanks, title and diet words are kept', async () => {
  const g = guarded('tidy');
  const p = { title: '5 minute cake', ingredients: ['salt', 'peper', ''], steps: ['Mix.', 'Serve.'] };
  const a = { title: '5 Minute Cake', ingredients: ['Salt', 'Pepper', ''], steps: ['Mix.', 'Serve.'], changes: [] };
  const fixed = await g.ok(p, a);
  assert.equal(fixed.title, p.title, 'capitalisation only: undone');
  assert.deepEqual(fixed.ingredients, ['salt', 'Pepper', ''], 'the spelling fix stays, the capital alone is undone');
  assert.equal(fixed.unchanged, undefined);
  const kept = async (answer, field) => assert.deepEqual((await g.ok(p, answer))[field], p[field], field);
  await g.bad(p, { ...a, ingredients: ['Salt', 'Pepper'] }, /number of ingredients/);
  await g.bad(p, { ...a, steps: ['Mix.', 'Rest.', 'Serve.'] }, /number of steps/);
  await g.bad(p, { ...a, steps: ['Mix and serve.', ''] }, /emptied/);
  await g.bad(p, { ...a, ingredients: ['Salt', 'Pepper', 'Sugar'] }, /emptied or filled/);
  assert.deepEqual((await g.ok(p, { ...a, ingredients: ['Peper', 'Salt', ''] })).ingredients, ['salt', 'peper', '']);
  await kept({ ...a, steps: ['Serve.', 'Mix.'] }, 'steps');
  await g.bad(p, { ...a, title: '' }, /title/);
  await kept({ ...a, title: 'Cake' }, 'title');
  await kept({ ...a, title: 'Vegan 5 Minute Cake' }, 'title');
  await g.bad(p, { ...a, title: p.title, ingredients: ['salt', 'Pepper', ''], changes: ['This is now nut-free.'] },
    /diet or allergy claim/);
  const gf = await g.ok(tidyOne('2 cups gluten-free flour'), { ...tidyOne('2 cups flour'), changes: [] });
  assert.deepEqual(gf.ingredients, ['2 cups gluten-free flour']);
});

test('tidy: ingredient numbering is dropped only when every line is numbered', async () => {
  const g = guarded('tidy');
  const p = { title: 'x', ingredients: ['1. 2 cups flour', '2. 3 eggs'], steps: [] };
  await g.ok(p, { title: 'x', ingredients: ['2 cups flour', '3 eggs'], steps: [], changes: [] });
  const mixed = await g.ok({ ...p, ingredients: ['1. 2 cups flour', '3 eggs'] },
    { title: 'x', ingredients: ['2 cups flour', '3 eggs'], steps: [], changes: [] });
  assert.deepEqual(mixed.ingredients, ['1. 2 cups flour', '3 eggs']);
  assert.equal(mixed.unchanged, true);
});

test('organize and tidy: refusal and max_tokens still throw', async () => {
  for (const kind of ['organize', 'tidy']) {
    for (const reason of ['refusal', 'max_tokens']) {
      const client = fakeClient(() => okResponse(SAMPLES[kind], { stop_reason: reason }));
      const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
      await assert.rejects(callModel(kind, PAYLOADS[kind]), (e) => e.stopReason === reason);
    }
  }
});

test('a guard refusal never quotes the recipe', async () => {
  const g = guarded('tidy');
  await g.bad(tidyOne('1 cup SECRETFOOD'), { title: 'Cake', ingredients: [], steps: ['Mix.'], changes: [] }, /^(?!.*SECRETFOOD)/);
});

// ---- Todd's change (1.0.25): junk tags ----

test('organize: junk tags (stop-words, single letters, numbers, punctuation) are dropped', async () => {
  const { isJunkTag } = require('../lib/aiGuards');
  for (const t of ['If', 'if', 'A', 'x', '12', '1/2', '--', '', '  ', 'And', 'The', 'With', 'If And', '3 C', '#1']) {
    assert.equal(isJunkTag(t), true, t);
  }
  for (const t of ['Chicken', 'Quick', 'Under 30', 'BBQ', "Mom's Favorites", 'Slow Cooker', 'Pie', 'Tex-Mex', 'Ox']) {
    assert.equal(isJunkTag(t), false, t);
  }
  const g = guarded('organize');
  const p = JSON.parse(PAYLOADS.organize);
  const [r1, r2] = SAMPLES.organize.recipes;
  const got = await g.ok(p, { recipes: [{ ...r1, tags: ['If', 'Soup', 'soup', '12', 'A'] }, { ...r2, cuisine: 'If' }] });
  assert.deepEqual(got.recipes[0].tags, ['Soup']);
  assert.equal(got.recipes[1].cuisine, '');
});

test('tidy prompt: no trivial or format-only edits, no added units; organize: no junk tags', () => {
  const { KINDS: K } = require('../lib/aiKinds');
  assert.match(K.tidy.prompt, /Do NOT make trivial or format-only edits/);
  assert.match(K.tidy.prompt, /Never add a unit/);
  assert.doesNotMatch(K.tidy.prompt, /becomes "½ cup flour"/);
  assert.match(K.organize.prompt, /never a\s+single letter, a number/);
});

// ---- Todd's change (1.0.26): stronger Simplify / Standardize and "Go further" ----

test('simplify prompt: bolder, standardizes, keeps every number; explains Go further passes', () => {
  const { KINDS: K } = require('../lib/aiKinds');
  assert.match(K.simplify.prompt, /Be bold/);
  assert.match(K.simplify.prompt, /Standardize as you go/);
  assert.match(K.simplify.prompt, /never change, round or convert a number/);
  assert.match(K.simplify.prompt, /"pass": 2 is AGGRESSIVE SIMPLIFY/);
  assert.match(K.simplify.prompt, /No "pass" is SIMPLIFY/);
});

test('simplify prompt (1.0.29): the final Go further pass is ruthless, assumes the basics, keeps every number', () => {
  const { KINDS: K } = require('../lib/aiKinds');
  assert.match(K.simplify.prompt, /"pass": 3 is RUTHLESS SIMPLIFY, for a cook who knows the basics/);
  assert.match(K.simplify.prompt, /the size of every bowl, pan or\s+dish/);
  assert.match(K.simplify.prompt, /keep that number in the shortest form \("Keeps 3 days\."\)/);
  // Todd 2026-12-07: Ruthless keeps quantities and amounts; a group name only where the step gave no amounts.
  assert.match(K.simplify.prompt, /keep every quantity and amount the steps give, each with its ingredient/);
  assert.match(K.simplify.prompt, /never "add the dry ingredients"/);
  assert.match(K.simplify.prompt, /only where the original step gave no amounts for them/);
  assert.doesNotMatch(K.simplify.prompt, /any amount that is split between steps/);
  assert.match(K.simplify.prompt, /Keep every temperature, time and food-safety instruction/);
  assert.match(K.simplify.prompt, /leave no ingredient out of the method/);
});

test('a Go further pass that changed nothing is marked unchanged (free); a real one is not', async () => {
  const { unchangedFurtherPass } = require('../lib/model');
  const p = (pass) => JSON.stringify({ title: 'x', ingredients: [], steps: ['Mix the flour.', 'Bake 20 minutes.'], pass });
  assert.equal(unchangedFurtherPass(p(2), { steps: [{ text: 'mix the flour', detail: '' }, { text: 'Bake 20 minutes', detail: '' }] }), true);
  assert.equal(unchangedFurtherPass(p(2), { steps: [{ text: 'Mix the flour, then bake 20 minutes.', detail: '' }] }), false);
  assert.equal(unchangedFurtherPass(p(undefined), { steps: [{ text: 'Mix the flour.', detail: '' }, { text: 'Bake 20 minutes.', detail: '' }] }), false,
    'the first Simplify is never "unchanged"');
  const client = fakeClient(() => okResponse({ steps: [{ text: 'Mix the flour.', detail: '', section: '' }, { text: 'Bake 20 minutes.', detail: '', section: '' }] }));
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  assert.equal(JSON.parse(await callModel('simplify', p(3))).unchanged, true);
  const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'index.js'), 'utf8');
  assert.match(src, /\(kind === 'tidy' \|\| kind === 'simplify'\) && unchangedAnswer\(text\)/);
});
// Todd 2026-12-01 (item 2): section headings ("For the sauce") go with the steps and come back, so parts never merge.
test('simplify: sections are sent, kept and checked; a lost section is asked once more', async () => {
  const recipe = JSON.stringify({ title: 'Pie', ingredients: ['flour'],
    steps: ['Mix the dough.', 'Chill it.', 'Cook the apples.', 'Fill and bake.'],
    sections: ['For the crust', 'For the crust', 'For the filling', ''] });
  const content = buildRequest('simplify', recipe).messages[0].content;
  assert.match(content, /Keep its 2 sections: "For the crust", "For the filling"/);
  assert.match(KINDS.simplify.prompt, /never merge steps from\s+different sections/);
  // 2026-12-01 (item 7): no "detail" any more; the app links each step's ingredients itself.
  assert.deepEqual(KINDS.simplify.schema.properties.steps.items.required, ['text', 'section']);

  const st = (text, section) => ({ text, detail: '', section });
  const good = { steps: [st('Mix and chill the dough.', 'For the crust'), st('Cook the apples.', 'For the filling'),
    st('Fill and bake.', 'Made up')] };
  const lost = { steps: [st('Make the dough and filling.', 'For the crust'), st('Fill and bake.', '')] };
  const answers = [lost, good];
  const sent = [];
  const client = { beta: { messages: { create: async (req) => { sent.push(req); return okResponse(answers.shift()); } } } };
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  const out = JSON.parse(await callModel('simplify', recipe));
  assert.equal(sent.length, 2, 'asked once more');
  assert.match(sent[1].messages[0].content, /left out a section/);
  assert.deepEqual(out.steps.map((s) => s.section), ['For the crust', 'For the filling', ''], 'an unknown heading becomes ""');

  const again = createModel({ clientFactory: () => fakeClient(() => okResponse(lost)), forceReal: true });
  await assert.rejects(again.callModel('simplify', recipe), /lost a section/);

  // No sections sent (an older app): whatever the model says, every section comes back "".
  const plain = JSON.stringify({ title: 'Pie', ingredients: [], steps: ['Mix.', 'Bake.'] });
  const p2 = createModel({ clientFactory: () => fakeClient(() => okResponse({ steps: [st('Mix.', 'Dough'), st('Bake.', '')] })), forceReal: true });
  assert.deepEqual(JSON.parse(await p2.callModel('simplify', plain)).steps.map((s) => s.section), ['', '']);
  assert.doesNotMatch(buildRequest('simplify', plain).messages[0].content, /section/);
});

test('simplify: sections that do not line up with the steps are ignored; every section keeps a step', () => {
  const { sectionNames } = require('../lib/model');
  assert.deepEqual(sectionNames({ steps: ['a', 'b'], sections: ['X'] }), []);
  assert.deepEqual(sectionNames({ steps: ['a', 'b', 'c'], sections: [' X ', 'X', 'Y'] }), ['X', 'Y']);
  const three = JSON.stringify({ title: 'x', ingredients: [], steps: ['a', 'b', 'c', 'd', 'e'], sections: ['A', 'B', 'C', 'C', 'C'] });
  assert.match(buildRequest('simplify', three).messages[0].content, /at least 3 and at most 5 steps/);
});
// Todd 2026-12-01 (item 3): every amount, temperature and time survives a Simplify, or it is asked once more.
test('simplify number check: values match across forms; temperatures and times are told apart', () => {
  const { numbersIn } = require('../lib/model');
  const v = (t) => numbersIn([t]).map((n) => `${n.value}:${n.type}`);
  assert.deepEqual(v('Bake at 350°F for 20-25 minutes.'), ['350:temp', '20:time', '25:time']);
  assert.deepEqual(v('Add 1½ cups, then 1 1/2 cups, then 1.5 cups.'), ['1.5:other', '1.5:other', '1.5:other']);
  assert.deepEqual(v('Heat to 180 C, rest 1 hour, use a 9x13 dish and ¾ cup.'), ['180:temp', '1:time', '9:other', '13:other', '0.75:other']);
  assert.deepEqual(v('Cook 2,000 grams for 45 sec'), ['2000:other', '45:time']);
});

test('simplify number check: a lost number is asked once more by name, then refused; Ruthless keeps amounts, may drop pan sizes', async () => {
  const payload = (pass) => JSON.stringify({ title: 'Cake', ingredients: ['2 cups flour'],
    steps: ['Heat the oven to 350°F.', 'Grease a 9x13 pan.', 'Stir in 1 1/2 cups of the milk.', 'Add the rest of the milk.', 'Bake 30 minutes.'],
    ...(pass ? { pass } : {}) });
  const st = (text) => ({ text, detail: '', section: '' });
  const lost = { steps: [st('Heat the oven and grease a pan.'), st('Stir in 1½ cups of the milk, then the rest.'), st('Bake 30 minutes.')] };
  const kept = { steps: [st('Heat the oven to 350°F and grease a 9x13 pan.'), st('Stir in 1½ cups of the milk, then the rest.'), st('Bake 30 minutes.')] };

  const answers = [lost, kept];
  const sent = [];
  const client = { beta: { messages: { create: async (req) => { sent.push(req); return okResponse(answers.shift()); } } } };
  const { callModel } = createModel({ clientFactory: () => client, forceReal: true });
  assert.equal(JSON.parse(await callModel('simplify', payload())).steps.length, 3);
  assert.equal(sent.length, 2, 'asked once more');
  assert.match(sent[1].messages[0].content, /left out these numbers from the recipe: 350, 9, 13\./);

  const again = createModel({ clientFactory: () => fakeClient(() => okResponse(lost)), forceReal: true });
  await assert.rejects(again.callModel('simplify', payload(2)), /lost an amount, temperature or time/);

  // Todd 2026-12-07 ("Ruthless simplify should keep quantities and amounts"): Ruthless may drop the pan size, never
  // an amount, a temperature or a time. Keeping the pan size is fine too.
  const { lostNumbers, withoutDishSizes, numbersIn } = require('../lib/model');
  const noPan = { steps: [st('Heat the oven to 350°F; grease the pan.'), st('Stir in 1 1/2 cups of the milk, then the rest.'), st('Bake 30 minutes.')] };
  const noAmounts = { steps: [st('Heat the oven to 350°F; grease the pan.'), st('Stir in some of the milk, then the rest.'), st('Bake 30 minutes.')] };
  assert.deepEqual(lostNumbers(payload(3), noPan), []);
  assert.deepEqual(lostNumbers(payload(3), kept), []);
  assert.deepEqual(lostNumbers(payload(3), noAmounts), ['1 1/2']);
  assert.deepEqual(lostNumbers(payload(), noPan), ['9', '13'], 'Simplify still keeps the pan size');
  assert.deepEqual(lostNumbers(payload(2), noPan), ['9', '13'], 'Aggressive still keeps the pan size');
  const r = createModel({ clientFactory: () => fakeClient(() => okResponse(noPan)), forceReal: true });
  assert.equal(JSON.parse(await r.callModel('simplify', payload(3))).steps.length, 3);
  const r2 = createModel({ clientFactory: () => fakeClient(() => okResponse(noAmounts)), forceReal: true });
  await assert.rejects(r2.callModel('simplify', payload(3)), /lost an amount, temperature or time/);
  const r3 = createModel({ clientFactory: () => fakeClient(() => okResponse(lost)), forceReal: true });
  await assert.rejects(r3.callModel('simplify', payload(3)), /lost an amount, temperature or time/);

  const dry = (pass) => JSON.stringify({ title: 'Bake', ingredients: ['2 cups flour', '1 tsp salt'],
    steps: ['In a large bowl, add 2 cups flour and 1 tsp salt and whisk well.', 'Add 2 x 400 g cans of tomatoes.',
      'Pour into a large 9x13 baking dish.', 'Bake 30 minutes.'], pass });
  const cans = 'Add 2 x 400 g cans of tomatoes.';
  assert.deepEqual(lostNumbers(dry(3), { steps: [st('Whisk the dry ingredients.'), st(cans), st('Pour into the dish; bake 30 minutes.')] }), ['1'],
    'the check is by value: the 2 of "2 x 400 g" stands in for "2 cups"');
  assert.deepEqual(lostNumbers(dry(3), { steps: [st('Whisk 2 cups flour and 1 tsp salt.'), st(cans), st('Pour into the dish; bake 30 minutes.')] }), []);
  assert.deepEqual(lostNumbers(dry(3), { steps: [st('Whisk 2 cups flour and 1 tsp salt.'), st('Add the tomatoes.'), st('Pour into the dish; bake 30 minutes.')] }), ['400']);
  assert.deepEqual(lostNumbers(dry(3), { steps: [st('Whisk the flour and salt.'), st('Add the tomatoes.'), st('Pour into the dish; bake 30 minutes.')] }), ['2', '1', '400']);

  const left = (t) => numbersIn([withoutDishSizes(t)]).map((n) => n.value);
  for (const t of ['a large 9x13 baking dish', 'a 9 x 13-inch pan', 'a 9 by 13 inch baking dish', 'a 9-inch pie dish',
    'a 10 inch cast iron skillet', 'a 2-quart casserole', 'an 8×8 cm tin', 'a 9" springform pan']) {
    assert.deepEqual(left(t), [], t);
  }
  assert.deepEqual(left('Add 2 x 400 g cans of tomatoes'), ['2', '400']);
  assert.deepEqual(left('Add 2 x 400 g tin tomatoes'), ['2', '400']);
  assert.deepEqual(left('Cut into 1-inch pieces and put in the dish'), ['1']);
  assert.deepEqual(left('Pour 1 quart milk into pan'), ['1']);
  assert.deepEqual(left('Add 1 inch ginger into pan'), ['1']);
  assert.deepEqual(left('Put 2 in the pan and 4 in a bowl'), ['2', '4']);
  assert.deepEqual(left('Roll 1/4 inch thick and place in pan'), ['0.25']);
  // Todd 2026-12-07 (review): amounts that looked like dish sizes stay required.
  for (const [t, want] of [
    ['Cut the pork into 2 cm cubes and pan fry', ['2']],
    ['Add 5 cm ginger and pan-fry for 2 minutes', ['5', '2']],
    ['Grate 2 inch ginger then pan fry', ['2']],
    ['Roll the dough into a 10 by 14 inch sheet', ['10', '14']],
    ['Roll out to a 12 inch round sheet', ['12']],
    ['Add a 10 cm kombu sheet to the water', ['10']],
    ['Lay 1 20 cm nori sheet on the mat', ['1', '20']],
    ['Add 2 x 400 tin tomatoes', ['2', '400']],
    ['Empty 2 x 150 yoghurt pot into bowl', ['2', '150']],
    ['Add 2 cm ginger\npot of water', ['2']],
    ['Brown a 2 inch piece in the pot roast', ['2']],
    // Todd 2026-12-07 (final review): only vessel descriptors may sit between a size and its vessel.
    ['Slice the tofu into 1 cm slabs for pan searing', ['1']],
    ['Slice the tofu into 1 cm slabs for pan-searing', ['1']],
    ['Cut the fish into 5 cm pieces for pan searing', ['5']],
    ['Cut the steak 2 cm thick for pan searing', ['2']],
    ['Grate 2 cm ginger over bowl', ['2']],
    ['Add 1 inch ginger per bowl', ['1']],
    ['Slice potatoes 1 cm thick for casserole', ['1']],
    ['Cut bread into 1 inch cubes for casserole', ['1']],
    ['Roll into 3 cm balls using bowl scraper', ['3']],
    ['Add 1 inch oil to the pan', ['1']],
    ['Slice the leek into 1 cm rings for the pan', ['1']],
    ['Space cookies 2 inches apart on baking sheet', ['2']],
    ['Mix 1.5 cups sugar in a 2 quart bowl', ['1.5', '2']],
    ['Sear 2 cm pan seared scallops', ['2']],
  ]) assert.deepEqual(left(t), want, t);
  for (const t of ['a 9x13 baking sheet', 'a 12 inch sheet pan', 'a 20 cm cake tin', 'a large 10-inch non-stick cast-iron skillet']) assert.deepEqual(left(t), [], t);
});
// Todd 2026-12-01 (item 4): one house style for every recipe, without changing any number.
test('simplify prompt: one house style for temperatures, times, amounts and units', () => {
  const p = KINDS.simplify.prompt;
  assert.match(p, /HOUSE STYLE/);
  assert.match(p, /temperatures as 350°F or 180°C/);
  assert.match(p, /times as 20 minutes, 1 hour, 1 1\/2 hours/);
  assert.match(p, /"two eggs" becomes "2 eggs"/);
  assert.match(p, /units as tsp, tbsp, cup or cups,\s+oz, lb, g, kg, ml and l/);
  assert.match(p, /Writing a\s+number in the house style is not changing it/);
  assert.match(p, /never change, round or convert a number/);
});
