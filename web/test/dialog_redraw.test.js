// The page behind a dialog (src/dom.js dialog, src/app.js render). 2026-12-12: a change that arrived while a dialog
// was open was never drawn after it closed, so the page stayed out of date or on "Loading".
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const code = (f) => readFileSync(new URL(`../src/${f}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

test('closing a dialog tells the page, after the dialog has gone', () => {
  const dom = code('dom.js');
  assert.match(dom, /const close = \(v = null\) => \{ d\.close\(\); d\.remove\(\); resolve\(v\); for \(const fn of dialogClosed\) fn\(\); \};/);
  assert.match(dom, /export function onDialogClosed\(fn\)/);
});

test('a redraw held back by an open dialog happens when it closes, and only then', () => {
  const app = code('app.js');
  assert.match(app, /if \(document\.querySelector\('dialog\[open\]'\)\) \{ heldBack = true; return; \}\n\s*heldBack = false;/);
  assert.match(app, /onDialogClosed\(\(\) => setTimeout\(\(\) => \{ if \(heldBack\) render\(true\); \}\)\);/);
  assert.doesNotMatch(app, /addEventListener\('close'/);
});
