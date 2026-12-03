// fresh.coquina.cooking (web/fresh/): the design preview of coquina.cooking in the "fresh tech" template. These checks
// keep it honest and harmless next to the real site: not for search, the same Impact tag, honest pack wording, legal
// pages only on coquina.cooking, every file it points at present, and nothing the Worker's CSP would block.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const fresh = join(dirname(fileURLToPath(import.meta.url)), '..', 'fresh');
const pub = join(fresh, 'public');
const PAGES = ['index.html', '404.html'];
const read = (f) => readFileSync(join(pub, f), 'utf8');
const IMPACT = '<meta name="impact-site-verification" value="e4f7bf3f-2882-4676-9ec5-56aff5219215">';

test('every page: the Impact tag first in <head>, noindex, canonical to coquina.cooking', () => {
  for (const f of PAGES) {
    const html = read(f);
    const head = html.slice(html.indexOf('<head>'), html.indexOf('</head>'));
    assert.equal(head.match(/<meta\b[^>]*>/)[0], IMPACT, `${f}: the Impact tag is the first <meta>`);
    assert.match(head, /<meta name="robots" content="noindex">/, `${f}: noindex`);
    assert.match(head, /<link rel="canonical" href="https:\/\/coquina\.cooking\/">/, `${f}: canonical`);
  }
});

test('pack wording is honest: the three packs and prices, the one-time starter, sync needs a pack, never "unlimited"', () => {
  const html = read('index.html');
  for (const f of PAGES) assert.doesNotMatch(read(f), /unlimited/i, `${f} says "unlimited"`);
  for (const s of ['75 actions', '$4.99', '175 actions', '$9.99', '400 actions', '$19.99', '10 free starter actions, one time', 'Sync needs a pack']) {
    assert.ok(html.includes(s), `index.html is missing "${s}"`);
  }
});

test('legal pages are links to coquina.cooking, not copies', () => {
  const html = read('index.html');
  for (const p of ['privacy', 'terms', 'delete-account']) {
    assert.ok(html.includes(`href="https://coquina.cooking/${p}"`), `links to https://coquina.cooking/${p}`);
    assert.ok(!existsSync(join(pub, `${p}.html`)) && !existsSync(join(pub, p)), `no local copy of ${p}`);
  }
});

test('images have alt text and a size; every local file a page points at exists', () => {
  for (const f of PAGES) {
    const html = read(f);
    for (const img of html.match(/<img\b[^>]*>/g) || []) {
      assert.match(img, /\salt="[^"]*"/, `${f}: ${img} has no alt`);
      assert.match(img, /\swidth="\d+"/, `${f}: ${img} has no width`);
      assert.match(img, /\sheight="\d+"/, `${f}: ${img} has no height`);
    }
    const refs = [...html.matchAll(/(?:src|href)="(\/[^"#?]*)"/g), ...html.matchAll(/(\/img\/[^\s",]+)\s\d+w/g)].map((m) => m[1]);
    for (const r of refs) {
      if (r === '/') continue;
      assert.ok(existsSync(join(pub, r)), `${f} points at ${r}, which is not in web/fresh/public`);
    }
  }
  for (const css of ['assets/fresh-tech.css', 'assets/coquina.css']) {
    for (const [, u] of read(css).matchAll(/url\((\/[^)]+)\)/g)) assert.ok(existsSync(join(pub, u)), `${css}: ${u} missing`);
  }
});

test('nothing the Worker CSP blocks: no inline scripts, styles or style attributes', () => {
  for (const f of PAGES) {
    const html = read(f);
    assert.doesNotMatch(html, /\sstyle="/, `${f}: style attribute`);
    assert.doesNotMatch(html, /<style\b/, `${f}: <style>`);
    for (const s of html.match(/<script\b[^>]*>/g) || []) assert.match(s, /\ssrc="\/assets\//, `${f}: inline script ${s}`);
    assert.doesNotMatch(html, /\son[a-z]+="/, `${f}: inline event handler`);
  }
});

test('the Worker: noindex on every answer, the real site keeps the pages the preview does not have', async () => {
  const { default: worker } = await import(join(fresh, 'worker.js'));
  const seen = [];
  const env = { ASSETS: { fetch: async (req) => { seen.push(new URL(req.url).pathname); return new Response('ok', { headers: { 'content-type': 'text/html' } }); } } };
  const home = await worker.fetch(new Request('https://fresh.coquina.cooking/'), env);
  assert.equal(home.status, 200);
  assert.equal(home.headers.get('x-robots-tag'), 'noindex');
  assert.match(home.headers.get('content-security-policy'), /default-src 'none'/);
  const img = await worker.fetch(new Request('https://fresh.coquina.cooking/img/hero-chili.webp'), env);
  assert.equal(img.headers.get('x-robots-tag'), 'noindex');
  for (const p of ['/privacy', '/terms', '/delete-account', '/recipes/turkey-bean-chili', '/kitchen-notes/', '/features?x=1']) {
    const r = await worker.fetch(new Request('https://fresh.coquina.cooking' + p), env);
    assert.equal(r.status, 302, p);
    assert.equal(r.headers.get('location'), 'https://coquina.cooking' + p);
  }
  assert.deepEqual(seen, ['/', '/img/hero-chili.webp']);
});

test('wrangler.toml: its own Worker on fresh.coquina.cooking, in the account that holds the zone', () => {
  const toml = readFileSync(join(fresh, 'wrangler.toml'), 'utf8');
  assert.match(toml, /^name = "coquina-fresh"$/m);
  assert.match(toml, /^account_id = "8a039bb64ec10fe88cc4060f0251c548"$/m);
  assert.match(toml, /\{ pattern = "fresh\.coquina\.cooking", custom_domain = true \}/);
  assert.match(toml, /^directory = "\.\/public"$/m);
  assert.match(toml, /^binding = "ASSETS"$/m);
});
