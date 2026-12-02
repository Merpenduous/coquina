#!/usr/bin/env node
// Side-by-side model test for one AI kind: the same requests on a cheaper model (the candidate, Sonnet 5.5 by default)
// and the model the kind uses today (the baseline, Opus 5.5), through the SERVER'S OWN path (functions/lib/model.js
// createModel -> callModel): the same prompt, JSON schema, effort, prompt caching, refusal fallback and every check
// that decides whether an answer is used. Only the credential differs: your own Anthropic API key, not the deployed
// function's Workload Identity. Nothing is read from or written to Firebase.
//
// AI economics review (Todd 2026-12-02, "your recommendations"): Adapt and Snap stay on Opus until this test passes on
// Sonnet, the way Simplify and Standardize were moved on 2026-12-01. Adapt costs 2 actions while on Opus, 1 on Sonnet;
// Snap costs 3 actions for three photos while on Opus (2 for one or two), 2 on Sonnet whatever the count.
//
//   (once)  cd firebase/functions && npm ci
//   PowerShell:  $env:ANTHROPIC_API_KEY = "<your key>"      bash:  export ANTHROPIC_API_KEY=<your key>
//
//   node firebase/tools/model-side-by-side.js adapt                       dry run: what would be sent, and its cost
//   node firebase/tools/model-side-by-side.js adapt --run                 12 sample recipes x 2 models (~$0.50)
//   node firebase/tools/model-side-by-side.js adapt --recipes my.json --run
//   node firebase/tools/model-side-by-side.js scan --photos <folder> --run    each photo (or sub-folder of up to 3
//                                                                             photos: front, back) is one card
//
// Options: --models <candidate>,<baseline>  (default claude-sonnet-5-5,claude-opus-5-5; each needs a MODEL_PRICES row)
//          --mode handwritten|cookbook (scan; default handwritten)  --limit N  --max-dollars D (default 5: stops before
//          the estimate passes it)  --out <folder> (default <repo>/../Outputs/side-by-side)
//
// It writes <out>/<kind>-<date>.html (every answer side by side, to read) and .json (raw), and prints a verdict:
//   AUTOMATIC CHECKS PASS  = the candidate passed the server's checks at least as often as the baseline, and agreed with
//                            it (Adapt: same verdict on at least 90% of recipes and no more "not" answers than the
//                            baseline's plus 10 points; Snap: kept at least 98% of the baseline's numbers, and the same
//                            ingredient and step counts on at least 90% of cards).
//   Then READ the HTML. If the candidate's answers read as well as the baseline's, switch the kind in Firestore
//   config/ai: {models: {adapt: "claude-sonnet-5-5"}} (and later scan). No deploy: within a minute the server uses
//   Sonnet for it, and Adapt costs 1 action / Snap 2 for any photo count (the app and the website show the new price
//   from getQuota).
//   AUTOMATIC CHECKS FAIL  = keep the kind on Opus (Adapt stays 2 actions, Snap 3 for three photos).
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const FUNCTIONS_DIR = path.join(__dirname, '..', 'functions');
const DEFAULT_MODELS = ['claude-sonnet-5-5', 'claude-opus-5-5'];
const KINDS = ['adapt', 'scan'];
const IMAGE_EXT = /\.(jpe?g|png|webp|heic)$/i;
/** The app's Snap photos: 1568 px on the long side, JPEG quality 80 (coquina-app SnapScreen). */
const SNAP_LONG_SIDE = 1568;
const SNAP_QUALITY = 80;
/** Rough tokens per call for the dry-run estimate (the economics review's measured sizes), input / output. */
const ESTIMATE_TOKENS = { adapt: [2000, 1500], scan: [5500, 1400] };
/** What counts as a pass (see the header). */
const GATE = Object.freeze({ adaptAgreement: 0.9, adaptNotSlack: 0.1, scanNumbersKept: 0.98, scanSameCounts: 0.9 });

