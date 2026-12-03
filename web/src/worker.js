// Cloudflare Worker for coquina.cooking: serves dist\ and proxies Firebase Auth's helper pages. The site's earlier
// address, coquina.classical.coffee, is still routed here and answers its pages with a 301 to the same address on
// coquina.cooking (legacyRedirect below; Todd, 2026-12-03).
//
// /__/auth/* and /__/firebase/* go to recipe-14bb2.firebaseapp.com, so sign-in can run on this domain
// (authDomain = coquina.cooking) instead of a third-party one, which browsers that block third-party storage
// (Safari, Firefox, Chrome with the setting on) need for signInWithRedirect. Firebase documents this as option 3 of
// "best practices for signInWithRedirect".
//
// The Firebase project is recipe-14bb2 unless the Worker's FIREBASE_PROJECT variable says otherwise (wrangler.toml
// [env.staging], docs/STAGING.md); production sets nothing.
const PRODUCTION_PROJECT = 'recipe-14bb2';
const projectOf = (env) => (env && /^[a-z0-9-]{4,40}$/.test(env.FIREBASE_PROJECT || '') ? env.FIREBASE_PROJECT : PRODUCTION_PROJECT);
const firebaseHost = (env) => `${projectOf(env)}.firebaseapp.com`;

// On a local dev server (wrangler dev --var LOCAL_DEV:1) the page also talks to the Firebase emulators (http://127.0.0.1:9099, :8080, :9199).
// App Check on the website (2026-12-02): reCAPTCHA's script and frame (www.google.com/recaptcha, recaptcha.google.com),
// and the App Check token exchange (content-firebaseappcheck.googleapis.com, inside *.googleapis.com).
export const csp = (local, project = PRODUCTION_PROJECT) => {
  const emu = local ? ' http://127.0.0.1:* http://localhost:* ws://127.0.0.1:* ws://localhost:*' : '';
  return [
    "default-src 'self'",
    "script-src 'self' https://apis.google.com https://www.gstatic.com https://www.google.com/recaptcha/",
    "style-src 'self' 'unsafe-inline'",
    "font-src 'self'",
    `img-src 'self' data: blob: https:${emu}`,
    "connect-src 'self' https://*.googleapis.com https://*.firebaseio.com https://firebasestorage.googleapis.com "
      + `https://us-central1-${project}.cloudfunctions.net https://www.google.com/recaptcha/ wss://*.firebaseio.com${emu}`,
    `frame-src 'self' https://${project}.firebaseapp.com https://accounts.google.com https://appleid.apple.com `
      + `https://www.google.com/recaptcha/ https://recaptcha.google.com/recaptcha/${emu}`,
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; ');
};

import { extractRecipe } from './import.js';
import { verifyIdToken } from './idtoken.js';

const json = (body, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' },
});

const signedIn = async (request, env) => env.LOCAL_DEV === '1'
  || verifyIdToken((request.headers.get('Authorization') || '').replace(/^Bearer\s+/i, ''), projectOf(env));

/**
 * Pure: [host] (a URL's hostname, already normalized by URL: 0x7f.1 and 2130706433 read as 127.0.0.1) is not a public
 * internet host: localhost and *.localhost, .local / .internal / .home.arpa names, a name without a dot, any IPv6
 * literal, and the IPv4 ranges that are not public (RFC 6890: this network, private, carrier-grade NAT, loopback,
 * link-local, IETF protocol, documentation, benchmarking, multicast, reserved and broadcast).
 */
export function privateHost(host) {
  const h = String(host || '').toLowerCase().replace(/\.$/, '');
  if (!h || !h.includes('.') || h.startsWith('[') || h.includes(':')) return true;
  if (/(^|\.)localhost$|\.local$|\.internal$|\.home\.arpa$|\.lan$/.test(h)) return true;
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (!m) return false;
  const [a, b, c] = m.slice(1).map(Number);
  return a === 0 || a === 10 || a === 127 || a >= 224
    || (a === 100 && b >= 64 && b <= 127)
    || (a === 169 && b === 254)
    || (a === 172 && b >= 16 && b <= 31)
    || (a === 192 && b === 0 && (c === 0 || c === 2))
    || (a === 192 && b === 168)
    || (a === 198 && (b === 18 || b === 19))
    || (a === 198 && b === 51 && c === 100)
    || (a === 203 && b === 0 && c === 113);
}

