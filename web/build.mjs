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
// The Flutter app's assets: beside this folder on the PC (Recipe\Claude\coquina_flutter), or the repo root in the
// coquina repo (web/ sits inside the Flutter project there).
const flutterRoot = existsSync(join(here, '..', 'coquina_flutter', 'assets')) ? join(here, '..', 'coquina_flutter') : join(here, '..');
const fonts = join(flutterRoot, 'assets', 'fonts');
const licenses = join(flutterRoot, 'assets', 'licenses');
cpSync(fonts, join(out, 'fonts'), { recursive: true });
if (existsSync(licenses)) cpSync(licenses, join(out, 'fonts', 'licenses'), { recursive: true });
writeFileSync(join(out, 'build.txt'), `${emulator ? 'emulator' : 'production'} ${new Date().toISOString()}\n`);

const opts = {
  entryPoints: [join(here, 'src', 'app.js')],
  bundle: true,
  format: 'esm',
  target: ['es2022'],
  minify: !emulator,
  sourcemap: emulator ? 'inline' : false,
  outfile: join(out, 'app.js'),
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
