// Pure rules for where a new recipe goes (box_choice.js reads the live state). Box keys are box_pills.js's: 'me',
// 'family', 'friends:<fid>' or a Cooking Class group's id. Twin of coquina-app core library/importDestination.ts.

/** Pure: the boxes to pick from, My box first. Each {key, kind, id?, label}. */
export function targetsOf(b) {
  return [
    { key: 'me', kind: 'me', label: 'My recipes' },
    ...(b.family ? [{ key: 'family', kind: 'family', label: 'Family' }] : []),
    ...b.friends.map((g) => ({ key: `friends:${g.id}`, kind: 'friends', id: g.id, label: g.name })),
    ...b.classes.filter((g) => g.canAdd !== false).map((g) => ({ key: g.id, kind: 'class', id: g.id, label: g.name })),
  ];
}

/** Pure: where a recipe asked to go to [wanted] lands: {target, fallback} (fallback = why My box instead, or null).
 *  While the family and groups are still loading, a box not known yet is kept (null target) rather than refused. */
export function resolveBox(wanted, b) {
  const all = targetsOf(b);
  const hit = all.find((t) => t.key === (wanted || 'me'));
  if (hit) return { target: hit, fallback: null };
  if (!b.loaded) return { target: null, fallback: null };
  const cls = b.classes.find((g) => g.id === wanted);
  const why = wanted === 'family' ? "You're not in a family right now."
    : cls ? `Only the teacher adds recipes to ${cls.name}.` : "You're not in that group any more.";
  return { target: all[0], fallback: `${why} It goes in My recipes instead.` };
}

/** The box's page, to go to after adding. */
export function boxHref(t) {
  if (!t || t.kind === 'me') return '#/box';
  if (t.kind === 'family') return '#/familybox';
  if (t.kind === 'friends') return `#/friends/${encodeURIComponent(t.id)}`;
  return `#/grouprecipes/${encodeURIComponent(t.id)}`;
}