/** Pure: [raw] as a URL if it is a public http(s) address on the usual ports with no credentials, else null. */
export function publicTarget(raw) {
  let target;
  try { target = new URL(String(raw || '')); } catch { return null; }
  if (!/^https?:$/.test(target.protocol) || target.username || target.password || (target.port && !['80', '443'].includes(target.port))
    || privateHost(target.hostname)) {
    return null;
  }
  return target;
}

/** The ?url= of a request if it is a public http(s) address, else null. */
function publicUrl(url) {
  return publicTarget(url.searchParams.get('url') || '');
}

/**
 * GETs [target] and follows at most [maxHops] redirects BY HAND, checking every Location the same way as the first
 * address, so a public page can't bounce the Worker to a private or loopback one. Answers { res, url } (url = the
 * address that answered). Throws { name: 'BlockedRedirect' } for a redirect elsewhere or too many of them.
 */
export async function fetchPublic(target, init, fetcher = fetch, maxHops = 5) {
  let current = target;
  for (let hop = 0; ; hop++) {
    const res = await fetcher(current.toString(), { ...init, redirect: 'manual' });
    const where = res.status >= 300 && res.status < 400 ? res.headers.get('Location') : null;
    if (!where) return { res, url: current.toString() };
    try { await res.body?.cancel(); } catch { /* nothing to drop */ }
    let next = null;
    try { next = publicTarget(new URL(where, current).toString()); } catch { next = null; }
    if (!next || hop >= maxHops) throw Object.assign(new Error('redirect refused'), { name: 'BlockedRedirect' });
    current = next;
  }
}

/** The JSON answer for a failed fetch: a refused redirect is a bad address, a timeout 504, anything else 502. */
const fetchFailed = (e) => (e?.name === 'BlockedRedirect' ? json({ error: 'url' }, 400)
  : e?.name === 'TimeoutError' || e?.name === 'AbortError' ? json({ error: 'timeout' }, 504) : json({ error: 'fetch' }, 502));

/** /api/photo?url=...: a recipe photo for a signed-in person's cookbook PDF. The page itself may not read pictures from
 *  other sites (CORS), so this fetches one image (at most 10 MB) and hands it back. Images only, never pages. */
async function recipePhoto(request, url, env) {
  if (!(await signedIn(request, env))) return json({ error: 'signin' }, 401);
  const target = publicUrl(url);
  if (!target) return json({ error: 'url' }, 400);
  let res;
  try {
    ({ res } = await fetchPublic(target, {
      headers: { 'User-Agent': 'Mozilla/5.0 (compatible; CoquinaCookbook/1.0)', Accept: 'image/jpeg,image/png,image/webp;q=0.9,image/*;q=0.8' },
      signal: AbortSignal.timeout(15000),
    }));
  } catch (e) { return e?.name === 'BlockedRedirect' ? fetchFailed(e) : json({ error: 'fetch' }, 502); }
  const type = res.headers.get('Content-Type') || '';
  if (!res.ok) return json({ error: 'fetch', status: res.status }, 502);
  if (!/^image\/(jpeg|png|webp|gif|avif)/i.test(type)) return json({ error: 'notimage' }, 422);
  if (Number(res.headers.get('Content-Length') || 0) > 10 * 1024 * 1024) return json({ error: 'toobig' }, 413);
  const body = await res.arrayBuffer();
  if (body.byteLength > 10 * 1024 * 1024) return json({ error: 'toobig' }, 413);
  return new Response(body, { headers: {
    'Content-Type': type.split(';')[0], 'Cache-Control': 'private, max-age=3600', 'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'",
  } });
}

/** /api/import?url=...: a signed-in person's recipe link -> the recipe from its schema.org data (never the page). The
 *  website now reads links with /api/page and the app's importer; this stays for pages opened before that deploy. */
