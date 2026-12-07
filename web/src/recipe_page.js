// The recipe page's own rules that need no Firebase and no app core (unit-tested in test/recipe_page.test.js), each the
// twin of the app's (coquina-app apps/mobile RecipeScreen.tsx, RecipeTags.tsx, CopyTo.tsx; packages/core GroupDocs).

import { isOptional, OPTIONAL_HEADING } from './optional_ingredients.js';

/** The app's shareTextOf (RecipeScreen.tsx): the title and the link when the recipe came from a web page, else the
 *  title, the description, the ingredients ("- " + each line as written) and the numbered steps. */
export function shareTextOf(r) {
  const title = String(r?.title || '');
  const src = typeof r?.sourceUrl === 'string' ? r.sourceUrl.trim() : '';
  if (/^https?:\/\//i.test(src)) return `${title}\n${src}`;
  const out = [title];
  const desc = typeof r?.description === 'string' ? r.description : '';
  if (desc.trim() !== '') out.push('', desc);
  const ings = Array.isArray(r?.ingredients) ? r.ingredients : [];
  const line = (i) => `- ${typeof i === 'string' ? i : (i?.raw ?? i?.name ?? '')}`;
  if (ings.length > 0) out.push('', 'Ingredients', ...ings.filter((i) => !isOptional(i)).map(line));
  // Todd (2026-12-07): optional ingredients under their own heading, as the app's shareTextOf.
  if (ings.some(isOptional)) out.push('', OPTIONAL_HEADING, ...ings.filter(isOptional).map(line));
  const steps = Array.isArray(r?.steps) ? r.steps : [];
  if (steps.length > 0) out.push('', 'Steps', ...steps.map((s, k) => `${k + 1}. ${typeof s === 'string' ? s : (s?.text ?? '')}`));
  return out.join('\n');
}

// ------------------------------------------------------------------------------------------------ tags
// The app's editor and Add tags sheet: no two tags that differ only in case.

export const hasTag = (tags, x) => (tags || []).some((y) => String(y).toLowerCase() === String(x).toLowerCase());

/** [tags] with [raw] added (trimmed), unless it is blank or already there in any case. */
export function withTag(tags, raw) {
  const n = String(raw ?? '').trim();
  const list = Array.isArray(tags) ? tags : [];
  return n !== '' && !hasTag(list, n) ? [...list, n] : list;
}

/** Every tag in the box, first spelling of each (case ignored), A-Z: RecipeTags' "Your other tags" source. */
export function boxTagsOf(recipes) {
  const seen = new Map();
  for (const r of recipes || []) for (const x of Array.isArray(r?.tags) ? r.tags : []) {
    if (typeof x !== 'string') continue;
    const k = x.toLowerCase();
    if (!seen.has(k)) seen.set(k, x);
  }
  return [...seen.values()].sort((a, b) => a.localeCompare(b));
}

// ------------------------------------------------------------------------------------------------ simplified steps

/** Steps to show: the simplified ones when they are asked for and there are some, else the recipe's own. */
export function shownSteps(r, simplified) {
  return simplified && hasSimplified(r) ? r.simplifiedSteps : (Array.isArray(r?.steps) ? r.steps : []);
}

/** The recipe page offers Show simplified / Show original (RecipeScreen: whenever simplifiedSteps is set). An empty
 *  list is treated as none here, so the switch never shows a recipe with no steps at all. */
export const hasSimplified = (r) => Array.isArray(r?.simplifiedSteps) && r.simplifiedSteps.length > 0;

// ------------------------------------------------------------------------------------------------ I made this

/** What the app says after "I made this" (RecipeScreen logCook). */
export function madeItMessage(drawn) {
  return drawn === 0 ? 'Logged. Enjoy!' : `Logged, and ${drawn} pantry ${drawn === 1 ? 'item was' : 'items were'} drawn down.`;
}

/**
 * The fields to save for one pantry item the draw changed (core PantryDraw's PantryUse {before, after}, as the app's
 * PantryRepository.write sends them through FieldMerge.diff): the amount (level and fraction, one stamp with
 * `containers` whenever it has or had several), a counted item's count, one more use since restock, and the time.
 */
export function drawFields(before, after) {
  const f = { level: after.level, fraction: after.fraction, usesSinceRestock: after.usesSinceRestock, updatedAt: after.updatedAt };
  if ((after.containers && after.containers.length) || (before.containers && before.containers.length)) {
    f.containers = after.containers ? [...after.containers] : null;
  }
  if (after.count !== null && after.count !== undefined && after.count !== before.count) f.count = after.count;
  return f;
}

// ------------------------------------------------------------------------------------------------ Copy to a group

/**
 * Your own recipe shared to a Cooking Class (the app's GroupsRepository.shareRecipe with GroupDocs.forGroup and
 * shareFields): every field of the recipe under the SAME id (sharing again updates the group's copy), with nobody's
 * marks (favorite, stars, notes, times made), no backed-up photo (members can't read the owner's folder; a web photo
 * stays), and who shared it, when.
 */
export function groupShareFields(r, { ownerUid, ownerName, now }) {
  const out = {};
  for (const [k, v] of Object.entries(r || {})) {
    if (k === 'id' || k === 'photoRef' || k.startsWith('_') || v === undefined) continue;
    out[k] = v;
  }
  const photo = typeof r?.photo === 'string' && /^https?:\/\//.test(r.photo) ? r.photo : null;
  return {
    ...out, favorite: false, rating: null, notes: '', cookedCount: 0, boxId: 'my-box', photo,
    ownerUid, ownerName: ownerName || '', sharedAt: now, isDeleted: false,
  };
}

// ------------------------------------------------------------------------------------------------ Source line

/** The app's sourceLinkOf: the page the recipe came from (http(s) only), else the site when the source's name is just
 *  a web address ("example.com"), else null (the name shows as plain text). */
export function sourceLinkOf(r) {
  const url = typeof r?.sourceUrl === 'string' ? r.sourceUrl.trim() : '';
  if (/^https?:\/\/\S+$/i.test(url)) return url;
  const name = typeof r?.sourceName === 'string' ? r.sourceName.trim() : '';
  if (!/^(https?:\/\/)?([a-z0-9-]+\.)+[a-z]{2,}(\/\S*)?$/i.test(name)) return null;
  return /^https?:\/\//i.test(name) ? name : `https://${name}`;
}

// ------------------------------------------------------------------------------------------------ Metric units
// The app's Settings > Metric units is a setting of that phone; on the website it is a setting of this browser.
const UNITS_KEY = 'coquina.units';
let unitsHere = 'US'; // when this browser keeps nothing (blocked storage): this visit's choice

export function unitSystem(storage = globalThis.localStorage) {
  try {
    const v = storage?.getItem(UNITS_KEY);
    if (v) return v === 'METRIC' ? 'METRIC' : 'US';
  } catch {
    // blocked storage
  }
  return unitsHere;
}

export function setUnitSystem(system, storage = globalThis.localStorage) {
  unitsHere = system === 'METRIC' ? 'METRIC' : 'US';
  try {
    storage?.setItem(UNITS_KEY, unitsHere);
  } catch {
    // a private window: this visit only
  }
}
