// Todd's change (app/web 1.0.43): "Make a toggle to go between family and me, basically moving in and out of a
// profile" ... "Toggle there too". Me | <family> above the grocery list. Since 2026-12-02 (Todd: "recipes, plan, and
// pantry should all behave identically (just different locations) when toggling between me and groups") it is the
// place switcher's Me | Family (places.js), as on the phone, where the List shows the plan's place: Me shows your own
// list while you stay in the family; picking another family makes it the account's current one (switchFamily, as the
// phones do).
import { h, toast } from '../dom.js';
import { state, switchFamily, changed, inFamilySpace } from '../store.js';
import { familyEnabled } from '../firebase.js';
import { pickPlace } from '../places.js';
import { toggleFamilyId } from '../store.js';

let busy = false;

/** The toggle, or null when the person is in no family (or family is off for this site). */
export function familyToggle() {
  if (!familyEnabled || !state.user || state.familyIds.length === 0) return null;
  const fid = toggleFamilyId();
  if (!fid) return null;
  const onMe = !inFamilySpace();
  const name = state.familyNames.get(fid) || (state.familyId === fid ? state.family?.name : '') || 'Family';
  const go = (target) => {
    if (busy) return;
    if (!target) { if (!onMe) pickPlace('me'); return; }
    if (target === state.familyId) { pickPlace('family'); return; }
    busy = true;
    changed();
    switchFamily(target)
      .then(() => pickPlace('family'))
      .catch(() => toast("Couldn't switch. Check your connection and try again."))
      .finally(() => { busy = false; changed(); });
  };
  // Todd (2026-12-01): pills, like the course and whose-recipes pills.
  const seg = h('div.chips.family-toggle', { role: 'group', 'aria-label': 'Whose plan and list' },
    h(`button.chip${onMe ? '.on' : ''}`, { 'aria-pressed': String(onMe), disabled: busy ? true : null, onclick: () => go(null) }, 'Me'),
    h(`button.chip${onMe ? '' : '.on'}`, { 'aria-pressed': String(!onMe), disabled: busy ? true : null, onclick: () => go(fid) }, name));
  if (state.familyIds.length < 2) return seg;
  // In several families: pick which one the Family side means.
  const pick = h('select.family-pick', {
    'aria-label': 'Which family',
    disabled: busy ? true : null,
    onchange: (e) => go(e.target.value),
  }, state.familyIds.map((id) => h('option', { value: id, selected: id === fid ? true : null },
    state.familyNames.get(id) || 'Family')));
  return h('div.family-toggle-row', seg, pick);
}
