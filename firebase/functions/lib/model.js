// The AI model call: callModel(kind, payload) -> JSON text for the app.
//
// Real path: Claude (the kind's model, lib/aiConfig.js modelFor) through the Anthropic SDK, authenticated with Workload Identity
// Federation. No API key exists anywhere: the deployed function fetches a fresh Google identity token from the
// metadata server for its runtime service account and the SDK exchanges it for a short-lived Anthropic token.
// Passing `credentials` explicitly also means the SDK never reads ANTHROPIC_API_KEY / ANTHROPIC_AUTH_TOKEN (a
// credential given in code is the client's only one), and baseURL is passed so ANTHROPIC_BASE_URL is ignored too.
//
// Stub path (canned JSON with "stub": true; AiBackedRecipeAi keeps its offline rules when it sees it):
//   - AI_ENABLED is false in config.js (the kill switch), or
//   - FUNCTIONS_EMULATOR is "true" (the Local Emulator Suite), or
//   - not running on Cloud Functions/Cloud Run at all (no K_SERVICE): plain `node --test` and scripts.
// Tests drive the real path only through createModel({ clientFactory }) with a fake client.
//
// Every failure (refusal, max_tokens, bad JSON, network/API error) throws, and index.js gives the help back.
'use strict';

const { AI_ENABLED, ANTHROPIC, AI_LIMITS, MODELS_WITHOUT_FALLBACK } = require('../config');

/** Todd 2026-12-01: the model a kind uses unless config/ai says otherwise (config.js AI_MODELS; else ANTHROPIC.model,
 *  Sonnet 5.5 since 2026-12-02). One definition, in lib/aiConfig.js, which also takes the config/ai override. */
const aiConfig = require('./aiConfig');
const modelFor = (kind) => aiConfig.modelFor(kind);
const { KINDS, systemPrompt } = require('./aiKinds');
const { payloadProblem, answerProblem, repairAnswer } = require('./aiGuards');
const adaptLib = require('./adapt');
const labelLib = require('./label');

const CANNED = Object.freeze({
  simplify: { steps: [] },
  organize: { recipes: [] },
  tidy: { title: '', ingredients: [], steps: [], changes: [] },
  tidybatch: { recipes: [] },
  scan: {
    title: '', servings: '', prepTime: '', cookTime: '', totalTime: '', description: '', source: '', tags: [],
    ingredients: [], steps: [], notes: '', unclear: [],
  },
  learnformat: {
    formatName: '', container: 'json', extensions: [], mustContain: [], recordsPath: '', delimiter: '', recordStart: '',
    ingredientsHeading: '', stepsHeading: '',
    fields: { title: '', ingredients: '', steps: '', servings: '', totalMinutes: '', tags: '', photo: '', sourceUrl: '' },
    ingredientSplit: '', stepSplit: '', recipes: [],
  },
  // Todd's change (1.0.21): "Adapt to my preferences". The app sees "stub" and says it isn't switched on yet.
  adapt: { title: '', ingredients: [], steps: [], changes: [] },
  // Todd 2026-12-01 (item 8): the app sees "stub" and says Standardize isn't switched on yet.
  standardize: { ingredients: [], changes: [] },
  // Todd 2026-12-01 (collector build plan): the app sees "stub" and says these aren't switched on yet.
  filecollections: { recipes: [] },
  compare: { summary: '', differences: [] },
  // Todd 2026-12-01: the barcode scanner's label read. "" = no name (the app asks the person to type or say it).
  label: { brand: '', product: '', category: '' },
});

const METADATA_IDENTITY_URL = 'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity';

function stubAnswer(kind) {
  const body = CANNED[kind];
  if (!body) throw new Error(`No model route for kind ${kind}`);
  return JSON.stringify({ stub: true, kind, ...body });
}

