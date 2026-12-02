// Tidy up's tests run the app's own core, bundled the way build.mjs bundles it (the @coquina/core-src/ paths), for
// Node. Where the core is: COQUINA_CORE_DIR, else web/.core (CI clones it there at coquina-core.ref), else the app's
// checkout beside this repo. Without it, coreDir is null and the tests skip (CI always has it).
import * as esbuild from 'esbuild';
import { existsSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');
export const coreDir = [
  process.env.COQUINA_CORE_DIR,
  join(web, '.core', 'packages', 'core'),
  join(web, '..', '..', 'coquina-app', 'packages', 'core'),
].filter(Boolean).find((d) => existsSync(join(d, 'src', 'tidy', 'boxTidy.ts'))) ?? null;

let bundled = null;
/** tidy_core.js with the core's model helpers, for building test data. */
export function tidyBundle() {
  bundled ??= (async () => {
    const out = join(mkdtempSync(join(tmpdir(), 'coquina-tidy-')), 'tidy.mjs');
    await esbuild.build({
      stdin: {
        contents: [
          "export * from './src/tidy_core.js';",
          "export { makeWebAi } from './src/ai_core.js';",
          "export { recipe, pantryItem } from '@coquina/core-src/model/models';",
          "export { ingredient, step } from '@coquina/core-src/model/units';",
          "export { planEntry } from '@coquina/core-src/model/plan';",
          "export { planPantryCleanUp } from '@coquina/core-src/pantry/pantryCleanUp';",
          "export { SyncMappers } from '@coquina/core-src/data/syncOutboxWriter';",
          "export { jsonToFirestoreValue } from '@coquina/core-src/sync/firestoreValues';",
        ].join('\n'),
        resolveDir: web,
        loader: 'js',
      },
      plugins: [{
        name: 'coquina-core',
        setup(b) {
          b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) }));
        },
      }],
      nodePaths: [join(web, 'node_modules')],
      bundle: true,
      platform: 'node',
      format: 'esm',
      target: ['node22'],
      outfile: out,
      logLevel: 'error',
      // sql.js asks for node:fs / node:crypto under Node: give the ES module a require.
      banner: { js: "import { createRequire as __coquinaRequire } from 'node:module'; const require = __coquinaRequire(import.meta.url);" },
    });
    return import(pathToFileURL(out).href);
  })();
  return bundled;
}
