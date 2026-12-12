// What the sign-in page says when a sign-in does not finish (app.js). Sign-in opens the provider in its own window
// (firebase.js); these are the ways that goes wrong and the words for each. No Firebase and no page here, so it is
// tested on its own (test/signin_words.test.js).

export const OPEN_IN_BROWSER =
  'Your browser stopped the sign-in window from opening. Open coquina.cooking in Safari or Chrome itself (not inside another app), allow pop-ups if it asks, and tap sign in again.';

/** Shown before any tap where the sign-in window is known not to come back: inside another app, or from the Home Screen. */
export const WRONG_PLACE_HINT =
  "Sign-in may not finish here. If it doesn't, open coquina.cooking in Safari or Chrome itself and sign in there.";

/**
 * Is this page inside another app's built-in browser (Facebook, Instagram, Messenger, LINE, TikTok, Snapchat,
 * Pinterest, X, LinkedIn, the Google app, or an Android WebView)? Google refuses to sign anyone in there.
 */
export function inAppBrowser(userAgent) {
  return /FBAN|FBAV|FB_IAB|Instagram|Messenger|Line\/|musical_ly|TikTok|Snapchat|Pinterest|Twitter|LinkedInApp|GSA\/|; wv\)/i.test(String(userAgent || ''));
}

/** Where sign-in is known not to finish: another app's browser, or the site opened from the iPhone Home Screen. */
export function wrongPlace({ userAgent = '', standalone = false } = {}) {
  return standalone === true || inAppBrowser(userAgent);
}

/**
 * The words for a failed sign-in, or null to say nothing. [code] is Firebase's error code.
 * A window the person closed, or Apple's own Cancel, says nothing: unless this is a place where the provider refuses
 * (the person closed the window because it showed an error), which gets the "open it in Safari or Chrome" words.
 */
export function signInProblem(code, { wrongPlace: wrong = false } = {}) {
  const c = String(code || '');
  if (c === 'auth/popup-closed-by-user' || c === 'auth/cancelled-popup-request' || c === 'auth/user-cancelled') {
    return wrong ? OPEN_IN_BROWSER : null;
  }
  if (c === 'auth/unauthorized-domain') return 'Sign-in is not switched on for this web address yet.';
  if (c === 'auth/popup-blocked' || c === 'auth/operation-not-supported-in-this-environment' || c === 'auth/web-storage-unsupported') {
    return OPEN_IN_BROWSER;
  }
  if (c === 'auth/account-exists-with-different-credential') {
    return 'That email already has a Coquina account with the other sign-in. Use the button you use in the app.';
  }
  if (c === 'auth/network-request-failed') return "You're offline, or the connection dropped. Check it and try again.";
  return "Couldn't sign you in. Please try again.";
}