/** True when this process may call the real API: switch on, not the emulator, running on Cloud Functions. */
function realModelAllowed(env = process.env, enabled = AI_ENABLED) {
  if (!enabled) return false;
  if (env.FUNCTIONS_EMULATOR === 'true') return false;
  return Boolean(env.K_SERVICE);
}

/**
 * Identity token provider for the SDK's OIDC federation: a FRESH Google-signed token on every call (the exchange
 * treats each token's jti as single-use). Never logs the token.
 */
function makeIdentityTokenProvider(fetchImpl = fetch, audience = ANTHROPIC.audience) {
  return async () => {
    const url = `${METADATA_IDENTITY_URL}?audience=${encodeURIComponent(audience)}&format=full`;
    const res = await fetchImpl(url, {
      headers: { 'Metadata-Flavor': 'Google' },
      signal: AbortSignal.timeout(ANTHROPIC.identityTimeoutMs),
    });
    if (!res.ok) throw new Error(`metadata identity token request failed: HTTP ${res.status}`);
    const token = (await res.text()).trim();
    if (!token) throw new Error('metadata identity token was empty');
    return token;
  };
}

/** The real SDK client. Required lazily so a stub-only process never loads the SDK. */
function defaultClientFactory() {
  const Anthropic = require('@anthropic-ai/sdk');
  const { oidcFederationProvider } = require('@anthropic-ai/sdk/lib/credentials/oidc-federation');
  return new Anthropic({
    baseURL: ANTHROPIC.baseURL,
    timeout: ANTHROPIC.timeoutMs,
    maxRetries: ANTHROPIC.maxRetries,
    credentials: oidcFederationProvider({
      identityTokenProvider: makeIdentityTokenProvider(fetch),
      federationRuleId: ANTHROPIC.federationRuleId,
      organizationId: ANTHROPIC.organizationId,
      serviceAccountId: ANTHROPIC.serviceAccountId,
      baseURL: ANTHROPIC.baseURL,
      fetch: withTimeout(fetch, ANTHROPIC.exchangeTimeoutMs),
    }),
  });
}

/**
 * The SDK's token exchange has no timeout of its own. Bound it, so a hung exchange cannot run aiRequest into its
 * function timeout (a killed function never reaches index.js's catch, so the help would not be given back).
 */
function withTimeout(fetchImpl, ms) {
  return (url, init = {}) => fetchImpl(url, { ...init, signal: init.signal || AbortSignal.timeout(ms) });
}

/** Safe, diagnosable error fields for logs: class, HTTP status and request id. Never the message or body. */
function errorInfo(e) {
  if (!e) return { error: 'error' };
  return {
    error: e.name || (e.constructor && e.constructor.name) || 'error',
    status: e.status ?? e.statusCode ?? null,
    requestId: e.requestID ?? e.requestId ?? null,
  };
}

/**
 * Todd's change (app 1.0.10): a scan payload is {"mode", "text", "images": [{"mediaType", "data" (base64)}]}. The
 * images go to the model as image blocks; the rest stays in the <payload> text. Anything else is sent as it is.
 */
/**
 * Todd's report (2026-11-30, "it runs, then shuts off"): the step-count check refused three Simplify answers in a row
 * for one recipe, because the prompt's "never more steps than the original" gives the model no number to keep to.
 * The simplify payload now carries the allowed range in plain words after it.
 */
function stepRangeNote(payload) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return ''; }
  const n = p && Array.isArray(p.steps) ? p.steps.length : 0;
  if (n === 0) return '';
  const [least, most] = simplifyRange(p);
  const names = sectionNames(p);
  const word = (k) => (k === 1 ? 'step' : 'steps');
  return `\nThe payload has ${n} ${word(n)}. Answer with at least ${least} and at most ${most} ${word(most)}`
    + (most > n ? ': split a long step only where it holds separate actions.' : ': when a step is long, shorten its wording rather than splitting it into more steps.')
    + (names.length > 0 ? `\nKeep its ${names.length} ${names.length === 1 ? 'section' : 'sections'}: ${names.map((s) => JSON.stringify(s)).join(', ')}.` : '');
}

