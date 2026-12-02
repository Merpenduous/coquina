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

/** Pure: the box [key] as remembered from the last visit ([label]: its name then), before the family and groups have
 *  loaded: the family by its word, a group by that name ("your group" without one). Null for My box or no box. Twin of
 *  the app's core ImportDestinations.remembered. */
export function rememberedTarget(key, label = null) {
  const name = typeof label === 'string' && label.trim() ? label.trim() : 'your group';
  if (!key || key === 'me') return null;
  if (key === 'family') return { key, kind: 'family', label: 'Family' };
  if (key.startsWith('friends:')) return key.length > 'friends:'.length ? { key, kind: 'friends', id: key.slice('friends:'.length), label: name } : null;
  return { key, kind: 'class', id: key, label: name };
}

/** Pure: where a recipe asked to go to [wanted] lands: {target, fallback} (fallback = why My box instead, or null).
 *  While the family and groups are still loading, a box not known yet is kept as remembered ([label]: its name as last
 *  shown) with waiting: true, rather than refused (Todd 2026-12-02: a share opens in the last box you used). */
export function resolveBox(wanted, b, label = null) {
  const all = targetsOf(b);
  const hit = all.find((t) => t.key === (wanted || 'me'));
  if (hit) return { target: hit, fallback: null };
  if (!b.loaded) {
    const t = rememberedTarget(wanted, label);
    return t ? { target: t, fallback: null, waiting: true } : { target: all[0], fallback: null };
  }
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

/** Pure: the box a new recipe starts on: the one this tab's Recipes screen showed ([session]), else the one shown last
 *  in this browser ([stored]: {key, label} from an earlier visit, so a link shared in opens there), else My box. */
export function startingBox(session, stored) {
  if (typeof session === 'string' && session) return { key: session, label: null };
  if (stored && typeof stored.key === 'string' && stored.key) return { key: stored.key, label: typeof stored.label === 'string' ? stored.label : null };
  return { key: 'me', label: null };
}
