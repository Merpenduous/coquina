// Import from a recipe site (parity audit P41): the website reads a link with the app's own importer (link_import.js:
// core WebRecipeImporter on the page the Worker's /api/page hands back), so a page without JSON-LD still imports through
// the app's two fallbacks, microdata and the page reader. Checked against the app's own test fixtures
// (packages/core/test/fixtures/importer: every web fixture and 90 generated pages, with what the compiled Kotlin
// importer returned for each). Needs the app's core (coquina-core.ref; CI clones it into web/.core); skipped without it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { importWithCore, coreDir } from './core_bundle.js';
import { extractRecipe } from '../src/import.js';
import { recipePage, pageLike, privateHost, publicTarget, fetchPublic } from '../src/worker.js';

const L = await importWithCore('src/link_import.js');
const fixturesDir = coreDir() && join(coreDir(), 'test', 'fixtures', 'importer');
const skip = L === null || !existsSync(join(fixturesDir || '', 'importer_web_parity.json')) ? 'the app core and its fixtures (coquina-core.ref) are not here' : false;
const parity = skip ? null : JSON.parse(readFileSync(join(fixturesDir, 'importer_web_parity.json'), 'utf8'));

/** The browser's fetch answering as the Worker's /api/page does for a site that sent [html]. */
function workerAnswering(html, { status = 200, type = 'text/html; charset=utf-8', length = '', finalUrl = null, worker = 200 } = {}) {
  const asked = [];
  const fetchImpl = async (path, init) => {
    asked.push({ path, init });
    const target = decodeURIComponent(path.replace('/api/page?url=', ''));
    if (worker !== 200) return new Response(JSON.stringify({ error: 'x' }), { status: worker });
    return new Response(status >= 200 && status < 300 ? html : null, { headers: {
      'X-Page-Status': String(status), 'X-Page-Url': finalUrl || target, 'X-Page-Type': type, 'X-Page-Length': length,
    } });
  };
  return { fetchImpl, asked };
}

/** Kotlin's parsed recipe in the shape the Add form fills from (sections as "Heading:" lines, as link_import.js). */
function expected(p) {
  const lines = [];
  let section = null;
  p.ingredients.forEach((line, i) => {
    const s = p.ingredientSections[i] ?? null;
    if (s !== section) { section = s; if (s) lines.push(`${s}:`); }
    lines.push(line);
  });
  return {
    method: p.method, missing: p.missing, title: p.title, description: p.description, servings: p.servings, yieldText: p.yieldText,
    prepMinutes: p.prepMinutes, cookMinutes: p.cookMinutes, totalMinutes: p.totalMinutes, ingredients: lines,
    steps: p.steps.map((text, i) => ({ text, section: p.stepSections[i] ?? null })), sourceName: p.sourceName, tags: p.tags,
    photo: p.photo && /^https?:\/\//i.test(p.photo) ? p.photo : null,
  };
}
const got = (r) => ({
  method: r.method, missing: r.missing, title: r.title, description: r.description, servings: r.servings, yieldText: r.yieldText,
  prepMinutes: r.prepMinutes, cookMinutes: r.cookMinutes, totalMinutes: r.totalMinutes, ingredients: r.ingredients, steps: r.steps,
  sourceName: r.sourceName, tags: r.tags, photo: r.photo,
});

test('every web fixture of the app imports on the website as the app\'s importer read it', { skip }, async () => {
  const fixtures = parity.fixtures;
  assert.equal(fixtures.length, 17);
  for (const f of fixtures) {
    const html = readFileSync(join(fixturesDir, f.name), 'utf8');
    const { fetchImpl } = workerAnswering(html);
    const r = await L.importLink(f.url, { fetchImpl, token: 't' });
    if (f.parsed) {
      assert.ok(r.recipe, `${f.name}: ${r.message}`);
      assert.deepEqual(got(r.recipe), expected(f.parsed), f.name);
      assert.equal(new URL(r.recipe.sourceUrl).href, new URL(f.url).href, f.name);
    } else {
      assert.equal(r.recipe, undefined, f.name);
      assert.equal(r.error, f.blocked ? 'BLOCKED' : 'NO_RECIPE', f.name);
    }
  }
});