/**
 * Todd 2026-12-01 (item 2): the step headings the app sent in "sections" (one per step, "" for none), distinct and
 * in order. Empty when there are none, or when the list does not line up with the steps (then it is ignored).
 */
function sectionNames(p) {
  if (!p || !Array.isArray(p.steps) || !Array.isArray(p.sections) || p.sections.length !== p.steps.length) return [];
  const out = [];
  for (const s of p.sections) {
    const t = typeof s === 'string' ? s.trim() : '';
    if (t && !out.includes(t)) out.push(t);
  }
  return out;
}

/** stepRange, raised so every section can keep at least one step. */
function simplifyRange(p) {
  const n = p && Array.isArray(p.steps) ? p.steps.length : 0;
  const [least, most] = stepRange(n);
  return [Math.min(Math.max(least, sectionNames(p).length), most), most];
}

const SECTIONS_LOST = 'simplify lost a section of the recipe';

/**
 * Sections in a Simplify answer: a heading the payload did not have becomes "" (and every step's is "" when it had
 * none), and an answer that dropped one of the payload's headings is refused (asked once more, like a wrong count).
 */
function keepSections(payload, parsed) {
  let p;
  try { p = JSON.parse(payload); } catch (e) { p = null; }
  const names = sectionNames(p);
  const steps = parsed.steps.map((st) => {
    if (!st || typeof st !== 'object') return st;
    const t = typeof st.section === 'string' ? st.section.trim() : '';
    return { ...st, section: names.includes(t) ? t : '' };
  });
  const kept = new Set(steps.map((st) => (st && typeof st === 'object' ? st.section : '')));
  if (names.some((s) => !kept.has(s))) throw new ModelAnswerError(SECTIONS_LOST, 'sections');
  return { ...parsed, steps };
}

/**
 * The step counts a Simplify answer may have for an n-step recipe: at most n (Todd: fewer steps, never 11 short
 * ones for 11 long ones), except that 1 to 3 long steps may become up to 5 (Todd 2026-12-01: paragraph recipes
 * could never be simplified); at least 2 when the recipe has 4 or more, so it is never one blob. The app checks
 * the same range (packages/core AiBackedRecipeAi.acceptableStepCount).
 */
function stepRange(n) {
  return [n >= 4 ? 2 : 1, n <= 3 ? 5 : n];
}

function userContent(kind, payload) {
  if (kind === 'simplify') return `<payload>\n${payload || '{}'}\n</payload>${stepRangeNote(payload)}`;
  if (kind !== 'scan' && kind !== 'label') return `<payload>\n${payload || '{}'}\n</payload>`;
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { p = {}; }
  const images = Array.isArray(p.images) ? p.images : [];
  // Todd 2026-12-01: a label read is the photo alone (its one image block) and a one-line ask; nothing else is sent.
  const imageBlocks = images.map((im) => ({
    type: 'image',
    source: { type: 'base64', media_type: im.mediaType === 'image/png' ? 'image/png' : 'image/jpeg', data: String(im.data || '') },
  }));
  if (kind === 'label') return [...imageBlocks, { type: 'text', text: '<payload>\n{"ask": "name this product"}\n</payload>' }];
  const rest = { mode: p.mode === 'handwritten' ? 'handwritten' : 'cookbook', text: typeof p.text === 'string' ? p.text : '' };
  return [
    ...imageBlocks,
    { type: 'text', text: `<payload>\n${JSON.stringify(rest)}\n</payload>` },
  ];
}

/** Why a scan payload can't be sent (too many / no usable photos and no text), or null. */
function scanPayloadProblem(payload, maxImages) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return 'scan payload was not JSON'; }
  const images = Array.isArray(p.images) ? p.images : [];
  if (images.length > maxImages) return 'too many photos';
  if (images.some((im) => !im || typeof im.data !== 'string' || im.data.length < 100)) return 'a photo was empty';
  if (images.length === 0 && !(typeof p.text === 'string' && p.text.trim())) return 'nothing to read';
  return null;
}

