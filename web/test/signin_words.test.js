// The sign-in page's words (src/signin_words.js). 2026-12-12: after the phone sign-in loop was fixed, three ways were
// left where a person tapped sign in and nothing told them what happened: Apple's own Cancel said "Couldn't sign you
// in"; inside another app's browser Google refuses, the person closes the window and the page said nothing; and from
// the iPhone Home Screen the window never comes back.
import test from 'node:test';
import assert from 'node:assert/strict';
import { inAppBrowser, wrongPlace, signInProblem, OPEN_IN_BROWSER } from '../src/signin_words.js';

const SAFARI = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Mobile/15E148 Safari/604.1';
const CHROME_ANDROID = 'Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36';
const INSTAGRAM = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Instagram 410.0.0.0';
const FACEBOOK = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 [FBAN/FBIOS;FBAV/540.0;]';
const WEBVIEW = 'Mozilla/5.0 (Linux; Android 16; Pixel 9; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/143.0.0.0 Mobile Safari/537.36';

test('a real browser is not taken for an app; an app is', () => {
  for (const ua of [SAFARI, CHROME_ANDROID, '', undefined]) assert.equal(inAppBrowser(ua), false, String(ua));
  for (const ua of [INSTAGRAM, FACEBOOK, WEBVIEW]) assert.equal(inAppBrowser(ua), true, ua);
  assert.equal(wrongPlace({ userAgent: SAFARI }), false);
  assert.equal(wrongPlace({ userAgent: SAFARI, standalone: true }), true);
  assert.equal(wrongPlace({ userAgent: INSTAGRAM }), true);
  assert.equal(wrongPlace(), false);
});

test('closing the window or cancelling says nothing in a browser', () => {
  for (const code of ['auth/popup-closed-by-user', 'auth/cancelled-popup-request', 'auth/user-cancelled']) {
    assert.equal(signInProblem(code), null, code);
  }
});

test('where sign-in cannot finish, a closed window says to open the site in Safari or Chrome', () => {
  for (const code of ['auth/popup-closed-by-user', 'auth/user-cancelled']) {
    assert.equal(signInProblem(code, { wrongPlace: true }), OPEN_IN_BROWSER, code);
  }
});

test('each failure has its own words; anything else asks to try again', () => {
  assert.equal(signInProblem('auth/popup-blocked'), OPEN_IN_BROWSER);
  assert.equal(signInProblem('auth/web-storage-unsupported'), OPEN_IN_BROWSER);
  assert.match(signInProblem('auth/unauthorized-domain'), /not switched on/);
  assert.match(signInProblem('auth/account-exists-with-different-credential'), /other sign-in/);
  assert.match(signInProblem('auth/network-request-failed'), /offline/);
  assert.equal(signInProblem('auth/internal-error'), "Couldn't sign you in. Please try again.");
  assert.equal(signInProblem(undefined), "Couldn't sign you in. Please try again.");
});
