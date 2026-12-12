// Blocked site storage (src/storage_guard.js). 2026-12-12: with storage blocked in the browser the site was a blank
// page, because files read localStorage as they load and the read throws.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { guardStorage, memoryStorage } from '../src/storage_guard.js';

function blockedWindow() {
  const w = {};
  for (const name of ['localStorage', 'sessionStorage']) {
    Object.defineProperty(w, name, { get() { throw new Error('SecurityError'); }, configurable: true });
  }
  return w;
}

test('blocked storage is replaced by one that works', () => {
  const w = blockedWindow();
  assert.deepEqual(guardStorage(w), ['localStorage', 'sessionStorage']);
  w.localStorage.setItem('a', 1);
  assert.equal(w.localStorage.getItem('a'), '1');
  assert.equal(w.localStorage.getItem('never'), null);
  assert.equal(w.localStorage.length, 1);
  assert.equal(w.localStorage.key(0), 'a');
  w.localStorage.removeItem('a');
  assert.equal(w.localStorage.getItem('a'), null);
});

test('storage that works is left alone, even when it is full', () => {
  const real = memoryStorage();
  real.setItem = () => { throw new Error('QuotaExceededError'); };
  const w = { localStorage: real, sessionStorage: memoryStorage() };
  assert.deepEqual(guardStorage(w), []);
  assert.equal(w.localStorage, real);
});

test('missing storage is replaced too', () => {
  const w = {};
  assert.deepEqual(guardStorage(w), ['localStorage', 'sessionStorage']);
});

test('the guard is the first thing the site loads', () => {
  const app = readFileSync(new URL('../src/app.js', import.meta.url), 'utf8');
  const firstImport = app.split(/\r?\n/).find((l) => l.startsWith('import '));
  assert.match(firstImport, /^import '\.\/storage_guard\.js';/);
});
