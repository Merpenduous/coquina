// Todd (2026-12-01): "make pills on the webpage for groups". Whose recipes you are looking at, as pills: Me (your own
// box), the family's box, and each group's shared recipes. Shown only to someone in a family or a group. Each pill is
// a plain link, so pointing one at a new page later (the standalone family box) is a one-line change here.
import { h } from '../dom.js';
import { state, friendGroupList, hiddenFeatures } from '../store.js';

// Todd (2026-12-01): the site opens on the family's box when the person is in a family; someone in no family starts
// on Me. Clicking the Me or family pill is remembered for this tab (sessionStorage), so the Recipes link and a reload
// keep the choice during the visit; a new visit starts on the family again. Links that name #/box (a My-box
// recipe's "Recipe box" link) still go to Me.
const PICK = 'coquina.boxPick';
function rememberPick(key) {
  try { sessionStorage.setItem(PICK, key); } catch { /* storage off: default each time */ }
}

/** Where "Recipes" goes: the family box when the person has one and has not picked Me this visit, else My box.
 *  Experience hiding Groups (family, friends, Cooking Class) means My box. */
export function boxHome() {
  if (hiddenFeatures().has('groups')) return '#/box';
  let pick = null;
  try { pick = sessionStorage.getItem(PICK); } catch { /* storage off */ }
  return pick !== 'me' && state.familyId && state.family ? '#/familybox' : '#/box';
}

/** [current]: 'me', 'family', 'friends:<fid>' or a group id. Null when the person is in no family and no group, or
 *  Experience hides Groups. */
export function boxPills(current) {
  if (hiddenFeatures().has('groups')) return null;
  const family = state.familyId && state.family ? (state.family.name || 'Family') : null;
  const groups = [...(state.groups?.values() || [])].sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  const friends = friendGroupList(); // Friend Groups (2026-12-01): each one's shared recipe box
  if (!family && !groups.length && !friends.length) return null;
  const pill = (key, href, label) => h(`a.chip${current === key ? '.on' : ''}`,
    { href, 'aria-current': current === key ? 'page' : null,
      onclick: key === 'me' || key === 'family' ? () => rememberPick(key) : null }, label);
  return h('nav.chips.box-pills', { 'aria-label': 'Whose recipes' },
    pill('me', '#/box', 'Me'),
    family ? pill('family', '#/familybox', family) : null,
    friends.map((g) => pill(`friends:${g.id}`, `#/friends/${encodeURIComponent(g.id)}`, g.name || 'Friends')),
    groups.map((g) => pill(g.id, `#/grouprecipes/${encodeURIComponent(g.id)}`, g.name || 'Group')));
}