test('the two fallbacks: pages with no usable JSON-LD import by microdata and by the page reader', { skip }, async () => {
  const byMethod = new Map();
  for (const f of parity.fixtures.filter((x) => x.parsed && x.parsed.method !== 'JSON_LD')) {
    const html = readFileSync(join(fixturesDir, f.name), 'utf8');
    // What the website read before: the Worker's JSON-LD-only reader found nothing here.
    assert.equal(extractRecipe(html, f.url)?.ingredients?.length ? 'found' : 'nothing', 'nothing', `${f.name} had JSON-LD the old reader used`);
    const r = await L.importLink(f.url, workerAnswering(html));
    assert.equal(r.recipe.method, f.parsed.method, f.name);
    assert.ok(r.recipe.ingredients.length > 0 && r.recipe.steps.length > 0, f.name);
    byMethod.set(f.parsed.method, (byMethod.get(f.parsed.method) || 0) + 1);
  }
  assert.ok(byMethod.get('MICRODATA') >= 1, 'a microdata fixture');
  assert.ok(byMethod.get('HEURISTIC') >= 1, 'a page-reader fixture');
});

test('90 generated pages (microdata blobs, page-reader blogs, JSON-LD shapes) import as the app read them', { skip }, async () => {
  assert.equal(parity.pages.length, 90);
  const methods = new Set();
  for (const c of parity.pages) {
    const r = await L.importLink('https://www.page.test/r/1', workerAnswering(c.in));
    if (c.parsed) {
      assert.deepEqual(got(r.recipe), expected(c.parsed), c.in.slice(0, 200));
      methods.add(c.parsed.method);
    } else {
      assert.ok(r.error, c.in.slice(0, 200));
    }
  }
  assert.deepEqual([...methods].sort(), ['HEURISTIC', 'JSON_LD', 'MICRODATA']);
});

test('what can\'t be read gets the app\'s words', { skip }, async () => {
  const page = '<html><body><h1>Pie</h1></body></html>';
  const ask = (o, link = 'https://pie.test/r') => L.importLink(link, { ...workerAnswering(page, o) });
  assert.equal((await ask({ status: 404 })).message, "That page wasn't found. The link may be old.");
  assert.equal((await ask({ status: 402 })).message, "That page needs a login or subscription, so we can't read it.");
  assert.equal((await ask({ status: 403 })).message, L.SITE_REFUSED);
  assert.equal((await ask({ status: 500 })).message, 'Something went wrong reading that page.');
  assert.equal((await ask({ length: String(6 * 1024 * 1024) })).error, 'TOO_LARGE');
  assert.equal((await ask({ type: 'image/jpeg' })).error, 'NO_RECIPE');
  assert.equal((await ask({})).message, "We couldn't find a recipe on that page. You can paste it in instead.");
  assert.equal((await ask({ worker: 504 })).error, 'TIMEOUT');
  assert.equal((await ask({ worker: 502 })).error, 'NO_NETWORK');
  assert.equal((await ask({ worker: 401 })).message, 'Please sign in again, then try once more.');
  assert.equal((await L.importLink('not a link at all', workerAnswering(page))).error, 'INVALID_URL');
  // The link is normalised as the app does (https:// added) and sent to the Worker with the person's token.
  const w = workerAnswering(page);
  await L.importLink('pie.test/r', { fetchImpl: w.fetchImpl, token: 'tok' });
  assert.equal(w.asked[0].path, `/api/page?url=${encodeURIComponent('https://pie.test/r')}`);
  assert.equal(w.asked[0].init.headers.Authorization, 'Bearer tok');
  assert.equal(L.missingNote(['STEPS', 'PHOTO', 'TIMES']), "We couldn't find the steps, photo or cooking times on this page.");
  assert.equal(L.missingNote([]), null);
  const partial = await L.importLink('https://pie.test/r', workerAnswering('<script type="application/ld+json">{"@type":"Recipe","name":"Pie","recipeIngredient":["1 crust"],"recipeInstructions":"Bake."}</script>'));
  assert.equal(partial.recipe.note, "We couldn't find the photo, cooking times or servings on this page.");
});

