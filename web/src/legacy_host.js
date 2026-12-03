// The site's address and what its earlier address does (Todd, 2026-12-03: the site moved to coquina.cooking). Pure, no
// imports: used by the main Worker (src/worker.js, coquina.cooking) and by the old address's redirect-only Worker
// (legacy/worker.js, coquina.classical.coffee, in the classical.coffee Cloudflare account).

/** The site's address (site/config.js SITE.origin; the app's core misc/siteHosts.ts SITE_ORIGIN). */
export const SITE_HOST = 'coquina.cooking';
/** Hosts that are not the site's address: the earlier address (answered by legacy/worker.js in the classical.coffee
 *  account, so old links, bookmarks, invites and store listings keep working) and www (the main Worker, if attached). */
export const REDIRECT_HOSTS = Object.freeze(['coquina.classical.coffee', 'www.coquina.cooking']);

/**
 * Pure: the 301 for a request to a REDIRECT_HOSTS address, or null to serve it as it is. Pages (and the app's paths:
 * /, /family/CODE, /join/CODE, /share, /app, sitemap.xml) move to the same path and query on SITE_HOST; the browser
 * carries a #/... fragment over a redirect, so /#/plan lands on https://coquina.cooking/#/plan.
 * Still answered on the old host, never redirected (legacy/worker.js fetches them from coquina.cooking):
 *  - /kroger/callback: Kroger returns there for builds that still send the old redirect_uri (it is registered at
 *    Kroger character for character) and hands the code to the app as coquina://; a website tab that started sign-in
 *    on the old host hears back over a same-origin BroadcastChannel.
 *  - /api/* and /__/*: an old tab's fetches (a cross-origin redirect would drop the sign-in header and fail CORS) and
 *    Firebase Auth's helper pages.
 *  - files (scripts, styles, images, fonts, the manifest, build.txt, robots.txt): an open tab of the old address keeps
 *    working; when build.txt shows a new build it reloads, and the reload is a page, which is redirected.
 *  - anything but GET and HEAD.
 * [serveHome] (legacy/wrangler.toml LEGACY_SERVE_HOME = "1"): the old host's "/" answers 200 with the home page (its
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