/** The request body for one kind. No thinking field (adaptive is the default), no temperature/top_p, no prefill. */
function buildRequest(kind, payload, retryNote = '', model = modelFor(kind)) {
  const k = KINDS[kind];
  const content = userContent(kind, payload);
  const req = {
    model,
    max_tokens: k.maxTokens,
    // Todd's change (2026-12-01, cut the running cost): the system prompt is the same for every call of a kind, so it
    // is cached (5-minute TTL). Within a run of calls (Tidy everything, a batch Clean up) the repeats are billed as cache
    // reads at about a twentieth of the input price (MODEL_PRICES.cacheRead) instead of in full. A prompt under the
    // model's minimum (512 tokens on Opus 5.5) is simply not cached: no error, same answer either way.
    system: [{ type: 'text', text: systemPrompt(kind), cache_control: { type: 'ephemeral' } }],
    output_config: { effort: k.effort, format: { type: 'json_schema', schema: k.schema } },
    messages: [{ role: 'user', content: retryNote && typeof content === 'string' ? `${content}\n${retryNote}` : content }],
  };
  if (ANTHROPIC.serverSideFallback && !MODELS_WITHOUT_FALLBACK.includes(model)) {
    req.betas = [ANTHROPIC.fallbackBeta];
    req.fallbacks = 'default';
  }
  return req;
}

/**
 * Simplify should return fewer (or equal) steps than the recipe has, and not collapse a 4+ step recipe into a single
 * step. Unparseable/stepless payloads are not judged here.
 */
/**
 * Todd's change (1.0.26): a "Go further" pass ("pass": 2 or 3) whose steps came back the same as it sent (spacing and
 * case aside) did nothing, so aiRequest gives the use back.
 */
function unchangedFurtherPass(payload, parsed) {
  let input;
  try { input = JSON.parse(payload); } catch (e) { return false; }
  if (!input || !(input.pass === 2 || input.pass === 3) || !Array.isArray(input.steps) || !Array.isArray(parsed.steps)) {
    return false;
  }
  const norm = (s) => String(s || '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');
  const sent = input.steps.map(norm).join('|');
  const got = parsed.steps.map((st) => norm(st && typeof st === 'object' ? st.text : st)).join('|');
  return sent === got;
}

const STEP_COUNT_REFUSED = 'simplify returned an unusable number of steps';
const NUMBERS_LOST = 'simplify lost an amount, temperature or time';

/** Simplify answers refused for these reasons are asked for once more, with the note (still one use). */
const RETRY_NOTES = Object.freeze({
  [STEP_COUNT_REFUSED]: 'Your last answer had the wrong number of steps. Keep to the range above.',
  [SECTIONS_LOST]: 'Your last answer left out a section. Keep every section listed above, each with its heading.',
  [NUMBERS_LOST]: 'Your last answer left out numbers from the recipe. Keep every amount, temperature and time exactly.',
});

const VULGAR = Object.freeze({
  '½': '1/2', '⅓': '1/3', '⅔': '2/3', '¼': '1/4', '¾': '3/4', '⅕': '1/5', '⅖': '2/5', '⅗': '3/5', '⅘': '4/5',
  '⅙': '1/6', '⅚': '5/6', '⅛': '1/8', '⅜': '3/8', '⅝': '5/8', '⅞': '7/8',
});
const TEMP_AFTER = /^\s*(?:°|º|degrees?\b|deg\b|[FC]\b)/i;
const TIME_AFTER = /^(?:\s*(?:-|–|to)\s*[\d./ ]+)?\s*(?:min(?:ute)?s?|hours?|hrs?|sec(?:ond)?s?)\b/i;

/**
 * Todd 2026-12-01 (item 3): the numbers in some steps, as values ("1 1/2", "1½" and "1.5" are all 1.5), each marked
 * as a temperature, a time or another number (an amount, a pan size).
 */
