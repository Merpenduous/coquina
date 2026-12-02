// Recipe box on startup (the app's Settings > Recipe box on startup, DefaultBoxRow.tsx): Last used, My box, the family
// box or one of your Cooking Classes. Per browser, as the app's is per phone. Values as the app's setting: '' = My box,
// 'family', or a Cooking Class group's id; 'last' or not chosen (null) = where you left off (2026-12-02: Recipes, Plan
// and Pantry open on the same place), else the family box for someone in a family, else My box. A place picked during a
// visit wins until the tab closes, as the app's picks do.
const KEY = 'coquina.startBox';

export function readStartBox() {
  try { return localStorage.getItem(KEY); } catch { return null; }
}

export function saveStartBox(value) {
  try { localStorage.setItem(KEY, String(value ?? '')); } catch { /* storage off: the default each time */ }
}

/** "Last used" (Todd 2026-12-02, the app's StartPlaces.LAST): Recipes, Plan and Pantry open where the person left off.
 *  The default when nothing was chosen. */
export const LAST_USED = 'last';

/** The choices, in the app's order: Last used, My box, Family box (while in a family), then each Cooking Class. */
export function startBoxOptions({ family, classes }) {
  return [
    { value: LAST_USED, label: 'Last used' },
    { value: '', label: 'My box' },
    ...(family ? [{ value: 'family', label: 'Family box' }] : []),
    ...classes.map((g) => ({ value: g.id, label: g.name || 'Group' })),
  ];
}

/** The option shown as chosen: the stored one while it still exists, else Last used. */
export function startBoxShown(stored, b) {
  const opts = startBoxOptions(b);
  if (stored !== null && stored !== LAST_USED && opts.some((o) => o.value === stored)) return stored;
  return LAST_USED;
}

/**
 * Pure: the place Recipes, Plan and Pantry open on ('me', 'family', 'friends:<fid>' or a group id). [pick]: the place
 * picked this visit, else [stored] (the setting); not chosen (or Last used): [last], the place shown last in this
 * browser, else the family box for someone in a family (Todd, 2026-12-01), else My box. A box the person is no longer
 * in opens My box, as in the app; a group not loaded yet is trusted (its page says Loading until it arrives).
 */
export function startKey({ pick = null, stored = null, last = null, family = false, friends = [], classes = [], loaded = true }) {
  const key = pick ?? (stored === null || stored === LAST_USED ? last : stored);
  if (key === null) return family ? 'family' : 'me';
  if (key === '' || key === 'me') return 'me';
  if (key === 'family') return family ? 'family' : 'me';
  if (key.startsWith('friends:')) {
    const id = key.slice('friends:'.length);
    return friends.some((g) => g.id === id) || !loaded ? key : 'me';
  }
  return classes.some((g) => g.id === key) || !loaded ? key : 'me';
}

/** The page of a place key. */
export function placeHref(key) {
  if (key === 'me') return '#/box';
  if (key === 'family') return '#/familybox';
  if (key.startsWith('friends:')) return `#/friends/${encodeURIComponent(key.slice('friends:'.length))}`;
  return `#/grouprecipes/${encodeURIComponent(key)}`;
}

/** Pure: where Recipes opens (startKey's page). */
export function startHref(o) {
  return placeHref(startKey(o));
}