test('a JSON-LD recipeCategory still ticks the meals (the website\'s own extra)', { skip }, async () => {
  const html = '<script type="application/ld+json">{"@type":"Recipe","name":"Oats","recipeCategory":"Breakfast",'
    + '"recipeIngredient":["1 cup oats"],"recipeInstructions":"Cook the oats."}</script>';
  const r = await L.importLink('https://oats.test/r', workerAnswering(html));
  assert.deepEqual(r.recipe.courses, ['BREAKFAST']);
});

// ------------------------------------------------------------------------------------------------ the Worker's half

const env = { LOCAL_DEV: '1' };
const req = (u) => [new Request(`https://w.test/api/page?url=${encodeURIComponent(u)}`), new URL(`https://w.test/api/page?url=${encodeURIComponent(u)}`)];

test('/api/page: the site\'s answer as an attachment, with its status, address, type and length', async () => {
  let asked = null;
  const site = async (u, init) => { asked = { u, init }; return Object.assign(new Response('<html>hi</html>', { status: 200, headers: { 'Content-Type': 'text/html; charset=iso-8859-1' } }), {}); };
  const res = await recipePage(...req('https://pie.test/r'), env, site);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('X-Page-Status'), '200');
  assert.equal(res.headers.get('X-Page-Type'), 'text/html; charset=iso-8859-1');
  assert.equal(res.headers.get('Content-Type'), 'application/octet-stream');
  assert.equal(res.headers.get('Content-Disposition'), 'attachment');
  assert.match(res.headers.get('Content-Security-Policy'), /sandbox/);
  assert.equal(await res.text(), '<html>hi</html>');
  assert.equal(asked.u, 'https://pie.test/r');
  assert.match(asked.init.headers['User-Agent'], /Android 15; Pixel 8/);
});

test('/api/page: signed in only, public links only, no body for errors or non-pages, at most 5 MB and a byte', async () => {
  const site = (status, body, type = 'text/html') => async () => new Response(body, { status, headers: { 'Content-Type': type } });
  assert.equal((await recipePage(...req('https://pie.test/r'), {}, site(200, 'x'))).status, 401);
  assert.equal((await recipePage(...req('http://127.0.0.1/x'), env, site(200, 'x'))).status, 400);
  const notFound = await recipePage(...req('https://pie.test/r'), env, site(404, 'gone'));
  assert.equal(notFound.headers.get('X-Page-Status'), '404');
  assert.equal(await notFound.text(), '');
  assert.equal(await (await recipePage(...req('https://pie.test/r'), env, site(200, 'JPEG', 'image/jpeg'))).text(), '');
  const big = await recipePage(...req('https://pie.test/r'), env, site(200, new Uint8Array(6 * 1024 * 1024)));
  assert.equal((await big.arrayBuffer()).byteLength, 5 * 1024 * 1024 + 1);
  const down = await recipePage(...req('https://pie.test/r'), env, async () => { throw new TypeError('fail'); });
  assert.equal(down.status, 502);
  const slow = await recipePage(...req('https://pie.test/r'), env, async () => { throw Object.assign(new Error('t'), { name: 'TimeoutError' }); });
  assert.equal(slow.status, 504);
  assert.equal(pageLike('text/html; charset=utf-8'), true);
  assert.equal(pageLike('application/xhtml+xml'), true);
  assert.equal(pageLike('text/plain'), true);
  assert.equal(pageLike(''), true);
  assert.equal(pageLike('application/json'), false);
});

// ------------------------------------------------------------------------------------------------ never an open proxy