function numbersIn(texts) {
  const out = [];
  for (const raw of texts) {
    const text = String(raw || '').replace(/(\d)?([½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞])/g, (m, d, f) => (d ? `${d} ${VULGAR[f]}` : VULGAR[f]))
      .replace(/(\d),(\d{3})\b/g, '$1$2');
    const rx = /(\d+)\s+(\d+)\/(\d+)|(\d+)\/(\d+)|\d+(?:\.\d+)?/g;
    let m;
    while ((m = rx.exec(text)) !== null) {
      let value;
      if (m[1] !== undefined) value = Number(m[1]) + Number(m[2]) / Number(m[3]);
      else if (m[4] !== undefined) value = Number(m[4]) / Number(m[5]);
      else value = Number(m[0]);
      if (!Number.isFinite(value)) continue;
      const after = text.slice(m.index + m[0].length);
      const type = TEMP_AFTER.test(after) ? 'temp' : TIME_AFTER.test(after) ? 'time' : 'other';
      out.push({ value: String(Math.round(value * 1000) / 1000), type, text: m[0] });
    }
  }
  return out;
}

// Todd 2026-12-07: the size of a pan or dish, which Ruthless may drop: "9x13 baking dish", "9 by 13 inch pan",
// "9-inch pie dish", "2-quart casserole". Only a size written right before the vessel on the same line, with nothing
// between them but up to 3 words from a fixed list of vessel descriptors (DESCRIPTORS), so "1 cm slabs for pan
// searing", "2 cm ginger over bowl" and "2 x 400 g cans" stay amounts. A bare "sheet" (of dough, of nori) and "pan
// fry" / "pan searing" / "pot roast" are not vessels, and a tin or pot needs a length unit ("2 x 400 tin tomatoes" is
// an amount). When in doubt it is NOT a dish size, so the number stays required.
const DESCRIPTORS = 'large|small|medium|deep|shallow|heavy|round|square|rectangular|oval|glass|ceramic|metal|nonstick|'
  + 'non-stick|ovenproof|oven-safe|cast|iron|baking|roasting|pie|cake|loaf|tart|muffin|bundt|springform|casserole|'
  + 'gratin|mixing|greased|lined|buttered';
const vesselAfter = (nouns) => String.raw`[ \t]+(?:(?:${DESCRIPTORS})[ \t-]+){0,3}(?:${nouns})\b(?![ \t-]*(?:fry|fried|roast|sear))`;
const VESSELS = 'pan|saucepan|bowl|dish|skillet|casserole|baking sheet|cookie sheet|sheet pan|sheet tray';
const LENGTH = String.raw`(?:inch(?:es)?|in\.|"|cm)`;
const DISH_SIZES = [
  new RegExp(String.raw`(?<![\d./])\d+(?:\.\d+)?[ \t]*(?:x|×|by)[ \t]*\d+(?:\.\d+)?(?:[ \t-]*${LENGTH}${vesselAfter(`${VESSELS}|tin|pot`)}|${vesselAfter(VESSELS)})`, 'gi'),
  new RegExp(String.raw`(?<![\d./])\d+(?:\.\d+)?(?:[ \t-]*(?:inch(?:es)?|"|cm)|-(?:quart|qt|lit(?:re|er)))${vesselAfter(`${VESSELS}|tin|pot`)}`, 'gi'),
];
const withoutDishSizes = (text) => DISH_SIZES.reduce((t, rx) => t.replace(rx, ' '), String(text || ''));

/**
 * The numbers in the payload's steps that a Simplify answer lost. Every temperature, time, amount and other number
 * must survive at every strength.
 * Todd 2026-12-07 ("Ruthless simplify should keep quantities and amounts"): Ruthless ("pass": 3) used to be let off
 * every number that is not a temperature or a time, so "add the dry ingredients" could stand for "2 cups flour and
 * 1 tsp salt". Now it is let off only the size of a pan or dish (withoutDishSizes), which its prompt still drops;
 * keeping one is never an error.
 */
