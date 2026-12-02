// Recipe box on startup (the app's Settings > Recipe box on startup, DefaultBoxRow.tsx): My box, the family box or one
// of your Cooking Classes. Per browser, as the app's is per phone. Values as the app's setting: '' = My box, 'family',
// or a Cooking Class group's id. Not chosen yet (null): the family box for someone in a family, else My box (Todd,
// 2026-12-01). A box picked with the pills during a visit wins until the tab closes, as the app's first pick does.
const KEY = 'coquina.startBox';

export function readStartBox() {
  try { return localStorage.getItem(KEY); } catch { return null; }
}

export function saveStartBox(value) {
  try { localStorage.setItem(KEY, String(value ?? '')); } catch { /* storage off: the default each time */ }
}

/** The choices, in the app's order: My box, Family box (while in a family), then each Cooking Class. */
export function startBoxOptions({ family, classes }) {
  return [
    { value: '', label: 'My box' },
    ...(family ? [{ value: 'family', label: 'Family box' }] : []),
    ...classes.map((g) => ({ value: g.id, label: g.name || 'Group' })),
  ];
}

/** The option shown as chosen: the stored one while it still exists, else what Recipes opens on. */
export function startBoxShown(stored, b) {
  const opts = startBoxOptions(b);
  if (stored !== null && opts.some((o) => o.value === stored)) return stored;
  return stored === null && b.family ? 'family' : '';
}

/**
 * Pure: where Recipes opens. [pick]: the pill picked this visit ('me', 'family', 'friends:<fid>' or a group id), else
 * [stored] (the setting). A box the person is no longer in opens My box, as in the app; a group not loaded yet is
 * trusted (its page says Loading until it arrives).
 */
export function startHref({ pick = null, stored = null, family = false, friends = [], classes = [], loaded = true }) {
  const key = pick ?? stored;
  if (key === null) return family ? '#/familybox' : '#/box';
  if (key === '' || key === 'me') return '#/box';
  if (key === 'family') return family ? '#/familybox' : '#/box';
  if (key.startsWith('friends:')) {
    const id = key.slice('friends:'.length);
    return friends.some((g) => g.id === id) || !loaded ? `#/friends/${encodeURIComponent(id)}` : '#/box';
  }
  return classes.some((g) => g.id === key) || !loaded ? `#/grouprecipes/${encodeURIComponent(key)}` : '#/box';
}
