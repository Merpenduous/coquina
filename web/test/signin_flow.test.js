// Sign-in on the website (2026-12-12). A person on an iPhone was sent back to the sign-in page every time: phones used
// signInWithRedirect, whose result comes back through recipe-14bb2.firebaseapp.com and is lost in browsers that keep
// another site's storage apart (Safari, Chrome, Firefox). While authDomain is not this site's own address, the redirect
// flow must not be called at all, on any screen size.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const read = (rel) => readFileSync(join(here, '..', rel), 'utf8').replace(/\r\n/g, '\n');
/** The source with its comments taken out, so a comment may still name the function. */
const code = (rel) => read(rel).replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');

const config = JSON.parse(read('config/firebase-web.json'));
const firstParty = config.authDomain === 'coquina.cooking';

test('sign-in never goes by redirect while the sign-in helper is on another site', { skip: firstParty }, () => {
  for (const file of ['src/firebase.js', 'src/app.js']) {
    assert.doesNotMatch(code(file), /signInWithRedirect|getRedirectResult/, `${file} uses the redirect sign-in`);
  }
});

test('both buttons open the sign-in window, whatever the screen size', () => {
  const src = code('src/firebase.js');
  const body = (name) => src.slice(src.indexOf(`export function ${name}(`), src.indexOf('\n}', src.indexOf(`export function ${name}(`)));
  for (const name of ['signInGoogle', 'signInApple']) {
    assert.match(body(name), /return signInWith\(p\)/, `${name} does not open the sign-in window`);
    assert.doesNotMatch(body(name), /matchMedia|small\(\)/, `${name} depends on the screen size`);
  }
  assert.match(src, /function signInWith\(provider\) \{\s*return signInWithPopup\(auth, provider\);\s*\}/);
});

test('a blocked sign-in window gets its own words, not "try again"', () => {
  assert.match(code('src/app.js'), /err\.textContent = signInProblem\(e\?\.code, \{ wrongPlace: wrong \}\)/);
  assert.match(code('src/signin_words.js'), /Your browser stopped the sign-in window/);
});
