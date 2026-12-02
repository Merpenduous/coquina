// Pure half of places.js (the one place switcher for Recipes, Plan, Pantry and the List, Todd 2026-12-02), the app's core
// library/places.ts in website keys ('me', 'family', 'friends:<fid>', a Cooking Class group's id). No imports, so the
// tests read it directly.

const THING = { recipes: 'recipes', plan: 'plan', pantry: 'pantry', list: 'list' };

/** The places [tab] lists, in the Recipes order (Me, Family, the friend groups, the Cooking Classes). */
export function placeList(tab, s) {
  const me = { key: 'me', label: 'Me', kind: 'me' };
  const family = { key: 'family', label: s.familyName || 'Family', kind: 'family' };
  const away = s.familyAway && !s.family;
  if (tab !== 'recipes') return (s.family && s.familyShares) || away ? [me, family] : [me];
  return [
    me,
    ...(s.family || away ? [family] : []),
    ...s.friends.map((g) => ({ key: `friends:${g.id}`, label: g.name, kind: 'friends' })),
    ...s.classes.map((g) => ({ key: g.id, label: g.name, kind: 'class' })),
  ];
}

/** What [tab] shows for the choice [chosen], and the quiet note when that is Me instead (the app's words). */
export function placeShown(tab, chosen, s) {
  const list = placeList(tab, s);
  const hit = list.find((p) => p.key === chosen);
  if (hit) return { place: hit, note: null };
  const me = list[0];
  if (chosen === 'me') return { place: me, note: null };
  let name = null;
  if (chosen === 'family') name = s.family || s.familyAway ? 'Family' : null;
  else if (chosen.startsWith('friends:')) name = s.friends.find((g) => `friends:${g.id}` === chosen)?.name ?? null;
  else name = s.classes.find((g) => g.id === chosen)?.name ?? null;
  if (name === null) return { place: me, note: null };
  if (tab === 'recipes') return { place: me, note: `${name} isn't here any more. Showing your recipes.` };
  if (name === 'Family') return { place: me, note: `The family's ${THING[tab]} is shared once a pack turns family sharing on. Showing yours.` };
  return { place: me, note: `${name} has no shared ${THING[tab]}. Showing yours.` };
}
