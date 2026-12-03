// Views redraw by firing their own hashchange: new HashChangeEvent('hashchange') (an empty oldURL and newURL), or a bare
// new Event('hashchange') (none at all). views/tidy.js's listener used to read new URL(e.oldURL) on every hashchange and
// threw on those. This loads the real views/tidy.js (bundled, with the rest of the app stubbed), mounts Tidy up, and
// fires those redraws at it: no throw, and a redraw is never taken for opening Tidy up (which reads the box again).
import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import * as esbuild from 'esbuild';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');

// The app around views/tidy.js, stubbed: just enough for its "Loading…" page and its hashchange listener.
const STUBS = {
  '../dom.js': `
    export const h = (tag, ...kids) => ({ tag, kids });
    export const add = (main, ...kids) => { main.kids.push(...kids); };
    export const dialog = () => {}; export const letterTile = () => null; export const toast = () => {};`,
  '../store.js': 'export const state = { loaded: {} }; export const changed = () => {};',
  '../tidy_web.js': `
    export const tidyCore = () => null; export const tidyCoreFailed = () => false; export const sessionFor = () => null;
    export const targetOf = () => ({ kind: 'mine' }); export const boxParam = () => null;
    export const opened = () => { globalThis.__tidyOpened += 1; };
    export const advancedOn = () => false; export const simplifyOn = () => false;`,
  '../tidy_home.js': `
    export const tidyUpSections = () => []; export const everythingPantry = () => null;
    export const everythingIntro = () => ({}); export const forWeb = (t) => t;`,
  './pantry.js': 'export const pantryCore = () => null; export const shownPantryItems = () => []; export const openPantryCleanUp = () => {};',
};

const listeners = [];
/** Fires [e] at every hashchange listener, as dispatchEvent does (but a listener's throw comes back here). */
const fire = (e) => { for (const fn of listeners) fn(e); };
const at = (hash) => { location.hash = hash; location.href = `https://coquina.test/${hash}`; };
/** A real navigation's event, from [from] to the hash now. */
const navigation = (from) => Object.assign(new Event('hashchange'), { oldURL: `https://coquina.test/${from}`, newURL: location.href });
/** new HashChangeEvent('hashchange') with no init: oldURL and newURL are ''. */
const emptyHashChange = () => Object.assign(new Event('hashchange'), { oldURL: '', newURL: '' });

let T;
before(async () => {
  globalThis.__tidyOpened = 0;
  globalThis.location = { hash: '#/box', href: 'https://coquina.test/#/box' };
  globalThis.document = { head: { append: () => {} } };
  globalThis.addEventListener = (type, fn) => { if (type === 'hashchange') listeners.push(fn); };
  const out = join(mkdtempSync(join(tmpdir(), 'coquina-tidy-view-')), 'tidy_view.mjs');
  await esbuild.build({
    entryPoints: [join(web, 'src', 'views', 'tidy.js')],
    plugins: [{
      name: 'stub-app',
      setup(b) {
        b.onResolve({ filter: /.*/ }, (a) => (a.kind === 'entry-point' ? null : Object.hasOwn(STUBS, a.path) ? { path: a.path, namespace: 'stub' } : null));
        b.onLoad({ filter: /.*/, namespace: 'stub' }, (a) => ({ contents: STUBS[a.path], loader: 'js' }));
      },
    }],
    bundle: true, platform: 'node', format: 'esm', target: ['node22'], outfile: out, logLevel: 'error',
  });
  T = await import(pathToFileURL(out).href);
});

test('a bare Event or an empty HashChangeEvent while Tidy up is mounted: no throw, and not an opening', () => {
  assert.equal(listeners.length, 1, "views/tidy.js's hashchange listener");
  at('#/tidy');
  fire(navigation('#/box'));
  assert.equal(globalThis.__tidyOpened, 1, 'opened from the box');
  const main = { kids: [] };
  T.renderTidy(main, undefined, new URLSearchParams());
  assert.equal(main.kids.length, 1, 'Tidy up is mounted');

  assert.doesNotThrow(() => fire(new Event('hashchange')));
  assert.doesNotThrow(() => fire(emptyHashChange()));
  assert.doesNotThrow(() => fire(Object.assign(new Event('hashchange'), { oldURL: 'not a url', newURL: 'nor this' })));
  assert.doesNotThrow(() => fire(Object.assign(new Event('hashchange'), { oldURL: location.href, newURL: location.href })), "Shopping mode's old redraw");
  assert.equal(globalThis.__tidyOpened, 1, 'a redraw is not opening Tidy up');

  at('#/tidy/organize');
  fire(navigation('#/tidy'));
  fire(new Event('hashchange'));
  assert.equal(globalThis.__tidyOpened, 1, 'its own tools are not an opening');
});

test('with no oldURL, the hash before is the one last seen: leaving and coming back by redraw-style events still opens', () => {
  const before = globalThis.__tidyOpened;
  at('#/plan');
  assert.doesNotThrow(() => fire(new Event('hashchange')));
  at('#/tidy');
  assert.doesNotThrow(() => fire(emptyHashChange()));
  assert.equal(globalThis.__tidyOpened, before + 1, 'came to Tidy up from the plan');
  fire(new Event('hashchange'));
  assert.equal(globalThis.__tidyOpened, before + 1);
});

test('hashOfUrl: a URL gives its hash; empty, missing and junk give null', () => {
  assert.equal(T.hashOfUrl('https://coquina.test/#/tidy?box=family'), '#/tidy?box=family');
  assert.equal(T.hashOfUrl('https://coquina.test/'), '');
  for (const x of ['', undefined, null, 'not a url', 42]) assert.equal(T.hashOfUrl(x), null, String(x));
});
