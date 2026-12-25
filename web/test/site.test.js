// The public website (2026-12-02): pages built by site/build_site.js, the home page / app switch in public/boot.js, and
// the Worker's routes for the app's own paths. Built into a temporary folder; nothing here needs the app's core.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative } from 'node:path';
import vm from 'node:vm';
import { web } from './core.js';
import { buildSite, buildSiteFromRepo, appShell, slotHtml, slotText } from '../site/build_site.js';
import { RECIPES } from '../site/content/recipes.js';
import { NOTES } from '../site/content/notes.js';
import { SITE, AFFILIATES, PACKS, FREE_ACTIONS } from '../site/config.js';
import worker, { APP_PATH, SITE_HOST, REDIRECT_HOSTS, legacyRedirect } from '../src/worker.js';

const built = (indexable = true) => {
  const out = mkdtempSync(join(tmpdir(), 'coquina-site-'));
  const paths = buildSiteFromRepo({ web, out, indexable });
  return { out, paths };
};
const prod = built(true);
const files = (dir) => readdirSync(dir).flatMap((f) => (statSync(join(dir, f)).isDirectory() ? files(join(dir, f)) : [join(dir, f)]));
const htmlFiles = files(prod.out).filter((f) => f.endsWith('.html'));
const read = (rel) => readFileSync(join(prod.out, rel), 'utf8');
/** The path a page is served at (Cloudflare's auto-trailing-slash: a.html -> /a, a/index.html -> /a/). */
const servedAt = (file) => `/${relative(prod.out, file).replace(/\\/g, '/').replace(/(^|\/)index\.html$/, '$1').replace(/\.html$/, '')}`;
const mailto = `mailto:${SITE.supportEmail}`;

test('every page: one h1, a title, a description, a canonical address that is its own, Open Graph tags, English', () => {
  assert.ok(htmlFiles.length >= 25, `only ${htmlFiles.length} pages`);
  for (const f of htmlFiles) {
    const html = readFileSync(f, 'utf8');
    const at = servedAt(f);
    assert.match(html, /^<!DOCTYPE html>\n<html lang="en">/, at);
    assert.equal((html.match(/<h1[\s>]/g) || []).length, 1, `${at}: one h1`);
    assert.match(html, /<title>[^<]{3,}<\/title>/, at);
    const desc = /<meta name="description" content="([^"]*)">/.exec(html)?.[1] || '';
    assert.ok(desc.length >= 40 && desc.length <= 200, `${at}: description length ${desc.length}`);
    const canonical = /<link rel="canonical" href="([^"]+)">/.exec(html)?.[1];
    if (!at.endsWith('/404')) assert.equal(canonical, `${SITE.origin}${at}`, `${at}: canonical`);
    for (const p of ['og:title', 'og:description', 'og:url', 'og:image', 'og:type']) assert.match(html, new RegExp(`property="${p}"`), `${at}: ${p}`);
    assert.match(html, /<meta name="viewport" content="width=device-width, initial-scale=1">/, at);
  }
});

test('pages run no inline script (the CSP has no unsafe-inline): only JSON-LD data blocks, boot.js and the app template', () => {
  for (const f of htmlFiles) {
    const html = readFileSync(f, 'utf8');
    for (const tag of html.match(/<script\b[^>]*>/g) || []) {
      assert.ok(/type="application\/ld\+json"|src="\/(boot|app)\.js"/.test(tag), `${servedAt(f)}: ${tag}`);
    }
    // Nothing loaded from another site (the Worker's CSP allows 'self' for fonts and styles on these pages).
    for (const m of html.matchAll(/<(?:link|script|img)\b[^>]*\b(?:href|src)="(https?:[^"]+)"/g)) {
      assert.ok(m[0].includes('rel="canonical"'), `${servedAt(f)}: outside resource ${m[1]}`);
    }
    assert.doesNotMatch(html, /\son[a-z]+="/i, `${servedAt(f)}: inline event handler`);
  }
});

