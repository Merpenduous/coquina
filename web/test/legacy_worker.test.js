// The old address's redirect-only Worker (legacy/worker.js, coquina.classical.coffee in the classical.coffee account;
// Todd, 2026-12-03): pages 301 to coquina.cooking; the callback, the API, Firebase's helper pages and files are fetched
// from coquina.cooking and handed back as they came.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import legacy, { upstream } from '../legacy/worker.js';
import { web } from './core.js';

const OLD = 'https://coquina.classical.coffee';
const fake = () => {
  const calls = [];
  const fetcher = async (req) => {
    calls.push({ url: req.url, method: req.method, redirect: req.redirect, auth: req.headers.get('Authorization'), body: req.method === 'POST' ? await req.text() : null });
    return new Response(`from ${new URL(req.url).pathname}`, { status: 200, headers: { 'Content-Type': 'text/html', 'X-From': 'coquina.cooking' } });
  };
  return { calls, fetcher };
};
const hit = async (path, { method = 'GET', env = {}, headers = {}, body } = {}) => {
  const f = fake();
  const res = await legacy.fetch(new Request(`${OLD}${path}`, { method, headers, body }), env, {}, f.fetcher);
  return { res, calls: f.calls };
};

test('old address: every page 301s to the same path and query on coquina.cooking, nothing fetched', async () => {
  for (const p of ['/', '/features', '/privacy', '/terms', '/delete-account', '/family/ABCD2345', '/join/ABCD-2345?x=1',
    '/share?title=Soup&url=https%3A%2F%2Fexample.com%2Fsoup', '/app', '/sitemap.xml', '/recipes/', '/no-such-page']) {
    for (const method of ['GET', 'HEAD']) {
      const { res, calls } = await hit(p, { method });
      assert.equal(res.status, 301, `${p} ${method}`);
      assert.equal(res.headers.get('Location'), `https://coquina.cooking${p}`, p);
      assert.deepEqual(calls, [], p);
    }
  }
});

test('old address: /kroger/callback (query kept), /api/*, /__/* and files are fetched from coquina.cooking as they are', async () => {
  for (const p of ['/kroger/callback?code=abc&state=web-x', '/kroger/callback.js', '/api/page?url=https%3A%2F%2Fexample.com',
    '/__/auth/handler?apiKey=k', '/app.js', '/chunks/tidy_core-X.js', '/build.txt', '/robots.txt', '/manifest.webmanifest', '/site/og-coquina.png']) {
    const { res, calls } = await hit(p, { headers: { Authorization: 'Bearer T' } });
    assert.equal(res.status, 200, p);
    assert.equal(res.headers.get('X-From'), 'coquina.cooking', p);
    assert.equal(calls.length, 1, p);
    assert.equal(calls[0].url, `https://coquina.cooking${p}`, p);
    assert.equal(calls[0].auth, 'Bearer T', `${p}: the sign-in header goes along`);
    assert.equal(calls[0].redirect, 'manual', `${p}: coquina.cooking's own redirects are handed back`);
  }
  const post = await hit('/features', { method: 'POST', body: 'a=1' });
  assert.equal(post.res.status, 200, 'not GET/HEAD: passed on, not redirected');
  assert.deepEqual([post.calls[0].method, post.calls[0].body], ['POST', 'a=1']);
});

test('old address: LEGACY_SERVE_HOME = "1" fetches coquina.cooking\'s home page for "/" (200) and still moves every other page', async () => {
  const on = await hit('/', { env: { LEGACY_SERVE_HOME: '1' } });
  assert.equal(on.res.status, 200);
  assert.equal(on.calls[0].url, 'https://coquina.cooking/');
  assert.equal((await hit('/features', { env: { LEGACY_SERVE_HOME: '1' } })).res.status, 301);
  assert.equal((await hit('/', { env: { LEGACY_SERVE_HOME: '0' } })).res.status, 301);
});

test('old address: coquina.cooking not answering -> a plain 502 that names the new address', async () => {
  const res = await legacy.fetch(new Request(`${OLD}/kroger/callback?code=a&state=b`), {}, {}, async () => { throw new Error('down'); });
  assert.equal(res.status, 502);
  assert.match(await res.text(), /https:\/\/coquina\.cooking\//);
});

test('upstream keeps the method, headers, path and query', async () => {
  const r = await upstream(new Request(`${OLD}/api/photo?url=x`, { headers: { 'X-A': '1' } }));
  assert.equal(r.url, 'https://coquina.cooking/api/photo?url=x');
  assert.equal(r.headers.get('X-A'), '1');
});

test('legacy/wrangler.toml: the classical.coffee account, the old custom domain, the name the site had there, switch off', () => {
  const toml = readFileSync(join(web, 'legacy', 'wrangler.toml'), 'utf8');
  assert.match(toml, /^name = "coquina-web"$/m);
  assert.match(toml, /^account_id = "9666e7803710600332e9d5631c88b84e"$/m);
  assert.match(toml, /^main = "worker\.js"$/m);
  assert.match(toml, /\{ pattern = "coquina\.classical\.coffee", custom_domain = true \}/);
  assert.doesNotMatch(toml, /coquina\.cooking", custom_domain/);
  assert.doesNotMatch(toml, /^\[assets\]/m, 'no files of its own');
  assert.match(toml, /^LEGACY_SERVE_HOME = "0"$/m);
});