/** Pure: the run's settings from argv, or {ok:false, reason}. Exported for tests. */
function parseArgs(argv, env = {}) {
  const args = argv.slice();
  const kind = args[0];
  if (!KINDS.includes(kind)) return { ok: false, reason: `First argument: ${KINDS.join(' or ')}.` };
  const valueOf = (name) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = args[i + 1];
    return v && !v.startsWith('--') ? v : null;
  };
  const models = valueOf('--models');
  if (models === null) return { ok: false, reason: '--models needs <candidate>,<baseline>.' };
  const list = models === undefined ? DEFAULT_MODELS : models.split(',').map((m) => m.trim()).filter(Boolean);
  if (list.length !== 2 || list[0] === list[1]) return { ok: false, reason: '--models needs two different model ids.' };
  const { MODEL_PRICES } = require(path.join(FUNCTIONS_DIR, 'config.js'));
  for (const m of list) if (!MODEL_PRICES[m]) return { ok: false, reason: `${m} has no MODEL_PRICES row in functions/config.js.` };
  const limitRaw = valueOf('--limit');
  const limit = limitRaw === undefined ? Infinity : Number(limitRaw);
  if (!(limit === Infinity || (Number.isInteger(limit) && limit > 0))) return { ok: false, reason: '--limit needs a whole number.' };
  const maxRaw = valueOf('--max-dollars');
  const maxDollars = maxRaw === undefined ? 5 : Number(maxRaw);
  if (!(maxDollars > 0)) return { ok: false, reason: '--max-dollars needs a number above 0.' };
  const mode = valueOf('--mode') ?? 'handwritten';
  if (!['handwritten', 'cookbook'].includes(mode)) return { ok: false, reason: '--mode is handwritten or cookbook.' };
  const recipes = valueOf('--recipes');
  const photos = valueOf('--photos');
  if (recipes === null || photos === null) return { ok: false, reason: '--recipes / --photos need a path.' };
  if (kind === 'scan' && !photos) return { ok: false, reason: 'scan needs --photos <folder> (your own card photos).' };
  const out = valueOf('--out');
  if (out === null) return { ok: false, reason: '--out needs a folder.' };
  const run = args.includes('--run');
  if (run && !String(env.ANTHROPIC_API_KEY || '').trim()) {
    return { ok: false, reason: 'Set ANTHROPIC_API_KEY first (it is read from the environment and never printed).' };
  }
  return {
    ok: true, kind, candidate: list[0], baseline: list[1], limit, maxDollars, mode, run,
    recipes: recipes || path.join(__dirname, 'fixtures', 'side-by-side-adapt.json'),
    photos: photos || null,
    out: out || path.join(__dirname, '..', '..', '..', 'Outputs', 'side-by-side'),
  };
}

/** Pure: Adapt payloads (the app's AdaptLogic.payload shape) from a JSON array of recipes. */
function adaptCases(list, limit = Infinity) {
  if (!Array.isArray(list)) throw new Error('The recipes file must hold a JSON array.');
  const lines = (a) => (Array.isArray(a) ? a.map((x) => (typeof x === 'string' ? x : (x && (x.raw || x.text || x.name)) || ''))
    .map((s) => String(s).trim()).filter(Boolean) : []);
  return list.slice(0, limit).map((r, i) => {
    const prefs = lines(r.preferences);
    if (!prefs.length) throw new Error(`Recipe ${i + 1} has no "preferences".`);
    const payload = { title: String(r.title || `Recipe ${i + 1}`), ingredients: lines(r.ingredients), steps: lines(r.steps), preferences: prefs };
    return { id: String(i + 1), name: `${payload.title} (${prefs.join(', ')})`, payload: JSON.stringify(payload) };
  });
}

/** The cards in a photos folder: each image is one card; each sub-folder (up to 3 images, by name) is one card. */
function photoCards(dir, limit = Infinity) {
  const entries = fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
  const cards = [];
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      const files = fs.readdirSync(p).filter((f) => IMAGE_EXT.test(f)).sort().slice(0, 3).map((f) => path.join(p, f));
      if (files.length) cards.push({ name: e.name, files });
    } else if (IMAGE_EXT.test(e.name)) {
      cards.push({ name: e.name, files: [p] });
    }
  }
  return cards.slice(0, limit);
}

/** A Snap payload (the app's Snap.payload shape) with each photo made as the app makes it. */
async function scanCase(card, mode, i) {
  const sharp = require(require.resolve('sharp', { paths: [FUNCTIONS_DIR] }));
  const images = [];
  for (const f of card.files) {
    const buf = await sharp(f).rotate().resize({ width: SNAP_LONG_SIDE, height: SNAP_LONG_SIDE, fit: 'inside', withoutEnlargement: true })
      .jpeg({ quality: SNAP_QUALITY }).toBuffer();
    images.push({ mediaType: 'image/jpeg', data: buf.toString('base64') });
  }
  return { id: String(i + 1), name: card.name, payload: JSON.stringify({ mode, text: '', images }) };
}

/** Pure: the dollars a run is expected to cost (each case on both models). */
function estimateDollars(kind, cases, models) {
  const { MODEL_PRICES } = require(path.join(FUNCTIONS_DIR, 'config.js'));
  const [inTok, outTok] = ESTIMATE_TOKENS[kind];
  return models.reduce((sum, m) => sum + cases.length * (inTok * MODEL_PRICES[m].input + outTok * MODEL_PRICES[m].output) / 1e6, 0);
}

