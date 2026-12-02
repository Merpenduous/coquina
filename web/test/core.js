// The app's core (coquina-app packages/core, TypeScript) for tests, bundled exactly as build.mjs bundles it: the
// website's modules that use it (stores_sync.js, shopping.js, grocery_core.js) are loaded through esbuild with the
// same `@coquina/core-src/` plugin, so a test runs the very code the site ships. Found where build.mjs looks:
// COQUINA_CORE_DIR, web/.core (CI clones it there at coquina-core.ref), or the coquina-app checkout beside this repo.
// Without it the tests that need it are skipped, unless COQUINA_CORE_REQUIRED=1 (CI), where that is an error.
import { test } from 'node:test';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const web = join(dirname(fileURLToPath(import.meta.url)), '..');

export const coreDir = [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core'), join(web, '..', '..', 'coquina-app', 'packages', 'core')]
  .filter(Boolean)
  .find((d) => existsSync(join(d, 'src', 'grocery', 'storeSync.ts')));

export const noCore = coreDir ? false : "the app's core (coquina-app packages/core at coquina-core.ref) was not found";
if (noCore && process.env.COQUINA_CORE_REQUIRED === '1') throw new Error(noCore);

/** node:test's test, skipped (with the reason) when the core isn't at hand. */
export const coreTest = (name, fn) => test(name, { skip: noCore }, fn);

const bundles = new Map();

/** `contents` (an ES module importing ./src/... and @coquina/core-src/...) bundled as build.mjs does, then imported. */
export function bundle(contents) {
  if (noCore) return Promise.resolve(null);
  if (!bundles.has(contents)) bundles.set(contents, (async () => {
    const { build } = await import('esbuild');
    const corePlugin = {
      name: 'coquina-core',
      setup(b) {
        b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) }));
      },
    };
    const out = await build({
      stdin: { contents, resolveDir: web, loader: 'js' },
      plugins: [corePlugin],
      nodePaths: [join(web, 'node_modules')],
      bundle: true,
      format: 'esm',
      platform: 'node',
      write: false,
      logLevel: 'silent',
    });
    return import(`data:text/javascript;base64,${Buffer.from(out.outputFiles[0].text).toString('base64')}`);
  })());
  return bundles.get(contents);
}

/** A website module under src/ with the core, e.g. load('stores_sync.js'). */
export const load = (file) => bundle(`export * from './src/${file}';`);