async function importRecipe(request, url, env) {
  if (!(await signedIn(request, env))) return json({ error: 'signin' }, 401);
  const target = publicUrl(url);
  if (!target) return json({ error: 'url' }, 400);
  let res;
  let finalUrl;
  try {
    ({ res, url: finalUrl } = await fetchPublic(target, {
      headers: { 'User-Agent': 'Mozilla/5.0 (compatible; CoquinaRecipeImport/1.0)', Accept: 'text/html,application/xhtml+xml' },
      signal: AbortSignal.timeout(12000),
    }));
  } catch (e) { return e?.name === 'BlockedRedirect' ? fetchFailed(e) : json({ error: 'fetch' }, 502); }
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
  const recipe = extractRecipe(html, finalUrl);
  return recipe ? json({ recipe }) : json({ error: 'norecipe' }, 422);
}

/**
 * /api/page?url=...: one recipe page for a signed-in person's Import from a recipe site, for the browser to read with the
 * app's own importer (coquina-app core WebRecipeImporter, in link_import.js: JSON-LD, then microdata, then the page
 * reader, exactly as the phone). A browser may not read other sites itself (CORS), so this makes the one GET the phone
 * makes, with the phone's headers, and hands back what the site answered, never served as a page: its status, final
 * address, type and length in X-Page-* headers, and the bytes (at most 5 MB and one byte, so the importer can say
 * "too big") as an attachment no browser renders. A site that answered with an error, or with something that isn't a
 * web page, comes back without its body.
 */
const PAGE_MAX_BYTES = 5 * 1024 * 1024; // core WebRecipeImporter.maxBytes
const PAGE_HEADERS = { // core WebRecipeImporter: the phone's request
  'User-Agent': 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
  Accept: 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.5',
  'Accept-Language': 'en-US,en;q=0.8',
};
/** core isHtmlLike: any html, text/plain, application/xml, text/xml (and no type, or one it can't read, as the core). */
export const pageLike = (type) => !type.includes('/') || /html/i.test(type.split(';')[0]) || /^\s*(text\/plain|application\/xml|text\/xml)\s*(;|$)/i.test(type);

export async function recipePage(request, url, env, fetcher = fetch) {
  if (!(await signedIn(request, env))) return json({ error: 'signin' }, 401);
  const target = publicUrl(url);
  if (!target) return json({ error: 'url' }, 400);
  let res;
  let finalUrl;
  try {
    // Under the importer's own 20 s (one deadline for every hop), so the browser hears "took too long" from here first.
    // Redirects are followed by hand and each must be public too (fetchPublic): never an open proxy into a private net.
    ({ res, url: finalUrl } = await fetchPublic(target, { headers: PAGE_HEADERS, signal: AbortSignal.timeout(18000) }, fetcher));
  } catch (e) {
    return fetchFailed(e);
  }
  const type = res.headers.get('Content-Type') || '';
  const length = res.headers.get('Content-Length') || '';
  const head = {
    'Content-Type': 'application/octet-stream', 'Content-Disposition': 'attachment', 'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'; sandbox", 'Cache-Control': 'no-store',
    'X-Page-Status': String(res.status), 'X-Page-Url': finalUrl, 'X-Page-Type': type, 'X-Page-Length': length,
  };
  if (!res.ok || !pageLike(type) || Number(length) > PAGE_MAX_BYTES) {
    try { await res.body?.cancel(); } catch { /* nothing to drop */ }
    return new Response(null, { headers: head });
  }
  const reader = res.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      size += value.length;
      if (size > PAGE_MAX_BYTES) { reader.cancel().catch(() => {}); break; }
    }
  } catch (e) {
    return fetchFailed(e);
  }
  const all = new Uint8Array(Math.min(size, PAGE_MAX_BYTES + 1));
  let at = 0;
  for (const c of chunks) { const part = c.subarray(0, all.length - at); all.set(part, at); at += part.length; if (at >= all.length) break; }
  return new Response(all, { headers: head });
}

/** The site's address (site/config.js SITE.origin; the app's core misc/siteHosts.ts SITE_ORIGIN). */
export const SITE_HOST = 'coquina.cooking';
/** Hosts routed to this Worker that are not the site's address: the earlier address (wrangler.toml keeps its custom
 *  domain so old links, bookmarks, invites and store listings keep working) and www. */
export const REDIRECT_HOSTS = Object.freeze(['coquina.classical.coffee', 'www.coquina.cooking']);

