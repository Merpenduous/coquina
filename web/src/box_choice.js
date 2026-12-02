// Which box a new recipe goes to (Todd, 2026-12-02: "when importing recipes, it should go to whatever you have
// currently selected"; "when you hit the + button from a group recipe box, recipes should get added there"). The
// Recipes screen (box_finder.js) notes the box it shows; Add a recipe starts on it and can change it before saving.
// Box keys are box_pills.js's: 'me', 'family', 'friends:<fid>' or a Cooking Class group's id.
import { state, friendGroupList, hiddenFeatures } from './store.js';
import { startingBox, targetsOf } from './box_targets.js';
import { canAddToClass } from './class_share.js';

export { targetsOf, resolveBox, boxHref, rememberedTarget } from './box_targets.js';

const KEY = 'coquina.shownBox';
// Todd (2026-12-02, "shared recipe open in the last box you used"): the box shown last in this browser, per account,
// with its name, so a recipe link shared in (or opened in a new tab) starts there, as the app's Settings last_box.
const LAST = 'coquina.lastBox';
let shown = null;

const lastKey = () => `${LAST}.${state.user?.uid || 'none'}`;

/** The Recipes screen now shows box [key]. Kept for the visit (this tab), so a reload of #/add still knows, and in this
 *  browser for the next visit, with the box's name (a group's, to name it before the groups have loaded). */
export function noteShownBox(key) {
  shown = key;
  try { sessionStorage.setItem(KEY, key); } catch { /* storage off: this page load still knows */ }
  const b = boxesNow();
  // A class the person doesn't teach isn't a target, but it is still the box shown: keep its name too.
  const label = key === 'me' || key === 'family' ? '' : (targetsOf(b).find((t) => t.key === key)?.label || b.classes.find((g) => g.id === key)?.name || '');
  try { localStorage.setItem(lastKey(), JSON.stringify({ key, label })); } catch { /* storage off: only this visit knows */ }
}

/** The box shown last in this browser on an earlier visit ({key, label}), or null. */
export function lastBox() {
  try {
    const v = JSON.parse(localStorage.getItem(lastKey()) || 'null');
    return v && typeof v.key === 'string' ? v : null;
  } catch {
    return null;
  }
}

/** Where a new recipe starts: {key, label} of the box the Recipes screen showed last in this tab, else in this browser
 *  (a link shared in, a new tab), else My box. */
export function startBox() {
  let session = shown;
  if (!session) { try { session = sessionStorage.getItem(KEY); } catch { session = null; } }
  return startingBox(session, lastBox());
}

/** The box the Recipes screen showed last ('me' when none yet). */
export function shownBox() {
  return startBox().key;
}

/** What the person can add to now: {signedIn, family: name|null, friends: [{id,name}], classes: [{id,name,canAdd?}],
 *  loaded}. Experience hiding Groups leaves only My box. */
export function boxesNow() {
  const off = hiddenFeatures().has('groups');
  return {
    family: !off && state.familyId && state.family ? (state.family.name || 'Family') : null,
    friends: off ? [] : friendGroupList().map((g) => ({ id: g.id, name: g.name || 'Friend group' })),
    // Only a class's teacher adds to it (Todd, 2026-12-02): anyone else's new recipe goes to My recipes, and says why.
    classes: off ? [] : [...(state.groups?.values() || [])].map((g) => ({ id: g.id, name: g.name || 'Group', canAdd: canAddToClass(g, state.user?.uid) })),
    loaded: !!(state.loaded.family && state.loaded.friendGroups && state.loaded.groups),
  };
}
