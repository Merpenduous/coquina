// The members list on Family, a Friend Group and a Cooking Class, with a "Recipes added" column (Todd, 2026-12-02: "In
// the groups page, make a column for # recipes added and have everyone in the group align there"). One grid for the
// whole list (each row a subgrid), so every count sits in the same column, right-aligned in tabular figures, whatever
// the name, badges or buttons on that row; a long name truncates instead of pushing the number. On a narrow screen the
// buttons go under the name and the numbers keep their column. Twin of the app's apps/mobile/src/ui/memberTable.tsx.
import { h } from '../dom.js';

/** "12 recipes added", for a screen reader beside the bare number. */
export function recipesAddedLabel(n) {
  return `${n} recipe${n === 1 ? '' : 's'} added`;
}

/** The count shown for [id]: how many [counts] says, 0 for someone absent (they added none). */
export function memberCount(counts, id) {
  return (counts && counts.get(id)) || 0;
}

/** members: [{ id, name, badges: ['(you)', '· owner'], actions: [button…] }]. counts: uid -> recipes added, or null
 *  while not known (the column is left out rather than showing a wrong 0). */
export function memberTable(members, counts) {
  const withActions = members.some((m) => (m.actions || []).some(Boolean));
  return h(`ul.members.member-table${counts ? '.counted' : ''}${withActions ? '.with-actions' : ''}`,
    counts ? h('li.members-head', { 'aria-hidden': 'true' },
      h('span'), h('span'), h('span.member-count', 'Recipes added'), withActions ? h('span.member-actions') : null) : null,
    members.map((m) => {
      const n = memberCount(counts, m.id);
      return h('li',
        h('span.avatar', (m.name || '?')[0].toUpperCase()),
        h('span.member-name',
          h('span.member-name-text', m.name || 'Member'),
          (m.badges || []).filter(Boolean).map((b) => h('span.muted.member-badge', b))),
        counts ? h('span.member-count', { 'aria-label': recipesAddedLabel(n) }, String(n)) : null,
        withActions ? h('span.member-actions', (m.actions || []).filter(Boolean)) : null);
    }));
}
