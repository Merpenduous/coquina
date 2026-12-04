// The website's ideas board choices (src/ideas_board.js) over the app's own core (coquina-app packages/core at
// coquina-core.ref): what shows, in what order, the filter line and Todd's Manage list, as the app's IdeasScreen.tsx.
// ideas_board.js imports the core's TypeScript, so this bundles it with esbuild first; skipped without the core.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import * as esbuild from 'esbuild';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');
const coreDir = [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core'), join(web, '..', '..', 'coquina-app', 'packages', 'core')]
  .filter(Boolean).find((d) => existsSync(join(d, 'src', 'ideas', 'ideas.ts')));

async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'ideas-test-'));
  const out = join(dir, 'board.mjs');
  await esbuild.build({
    stdin: {
      contents: "export * from './src/ideas_board.js'; export { idea, Ideas } from '@coquina/core-src/ideas/ideas';",
      resolveDir: web, loader: 'js',
    },
    bundle: true, format: 'esm', platform: 'node', outfile: out, logLevel: 'silent', nodePaths: [join(web, 'node_modules')],
    plugins: [{ name: 'core', setup(b) { b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) })); } }],
  });
  try { return await import(pathToFileURL(out).href); } finally { rmSync(dir, { recursive: true, force: true }); }
}

const skip = coreDir ? false : 'coquina-app packages/core not found (coquina-core.ref)';

test('board: unshipped by default, Top by score then newest, blocked people hidden, my waiting ideas shown', { skip }, async () => {
  const { shownIdeas, idea } = await load();
  const a = idea('a', 'Alpha', 'u1', 'Al', 100, { up: 3 });
  const b = idea('b', 'Beta', 'u2', 'Be', 300, { up: 3 });
  const c = idea('c', 'Gamma', 'u3', 'Ga', 200, { up: 9, status: 'shipped' });
  const d = idea('d', 'Delta', 'bad', 'Ba', 400, { up: 50 });
  const w = idea('w', 'Mine waiting', 'me', 'Me', 500, { hidden: true, moderation: 'pending' });
  const base = { list: [a, b, c, d], waiting: [w], admin: false, review: false, blocked: new Set(['bad']), newest: false, mineOnly: false, shippedOnly: false, me: 'me' };
  assert.deepEqual(shownIdeas(base).map((i) => i.id), ['b', 'a', 'w']);
  assert.deepEqual(shownIdeas({ ...base, newest: true }).map((i) => i.id), ['w', 'b', 'a']);
  assert.deepEqual(shownIdeas({ ...base, shippedOnly: true }).map((i) => i.id), ['c']);
  assert.deepEqual(shownIdeas({ ...base, mineOnly: true }).map((i) => i.id), ['w']);
  assert.deepEqual(shownIdeas({ ...base, list: null, waiting: [] }), []);
});

test('Todd: sees blocked people, Review ideas lists pending and rejected newest first, no waiting list of his own', { skip }, async () => {
  const { shownIdeas, toReview, idea } = await load();
  const p = idea('p', 'Pending', 'u1', 'P', 100, { hidden: true, moderation: 'pending' });
  const n = idea('n', 'Needs', 'u2', 'N', 300, { hidden: true, moderation: 'needs_human' });
  const r = idea('r', 'Rejected', 'u3', 'R', 200, { hidden: true, moderation: 'rejected' });
  const ok = idea('ok', 'Fine', 'bad', 'F', 50, { up: 2, moderation: 'approved' });
  const base = { list: [p, n, r, ok], waiting: [p], admin: true, review: false, blocked: new Set(['bad']), newest: false, mineOnly: false, shippedOnly: false, me: 'todd' };
  assert.deepEqual(shownIdeas(base).map((i) => i.id), ['ok', 'n', 'r', 'p']);
  assert.deepEqual(shownIdeas({ ...base, review: true }).map((i) => i.id), ['n', 'r', 'p']);
  assert.equal(toReview(base.list), 2);
});

test('filter line and hidden reasons use the app words', { skip }, async () => {
  const { filterSummary, hiddenWhy, idea } = await load();
  assert.equal(filterSummary(false, false), null);
  assert.equal(filterSummary(true, false), 'Mine · Not shipped yet');
  assert.equal(filterSummary(false, true), 'Shipped');
  assert.equal(filterSummary(true, true), 'Mine · Shipped');
  assert.equal(hiddenWhy(idea('x', 't', 'u', 'n', 0, { moderation: 'needs_human' })), 'Hidden: needs your review');
  assert.equal(hiddenWhy(idea('x', 't', 'u', 'n', 0, {})), 'Hidden');
});

test("Manage offers exactly the app's choices, in its order, and nothing else", { skip }, async () => {
  const { manageOptions, idea } = await load();
  const pending = manageOptions(idea('x', 't', 'u', 'n', 0, { hidden: true, moderation: 'pending' }));
  assert.deepEqual(pending.map(([l]) => l), [
    'Approve: show it to everyone', 'Reject: keep it hidden',
    '● New', '○ Under consideration', '○ Planned', '○ Shipped', '○ Not planned', 'Show on the board']);
  assert.deepEqual(pending[0][1], ['moderate', true]);
  assert.deepEqual(pending[1][1], ['moderate', false]);
  assert.deepEqual(pending.at(-1)[1], ['hidden', false]);
  const rejected = manageOptions(idea('x', 't', 'u', 'n', 0, { hidden: true, moderation: 'rejected', status: 'planned' }));
  assert.deepEqual(rejected.map(([l]) => l).slice(0, 4), ['Approve: show it to everyone', '○ New', '○ Under consideration', '● Planned']);
  const live = manageOptions(idea('x', 't', 'u', 'n', 0, { status: 'shipped' }));
  assert.equal(live.length, 6);
  assert.deepEqual(live.at(-1), ['Hide from the board', ['hidden', true]]);
  assert.ok(live.every(([, [act]]) => ['moderate', 'status', 'hidden'].includes(act)));
});

test('names: first name from the sign-in, never any part of an email; stored email labels show the neutral label', { skip }, async () => {
  const { posterName, Ideas } = await load();
  // The website posts with the app's rule (core IdeaLimits.firstName).
  assert.equal(posterName({ displayName: 'Sam Example', email: 'sam.example@example.com' }), 'Sam');
  assert.equal(posterName({ displayName: null, email: 'sam.example@example.com' }), 'A Coquina cook');
  assert.equal(posterName({ displayName: 'sam.example@example.com', email: 'sam.example@example.com' }), 'A Coquina cook');
  assert.equal(posterName(null), 'A Coquina cook');
  // Ideas already stored with the retired email-derived label read as the neutral label (core Ideas.fromFields).
  const shown = (firstName) => Ideas.fromFields('i', { title: 'T', uid: 'u', firstName, up: 0, down: 0, score: 0, hidden: false }, null).firstName;
  assert.equal(shown('sa...le'), 'A Coquina cook');
  assert.equal(shown('Anon'), 'A Coquina cook');
  assert.equal(shown('sam.example@example.com'), 'A Coquina cook');
  assert.equal(shown(undefined), 'A Coquina cook');
  assert.equal(shown('Sam'), 'Sam');
  assert.equal(shown('Coquina team'), 'Coquina team');
});
