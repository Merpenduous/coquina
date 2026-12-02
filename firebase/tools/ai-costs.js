#!/usr/bin/env node
// READ-ONLY report of what advanced features cost, from the cost ledger (Firestore aiCosts/*, written by
// functions/lib/costLog.js since 2026-12-01) and the spend ceiling's counter (usage/_global_YYYY-MM). Never writes.
// Todd, 2026-12-01: "Start tracking all the costs in detail. I want to be sure we don't get clobbered by someone with
// 10000 recipes".
//
//   REAL project (the coquina-deployer key via with-deployer):
//     powershell -NoProfile -File <path-to-repo>\firebase\tools\with-deployer.ps1 node tools/ai-costs.js --project recipe-14bb2
//   Emulator:
//     node tools/ai-costs.js --project demo-coquina --emulator 127.0.0.1:8080
//
// Options: --project <id> (required)  --emulator [host:port]  --month YYYY-MM (default: this UTC month)
//          --top N (people listed, default 25)  --out <file> (default Recipe\Outputs\costs\ai-costs-<month>.md)
// The report names accounts by uid and, on a real run, their sign-in email (Todd's own Outputs folder, gitignored).
// It prints totals to the console, never emails. Runs firebase-admin from functions/node_modules.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const REAL_PROJECT = 'recipe-14bb2';
const DEFAULT_EMULATOR = '127.0.0.1:8080';
const OUT_DIR = path.join(__dirname, '..', '..', '..', 'Outputs', 'costs');

/** Pure: where to read from and what, or why not. Exported for tests. */
function decideTarget(argv, env = {}, now = new Date()) {
  const args = argv.slice();
  const valueOf = (name) => {
    const i = args.indexOf(name);
    if (i < 0) return undefined;
    const v = args[i + 1];
    return v && !v.startsWith('--') ? v : null;
  };
  const project = valueOf('--project');
  if (project === undefined || project === null) return { ok: false, reason: '--project is required (recipe-14bb2).' };
  if (/life-ring/i.test(project)) return { ok: false, reason: `Refusing project "${project}".` };
  const thisMonth = `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, '0')}`;
  const month = valueOf('--month');
  if (month === null || (month !== undefined && !/^\d{4}-(0[1-9]|1[0-2])$/.test(month))) {
    return { ok: false, reason: '--month needs YYYY-MM.' };
  }
  const topRaw = valueOf('--top');
  const top = topRaw === undefined ? 25 : Number(topRaw);
  if (!Number.isInteger(top) || top < 1 || top > 1000) return { ok: false, reason: '--top needs a number 1-1000.' };
  const out = valueOf('--out');
  if (out === null) return { ok: false, reason: '--out needs a file path.' };
  const m = month || thisMonth;
  const base = { ok: true, project, month: m, top, out: out || path.join(OUT_DIR, `ai-costs-${m}.md`) };
  const emulatorFlag = args.includes('--emulator');
  if (emulatorFlag) {
    if (project !== REAL_PROJECT && !project.startsWith('demo-')) {
      return { ok: false, reason: `Refusing project "${project}": emulator runs take ${REAL_PROJECT} or a demo-* id.` };
    }
    return { ...base, emulatorHost: valueOf('--emulator') || env.FIRESTORE_EMULATOR_HOST || DEFAULT_EMULATOR, real: false };
  }
  if (project !== REAL_PROJECT) {
    return { ok: false, reason: `Refusing project "${project}": only ${REAL_PROJECT} is allowed (add --emulator for the emulator).` };
  }
  if (env.FIRESTORE_EMULATOR_HOST) {
    return { ok: false, reason: 'FIRESTORE_EMULATOR_HOST is set: pass --emulator to read the emulator, or unset it for the real project.' };
  }
  return { ...base, emulatorHost: null, real: true };
}

