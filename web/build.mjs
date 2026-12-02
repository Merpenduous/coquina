// Builds the site into dist\ (what the Worker serves).
//
//   node build.mjs                 production: Firebase web config from config\firebase-web.json (recipe-14bb2)
//   node build.mjs --emulator      local test against the Firebase emulator suite (project demo-coquina)
//   node build.mjs --emulator --watch
//
// config\firebase-web.json is the public web-app config Firebase gives a registered web app (apiKey, authDomain,
// projectId, storageBucket, messagingSenderId, appId). It is not a secret (every browser sees it), but it is kept out
// of git with the rest of config\ so the repo never depends on one project. Optional key: "appleEnabled": true once
// Sign in with Apple is set up for the web (Services ID + return URL at Apple, and in Firebase Auth).
import * as esbuild from 'esbuild';
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const emulator = process.argv.includes('--emulator');
const watch = process.argv.includes('--watch');
const out = join(here, 'dist');

let config;
if (emulator) {
  config = {
    emulator: true,
    persistentCache: process.argv.includes('--persistent-cache'),
    appleEnabled: true,
    familyEnabled: true,
    // The web's own emulator set (emulator\firebase.json), on ports apart from the app thread's emulators.
    ports: { auth: 9299, firestore: 8280, storage: 9399, functions: 5001 },
    firebase: { apiKey: 'demo-key', authDomain: 'demo-coquina.firebaseapp.com', projectId: 'demo-coquina',
      storageBucket: 'demo-coquina.appspot.com', appId: '1:0:web:demo' },
  };
} else {
  const file = join(here, 'config', 'firebase-web.json');
  if (!existsSync(file)) {
    console.error('Missing config\\firebase-web.json (the recipe-14bb2 web app config). Use --emulator to test locally.');
    process.exit(1);
  }
  const raw = JSON.parse(readFileSync(file, 'utf8'));
  const { appleEnabled = false, familyEnabled = false, ...firebase } = raw;
  for (const k of ['apiKey', 'authDomain', 'projectId', 'appId']) {
    if (!firebase[k]) { console.error(`config\\firebase-web.json has no ${k}`); process.exit(1); }
  }
  if (firebase.projectId !== 'recipe-14bb2') { console.error('config\\firebase-web.json is not recipe-14bb2'); process.exit(1); }
  config = { emulator: false, appleEnabled, familyEnabled, firebase };
}

// Empty dist\ but keep the folder itself: a running `wrangler dev` holds it open on Windows.
mkdirSync(out, { recursive: true });
for (const name of readdirSync(out)) rmSync(join(out, name), { recursive: true, force: true });
cpSync(join(here, 'public'), out, { recursive: true });
// The fonts, with their OFL licences in fonts\licenses\, live in web\fonts\ since the Flutter app (whose assets\ they
// came from, byte for byte) was removed on 2026-11-30.
cpSync(join(here, 'fonts'), join(out, 'fonts'), { recursive: true });
// Metrics of the PDF standard font Times-Italic, for the cookbook PDF's "Elegant" lettering (cookbook_pdf.js).
cpSync(join(here, 'node_modules', '@foliojs-fork', 'pdfkit', 'js', 'data', 'Times-Italic.afm'), join(out, 'fonts', 'Times-Italic.afm'));
writeFileSync(join(out, 'build.txt'), `${emulator ? 'emulator' : 'production'} ${new Date().toISOString()}\n`);

// Import a file reuses the phone app's importer (Merpenduous/coquina-app, public, packages/core, TypeScript), at the
// commit in coquina-core.ref. Where it is found: COQUINA_CORE_DIR, else web\.core (CI clones it there), else the app's
// checkout beside this repo on Todd's PC (Recipe\Claude\coquina-app). Without it the build still works and the Add
// page says file import isn't in this build; CI and deploy set COQUINA_CORE_REQUIRED=1 so production never ships
// without it.
const coreCandidates = [
  process.env.COQUINA_CORE_DIR,
  join(here, '.core', 'packages', 'core'),
  join(here, '..', '..', 'coquina-app', 'packages', 'core'),
].filter(Boolean);
const coreDir = coreCandidates.find((d) => existsSync(join(d, 'src', 'importer', 'file', 'recipeFileImporter.ts')));
if (!coreDir) {
  if (process.env.COQUINA_CORE_REQUIRED === '1') {
    console.error("The app's importer (coquina-app packages/core) was not found; see coquina-core.ref.");
    process.exit(1);
  }
  console.warn('! coquina-app packages/core not found: building without Import a file (the Add page says so).');
}
/** Core files the website can do without while coquina-core.ref predates them (see src/core_pending.js). */
const PENDING_CORE = new Set(['@coquina/core-src/pantry/pantryCleanUp']);
const corePlugin = {
  name: 'coquina-core',
  setup(b) {
    b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => {
      if (!coreDir) return { path: join(here, 'src', 'core_missing.js') };
      const file = join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`);
      // A core file newer than coquina-core.ref (Clean up pantry, pantry/pantryCleanUp.ts, until the ref moves past
      // coquina-app#162): an empty stand-in, so the page keeps the older tool instead of the build failing.
      if (!existsSync(file) && PENDING_CORE.has(a.path)) {
        console.warn(`! ${a.path} is not in the pinned core yet (coquina-core.ref): built without it.`);
        return { path: join(here, 'src', 'core_pending.js') };
      }
      return { path: file };
    });
  },
};

const opts = {
  entryPoints: [join(here, 'src', 'app.js')],
  plugins: [corePlugin],
  // The app's core imports parse5 (an npm package): resolve it from web\node_modules.
  nodePaths: [join(here, 'node_modules')],
  // Tidy up's SQLite (sql.js, asm.js build) asks for these only when it runs under Node; in a browser it never does.
  external: ['node:fs', 'node:crypto'],
  bundle: true,
  format: 'esm',
  target: ['es2022'],
  minify: !emulator,
  sourcemap: emulator ? 'inline' : false,
  // Split, so pdfmake (cookbook_pdf.js, about 1.4 MB) loads only when someone saves a cookbook as a PDF.
  outdir: out,
  splitting: true,
  chunkNames: 'chunks/[name]-[hash]',
  define: { __COQUINA_CONFIG__: JSON.stringify(config) },
  legalComments: 'linked',
  logLevel: 'info',
};

if (watch) {
  const ctx = await esbuild.context(opts);
  await ctx.watch();
  console.log('watching src\\ ...');
} else {
  await esbuild.build(opts);
}
