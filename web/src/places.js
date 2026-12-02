// One place switcher for Recipes, Plan and Pantry (Todd, 2026-12-02: "recipes, plan, and pantry should all behave
// identically (just different locations) when toggling between me and groups"; the app's core library/places.ts and
// ui/PlaceSwitcher.tsx). The place picked is ONE choice for the three pages: 'me', 'family', 'friends:<fid>' or a
// Cooking Class group's id, as box_pills.js keys them. It is kept for the visit (this tab) and, as the box shown last,
// in this browser (box_choice.js lastBox), so the next visit opens where you left off unless Account > Recipe box on
// startup names one (start_box.js). Each page lists only the places that have that thing: every place has recipes;
// only the family has a shared plan and pantry. A page without the choice shows Me, says so quietly, and leaves the
// choice alone.
import { state, friendGroupList, hiddenFeatures, setPlanSideSource, refreshSpace, inFamilyShare, changed } from './store.js';
import { readStartBox, startKey } from './start_box.js';
import { lastBox } from './box_choice.js';
import { placeList } from './place_list.js';

export { placeList, placeShown } from './place_list.js';

const PICK = 'coquina.boxPick';

/** Kept for this visit (this tab): the place picked here or on Recipes. */
export function rememberPick(key) {
  try { sessionStorage.setItem(PICK, key); } catch { /* storage off: the start place each time */ }
}

function pickedThisVisit() {
  try { return sessionStorage.getItem(PICK); } catch { return null; }
}

/** What the person is in now (Experience hiding Groups: only Me). */
export function placeSources() {
  const off = hiddenFeatures().has('groups');
  return {
    family: !off && !!(state.familyId && state.family),
    familyName: state.family?.name || 'Family',
    familyShares: !off && inFamilyShare(),
    // In a family that isn't current any more ("Your own plan and list"): Family is still offered, and picking it
    // makes that family current again.
    familyAway: !off && !state.familyId && (state.familyIds || []).length > 0,
    friends: off ? [] : friendGroupList().map((g) => ({ id: g.id, name: g.name || 'Friend group' })),
    classes: off ? [] : [...(state.groups?.values() || [])].map((g) => ({ id: g.id, name: g.name || 'Group' }))
      .sort((a, b) => a.name.localeCompare(b.name)),
    loaded: !!(state.loaded.family && state.loaded.friendGroups && state.loaded.groups),
  };
}

/** The place picked: this visit's, else Recipe box on startup, else where you left off (start_box.js startKey). */
export function currentPlace(s = placeSources()) {
  if (hiddenFeatures().has('groups')) return 'me';
  return startKey({
    pick: pickedThisVisit(), stored: readStartBox(), last: lastBox()?.key ?? null,
    family: s.family || s.familyAway, friends: s.friends, classes: s.classes, loaded: s.loaded,
  });
}

/** Picks [key] for Recipes, Plan and Pantry: kept for the visit and as the place shown last in this browser. */
export function pickPlace(key) {
  rememberPick(key);
  try {
    const raw = JSON.parse(localStorage.getItem(lastKey()) || 'null');
    if (!raw || raw.key !== key) localStorage.setItem(lastKey(), JSON.stringify({ key, label: labelOf(key) }));
  } catch { /* storage off: this visit knows */ }
  refreshSpace();
  changed();
}

const lastKey = () => `coquina.lastBox.${state.user?.uid || 'none'}`;
function labelOf(key) {
  if (key === 'me' || key === 'family') return '';
  const s = placeSources();
  return placeList('recipes', s).find((p) => p.key === key)?.label || '';
}

// The plan and grocery list follow the place: the family's for Family, your own for anything else (store.js).
setPlanSideSource(() => (currentPlace() === 'family' ? 'family' : 'me'));