/**
 * Pure: the 301 for a request to a REDIRECT_HOSTS address, or null to serve it as it is. Pages (and the app's paths:
 * /, /family/CODE, /join/CODE, /share, /app, sitemap.xml) move to the same path and query on SITE_HOST; the browser
 * carries a #/... fragment over a redirect, so /#/plan lands on https://coquina.cooking/#/plan.
 * Still served on the old host, never redirected:
 *  - /kroger/callback: Kroger returns there for builds that still send the old redirect_uri (it is registered at
 *    Kroger character for character) and hands the code to the app as coquina://; a website tab that started sign-in
 *    on the old host hears back over a same-origin BroadcastChannel.
 *  - /api/* and /__/*: an old tab's fetches (a cross-origin redirect would drop the sign-in header and fail CORS) and
 *    Firebase Auth's helper pages.
 *  - files (scripts, styles, images, fonts, the manifest, build.txt, robots.txt): an open tab of the old address keeps
 *    working; when build.txt shows a new build it reloads, and the reload is a page, which is redirected.
 *  - anything but GET and HEAD.
 * [serveHome] (the Worker variable LEGACY_SERVE_HOME = "1"): the old host's "/" answers 200 with the home page (its
 *  canonical and og:url name coquina.cooking; the impact-site-verification tag is in its <head> as on every page), for a
 *  site checker that will not follow a redirect. Off by default.
 */
export function legacyRedirect(url, method, serveHome = false) {
  const host = url.hostname.toLowerCase();
  if (!REDIRECT_HOSTS.includes(host) || (method !== 'GET' && method !== 'HEAD')) return null;
  const path = url.pathname;
  if (/^\/(api|__|kroger)\//.test(path)) return null;
  if (serveHome && path === '/') return null;
  const file = /\.([a-z0-9]+)$/i.exec(path);
  if (file && !/^(html|xml)$/i.test(file[1])) return null;
  return new Response(null, {
    status: 301,
    headers: { Location: `https://${SITE_HOST}${path}${url.search}`, 'Cache-Control': 'public, max-age=3600' },
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const moved = legacyRedirect(url, request.method, env?.LEGACY_SERVE_HOME === '1');
    if (moved) return moved;
    if (url.pathname === '/api/import' && request.method === 'GET') return importRecipe(request, url, env);
    if (url.pathname === '/api/page' && request.method === 'GET') return recipePage(request, url, env);
    if (url.pathname === '/api/photo' && request.method === 'GET') return recipePhoto(request, url, env);
    if (url.pathname.startsWith('/__/auth/') || url.pathname.startsWith('/__/firebase/')) {
      const target = new URL(url.pathname + url.search, `https://${firebaseHost(env)}`);
      return fetch(new Request(target, request));
    }
    // The app's own paths (an invite link, the installed site's share target) are the home page's document, where
    // public/boot.js starts the app (the public site, 2026-12-02; site/build_site.js). Everything else that is not a
    // file gets the 404 page (wrangler.toml not_found_handling = "404-page").
    if (APP_PATH.test(url.pathname) && (request.method === 'GET' || request.method === 'HEAD')) {
      return withHeaders(await env.ASSETS.fetch(new Request(new URL('/', url), request)), url, env);
    }
    if (url.pathname === '/app' || url.pathname === '/app/') return Response.redirect(new URL('/#/', url).toString(), 302);
    return withHeaders(await env.ASSETS.fetch(request), url, env);
  },
};

/** The app's paths that are not files: /share (manifest share_target), /family/CODE and /join/CODE (invite links). */
export const APP_PATH = /^\/(share\/?|(family|join)\/[A-Za-z0-9-]{8,9}\/?)$/;

/** Security and caching headers on everything served from dist\ (public pages, the app, its files). */
function withHeaders(res, url, env) {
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
    h.set('Content-Security-Policy', csp(env.LOCAL_DEV === '1', projectOf(env)));
    h.set('Cache-Control', 'no-cache');
  } else if (/\.(ttf|svg)$/.test(url.pathname)) {
    h.set('Cache-Control', 'public, max-age=604800');
  } else {
    h.set('Cache-Control', 'no-cache');
  }
  return out;
}