function lostNumbers(payload, parsed) {
  let p;
  try { p = JSON.parse(payload); } catch (e) { return []; }
  if (!p || !Array.isArray(p.steps) || !Array.isArray(parsed.steps)) return [];
  const answer = new Set(numbersIn(parsed.steps.flatMap((st) => (st && typeof st === 'object' ? [st.text, st.detail] : [st])))
    .map((n) => n.value));
  const lost = [];
  for (const n of numbersIn(p.pass === 3 ? p.steps.map(withoutDishSizes) : p.steps)) {
    if (!answer.has(n.value) && !lost.includes(n.text)) lost.push(n.text);
  }
  return lost;
}

function sensibleStepCount(payload, parsed) {
  let input;
  try { input = JSON.parse(payload); } catch (e) { return true; }
  if (!input || !Array.isArray(input.steps) || input.steps.length === 0) return true;
  if (!Array.isArray(parsed.steps)) return false;
  const [least, most] = simplifyRange(input);
  const m = parsed.steps.length;
  return m >= least && m <= most;
}

/** Minimal check that a parsed answer matches the kind's schema (objects, arrays, strings). */
function matchesSchema(schema, value) {
  switch (schema.type) {
    case 'object':
      if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
      return (schema.required || []).every((key) => key in value && matchesSchema(schema.properties[key], value[key]));
    case 'array':
      return Array.isArray(value) && value.every((v) => matchesSchema(schema.items, v));
    case 'string':
      return typeof value === 'string';
    default:
      return true;
  }
}

class ModelAnswerError extends Error {
  constructor(message, stopReason) {
    super(message);
    this.name = 'ModelAnswerError';
    this.stopReason = stopReason;
  }
}

function logUsage(fields) {
  // kind, model, stop_reason, token counts and latency only: never payload, answer or tokens.
  console.log(JSON.stringify({ event: 'aiModel', ...fields }));
}

/**
 * @param {object} [opts]
 * @param {() => object} [opts.clientFactory] builds the SDK client once (tests pass a fake)
 * @param {boolean} [opts.forceReal] skip the environment gate (tests with a fake client only)
 * @param {object} [opts.env] environment for the gate (defaults to process.env)
 * @param {boolean} [opts.enabled] kill switch (defaults to config AI_ENABLED)
 */