/**
 * Runs every case on both models through the server's callModel. [clientFactory] builds the SDK client (tests pass a
 * fake; the real one uses ANTHROPIC_API_KEY). Never throws for one bad answer: it is recorded as refused.
 */
async function runCases({ kind, cases, models, clientFactory, maxDollars = Infinity, log = () => {} }) {
  const { createModel } = require(path.join(FUNCTIONS_DIR, 'lib', 'model.js'));
  const { costMicros } = require(path.join(FUNCTIONS_DIR, 'lib', 'quota.js'));
  const m = createModel({ clientFactory, forceReal: true, enabled: true });
  let spent = 0;
  const results = [];
  for (const c of cases) {
    const row = { id: c.id, name: c.name, answers: {} };
    for (const model of models) {
      if (spent / 1e6 >= maxDollars) {
        row.answers[model] = { ok: false, skipped: true, why: `stopped: --max-dollars ${maxDollars} reached` };
        continue;
      }
      let micros = 0;
      let fallback = false;
      let answeredBy = null;
      const started = Date.now();
      const onUsage = (u) => { micros += costMicros(u.usage, u.model, u.fallback); fallback = fallback || u.fallback; answeredBy = u.model; };
      try {
        const text = await m.callModel(kind, c.payload, onUsage, { model });
        row.answers[model] = { ok: true, answer: JSON.parse(text), micros, fallback, answeredBy, ms: Date.now() - started };
      } catch (e) {
        row.answers[model] = { ok: false, why: e && e.name === 'ModelAnswerError' ? `refused by the checks: ${e.message}` : `API error: ${(e && (e.status || e.name)) || 'error'}`,
          micros, fallback, answeredBy, ms: Date.now() - started };
      }
      spent += micros;
      log(`${c.id} ${model}: ${row.answers[model].ok ? 'ok' : row.answers[model].why} ($${(micros / 1e6).toFixed(4)})`);
    }
    results.push(row);
  }
  return results;
}

/** A line's text: Adapt answers lines as strings, Snap as {text, unsure}. */
const lineText = (x) => (typeof x === 'string' ? x : (x && typeof x.text === 'string' ? x.text : ''));

/** Pure: the numbers (amounts, temperatures, times) in some lines, as the server's Simplify check reads them. */
function numbersOf(lines) {
  const { numbersIn } = require(path.join(FUNCTIONS_DIR, 'lib', 'model.js'));
  return numbersIn(lines.map(lineText)).map((n) => n.value);
}

/** Pure: the summary and the automatic verdict. */
function summarize(kind, results, candidate, baseline) {
  const per = (model) => {
    const a = results.map((r) => r.answers[model]).filter(Boolean);
    const done = a.filter((x) => !x.skipped);
    return {
      calls: done.length,
      ok: done.filter((x) => x.ok).length,
      micros: done.reduce((s, x) => s + (x.micros || 0), 0),
      fallbacks: done.filter((x) => x.fallback).length,
      ms: done.length ? Math.round(done.reduce((s, x) => s + (x.ms || 0), 0) / done.length) : 0,
      verdicts: kind === 'adapt' ? done.filter((x) => x.ok).reduce((o, x) => ({ ...o, [x.answer.verdict]: (o[x.answer.verdict] || 0) + 1 }), {}) : null,
    };
  };
  const cand = per(candidate);
  const base = per(baseline);
  const both = results.filter((r) => r.answers[candidate] && r.answers[candidate].ok && r.answers[baseline] && r.answers[baseline].ok);
  const reasons = [];
  if (!results.length || cand.calls < results.length || base.calls < results.length) reasons.push('not every case ran on both models');
  if (cand.calls - cand.ok > base.calls - base.ok) {
    reasons.push(`the candidate failed the checks ${cand.calls - cand.ok} times, the baseline ${base.calls - base.ok}`);
  }
  const out = { kind, candidate, baseline, cases: results.length, cand, base };
  if (kind === 'adapt') {
    const same = both.filter((r) => r.answers[candidate].answer.verdict === r.answers[baseline].answer.verdict).length;
    out.agreement = both.length ? same / both.length : 0;
    const notShare = (p) => (p.ok ? ((p.verdicts && p.verdicts.not) || 0) / p.ok : 0);
    out.notShare = { candidate: notShare(cand), baseline: notShare(base) };
    if (out.agreement < GATE.adaptAgreement) reasons.push(`same verdict on ${pct(out.agreement)} of recipes (needs ${pct(GATE.adaptAgreement)})`);
    if (out.notShare.candidate > out.notShare.baseline + GATE.adaptNotSlack) {
      reasons.push(`"not" on ${pct(out.notShare.candidate)} against the baseline's ${pct(out.notShare.baseline)}`);
    }
  } else {
    let kept = 0;
    let wanted = 0;
    let sameCounts = 0;
    for (const r of both) {
      const a = r.answers[candidate].answer;
      const b = r.answers[baseline].answer;
      const want = numbersOf([...b.ingredients, ...b.steps]);
      const have = new Set(numbersOf([...a.ingredients, ...a.steps]));
      wanted += want.length;
      kept += want.filter((v) => have.has(v)).length;
      if (a.ingredients.length === b.ingredients.length && a.steps.length === b.steps.length) sameCounts += 1;
    }
    out.numbersKept = wanted ? kept / wanted : 1;
    out.sameCounts = both.length ? sameCounts / both.length : 0;
    if (out.numbersKept < GATE.scanNumbersKept) reasons.push(`kept ${pct(out.numbersKept)} of the baseline's numbers (needs ${pct(GATE.scanNumbersKept)})`);
    if (out.sameCounts < GATE.scanSameCounts) reasons.push(`same ingredient and step counts on ${pct(out.sameCounts)} of cards (needs ${pct(GATE.scanSameCounts)})`);
  }
  out.pass = reasons.length === 0;
  out.reasons = reasons;
  out.saving = base.micros > 0 ? 1 - cand.micros / base.micros : 0;
  return out;
}