test('the home page is also the app shell: the app loads from a template only boot.js turns on', () => {
  const home = read('index.html');
  assert.match(home, /<template id="app-head">[\s\S]*<script type="module" src="\/app\.js"><\/script>[\s\S]*<\/template>\n<script src="\/boot\.js"><\/script>/);
  assert.match(home, /<template id="app-head">[\s\S]*href="\/style\.css"[\s\S]*<\/template>/);
  assert.match(home, /<div id="site">[\s\S]*<\/div>\n<div id="app">/);
  assert.match(home, /<div id="toasts"/);
  assert.match(home, /html\.app-mode #site\{display:none!important\}/);
  // Readable without JavaScript: the home page's words are in the HTML itself.
  assert.match(home, /What’s for dinner this week\?/);
  // Android is live on Google Play, so the home page links to its listing; iPhone is still in Apple's review.
  assert.match(home, /<a href="https:\/\/play\.google\.com\/store\/apps\/details\?id=digital\.bluegrass\.coquina">Get Coquina for Android on Google Play<\/a>\. Coming soon to iPhone\./);
  assert.match(home, /href="\/#\/">Open Coquina on the web</);
  assert.equal(SITE.playHref, 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina');
  // No App Store link until the iPhone app is listed, and no page still says Android is to come.
  assert.doesNotMatch(home, /apps\.apple\.com/);
  for (const f of ['features.html', 'about.html']) {
    assert.match(read(f), /The Android app is on <a href="https:\/\/play\.google\.com\/store\/apps\/details\?id=digital\.bluegrass\.coquina">Google Play<\/a>, and the iPhone app is coming soon to the App Store\./, f);
  }
  // Every app asset in public/index.html is carried over, so a later addition there is not lost.
  const appIndex = readFileSync(join(web, 'public', 'index.html'), 'utf8');
  for (const m of appIndex.matchAll(/<link\b[^>]*rel="stylesheet"[^>]*>|<script\b[^>]*src="[^"]+"[^>]*><\/script>/g)) assert.ok(home.includes(m[0]), m[0]);
  assert.throws(() => appShell('<html><head></head><body></body></html>'), /app script/);
});

test('Impact.com site verification: its meta tag is first in the home page <head> (raw HTML, no JavaScript), and on every page', () => {
  const tag = '<meta name="impact-site-verification" value="e4f7bf3f-2882-4676-9ec5-56aff5219215">';
  assert.equal(SITE.impactSiteVerification, 'e4f7bf3f-2882-4676-9ec5-56aff5219215');
  const home = read('index.html');
  // Impact asks for it at the top of <head>, before any other <meta> tag; outside the app's <template>.
  assert.ok(home.startsWith(`<!DOCTYPE html>\n<html lang="en">\n<head>\n${tag}\n<meta charset="utf-8">`), 'home: first in <head>');
  assert.equal(home.split(tag).length - 1, 1, 'home: once');
  assert.ok(home.indexOf(tag) < home.indexOf('<template id="app-head">'), 'home: not inside the app template');
  assert.ok(Buffer.byteLength(home.slice(0, home.indexOf('<meta charset="utf-8">'))) < 1024, 'charset still in the first 1024 bytes');
  for (const f of htmlFiles) assert.ok(readFileSync(f, 'utf8').includes(`<head>\n${tag}\n`), `${servedAt(f)}: tag`);
});

test('at least ten original articles and recipes; recipes carry schema.org Recipe data', () => {
  assert.ok(RECIPES.length + NOTES.length >= 10);
  assert.equal(new Set([...RECIPES, ...NOTES].map((x) => x.slug)).size, RECIPES.length + NOTES.length);
  assert.equal(RECIPES.filter((r) => r.day).length, 7, 'one recipe per day of the week on the home page');
  for (const r of RECIPES) {
    const html = read(`recipes/${r.slug}.html`);
    const ld = JSON.parse(/<script type="application\/ld\+json">(.*?)<\/script>/.exec(html)[1]);
    assert.equal(ld['@type'], 'Recipe');
    assert.equal(ld.name, r.title);
    assert.equal(ld.recipeIngredient.length, r.ingredients.length);
    assert.equal(ld.recipeInstructions.length, r.steps.length);
    assert.match(ld.totalTime, /^PT(\d+H)?(\d+M)?$/);
    assert.doesNotMatch(JSON.stringify(ld), /\{\{slot:/, 'no affiliate markers in the data');
    assert.ok(r.ingredients.length >= 5 && r.steps.length >= 4, r.slug);
  }
  for (const n of NOTES) {
    const html = read(`kitchen-notes/${n.slug}.html`);
    const words = html.replace(/<[^>]+>/g, ' ').split(/\s+/).filter(Boolean).length;
    assert.ok(words > 450, `${n.slug}: ${words} words`);
    assert.doesNotMatch(html, /\{\{slot:/);
  }
});

test('no affiliate links yet: spots are plain words, a sponsored link only once a program is switched on', () => {
  assert.deepEqual(Object.keys(AFFILIATES.links), []);
  for (const f of htmlFiles) {
    const html = readFileSync(f, 'utf8');
    assert.doesNotMatch(html, /rel="sponsored|amazon\.com|amzn\.to|walmart\.com|instacart\.com|thermoworks\.com|kingarthurbaking\.com|oxo\.com|thrivemarket\.com|misfitsmarket\.com|kroger\.com|awin1\.com|impact\.com|flexoffers/i, servedAt(f));
  }
  assert.match(read('kitchen-notes/safe-cooking-temperatures.html'), /<span data-affiliate-slot="thermometer">an instant-read thermometer<\/span>/);
  assert.equal(slotHtml('Use {{slot:flour|bread flour}}.', { flour: 'https://example.com/f?a=1&b=2' }),
    'Use <a href="https://example.com/f?a=1&amp;b=2" rel="sponsored noopener" target="_blank">bread flour</a>.');
  assert.equal(slotText('Use {{slot:flour|bread flour}}.'), 'Use bread flour.');
});

test('disclosure: plain FTC wording, Amazon’s sentence only once Amazon is switched on; the footer line on every page', () => {
  const page = read('disclosure.html');
  assert.match(page, /Coquina may earn a commission/);
  assert.equal(AFFILIATES.amazon, false);
  assert.doesNotMatch(page, /As an Amazon Associate/);
  for (const f of htmlFiles) assert.match(readFileSync(f, 'utf8'), /Coquina may earn a commission at no extra cost to you\. <a href="\/disclosure">/, servedAt(f));
});

test('legal pages are the same texts the app links to (hosting/public), with the support address', () => {
  const host = (slug) => readFileSync(join(web, '..', 'hosting', 'public', slug, 'index.html'), 'utf8');
  for (const [slug, phrase] of [['privacy', 'within 30 days, including from backups'], ['terms', 'Apple is not responsible for the app'], ['delete-account', 'Delete my Coquina account']]) {
    const page = read(`${slug}.html`);
    assert.ok(host(slug).includes(phrase) && page.includes(phrase), slug);
    assert.ok(page.includes(mailto), `${slug}: support address`);
    assert.doesNotMatch(page, /fonts\.googleapis\.com/);
  }
  assert.match(read('privacy.html'), /href="\/delete-account"/);
  assert.ok(read('contact.html').includes(mailto));
});

test('sitemap lists every public page and only those; robots keeps crawlers out of /api/ and the app paths', () => {
  const sitemap = read('sitemap.xml');
  const locs = [...sitemap.matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => m[1].slice(SITE.origin.length));
  assert.deepEqual(new Set(locs), new Set(prod.paths));
  assert.deepEqual(new Set(locs), new Set(htmlFiles.map(servedAt).filter((p) => p !== '/404')));
  for (const p of ['/', '/features', '/about', '/contact', '/privacy', '/terms', '/disclosure', '/delete-account', '/recipes/', '/kitchen-notes/']) assert.ok(locs.includes(p), p);
  const robots = read('robots.txt');
  for (const line of ['Disallow: /api/', 'Disallow: /share', 'Disallow: /family/', 'Disallow: /join/', `Sitemap: ${SITE.origin}/sitemap.xml`]) assert.ok(robots.includes(line), line);
  assert.doesNotMatch(read('index.html'), /name="robots"/);
  assert.match(read('404.html'), /<meta name="robots" content="noindex">/);
});

test('a staging or emulator build is never indexed', () => {
  const stage = built(false);
  assert.equal(readFileSync(join(stage.out, 'robots.txt'), 'utf8'), 'User-agent: *\nDisallow: /\n');
  assert.match(readFileSync(join(stage.out, 'features.html'), 'utf8'), /<meta name="robots" content="noindex">/);
});

// ---------------------------------------------------------------------------------------------------- boot.js
const bootSrc = readFileSync(join(web, 'public', 'boot.js'), 'utf8');
function runBoot({ path = '/', hash = '', search = '', flag = false, standalone = false } = {}) {
  const head = [];
  const cls = new Set();
  const listeners = {};
  const doc = {
    readyState: 'loading',
    title: 'Home',
    documentElement: { classList: { add: (c) => cls.add(c) } },
    getElementById: (id) => (id === 'app-head' ? { content: { children: [{ tagName: 'LINK', attributes: [] }, { tagName: 'SCRIPT', attributes: [{ name: 'type', value: 'module' }, { name: 'src', value: '/app.js' }] }] } }
      : id === 'site-css' ? { remove: () => { doc.siteCssRemoved = true; } } : null),
    createElement: (t) => ({ tagName: t.toUpperCase(), attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } }),
    importNode: (n) => ({ ...n }),
    head: { appendChild: (el) => head.push(el) },
    addEventListener: () => {},
  };
  const sandbox = {
    location: { pathname: path, hash, search },
    document: doc,
    localStorage: { getItem: (k) => (flag && k === 'coquina.web.signedIn' ? '1' : null) },
    matchMedia: () => ({ matches: standalone }),
    navigator: {},
    addEventListener: (t, fn) => { listeners[t] = fn; },
  };
  sandbox.window = sandbox;
  vm.runInNewContext(bootSrc, sandbox);
  return { started: cls.has('app-mode'), head, doc, listeners, sandbox };
}

test('boot.js: the app starts for app links, app paths, installed use and a returning signed-in browser; else the home page', () => {
  assert.equal(runBoot().started, false, 'a visitor sees the home page');
  assert.equal(runBoot({ hash: '#content' }).started, false, 'an in-page anchor is not an app link');
  for (const hash of ['#/plan', '#/digest', '#/', '#/add?url=x', '#/family/ABCD2345']) assert.equal(runBoot({ hash }).started, true, hash);
  for (const path of ['/share', '/share/', '/family/ABCD2345', '/join/ABCD-2345']) assert.equal(runBoot({ path, search: '?url=x' }).started, true, path);
  assert.equal(runBoot({ flag: true }).started, true, 'signed in before');
  assert.equal(runBoot({ standalone: true }).started, true, 'installed');
  assert.equal(runBoot({ path: '/features', flag: true }).started, false, 'public pages stay public');
  assert.equal(runBoot({ path: '/join/x' }).started, false);
  const r = runBoot({ hash: '#/plan' });
  assert.equal(r.doc.siteCssRemoved, true);
  assert.equal(r.doc.title, 'Coquina');
  const script = r.head.find((e) => e.tagName === 'SCRIPT');
  assert.deepEqual(script.attrs, { type: 'module', src: '/app.js' }, 'the app script is made afresh so it runs');
});

test('boot.js: a "#/" link followed on the home page starts the app without a reload', () => {
  const r = runBoot();
  assert.equal(r.started, false);
  r.sandbox.location.hash = '#/';
  r.listeners.hashchange();
  assert.equal(r.head.some((e) => e.attrs?.src === '/app.js'), true);
});

test('the manifest is unchanged: start_url and share target still land in the app', () => {
  const m = JSON.parse(readFileSync(join(web, 'public', 'manifest.webmanifest'), 'utf8'));
  assert.equal(m.start_url, '/#/plan');
  assert.equal(m.scope, undefined);
  assert.equal(m.share_target.action, '/share');
  assert.ok(APP_PATH.test(m.share_target.action));
  assert.match(readFileSync(join(web, 'wrangler.toml'), 'utf8'), /^not_found_handling = "404-page"$/m);
});

// --------------------------------------------------------------------------------------------------- the Worker
const assets = () => {
  const seen = [];
  return {
    seen,
    fetch: async (req) => {
      const u = new URL(req.url);
      seen.push(u.pathname);
      if (u.pathname === '/') return new Response('<!doctype html>home+app', { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
      if (u.pathname === '/build.txt') return new Response('production build 1\n', { headers: { 'Content-Type': 'text/plain' } });
      if (u.pathname === '/features') return new Response('<!doctype html>features', { headers: { 'Content-Type': 'text/html' } });
      return new Response('<!doctype html>not found', { status: 404, headers: { 'Content-Type': 'text/html' } });
    },
  };
};
const get = async (path, method = 'GET', host = 'coquina.cooking', vars = {}) => {
  const A = assets();
  const res = await worker.fetch(new Request(`https://${host}${path}`, { method }), { ASSETS: A, ...vars });
  return { res, seen: A.seen, body: method === 'HEAD' ? '' : await res.text() };
};

test('Worker: /share, /family/CODE and /join/CODE answer with the home page (where the app starts)', async () => {
  for (const p of ['/share?title=Soup&url=https%3A%2F%2Fexample.com%2Fsoup', '/share/', '/family/ABCD2345', '/join/ABCD-2345']) {
    const { res, seen, body } = await get(p);
    assert.equal(res.status, 200, p);
    assert.deepEqual(seen, ['/'], p);
    assert.equal(body, '<!doctype html>home+app');
    assert.match(res.headers.get('Content-Security-Policy'), /script-src 'self'/);
  }
  assert.equal((await get('/share', 'HEAD')).res.status, 200);
});

test('Worker: public pages and files pass through with the CSP; unknown addresses get the 404 page; /app opens the app', async () => {
  const f = await get('/features');
  assert.equal(f.res.status, 200);
  assert.match(f.res.headers.get('Content-Security-Policy'), /default-src 'self'/);
  assert.equal(f.res.headers.get('X-Content-Type-Options'), 'nosniff');
  const missing = await get('/no-such-page');
  assert.equal(missing.res.status, 404);
  assert.deepEqual(missing.seen, ['/no-such-page']);
  assert.equal((await get('/join/x')).res.status, 404, 'not an invite code');
  const b = await get('/build.txt');
  assert.equal(b.body, 'production build 1\n');
  assert.equal(b.res.headers.get('Content-Security-Policy'), null);
  const app = await get('/app');
  assert.equal(app.res.status, 302);
  assert.equal(app.res.headers.get('Location'), 'https://coquina.cooking/#/');
});

test('domain move (2026-12-03): the site is coquina.cooking; canonical, og:url, sitemap and robots name it', () => {
  assert.equal(SITE.origin, 'https://coquina.cooking');
  assert.equal(SITE.host, 'coquina.cooking');
  assert.equal(`https://${SITE_HOST}`, SITE.origin);
  const home = read('index.html');
  assert.match(home, /<link rel="canonical" href="https:\/\/coquina\.cooking\/">/);
  assert.match(home, /<meta property="og:url" content="https:\/\/coquina\.cooking\/">/);
  assert.match(read('sitemap.xml'), /<loc>https:\/\/coquina\.cooking\/features<\/loc>/);
  assert.ok(read('robots.txt').includes('Sitemap: https://coquina.cooking/sitemap.xml'));
  // No page names the old address any more (the legal pages included).
  for (const f of htmlFiles) assert.doesNotMatch(readFileSync(f, 'utf8'), /classical\.coffee/, servedAt(f));
  assert.doesNotMatch(read('sitemap.xml') + read('robots.txt'), /classical\.coffee/);
});

test('domain move: the old address 301s every page to the same path and query on coquina.cooking', async () => {
  assert.deepEqual([...REDIRECT_HOSTS], ['coquina.classical.coffee', 'www.coquina.cooking']);
  for (const host of REDIRECT_HOSTS) {
    for (const p of ['/', '/features', '/recipes/', '/privacy', '/terms', '/delete-account', '/family/ABCD2345', '/join/ABCD-2345',
      '/share?title=Soup&url=https%3A%2F%2Fexample.com%2Fsoup', '/app', '/sitemap.xml', '/no-such-page', '/index.html']) {
      for (const method of ['GET', 'HEAD']) {
        const { res, seen } = await get(p, method, host);
        assert.equal(res.status, 301, `${host}${p} ${method}`);
        assert.equal(res.headers.get('Location'), `https://coquina.cooking${p}`, `${host}${p}`);
        assert.deepEqual(seen, [], `${host}${p}: never served`);
      }
    }
  }
});

test('domain move: the old address still serves /kroger/callback (query kept), /api/*, /__/* and files', async () => {
  const cb = await get('/kroger/callback?code=abc&state=web-x', 'GET', 'coquina.classical.coffee');
  assert.notEqual(cb.res.status, 301);
  assert.deepEqual(cb.seen, ['/kroger/callback'], 'served from dist, not redirected');
  assert.equal(cb.res.headers.get('Referrer-Policy'), 'no-referrer');
  const b = await get('/build.txt', 'GET', 'coquina.classical.coffee');
  assert.equal(b.res.status, 200);
  assert.equal(b.body, 'production build 1\n');
  for (const p of ['/app.js', '/style.css', '/site/og-coquina.png', '/manifest.webmanifest', '/robots.txt', '/fonts/anton_regular.ttf']) {
    assert.equal(legacyRedirect(new URL(`https://coquina.classical.coffee${p}`), 'GET'), null, p);
  }
  for (const p of ['/api/page?url=https://example.com', '/api/photo?url=https://example.com/a.jpg']) {
    assert.equal((await get(p, 'GET', 'coquina.classical.coffee')).res.status, 401, p);
  }
  assert.equal(legacyRedirect(new URL('https://coquina.classical.coffee/__/auth/handler?x=1'), 'GET'), null);
  assert.equal(legacyRedirect(new URL('https://coquina.classical.coffee/features'), 'POST'), null, 'only GET and HEAD');
  // coquina.cooking itself, and any other host (local dev, staging on workers.dev), is never redirected.
  for (const u of ['https://coquina.cooking/', 'https://coquina.cooking/features', 'http://127.0.0.1:8787/', 'https://coquina-web-staging.x.workers.dev/']) {
    assert.equal(legacyRedirect(new URL(u), 'GET'), null, u);
  }
  const own = await get('/kroger/callback?code=abc&state=s');
  assert.notEqual(own.res.status, 301, 'coquina.cooking serves its own');
  assert.deepEqual(own.seen, ['/kroger/callback']);
});

test('domain move: the site\'s Worker is in the Bluegrass Digital account with coquina.cooking; staging stays put', () => {
  const toml = readFileSync(join(web, 'wrangler.toml'), 'utf8');
  const top = toml.slice(0, toml.indexOf('[env.staging]'));
  assert.match(top, /^account_id = "8a039bb64ec10fe88cc4060f0251c548"$/m);
  const routes = /^routes = \[([\s\S]*?)\]/m.exec(top)[1];
  assert.match(routes, /\{ pattern = "coquina\.cooking", custom_domain = true \}/);
  assert.doesNotMatch(routes, /classical\.coffee/, 'the old zone is in the other account (legacy/wrangler.toml)');
  const staging = toml.slice(toml.indexOf('[env.staging]'));
  assert.match(staging, /^account_id = "9666e7803710600332e9d5631c88b84e"$/m);
  assert.match(staging, /^routes = \[\]$/m);
  // The main Worker never needs the old address's switch; www (if attached) always moves.
  assert.doesNotMatch(toml, /LEGACY_SERVE_HOME/);
});

test('Worker: /api/* is unchanged (still asks for sign-in, never reaches the files)', async () => {
  for (const p of ['/api/page?url=https://example.com', '/api/import?url=https://example.com', '/api/photo?url=https://example.com/a.jpg']) {
    const { res, seen } = await get(p);
    assert.equal(res.status, 401, p);
    assert.deepEqual(seen, [], p);
  }
});

test('buildSite refuses hosting pages without the expected shape', () => {
  const out = mkdtempSync(join(tmpdir(), 'coquina-site-bad-'));
  const bad = mkdtempSync(join(tmpdir(), 'coquina-hosting-'));
  assert.throws(() => buildSite({ out, hostingPublic: bad, appIndex: readFileSync(join(web, 'public', 'index.html'), 'utf8') }), /ENOENT|no <header>/);
});

// 2026-12-04: Feedback is a button at the top of every screen in the app (not in Settings), and signed-in feedback
// may be posted on the public Ideas board unless "Keep this private" is ticked; the contact page says both.
test('contact page: where Feedback is, and that it may go on the Ideas board', async () => {
  const { contactBody } = await import('../site/content/pages.js');
  const body = contactBody();
  assert.doesNotMatch(body, /phone app’s Settings/);
  assert.match(body, /top right of every screen in the phone app/);
  assert.match(body, /public Ideas board/);
  assert.match(body, /Keep this private/);
});

// The store listings give coquina.cooking/support as the Support URL (2026-12-18): it lands on the contact page.
test('/support goes to the contact and support page', async () => {
  const ASSETS = { fetch: async () => { throw new Error('a redirect reads no file'); } };
  for (const p of ['/support', '/support/']) {
    const res = await worker.fetch(new Request(`https://coquina.cooking${p}`), { ASSETS });
    assert.equal(res.status, 301, p);
    assert.equal(res.headers.get('Location'), 'https://coquina.cooking/contact');
  }
});

test('the home page: the packs and prices the app sells, what is free, and screenshots that exist', () => {
  const server = readFileSync(join(web, '../firebase/functions/config.js'), 'utf8');
  for (const p of PACKS) {
    assert.match(server, new RegExp(`${p.id}: ${p.actions}, // \\${p.price}`), `${p.id} does not match functions/config.js`);
    assert.match(server, new RegExp(`${p.id}: ${p.price.slice(1).replace('.', '\\.')}[ ,]`), `${p.id} list price`);
  }
  assert.equal((server.match(/coquina_pack_\d+: \d+, \/\//g) || []).length, PACKS.length, 'a pack is missing here');
  assert.match(server, new RegExp(`STARTER = Object\\.freeze\\(\\{ actions: ${FREE_ACTIONS},`));
  const home = read('index.html');
  for (const p of PACKS) assert.ok(home.includes(p.price) && home.includes(`${p.actions} actions`), p.id);
  assert.ok(home.includes('id="price"') && home.includes('href="#price"'));
  for (const n of ['plan', 'recipe', 'pantry', 'list']) {
    assert.ok(home.includes(`/site/shots/app-${n}.webp`), n);
    assert.ok(statSync(join(web, `public/site/shots/app-${n}.webp`)).size < 120000, n);
  }
});