function createModel(opts = {}) {
  const clientFactory = opts.clientFactory || defaultClientFactory;
  let client = null;

  function useReal() {
    if (opts.forceReal) return opts.enabled !== false;
    return realModelAllowed(opts.env || process.env, opts.enabled === undefined ? AI_ENABLED : opts.enabled);
  }

  /** [onUsage] ({model, usage, fallback}) runs once the API has answered, before any check of the answer, so a call
   *  that is later refused (bad JSON, guards) is still paid for in the monthly spend. Not called for the stub. */
  async function callModel(kind, payload, onUsage, callOpts = {}) {
    if (!KINDS[kind]) throw new Error(`No model route for kind ${kind}`);
    // Todd 2026-12-01: config/ai may name another priced model for this kind (index.js passes it in).
    const model = callOpts.model || modelFor(kind);
    if (!useReal()) {
      // Todd's change (1.0.22): the emulator suite can ask the stand-in for an adapt verdict (lib/adapt.js).
      const env = opts.env || process.env;
      const test = kind === 'adapt' && env.FUNCTIONS_EMULATOR === 'true' ? adaptLib.emulatorAnswer(payload) : null;
      // Todd 2026-12-01: the emulator suite can make the label stand-in fail or name something (lib/label.js).
      if (kind === 'label' && env.FUNCTIONS_EMULATOR === 'true') {
        const t = labelLib.emulatorAnswer(payload);
        if (t === 'fail') throw new ModelAnswerError('emulator test failure', 'test');
        if (t) return t;
      }
      return test || stubAnswer(kind);
    }

    // organize / tidy / adapt: a payload whose answer could not be checked is never sent.
    const badPayload = kind === 'scan' ? scanPayloadProblem(payload, AI_LIMITS.scanMaxImages)
      : kind === 'label' ? labelLib.labelPayloadProblem(payload) : payloadProblem(kind, payload);
    if (badPayload) throw new ModelAnswerError(badPayload, 'payload');

    if (!client) client = clientFactory(); // lazily, once per instance
    try {
      return await askOnce(kind, payload, onUsage, '', model);
    } catch (e) {
      // Todd's report (2026-11-30): a Simplify answer with the wrong number of steps is asked for once more, with the
      // count repeated. Still one use for the person; both calls go on the month's spend through onUsage.
      if (kind !== 'simplify' || !(e instanceof ModelAnswerError) || !RETRY_NOTES[e.message]) throw e;
      return askOnce(kind, payload, onUsage, e.retryNote || RETRY_NOTES[e.message], model);
    }
  }

  async function askOnce(kind, payload, onUsage, retryNote, model) {
    const started = Date.now();
    let response;
    try {
      response = await client.beta.messages.create(buildRequest(kind, payload, retryNote, model));
    } catch (e) {
      logUsage({ kind, model, ok: false, ...errorInfo(e), latencyMs: Date.now() - started });
      throw e;
    }
    const usage = response.usage || {};
    const answerText = (response.content || []).filter((b) => b.type === 'text').map((b) => b.text).join('');
    // Todd's change (1.0.22): the adapt verdict goes in the same log event (jsonPayload.verdict), so declines can be
    // counted. Only the one word: never the reason or the recipe.
    const v = kind === 'adapt' ? adaptLib.verdictOf(answerText) : null;
    logUsage({
      ...(kind === 'adapt' ? { verdict: v ? v.verdict : 'none' } : {}),
      kind,
      model: response.model || model,
      stop_reason: response.stop_reason,
      input_tokens: usage.input_tokens,
      output_tokens: usage.output_tokens,
      cache_read_input_tokens: usage.cache_read_input_tokens,
      cache_creation_input_tokens: usage.cache_creation_input_tokens,
      fallback: (response.content || []).some((b) => b.type === 'fallback'),
      latencyMs: Date.now() - started,
    });
    if (typeof onUsage === 'function') {
      try {
        onUsage({ model: response.model || model, usage,
          fallback: (response.content || []).some((b) => b.type === 'fallback') });
      } catch (e) { /* spend accounting never breaks an answer */ }
    }

    if (response.stop_reason === 'refusal') {
      throw new ModelAnswerError('model declined', 'refusal');
    }
    if (response.stop_reason === 'max_tokens') {
      throw new ModelAnswerError('model answer was cut off', 'max_tokens');
    }
    const text = answerText;
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch (e) {
      throw new ModelAnswerError('model answer was not JSON', response.stop_reason);
    }
    return checkAnswer(kind, payload, parsed, response.stop_reason);
  }

  return { callModel };
}

/**
 * Every server-side check of a parsed answer (schema, Simplify's step count, sections and numbers, label cleaning,
 * repairs, the kind's guards), as askOnce applies them to the model's answer. Answers the JSON text the app gets, or
 * throws ModelAnswerError. Also run on a cached answer (recheckCached), so a cache hit passes the same checks.
 */
