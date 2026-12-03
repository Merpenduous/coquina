// The old address's Worker (Todd, 2026-12-03): coquina.classical.coffee, in the classical.coffee Cloudflare account,
// after the site moved to coquina.cooking (the main Worker, src/worker.js, in the Bluegrass Digital account; a Worker
// custom domain can only attach to a zone in its own account). Deployed by hand with the old account's token:
// .github/workflows/old-host-redirect.yml, or `npx wrangler deploy --config legacy/wrangler.toml` from web/.
//
// Pages 301 to the same path and query on coquina.cooking (src/legacy_host.js legacyRedirect). Everything that must keep
// answering on the old address is fetched from coquina.cooking and handed back as it came: /kroger/callback (builds
// that still send the old Kroger redirect_uri, which hands the code on as coquina://), /api/* and /__/* (an open old
// tab), files (scripts, styles, images, build.txt, robots.txt), and anything but GET or HEAD. Nothing is stored here.
import { SITE_HOST, legacyRedirect } from '../src/legacy_host.js';

/** The same request, sent to coquina.cooking (method, headers and body kept; its redirects handed back, not followed).
 *  The site takes no uploads, so a body is read whole (works the same in Workers and in Node's tests). */
export async function upstream(request) {
  const url = new URL(request.url);
  const init = { method: request.method, headers: new Headers(request.headers), redirect: 'manual' };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = await request.arrayBuffer();
  return new Request(`https://${SITE_HOST}${url.pathname}${url.search}`, init);
}

export default {
  async fetch(request, env, ctx, fetcher = fetch) {
    const url = new URL(request.url);
    const moved = legacyRedirect(url, request.method, env?.LEGACY_SERVE_HOME === '1');
    if (moved) return moved;
    try {
      return await fetcher(await upstream(request));
    } catch {
      return new Response('Coquina is at https://coquina.cooking/', { status: 502, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
    }
  },
};
