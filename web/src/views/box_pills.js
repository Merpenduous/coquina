// Todd (2026-12-01): "make pills on the webpage for groups". Whose recipes you are looking at, as pills: Me (your own
// box), the family's box, and each group's shared recipes. Shown only to someone in a family or a group. Each pill is
// a plain link, so pointing one at a new page later (the standalone family box) is a one-line change here.
// Todd (2026-12-02): "recipes, plan, and pantry should all behave identically (just different locations) when toggling
// between me and groups". The same pills sit at the top of Plan and Pantry (placePills), listing only the places that
// have that thing (only the family shares a plan and a pantry), and the place picked is one choice for the three pages
// (places.js). A page without the choice shows Me and says so (placeNote).
import { h, toast } from '../dom.js';
import { hiddenFeatures, switchFamily, toggleFamilyId } from '../store.js';
import { placeHref } from '../start_box.js';
import { currentPlace, pickPlace, placeList, placeShown, placeSources, rememberPick } from '../places.js';

/** Where "Recipes" goes: the place picked this visit, else Recipe box on startup, else where you left off. Experience
 *  hiding Groups (family, friends, Cooking Class) means My box. */
export function boxHome() {
  if (hiddenFeatures().has('groups')) return '#/box';
  return placeHref(currentPlace());
}

/** [current]: 'me', 'family', 'friends:<fid>' or a group id. Null when the person is in no family and no group, or
 *  Experience hides Groups. */
export function boxPills(current) {
  return placePills('recipes', current);
}

const ARIA = { recipes: 'Whose recipes', plan: 'Whose plan', pantry: 'Whose pantry', list: 'Whose list' };

/** A family that isn't current any more: picking Family makes it current again (as the Family page does). */
function bringBackFamily(p, s) {
  if (p.key !== 'family' || s.family || !s.familyAway) return;
  switchFamily(toggleFamilyId()).catch(() => toast("Couldn't switch. Check your connection and try again."));
}

/**
 * The one place switcher (Recipes, Plan, Pantry): Me, Family, then the groups, as pills. On Recipes each pill is a link
 * to that box's page; on Plan and Pantry a pill picks the place for all three. [current]: the place on screen (Recipes:
 * the box of the page); else the place picked. Null when the page lists only Me.
 */
export function placePills(tab, current = null) {
  if (hiddenFeatures().has('groups')) return null;
  const s = placeSources();
  const list = placeList(tab, s);
  if (list.length < 2) return null;
  const shown = placeShown(tab, current ?? currentPlace(s), s).place.key;
  const pill = (p) => {
    const on = p.key === shown;
    if (tab === 'recipes') {
      return h(`a.chip${on ? '.on' : ''}`, {
        href: placeHref(p.key), 'aria-current': on ? 'page' : null,
        onclick: () => { rememberPick(p.key); bringBackFamily(p, s); },
      }, p.label);
    }
    return h(`button.chip${on ? '.on' : ''}`, {
      type: 'button', 'aria-pressed': on ? 'true' : 'false',
      onclick: () => { if (on) return; bringBackFamily(p, s); pickPlace(p.key); },
    }, p.label);
  };
  return h('nav.chips.box-pills.place-pills', { 'aria-label': ARIA[tab] }, list.map(pill));
}

/** The quiet line under the pills when the page shows Me for a place it doesn't have; null otherwise. */
export function placeNote(tab) {
  if (hiddenFeatures().has('groups')) return null;
  const s = placeSources();
  const { note } = placeShown(tab, currentPlace(s), s);
  return note ? h('p.muted.small.place-note', { role: 'status' }, note) : null;
}
