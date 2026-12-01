// Todd (2026-12-01): "make pills on the webpage for groups". Whose recipes you are looking at, as pills: Me (your own
// box), the family's box, and each group's shared recipes. Shown only to someone in a family or a group. Each pill is
// a plain link, so pointing one at a new page later (the standalone family box) is a one-line change here.
import { h } from '../dom.js';
import { state, friendGroupList } from '../store.js';

/** [current]: 'me', 'family', 'friends:<fid>' or a group id. Null when the person is in no family and no group. */
export function boxPills(current) {
  const family = state.familyId && state.family ? (state.family.name || 'Family') : null;
  const groups = [...(state.groups?.values() || [])].sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  const friends = friendGroupList(); // Friend Groups (2026-12-01): each one's shared recipe box
  if (!family && !groups.length && !friends.length) return null;
  const pill = (key, href, label) => h(`a.chip${current === key ? '.on' : ''}`,
    { href, 'aria-current': current === key ? 'page' : null }, label);
  return h('nav.chips.box-pills', { 'aria-label': 'Whose recipes' },
    pill('me', '#/box', 'Me'),
    family ? pill('family', '#/familybox', family) : null,
    friends.map((g) => pill(`friends:${g.id}`, `#/friends/${encodeURIComponent(g.id)}`, g.name || 'Friends')),
    groups.map((g) => pill(g.id, `#/groups/${encodeURIComponent(g.id)}`, g.name || 'Group')));
}
