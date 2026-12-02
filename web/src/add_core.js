// Add a recipe's app logic on the website (parity audit P45, P46, P47), from the app's own core (coquina-app
// packages/core at coquina-core.ref), loaded as a chunk when the Add page needs it:
//   - the duplicate warning before saving (core DuplicateChecker.find, as the app's Check screen: the same page saved
//     before, the same title, or a similar title with mostly the same ingredients);
//   - Snap a recipe: "Snap a cookbook page" and "Scan a handwritten card" (core SnapText: the `scan` payload and reading
//     its answer), asked through the website's advanced features (ai_core.js makeWebAi -> AiGate -> aiRequest), so the
//     consent, the ledger (2 uses a scan), the daily limits and the family switches are the app's.
import { DuplicateChecker } from '@coquina/core-src/tidy/duplicates';
import { SnapText, SnapModes } from '@coquina/core-src/snap/snap';
import { recipeFromJson } from '@coquina/core-src/model/models';
import { draftToRecipe } from '@coquina/core-src/add/recipeEditor';

// DuplicateChecker and draftToRecipe for the tests (test/add_ai.test.js: the website's check against the app's own).
export { SnapText, SnapModes, DuplicateChecker, draftToRecipe };

// ------------------------------------------------------------------------------------------------ duplicates

const asCore = new WeakMap();

/** A synced recipe doc (or new recipe fields) as the core's Recipe; a doc the core can't read is compared by its id,
 *  title and link only. */
export function coreRecipeOf(doc, id = doc?.id) {
  if (doc && typeof doc === 'object' && asCore.has(doc)) return asCore.get(doc);
  const { _ts, _m, isDeleted, tidy, ...rest } = doc || {}; // eslint-disable-line no-unused-vars
  let r;
  try {
    r = recipeFromJson({ ...rest, id: String(id ?? '') });
  } catch {
    r = recipeFromJson({ id: String(id ?? ''), title: String(rest.title || ''), sourceUrl: typeof rest.sourceUrl === 'string' ? rest.sourceUrl : null });
  }
  if (doc && typeof doc === 'object') asCore.set(doc, r);
  return r;
}

/**
 * The app's check before saving a new recipe: [fields] (the new recipe, as saved) against [docs] (My box, deleted ones
 * left out). Answers { id, title, reason } of the recipe it matches, or null.
 */
export function duplicateOf(fields, docs) {
  const live = [...docs].filter((d) => d && d.isDeleted !== true && d.isDeleted !== 'true');
  const m = DuplicateChecker.find(coreRecipeOf({ ...fields }, ''), live.map((d) => coreRecipeOf(d)));
  return m === null ? null : { id: m.existing.id, title: m.existing.title, reason: m.reason };
}

/** The app's words (EditRecipeScreen Check): "You already saved this page as “X”. Save it anyway?" / "This looks like…". */
export const duplicateLine = (dup) =>
  `${dup.reason === 'SAME_SOURCE_URL' ? 'You already saved this page as ' : 'This looks like '}“${dup.title}”. Save it anyway?`;

// ------------------------------------------------------------------------------------------------ Snap a recipe

/** The app's SnapScreen words for what can go wrong (the panel, views/add_snap.js, holds the rest). */
export const SnapWords = {
  cantOpen: "Couldn't open those photos. Try taking them again.",
  unclear: "Couldn't make a recipe from that. Try a clearer photo.",
  noRecipe: 'No recipe found in the photo. Try a closer, brighter photo.',
};

export const MAX_SNAP_PHOTOS = 3;
/** The app shrinks each photo to Claude's native size before sending (1568 px on the long side, JPEG 80). */
export const SNAP_SIDE = 1568;
export const SNAP_QUALITY = 0.8;

/** The Add form's fields from a scan answer (the app: draftToRecipe(draft, {sourceName, tags}) + notes and courses). */
export function snapDraft(result) {
  const d = result.draft;
  return {
    title: d.title, description: d.description, servings: d.servings, yieldText: d.yieldText,
    prepMinutes: d.prepMinutes, cookMinutes: d.cookMinutes, totalMinutes: d.totalMinutes,
    ingredients: [...d.ingredients], steps: d.steps.map((text) => ({ text, section: null })),
    notes: result.notes, tags: [...result.tags], courses: [...result.courses], sourceName: result.sourceName,
    unsure: result.unsure,
  };
}

/**
 * One Snap read, as the app's SnapScreen.read with advanced features on: [images] (base64 JPEGs, at most 3) sent with
 * [mode] in the `scan` payload (kind SCAN, 2 uses) through [gate] (the app's AiGate: consent first, out of actions,
 * the server's limits). The website has no on-device reading, so the text the phone would add is empty.
 * Answers { kind: 'draft', src } (snapDraft) or { kind: 'message', text } with the app's words.
 */
export async function snapAsk(gate, mode, images) {
  let r;
  try {
    r = await gate.ask('SCAN', SnapText.payload(SnapModes.fromWire(mode), '', images.slice(0, MAX_SNAP_PHOTOS)));
  } catch {
    return { kind: 'message', text: SnapWords.unclear };
  }
  if (r.kind !== 'Ok') return { kind: 'message', text: r.message };
  let result;
  try {
    result = SnapText.fromAnswer(r.text);
  } catch {
    return { kind: 'message', text: SnapWords.unclear };
  }
  if (result.draft.ingredients.length === 0 && result.draft.steps.length === 0) return { kind: 'message', text: SnapWords.noRecipe };
  return { kind: 'draft', src: snapDraft(result) };
}