test('/api/page refuses private, loopback, link-local and odd addresses, whatever way they are written', async () => {
  const refused = [
    'http://localhost/x', 'http://LOCALHOST./x', 'http://foo.localhost/x', 'http://printer.local/x', 'http://db.internal/x',
    'http://router.home.arpa/x', 'http://intranet/x', 'http://127.0.0.1/x', 'http://127.1/x', 'http://2130706433/x',
    'http://0x7f.0.0.1/x', 'http://0177.0.0.1/x', 'http://0.0.0.0/x', 'http://10.1.2.3/x', 'http://172.16.0.1/x',
    'http://172.31.255.255/x', 'http://192.168.1.1/x', 'http://169.254.169.254/latest/meta-data', 'http://100.64.0.1/x',
    'http://198.18.0.1/x', 'http://224.0.0.1/x', 'http://255.255.255.255/x', 'http://[::1]/x', 'http://[fd00::1]/x',
    'http://[::ffff:127.0.0.1]/x', 'ftp://pie.test/x', 'file:///etc/passwd', 'javascript:alert(1)', 'https://u:p@pie.test/x',
    'https://pie.test:8080/x', 'not a url', '',
  ];
  for (const u of refused) {
    assert.equal(publicTarget(u), null, u);
    assert.equal((await recipePage(...req(u), env, async () => { throw new Error(`fetched ${u}`); })).status, 400, u);
  }
  for (const u of ['https://pie.test/r', 'http://www.allrecipes.com/recipe/1', 'https://8.8.8.8/x', 'https://172.32.0.1/x', 'https://pie.test:443/r']) {
    assert.ok(publicTarget(u), u);
  }
  assert.equal(privateHost('172.15.0.1'), false);
  assert.equal(privateHost('100.128.0.1'), false);
});

test('/api/page follows redirects by hand and refuses one to a private address (or too many)', async () => {
  const hops = [];
  const site = (map) => async (u, init) => {
    hops.push([u, init.redirect]);
    const to = map[u];
    if (to) return new Response(null, { status: 302, headers: { Location: to } });
    return new Response('<html>pie</html>', { status: 200, headers: { 'Content-Type': 'text/html' } });
  };
  const ok = await recipePage(...req('https://pie.test/r'), env, site({ 'https://pie.test/r': '/r2', 'https://pie.test/r2': 'https://www.pie.test/r3' }));
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('X-Page-Url'), 'https://www.pie.test/r3');
  assert.equal(await ok.text(), '<html>pie</html>');
  assert.ok(hops.every(([, r]) => r === 'manual'), 'never redirect: follow');
  for (const to of ['http://127.0.0.1/admin', 'http://169.254.169.254/latest/meta-data', 'http://10.0.0.1/', 'http://[::1]/', 'ftp://pie.test/', 'http://localhost:8080/']) {
    hops.length = 0;
    const res = await recipePage(...req('https://pie.test/r'), env, site({ 'https://pie.test/r': to }));
    assert.equal(res.status, 400, to);
    assert.equal(hops.length, 1, `${to} was never fetched`);
  }
  const loop = {};
  for (let i = 0; i < 10; i++) loop[`https://pie.test/${i}`] = `https://pie.test/${i + 1}`;
  hops.length = 0;
  assert.equal((await recipePage(...req('https://pie.test/0'), env, site(loop))).status, 400);
  assert.equal(hops.length, 6, 'at most 5 redirects');
  await assert.rejects(fetchPublic(new URL('https://pie.test/a'), {}, site({ 'https://pie.test/a': 'http://192.168.0.1/' })), { name: 'BlockedRedirect' });
});

test('/api/page, /api/import and /api/photo all need sign-in and go through the same checks', () => {
  const w = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'src', 'worker.js'), 'utf8');
  assert.doesNotMatch(w, /redirect: 'follow'/);
  for (const fn of ['recipePhoto', 'importRecipe', 'recipePage']) {
    const body = w.slice(w.indexOf(`function ${fn}(`));
    const head = body.slice(0, body.indexOf('\n}\n'));
    assert.match(head, /if \(!\(await signedIn\(request, env\)\)\) return json\(\{ error: 'signin' \}, 401\)/, fn);
    assert.match(head, /const target = publicUrl\(url\)/, fn);
    assert.match(head, /fetchPublic\(target/, fn);
    assert.match(head, /AbortSignal\.timeout\(/, fn);
  }
});