const pct = (x) => `${Math.round(x * 1000) / 10}%`;
const usd = (micros) => `$${((Number(micros) || 0) / 1e6).toFixed(4)}`;

/** Pure: the console verdict lines. */
function verdictLines(s) {
  const lines = [
    `${s.kind}: ${s.cases} case(s). Candidate ${s.candidate}: ${s.cand.ok}/${s.cand.calls} passed the checks, ${usd(s.cand.micros)}`
      + ` (${usd(s.cand.calls ? s.cand.micros / s.cand.calls : 0)} a call). Baseline ${s.baseline}: ${s.base.ok}/${s.base.calls}, ${usd(s.base.micros)}.`,
    `The candidate cost ${pct(s.saving)} less.`,
  ];
  if (s.kind === 'adapt') lines.push(`Same verdict on ${pct(s.agreement)} of recipes; "not" answers: candidate ${pct(s.notShare.candidate)}, baseline ${pct(s.notShare.baseline)}.`);
  else lines.push(`Numbers kept: ${pct(s.numbersKept)}; same ingredient and step counts on ${pct(s.sameCounts)} of cards.`);
  if (s.pass) {
    lines.push('AUTOMATIC CHECKS PASS. Now read the HTML report. If the candidate reads as well as the baseline, set Firestore',
      `config/ai {models: {${s.kind}: "${s.candidate}"}} (no deploy).${s.kind === 'adapt' ? ' Adapt then costs 1 action.' : ' Snap then costs 2 actions for any photo count.'}`);
  } else {
    lines.push(`AUTOMATIC CHECKS FAIL: ${s.reasons.join('; ')}. Keep ${s.kind} on ${s.baseline}.`);
  }
  return lines;
}

