// Cloudflare Worker for coquina.classical.coffee: serves dist\ and proxies Firebase Auth's helper pages.
//
// /__/auth/* and /__/firebase/* go to recipe-14bb2.firebaseapp.com, so sign-in can run on this domain
// (authDomain = coquina.classical.coffee) instead of a third-party one, which browsers that block third-party storage
// (Safari, Firefox, Chrome with the setting on) need for signInWithRedirect. Firebase documents this as option 3 of
// "best practices for signInWithRedirect".
const FIREBASE_HOST = 'recipe-14bb2.firebaseapp.com';

// On a local dev server (wrangler dev --var LOCAL_DEV:1) the page also talks to the Firebase emulators (http://127.0.0.1:9099, :8080, :9199).
const csp = (local) => {
  const emu = local ? ' http://127.0.0.1:* http://localhost:* ws://127.0.0.1:* ws://localhost:*' : '';
  return [
    "default-src 'self'",
    "script-src 'self' https://apis.google.com https://www.gstatic.com",
    "style-src 'self' 'unsafe-inline'",
    "font-src 'self'",
    `img-src 'self' data: blob: https:${emu}`,
    "connect-src 'self' https://*.googleapis.com https://*.firebaseio.com https://firebasestorage.googleapis.com "
      + `https://us-central1-recipe-14bb2.cloudfunctions.net wss://*.firebaseio.com${emu}`,
    `frame-src 'self' https://${FIREBASE_HOST} https://accounts.google.com https://appleid.apple.com${emu}`,
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; ');
};

import { extractRecipe } from './import.js';
import { verifyIdToken } from './idtoken.js';

const PROJECT = 'recipe-14bb2';
const json = (body, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' },
});

/** /api/import?url=...: a signed-in person's recipe link -> the recipe from its schema.org data (never the page). */
async function importRecipe(request, url, env) {
  if (env.LOCAL_DEV !== '1') {
    const token = (request.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
    if (!(await verifyIdToken(token, PROJECT))) return json({ error: 'signin' }, 401);
  }
  let target;
  try { target = new URL(url.searchParams.get('url') || ''); } catch { return json({ error: 'url' }, 400); }
  if (!/^https?:$/.test(target.protocol) || target.username || target.password || (target.port && !['80', '443'].includes(target.port))
    || /^(localhost|127\.|10\.|192\.168\.|169\.254\.|0\.|\[)/i.test(target.hostname) || !target.hostname.includes('.')) {
    return json({ error: 'url' }, 400);
  }
  let res;
  try {
    res = await fetch(target.toString(), {
      headers: { 'User-Agent': 'Mozilla/5.0 (compatible; CoquinaRecipeImport/1.0)', Accept: 'text/html,application/xhtml+xml' },
      redirect: 'follow', signal: AbortSignal.timeout(12000),
    });
  } catch { return json({ error: 'fetch' }, 502); }
  if (!res.ok) return json({ error: 'fetch', status: res.status }, 502);
  if (!/html|xml/i.test(res.headers.get('Content-Type') || '')) return json({ error: 'nothtml' }, 422);
  // Read at most 4 MB.
  const reader = res.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > 4 * 1024 * 1024) { reader.cancel(); break; }
    chunks.push(value);
  }
  const all = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
  let at = 0;
  for (const c of chunks) { all.set(c, at); at += c.length; }
  const html = new TextDecoder().decode(all);
  const recipe = extractRecipe(html, res.url || target.toString());
  return recipe ? json({ recipe }) : json({ error: 'norecipe' }, 422);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/api/import' && request.method === 'GET') return importRecipe(request, url, env);
    if (url.pathname.startsWith('/__/auth/') || url.pathname.startsWith('/__/firebase/')) {
      const target = new URL(url.pathname + url.search, `https://${FIREBASE_HOST}`);
      return fetch(new Request(target, request));
    }
    const res = await env.ASSETS.fetch(request);
    const out = new Response(res.body, res);
    const h = out.headers;
    h.set('X-Content-Type-Options', 'nosniff');
    // /kroger/callback carries a one-time sign-in code in its address: never send it on as a referrer.
    h.set('Referrer-Policy', url.pathname.startsWith('/kroger/') ? 'no-referrer' : 'strict-origin-when-cross-origin');
    h.set('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
    h.set('Strict-Transport-Security', 'max-age=31536000');
    // Google and Apple sign-in popups need to talk back to this page.
    h.set('Cross-Origin-Opener-Policy', 'same-origin-allow-popups');
    if ((h.get('Content-Type') || '').includes('text/html')) {
      h.set('Content-Security-Policy', csp(env.LOCAL_DEV === '1'));
      h.set('Cache-Control', 'no-cache');
    } else if (/\.(ttf|svg)$/.test(url.pathname)) {
      h.set('Cache-Control', 'public, max-age=604800');
    } else {
      h.set('Cache-Control', 'no-cache');
    }
    return out;
  },
};
