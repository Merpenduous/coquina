// For tests of website modules that run the app's core (coquina-app packages/core, TypeScript, at coquina-core.ref):
// bundles the module with esbuild the way build.mjs does and imports it. The core is found where build.mjs looks
// (COQUINA_CORE_DIR, web/.core as CI clones it, the app's checkout beside this repo); without it the caller skips.
import * as esbuild from 'esbuild';
import { existsSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');

export function coreDir() {
  return [process.env.COQUINA_CORE_DIR, join(web, '.core', 'packages', 'core'), join(web, '..', '..', 'coquina-app', 'packages', 'core')]
    .filter(Boolean)
    .find((d) => existsSync(join(d, 'src', 'ai', 'aiBackedRecipeAi.ts'))) ?? null;
}

/** The module at web/[rel], bundled with the core, imported; null when the core isn't here. */
export async function importWithCore(rel) {
  const core = coreDir();
  if (core === null) {
    if (process.env.COQUINA_CORE_REQUIRED === '1') throw new Error('coquina-app packages/core not found (coquina-core.ref)');
    return null;
  }
  const out = await esbuild.build({
    entryPoints: [join(web, rel)],
    bundle: true,
    platform: 'node',
    format: 'esm',
    write: false,
    nodePaths: [join(web, 'node_modules')],
    logLevel: 'silent',
    plugins: [{
      name: 'coquina-core',
      setup(b) {
        b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => ({ path: join(core, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) }));
      },
    }],
  });
  const file = join(mkdtempSync(join(tmpdir(), 'coquina-core-')), 'bundle.mjs');
  writeFileSync(file, out.outputFiles[0].text);
  return import(pathToFileURL(file).href);
}
