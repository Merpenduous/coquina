// Builds the site into dist\ (what the Worker serves).
//
//   node build.mjs                 production: Firebase web config from config\firebase-web.json (recipe-14bb2)
//   node build.mjs --env staging   staging: config\firebase-web.staging.json (the staging project, docs/STAGING.md)
//   node build.mjs --emulator      local test against the Firebase emulator suite (project demo-coquina)
//   node build.mjs --emulator --watch
//
// App Check (2026-12-02): optional key "appCheckSiteKey" in the config file (the reCAPTCHA site key; public, every
// browser sees it), or the environment variable COQUINA_APPCHECK_SITE_KEY, which wins. "appCheckProvider" picks
// "enterprise" (default, reCAPTCHA Enterprise) or "v3". No key = no App Check on the website (the server only logs).
// COQUINA_APPCHECK_DEBUG=1 turns on the App Check debug token (a local build against a real project, never deployed).
//
// config\firebase-web.json is the public web-app config Firebase gives a registered web app (apiKey, authDomain,
// projectId, storageBucket, messagingSenderId, appId). It is not a secret (every browser sees it), but it is kept out
// of git with the rest of config\ so the repo never depends on one project. Optional key: "appleEnabled": true once
// Sign in with Apple is set up for the web (Services ID + return URL at Apple, and in Firebase Auth).
import * as esbuild from 'esbuild';
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildSiteFromRepo } from './site/build_site.js';

const here = dirname(fileURLToPath(import.meta.url));
const emulator = process.argv.includes('--emulator');
// Which project's config: production (default) or staging (--env staging, or COQUINA_ENV=staging).
const envArg = process.argv.indexOf('--env');
const target = (envArg >= 0 ? process.argv[envArg + 1] : process.env.COQUINA_ENV) || 'production';
if (!['production', 'staging'].includes(target)) { console.error(`Unknown --env ${target} (production or staging)`); process.exit(1); }
const watch = process.argv.includes('--watch');
const out = join(here, 'dist');

// The minimum-version gate (2026-12-02, src/update_gate.js): this build's stamp, yyyymmddHHMM in UTC (e.g. 202612021530),
// which the site compares with config/app minWeb / recommendWeb and sends with every callable. The Account page and
// dist/build.txt show it. COQUINA_WEB_BUILD sets it by hand (tests).
const webBuild = (() => {
  const set = Number(process.env.COQUINA_WEB_BUILD);
  if (Number.isSafeInteger(set) && set > 0) return set;
  return Number(new Date().toISOString().replace(/\D/g, '').slice(0, 12));
})();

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
    webBuild,
  };
} else {
  const name = target === 'staging' ? 'firebase-web.staging.json' : 'firebase-web.json';
  const file = join(here, 'config', name);
  if (!existsSync(file)) {
    console.error(`Missing config\\${name} (the ${target} web app config). Use --emulator to test locally.`);
    process.exit(1);
  }
  const raw = JSON.parse(readFileSync(file, 'utf8'));
  const { appleEnabled = false, familyEnabled = false, appCheckSiteKey = '', appCheckProvider = 'enterprise', ...firebase } = raw;
  for (const k of ['apiKey', 'authDomain', 'projectId', 'appId']) {
    if (!firebase[k]) { console.error(`config\\${name} has no ${k}`); process.exit(1); }
  }
  // Never mix them up: production is recipe-14bb2, staging is anything else (and never a demo project).
  if (target === 'production' && firebase.projectId !== 'recipe-14bb2') { console.error(`config\\${name} is not recipe-14bb2`); process.exit(1); }
  if (target === 'staging' && (firebase.projectId === 'recipe-14bb2' || firebase.projectId.startsWith('demo-'))) {
    console.error(`config\\${name} must be the staging project, not ${firebase.projectId}`); process.exit(1);
  }
  const siteKey = String(process.env.COQUINA_APPCHECK_SITE_KEY || appCheckSiteKey || '').trim();
  if (!['enterprise', 'v3'].includes(appCheckProvider)) { console.error(`appCheckProvider must be "enterprise" or "v3"`); process.exit(1); }
  const appCheck = siteKey ? { siteKey, provider: appCheckProvider, debug: process.env.COQUINA_APPCHECK_DEBUG === '1' } : null;
  console.log(`${target} build ${webBuild} (${firebase.projectId}), App Check ${appCheck ? `on (${appCheckProvider})` : 'off (no site key: add "appCheckSiteKey" to config\\' + name + ')'}`);
  config = { emulator: false, env: target, appleEnabled, familyEnabled, appCheck, firebase, webBuild };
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
// The public website (site/build_site.js): the home page (also the app's shell, see public/boot.js), features, recipes,
// kitchen notes, legal pages, sitemap.xml and robots.txt. Only a production build may be indexed by search engines.
const sitePages = buildSiteFromRepo({ web: here, out, indexable: !emulator && target === 'production' });
console.log(`public site: ${sitePages.length} pages`);
writeFileSync(join(out, 'build.txt'), `${emulator ? 'emulator' : target} ${new Date().toISOString()} build ${webBuild}\n`);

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
const corePlugin = {
  name: 'coquina-core',
  setup(b) {
    b.onResolve({ filter: /^@coquina\/core-src\// }, (a) => {
      if (!coreDir) return { path: join(here, 'src', 'core_missing.js') };
      return { path: join(coreDir, 'src', `${a.path.slice('@coquina/core-src/'.length)}.ts`) };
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

// The morning brief page (public/admin/brief.html, Todd 2026-12-04): its own small bundle (Firebase App, Auth, App
// Check and Functions; no Firestore, no app code), so it opens fast on a phone. Owner only: the server decides.
const adminOpts = {
  entryPoints: { 'admin/brief': join(here, 'src', 'admin_brief.js') },
  bundle: true,
  format: 'esm',
  target: ['es2022'],
  minify: !emulator,
  sourcemap: emulator ? 'inline' : false,
  outdir: out,
  define: { __COQUINA_CONFIG__: JSON.stringify(config) },
  legalComments: 'linked',
  logLevel: 'info',
};

if (watch) {
  const ctx = await esbuild.context(opts);
  await ctx.watch();
  await (await esbuild.context(adminOpts)).watch();
  console.log('watching src\\ ...');
} else {
  await esbuild.build(opts);
  await esbuild.build(adminOpts);
}
