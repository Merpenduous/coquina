// The Worker's Content-Security-Policy (2026-12-02): App Check's reCAPTCHA is allowed, and a staging Worker
// (FIREBASE_PROJECT, wrangler.toml [env.staging]) points at its own project while production stays recipe-14bb2.
import test from 'node:test';
import assert from 'node:assert/strict';
import worker, { csp } from '../src/worker.js';

const directive = (policy, name) => policy.split('; ').find((d) => d.startsWith(`${name} `)) || '';

test('production CSP: recipe-14bb2 functions and auth frame, reCAPTCHA script and frames', () => {
  const p = csp(false);
  assert.match(directive(p, 'connect-src'), /https:\/\/us-central1-recipe-14bb2\.cloudfunctions\.net/);
  assert.match(directive(p, 'frame-src'), /https:\/\/recipe-14bb2\.firebaseapp\.com/);
  assert.match(directive(p, 'script-src'), /https:\/\/www\.google\.com\/recaptcha\//);
  assert.match(directive(p, 'frame-src'), /https:\/\/www\.google\.com\/recaptcha\/ https:\/\/recaptcha\.google\.com\/recaptcha\//);
  // App Check's token exchange (content-firebaseappcheck.googleapis.com) is covered by *.googleapis.com.
  assert.match(directive(p, 'connect-src'), /https:\/\/\*\.googleapis\.com/);
  assert.doesNotMatch(p, /127\.0\.0\.1/);
});

test('staging CSP names the staging project only', () => {
  const p = csp(false, 'coquina-staging-test');
  assert.match(directive(p, 'connect-src'), /us-central1-coquina-staging-test\.cloudfunctions\.net/);
  assert.match(directive(p, 'frame-src'), /coquina-staging-test\.firebaseapp\.com/);
  assert.doesNotMatch(p, /recipe-14bb2/);
});

test('the Worker serves production CSP with no FIREBASE_PROJECT, staging with one, and ignores a bad value', async () => {
  const html = { fetch: async () => new Response('<!doctype html>', { headers: { 'Content-Type': 'text/html' } }) };
  const get = async (env) => (await worker.fetch(new Request('https://example.test/'), { ASSETS: html, ...env })).headers.get('Content-Security-Policy');
  assert.match(await get({}), /recipe-14bb2\.firebaseapp\.com/);
  assert.match(await get({ FIREBASE_PROJECT: 'coquina-staging-test' }), /coquina-staging-test\.firebaseapp\.com/);
  assert.match(await get({ FIREBASE_PROJECT: 'evil.example.com/x' }), /recipe-14bb2\.firebaseapp\.com/);
});