const dollars = (micros) => `$${((Number(micros) || 0) / 1e6).toFixed(2)}`;
const cents = (micros) => `${((Number(micros) || 0) / 1e4).toFixed(2)}¢`;
const num = (x) => (Number(x) || 0).toLocaleString('en-US');
const clean = (s) => String(s == null ? '' : s).replace(/[|`\u0000-\u001f\u007f]/g, '').slice(0, 120);

/** Days in [month] ("2026-12") and how many of them have passed at [now] (the whole month for a past one). */
function daysOf(month, now) {
  const [y, m] = month.split('-').map(Number);
  const total = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const thisMonth = now.getUTCFullYear() === y && now.getUTCMonth() + 1 === m;
  const elapsed = thisMonth ? Math.max(1, now.getUTCDate()) : total;
  return { total, elapsed, thisMonth };
}

/**
 * Pure: the Markdown report. [monthDoc] = aiCosts/{month} data or null; [people] = [{id, data}] from its people
 * subcollection; [ceiling] = {spentMicros, capMicros} from the spend counter; [emails] = Map uid -> email (optional).
 */
function render({ month, monthDoc, people, ceiling, emails = new Map(), top = 25, now = new Date() }) {
  const d = monthDoc || {};
  const { total, elapsed, thisMonth } = daysOf(month, now);
  const lines = [`# Coquina AI costs, ${month}`, '', `Read ${now.toISOString().slice(0, 16).replace('T', ' ')} UTC. All amounts are US$ from each call's own token use at list prices.`, ''];
  const spent = Number(ceiling && ceiling.spentMicros) || 0;
  const cap = Number(ceiling && ceiling.capMicros) || 0;
  lines.push('## The month', '');
  lines.push(`- **Spend limit:** ${dollars(spent)} of ${dollars(cap)} used (${cap ? Math.round((spent / cap) * 100) : 0}%). This counter is what stops family use.`);
  lines.push(`- **Logged in detail:** ${dollars(d.micros)} over ${num(d.calls)} model calls and ${num(d.units)} recipes or items.`);
  if (thisMonth && d.micros) {
    const pace = (Number(d.micros) / elapsed) * total;
    lines.push(`- **At this pace:** about ${dollars(pace)} by the end of the month (${elapsed} of ${total} days gone).`);
  }
  const t = d.tokens || {};
  lines.push(`- **Tokens:** ${num(t.input)} in, ${num(t.output)} out, ${num(t.cacheRead)} cache read, ${num(t.cacheWrite)} cache write.`);
  if (d.tts) lines.push(`- **Cook mode voice:** ${num(d.tts.chars)} characters synthesized in ${num(d.tts.calls)} reads (billed by Google per character).`);
  lines.push('');

  const table = (title, map, unitsCol) => {
    const rows = Object.entries(map || {}).map(([k, v]) => ({ k, micros: Number(v.micros) || 0, calls: Number(v.calls) || 0, units: Number(v.units) || 0 }))
      .sort((a, b) => b.micros - a.micros);
    if (!rows.length) return;
    lines.push(`## ${title}`, '', unitsCol ? '| | Cost | Calls | Recipes/items | Per item |' : '| | Cost | Calls |',
      unitsCol ? '|---|---:|---:|---:|---:|' : '|---|---:|---:|');
    for (const r of rows) {
      lines.push(unitsCol
        ? `| ${clean(r.k)} | ${dollars(r.micros)} | ${num(r.calls)} | ${num(r.units)} | ${r.units ? cents(r.micros / r.units) : ''} |`
        : `| ${clean(r.k)} | ${dollars(r.micros)} | ${num(r.calls)} |`);
    }
    lines.push('');
  };
  table('By feature', d.byKind, true);
  const adapt = adaptVerdicts(d.byKind && d.byKind.adapt);
  if (adapt) lines.push('## Adapt verdicts', '', adapt, '');
  table('By who pays (family = on the allowlist, paid = pack actions)', d.bySource, false);
  const cache = cacheSection(d.cache);
  if (cache) lines.push('## Cache', '', cache, '');
  if (d.byDay) {
    lines.push('## By day (UTC)', '', '| Day | Cost | Calls |', '|---|---:|---:|');
    for (const [day, v] of Object.entries(d.byDay).sort(([a], [b]) => a.localeCompare(b))) {
      lines.push(`| ${month}-${clean(day)} | ${dollars(v.micros)} | ${num(v.calls)} |`);
    }
    lines.push('');
  }

  const ranked = (people || []).map((p) => ({ id: p.id, d: p.data || {} }))
    .sort((a, b) => (Number(b.d.micros) || 0) - (Number(a.d.micros) || 0));
  lines.push(`## Top accounts (${Math.min(top, ranked.length)} of ${ranked.length})`, '');
  if (!ranked.length) {
    lines.push('Nobody used advanced features this month yet.');
  } else {
    lines.push('| Account | Cost | Share | Calls | Recipes/items | Busiest feature | Busiest day | Last used |', '|---|---:|---:|---:|---:|---|---|---|');
    const all = ranked.reduce((s, p) => s + (Number(p.d.micros) || 0), 0);
    for (const p of ranked.slice(0, top)) {
      const kinds = Object.entries(p.d.byKind || {}).sort((a, b) => (Number(b[1].micros) || 0) - (Number(a[1].micros) || 0));
      const days = Object.entries(p.d.byDay || {}).sort((a, b) => (Number(b[1].micros) || 0) - (Number(a[1].micros) || 0));
      const who = emails.get(p.id) ? `${clean(emails.get(p.id))} (\`${clean(p.id)}\`)` : `\`${clean(p.id)}\``;
      const last = p.d.lastAt && typeof p.d.lastAt.toDate === 'function' ? p.d.lastAt.toDate().toISOString().slice(0, 16).replace('T', ' ') : '';
      lines.push(`| ${who} | ${dollars(p.d.micros)} | ${all ? Math.round(((Number(p.d.micros) || 0) / all) * 100) : 0}% | ${num(p.d.calls)} | ${num(p.d.units)} | ${kinds[0] ? `${clean(kinds[0][0])} ${dollars(kinds[0][1].micros)}` : ''} | ${days[0] ? `${month}-${clean(days[0][0])} ${dollars(days[0][1].micros)}` : ''} | ${last} |`);
    }
  }
  lines.push('');
  return lines.join('\n');
}

/** AI economics review (Todd 2026-12-02): above this share of "not" answers, each one is a free Opus call worth fixing. */
const ADAPT_NOT_WARN = 0.15;

/**
 * Pure: the Adapt verdict line from aiCosts byKind.adapt (functions/lib/costLog.js verdicts / verdictMicros), or null
 * when nothing was counted. "not" answers are given back to the person but still paid for.
 */
function adaptVerdicts(adapt) {
  const v = (adapt && adapt.verdicts) || {};
  const m = (adapt && adapt.verdictMicros) || {};
  const n = (k) => Math.max(0, Number(v[k]) || 0);
  const all = n('adaptable') + n('partly') + n('not') + n('none');
  if (!all) return null;
  const share = n('not') / all;
  const pct = `${Math.round(share * 1000) / 10}%`;
  return `- ${num(all)} answers: ${num(n('adaptable'))} adaptable, ${num(n('partly'))} partly, ${num(n('not'))} not, `
    + `${num(n('none'))} without a verdict.\n- **"Not" share: ${pct}** (${dollars(m.not)} of model calls given back free). `
    + (share > ADAPT_NOT_WARN
      ? `**Above ${ADAPT_NOT_WARN * 100}%:** each "not" is a paid model call; screen recipes before asking, or improve the pre-check.`
      : `Under the ${ADAPT_NOT_WARN * 100}% line.`);
}

/**
 * Pure: the Cache section from aiCosts cache (functions/lib/costLog.js recordCacheHit / recordCost cache 'miss'), or
 * null when the caches answered nothing this month. Hits are answers given with no model call; misses are cacheable
 * requests that were asked fresh; saved = what the calls behind the hits cost (Todd 2026-12-02, "build caches").
 */
function cacheSection(cache) {
  const c = cache || {};
  const n = (x) => Math.max(0, Number(x) || 0);
  if (!n(c.hits) && !n(c.misses)) return null;
  const rate = (h, m) => (h + m ? `${Math.round((h / (h + m)) * 1000) / 10}%` : '');
  const out = [`- **${num(n(c.hits))} answers from the cache, ${num(n(c.misses))} asked fresh** (hit rate ${rate(n(c.hits), n(c.misses))}); `
    + `about ${dollars(c.savedMicros)} of model calls not made.`, '', '| Feature | Hits | Fresh | Hit rate | Saved |', '|---|---:|---:|---:|---:|'];
  const rows = Object.entries(c.byKind || {}).map(([k, v]) => ({ k, h: n(v.hits), m: n(v.misses), s: n(v.savedMicros) }))
    .sort((a, b) => b.s - a.s || b.h - a.h);
  for (const r of rows) out.push(`| ${clean(r.k)} | ${num(r.h)} | ${num(r.m)} | ${rate(r.h, r.m)} | ${dollars(r.s)} |`);
  return out.join('\n');
}

async function main() {
  const target = decideTarget(process.argv.slice(2), process.env);
  if (!target.ok) {
    console.error(target.reason);
    process.exit(1);
  }
  if (target.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;
  const functionsDir = path.join(__dirname, '..', 'functions');
  const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
  const { initializeApp, applicationDefault } = fromFunctions('firebase-admin/app');
  const { getFirestore } = fromFunctions('firebase-admin/firestore');
  const { caps } = require(path.join(functionsDir, 'lib', 'ledger.js'));
  const options = { projectId: target.project };
  if (target.real) options.credential = applicationDefault();
  const app = initializeApp(options, 'ai-costs');
  const db = getFirestore(app);
  const monthRef = db.collection('aiCosts').doc(target.month); // read only
  // Both month docs are sharded since the db review (DM-4): the doc plus its shards, summed (functions/lib/shardedCounter.js).
  const counters = require(path.join(functionsDir, 'lib', 'shardedCounter.js'));
  const [monthData, peopleSnap, g] = await Promise.all([counters.total(db, monthRef), monthRef.collection('people').get(),
    counters.total(db, db.collection('usage').doc(`_global_${target.month}`))]);
  const people = peopleSnap.docs.map((x) => ({ id: x.id, data: x.data() }));
  const emails = new Map();
  if (target.real || process.env.FIREBASE_AUTH_EMULATOR_HOST) {
    try {
      const { getAuth } = fromFunctions('firebase-admin/auth');
      const sorted = people.slice().sort((a, b) => (Number(b.data.micros) || 0) - (Number(a.data.micros) || 0)).slice(0, target.top);
      for (let i = 0; i < sorted.length; i += 100) {
        const r = await getAuth(app).getUsers(sorted.slice(i, i + 100).map((p) => ({ uid: p.id })));
        for (const u of r.users) if (u.email) emails.set(u.uid, u.email);
      }
    } catch (e) {
      console.error('Could not look up account emails; the report shows uids only.', (e && e.code) || '');
    }
  }
  const md = render({ month: target.month, monthDoc: Object.keys(monthData).length ? monthData : null, people,
    ceiling: { spentMicros: g.spentMicros, capMicros: caps(g).spendMicros }, emails, top: target.top });
  fs.mkdirSync(path.dirname(target.out), { recursive: true });
  fs.writeFileSync(target.out, md);
  const d = monthData;
  console.log(`${target.month}: spend limit ${dollars(g.spentMicros)} of ${dollars(caps(g).spendMicros)}; logged ${dollars(d.micros)} over ${num(d.calls)} calls by ${people.length} account(s).`);
  console.log(`Report: ${target.out}`);
}

if (require.main === module) {
  main().catch((e) => {
    console.error('ai-costs failed:', (e && (e.code || e.message)) || e);
    process.exit(1);
  });
}

module.exports = { decideTarget, render, daysOf, adaptVerdicts, ADAPT_NOT_WARN, cacheSection };