const esc = (x) => String(x == null ? '' : x).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/** Pure: the side-by-side HTML (every value escaped). */
function renderHtml(s, results, cases) {
  const block = (x) => {
    if (!x) return '<p class="muted">not run</p>';
    if (!x.ok) return `<p class="bad">${esc(x.why)}</p>`;
    const a = x.answer;
    const line = (i) => `${esc(lineText(i))}${i && i.unsure ? ' <i class="muted">(unsure)</i>' : ''}`;
    const list = (title, items) => (items && items.length ? `<h4>${esc(title)}</h4><ol>${items.map((i) => `<li>${line(i)}</li>`).join('')}</ol>` : '');
    return [
      a.verdict ? `<p><b>${esc(a.verdict)}</b> ${esc(a.reason)}</p>` : '',
      a.unmetPreferences && a.unmetPreferences.length ? `<p>Not met: ${esc(a.unmetPreferences.join(', '))}</p>` : '',
      a.title ? `<h3>${esc(a.title)}</h3>` : '',
      list('Ingredients', a.ingredients), list('Steps', a.steps), list('Changes', a.changes),
      a.notes ? `<p>${esc(a.notes)}</p>` : '',
      a.unclear && a.unclear.length ? `<p class="muted">Check: ${esc(a.unclear.join(', '))}</p>` : '',
      `<p class="muted">${usd(x.micros)} · ${x.ms} ms${x.fallback ? ' · answered by the fallback' : ''}</p>`,
    ].join('');
  };
  const sent = (c) => {
    try {
      const p = JSON.parse(c.payload);
      if (p.images) return `<p class="muted">${p.images.length} photo(s), ${esc(p.mode)}</p>`;
      return `<details><summary>Sent</summary><pre>${esc(JSON.stringify(p, null, 2))}</pre></details>`;
    } catch { return ''; }
  };
  const rows = results.map((r, i) => `<section><h2>${esc(r.id)}. ${esc(r.name)}</h2>${sent(cases[i] || {})}<div class="cols">`
    + `<div><h3 class="who">${esc(s.candidate)} (candidate)</h3>${block(r.answers[s.candidate])}</div>`
    + `<div><h3 class="who">${esc(s.baseline)} (baseline)</h3>${block(r.answers[s.baseline])}</div></div></section>`).join('\n');
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Side by side: ${esc(s.kind)}</title><style>
body{font:15px/1.45 system-ui,sans-serif;margin:16px;max-width:1200px;color:#222;background:#fff}
.cols{display:grid;grid-template-columns:1fr 1fr;gap:16px}@media(max-width:700px){.cols{grid-template-columns:1fr}}
section{border-top:1px solid #ddd;padding:8px 0}.muted{color:#777}.bad{color:#b00020}.pass{color:#1b5e20}.who{font-size:13px;color:#555}
pre{white-space:pre-wrap;font-size:12px}h4{margin:8px 0 2px}
</style></head><body><h1>Side by side: ${esc(s.kind)}</h1>
${verdictLines(s).map((l) => `<p class="${s.pass ? 'pass' : 'bad'}">${esc(l)}</p>`).join('')}
${rows}</body></html>`;
}

async function main() {
  const o = parseArgs(process.argv.slice(2), process.env);
  if (!o.ok) {
    console.error(o.reason);
    process.exit(1);
  }
  let cases;
  if (o.kind === 'adapt') {
    cases = adaptCases(JSON.parse(fs.readFileSync(o.recipes, 'utf8')), o.limit);
  } else {
    const cards = photoCards(o.photos, o.limit);
    if (!cards.length) throw new Error(`No photos in ${o.photos}.`);
    cases = [];
    for (const [i, c] of cards.entries()) cases.push(await scanCase(c, o.mode, i));
  }
  const models = [o.candidate, o.baseline];
  const estimate = estimateDollars(o.kind, cases, models);
  console.log(`${o.kind}: ${cases.length} case(s) on ${models.join(' and ')}; about $${estimate.toFixed(2)} (stops at $${o.maxDollars}).`);
  if (!o.run) {
    console.log('Dry run: nothing was sent. First request:');
    const { buildRequest } = require(path.join(FUNCTIONS_DIR, 'lib', 'model.js'));
    const req = buildRequest(o.kind, cases[0].payload, '', o.candidate);
    console.log(JSON.stringify(req, (k, v) => (k === 'data' && typeof v === 'string' ? `<${v.length} base64 characters>` : v), 2).slice(0, 4000));
    console.log('Add --run to send them (needs ANTHROPIC_API_KEY).');
    return;
  }
  const Anthropic = require(require.resolve('@anthropic-ai/sdk', { paths: [FUNCTIONS_DIR] }));
  const clientFactory = () => new Anthropic({ apiKey: process.env.ANTHROPIC_API_KEY.trim(), maxRetries: 2, timeout: 120000 });
  const results = await runCases({ kind: o.kind, cases, models, clientFactory, maxDollars: o.maxDollars, log: (l) => console.log(l) });
  const s = summarize(o.kind, results, o.candidate, o.baseline);
  fs.mkdirSync(o.out, { recursive: true });
  const stamp = new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-');
  const base = path.join(o.out, `${o.kind}-${stamp}`);
  fs.writeFileSync(`${base}.html`, renderHtml(s, results, cases));
  fs.writeFileSync(`${base}.json`, JSON.stringify({ summary: s, results }, null, 2));
  console.log('');
  for (const l of verdictLines(s)) console.log(l);
  console.log(`Report: ${base}.html`);
  process.exitCode = s.pass ? 0 : 2;
}

if (require.main === module) {
  main().catch((e) => {
    console.error('model-side-by-side failed:', (e && (e.message || e.code)) || e);
    process.exit(1);
  });
}

module.exports = { parseArgs, adaptCases, photoCards, scanCase, estimateDollars, runCases, summarize, verdictLines, renderHtml, GATE, DEFAULT_MODELS };
