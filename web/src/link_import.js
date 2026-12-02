// Import from a recipe site, read the app's way (parity audit P41): the phone app's own importer (coquina-app
// packages/core WebRecipeImporter, at coquina-core.ref) runs here in the browser on the page the Worker fetched
// (/api/page, worker.js). So the website reads the page exactly as the phone does: its schema.org JSON-LD first, then
// microdata, then the page reader that finds a recipe in an ordinary blog post, and the same plain words when a link
// can't be read. Loaded as its own chunk the first time someone imports a link. No AI involved.
import { WebRecipeImporter, IMPORT_ERROR_MESSAGES, SharedText } from '@coquina/core-src/importer/webImporter';
import { extractRecipe } from './import.js';

/** The first web address in what was shared into Coquina (the app's own rule, core SharedText.firstUrl: the phone's
 *  share sheet reads a shared text the same way), or null. */
export const firstSharedUrl = (text) => SharedText.firstUrl(text);

export const SITE_REFUSED = "That site wouldn't let Coquina read the page (some sites only allow people in a browser). "
  + 'Copy the recipe from the page and paste it in instead.';

/** Plain words for what the page didn't give (the app's EditRecipeScreen missingNote), or null when nothing is missing. */
const PART_WORDS = { TITLE: 'title', INGREDIENTS: 'ingredients', STEPS: 'steps', PHOTO: 'photo', TIMES: 'cooking times', SERVINGS: 'servings' };
export function missingNote(missing) {
  const names = (missing || []).map((p) => PART_WORDS[p]).filter(Boolean);
  if (names.length === 0) return null;
  const list = names.length === 1 ? names[0] : names.length === 2 ? `${names[0]} or ${names[1]}`
    : `${names.slice(0, -1).join(', ')} or ${names[names.length - 1]}`;
  return `We couldn't find the ${list} on this page.`;
}

/**
 * The core's PageFetch over the Worker's /api/page: what the site answered (status, final address, type, length, bytes)
 * as a response the importer reads like the phone's fetch. [fetchImpl] is the browser's fetch, [token] the person's ID
 * token. The bytes are kept in [seen] for the courses guess. A refusal by the Worker itself throws: sign-in as 'signin'
 * (the page says so), a site that took too long as a timeout, anything else as a network failure, as the phone sees them.
 */
export function workerPageFetch(fetchImpl, token, seen = {}) {
  return async (url, init) => {
    const res = await fetchImpl(`/api/page?url=${encodeURIComponent(url)}`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {}, signal: init?.signal,
    });
    if (res.status === 401) throw Object.assign(new Error('signin'), { signin: true });
    if (res.status === 504) throw new Error('timeout');
    if (!res.ok || !res.headers.get('X-Page-Status')) throw new TypeError('Network request failed');
    const h = (k) => res.headers.get(k) || null;
    const headers = new Map([['content-type', h('X-Page-Type')], ['content-length', h('X-Page-Length')]]);
    return {
      url: h('X-Page-Url') || url,
      status: Number(h('X-Page-Status')),
      headers: { get: (name) => headers.get(String(name).toLowerCase()) ?? null },
      arrayBuffer: async () => { const b = await res.arrayBuffer(); seen.bytes = b; return b; },
    };
  };
}

/** Ingredient lines for the Add form's box: a "For the glaze:" line where a section starts (model.js reads it back). */
function ingredientLines(lines, sections) {
  const out = [];
  let section = null;
  lines.forEach((line, i) => {
    const s = sections?.[i] ?? null;
    if (s !== section) { section = s; if (s) out.push(`${s}:`); }
    out.push(line);
  });
  return out;
}

/** The parsed page in the shape the Add form fills from (views/add.js draftForm), plus `missing`, its `note` (the app's
 *  words for the check screen) and `method`. */
export function draftFromParsed(parsed, html = '') {
  const d = parsed.draft;
  let courses = [];
  // The website's own extra (before 2026-12-02 too): a JSON-LD recipeCategory ticks the matching meals.
  try { courses = (html && extractRecipe(html, d.sourceUrl || '')?.courses) || []; } catch { courses = []; }
  return {
    title: d.title,
    description: d.description,
    photo: d.photo && /^https?:\/\//i.test(d.photo) ? d.photo : null,
    prepMinutes: d.prepMinutes, cookMinutes: d.cookMinutes, totalMinutes: d.totalMinutes,
    servings: d.servings, yieldText: d.yieldText,
    sourceUrl: d.sourceUrl, sourceName: d.sourceName,
    ingredients: ingredientLines(d.ingredients, parsed.ingredientSections),
    steps: d.steps.map((text, i) => ({ text, section: parsed.stepSections?.[i] ?? null })),
    tags: [...d.tags],
    courses,
    missing: [...parsed.missing],
    note: missingNote(parsed.missing),
    method: parsed.method,
  };
}

/**
 * Reads [link] as the app's Import does. Resolves to { recipe } (draftFromParsed) or { error, message } with the app's
 * words (IMPORT_ERROR_MESSAGES; a lapsed sign-in gets its own). Never throws.
 */
export async function importLink(link, { fetchImpl = globalThis.fetch.bind(globalThis), token = null, timeoutMillis } = {}) {
  const seen = {};
  let signin = false;
  const pageFetch = workerPageFetch(fetchImpl, token, seen);
  const importer = new WebRecipeImporter({
    fetch: async (url, init) => {
      try { return await pageFetch(url, init); } catch (e) { if (e?.signin) signin = true; throw e; }
    },
    ...(timeoutMillis ? { timeoutMillis } : {}),
  });
  let r;
  try {
    r = await importer.import(link);
  } catch {
    r = { kind: 'failure', error: 'UNKNOWN' };
  }
  if (signin) return { error: 'SIGNIN', message: 'Please sign in again, then try once more.' };
  // A 403 to the website's server is most often a site that lets only people in a browser in (bot protection), not a
  // paywall: the website says so (its words before 2026-12-02) rather than the app's "needs a login or subscription".
  if (r.kind === 'failure' && r.error === 'BLOCKED' && r.detail === 'HTTP 403') return { error: r.error, message: SITE_REFUSED };
  if (r.kind === 'failure') return { error: r.error, message: IMPORT_ERROR_MESSAGES[r.error] || IMPORT_ERROR_MESSAGES.UNKNOWN };
  let html = '';
  try { html = seen.bytes ? new TextDecoder().decode(seen.bytes) : ''; } catch { html = ''; }
  return { recipe: draftFromParsed(r.parsed, html) };
}
