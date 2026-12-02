// Which box a new recipe goes to (Todd, 2026-12-02: "when importing recipes, it should go to whatever you have
// currently selected"; "when you hit the + button from a group recipe box, recipes should get added there"). The
// Recipes screen (box_finder.js) notes the box it shows; Add a recipe starts on it and can change it before saving.
// Box keys are box_pills.js's: 'me', 'family', 'friends:<fid>' or a Cooking Class group's id.
import { state, friendGroupList, hiddenFeatures } from './store.js';

export { targetsOf, resolveBox, boxHref } from './box_targets.js';

const KEY = 'coquina.shownBox';
let shown = null;

/** The Recipes screen now shows box [key]. Kept for the visit (this tab), so a reload of #/add still knows. */
export function noteShownBox(key) {
  shown = key;
  try { sessionStorage.setItem(KEY, key); } catch { /* storage off: this page load still knows */ }
}

/** The box the Recipes screen showed last ('me' when none yet). */
export function shownBox() {
  if (shown) return shown;
  try { return sessionStorage.getItem(KEY) || 'me'; } catch { return 'me'; }
}

/** What the person can add to now: {signedIn, family: name|null, friends: [{id,name}], classes: [{id,name,canAdd?}],
 *  loaded}. Experience hiding Groups leaves only My box. */
export function boxesNow() {
  const off = hiddenFeatures().has('groups');
  return {
    family: !off && state.familyId && state.family ? (state.family.name || 'Family') : null,
    friends: off ? [] : friendGroupList().map((g) => ({ id: g.id, name: g.name || 'Friend group' })),
    classes: off ? [] : [...(state.groups?.values() || [])].map((g) => ({ id: g.id, name: g.name || 'Group' })),
    loaded: !!(state.loaded.family && state.loaded.friendGroups && state.loaded.groups),
  };
}