function checkAnswer(kind, payload, parsed, stopReason) {
  if (!matchesSchema(KINDS[kind].schema, parsed)) {
    throw new ModelAnswerError('model answer did not match the schema', stopReason);
  }
  if (kind === 'simplify' && !sensibleStepCount(payload, parsed)) {
    // Todd wants fewer steps, but still separate ones: more steps than the original, or everything crammed into
    // one step when the original had 4+, is refused (the use is given back).
    throw new ModelAnswerError(STEP_COUNT_REFUSED, stopReason);
  }
  if (kind === 'simplify') parsed = keepSections(payload, parsed);
  // Todd 2026-12-01: a label product is trimmed to 50 characters (brand 30, "" when there is no product); digits only or under 2 letters becomes "".
  if (kind === 'label') parsed = labelLib.cleanLabel(parsed.brand, parsed.product, parsed.category);
  if (kind === 'simplify') {
    // Todd 2026-12-01 (item 3): every amount, temperature and time survives, or it is asked once more, naming them.
    const lost = lostNumbers(payload, parsed);
    if (lost.length > 0) {
      const err = new ModelAnswerError(NUMBERS_LOST, stopReason);
      err.retryNote = `Your last answer left out these numbers from the recipe: ${lost.slice(0, 12).join(', ')}. `
        + 'Keep every amount, temperature and time exactly as written.';
      throw err;
    }
  }
  // Todd's change (1.0.25): repair what can be repaired (a bad line keeps its original text, junk or diet tags are
  // dropped) before the checks, so one line no longer refuses the whole answer.
  parsed = repairAnswer(kind, payload, parsed);
  const badAnswer = answerProblem(kind, payload, parsed);
  if (badAnswer) throw new ModelAnswerError(badAnswer, stopReason);
  delete parsed.stub; // never let a real answer look like the stub
  if (kind === 'simplify' && unchangedFurtherPass(payload, parsed)) parsed.unchanged = true; // Todd's change (1.0.26)
  return JSON.stringify({ kind, ...parsed });
}

/**
 * Todd 2026-12-02 ("build caches"): a cached answer (lib/answerCache.js) runs through checkAnswer again, exactly as a
 * fresh one would, so a guard added or tightened since it was stored still applies. Answers the text to send, or
 * throws ModelAnswerError (index.js then asks the model instead). The flags checkAnswer adds itself are recomputed.
 */
function recheckCached(kind, payload, text) {
  if (!KINDS[kind]) throw new Error(`No model route for kind ${kind}`);
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (e) {
    throw new ModelAnswerError('cached answer was not JSON', 'cache');
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed) || parsed.stub || parsed.kind !== kind) {
    throw new ModelAnswerError('cached answer is not an answer of this kind', 'cache');
  }
  // The payload check callModel makes before a real call (a guard tightened since the answer was stored).
  const badPayload = kind === 'label' ? null : payloadProblem(kind, payload);
  if (badPayload) throw new ModelAnswerError(badPayload, 'payload');
  const { kind: _kind, unchanged: _unchanged, ...rest } = parsed;
  return checkAnswer(kind, payload, rest, 'cache');
}

/**
 * Tidy in the background (2026-12-02): the note a refused Simplify answer is asked again with (callModel's one retry),
 * or null when aiRequest would not ask again. The batch path (lib/tidyJobs.js) asks again in a follow-up batch.
 */
function retryNoteFor(e) {
  if (!(e instanceof ModelAnswerError) || !RETRY_NOTES[e.message]) return null;
  return e.retryNote || RETRY_NOTES[e.message];
}

const defaultModel = createModel();

/**
 * @param {string} kind one of AI_KINDS
 * @param {string} payload the kind-specific JSON string from the app
 * @returns {Promise<string>} the model's answer, as JSON text
 */
function callModel(kind, payload, onUsage, callOpts) {
  return defaultModel.callModel(kind, payload, onUsage, callOpts);
}

module.exports = {
  modelFor, numbersIn, lostNumbers, withoutDishSizes,
  callModel, createModel, buildRequest, makeIdentityTokenProvider, realModelAllowed, matchesSchema,
  ModelAnswerError, CANNED, METADATA_IDENTITY_URL, withTimeout, errorInfo, defaultClientFactory, userContent, scanPayloadProblem,
  unchangedFurtherPass, stepRange, sectionNames, keepSections, checkAnswer, recheckCached, retryNoteFor, stubAnswer,
};
