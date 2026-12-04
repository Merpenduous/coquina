// The ideas board's choices, with no DOM or Firebase (test/ideas.test.js bundles it with the app's core): which ideas
// show and in what order, the filter line, and Todd's Manage list. The same rules as the app's IdeasScreen.tsx
// (coquina-app apps/mobile/src/ui/screens/IdeasScreen.tsx), over its core (packages/core/src/ideas/ideas.ts).
import { IDEA_STATUS_LABELS, IDEA_STATUSES, IdeaLimits, Ideas } from '@coquina/core-src/ideas/ideas';

/** The name a new idea from [user] (the Firebase user) is posted with: the app's IdeaLimits.firstName, the first word
 * of the account's name from its Google or Apple sign-in, or "A Coquina cook". Never anything from the email address. */
export const posterName = (user) => IdeaLimits.firstName(user?.displayName);

/**
 * The ideas on the board, in order. [list] = the watched ideas (null while loading), [waiting] = my own ideas waiting
 * for review (not on the board yet), [blocked] = a Set of uids I blocked. Unshipped ideas by default; Filters show only
 * mine and/or only shipped. Todd's Review ideas shows the ones waiting for (or refused by) review, newest first.
 */
export function shownIdeas({ list, waiting = [], admin, review, blocked, newest, mineOnly, shippedOnly, me }) {
  const all = list ?? [];
  const listed = new Set(all.map((i) => i.id));
  return IdeaLimits.sorted(
    [
      ...all.filter((i) => (admin || !blocked.has(i.uid)) && (!admin || !review || Ideas.awaitingReview(i) || Ideas.rejected(i))),
      ...(admin ? [] : waiting.filter((i) => !listed.has(i.id))),
    ],
    newest || review,
  ).filter((i) => (review || (i.status === 'shipped') === shippedOnly) && (!mineOnly || i.uid === me));
}

/** The line under Top / Newest while a filter is on (null when none is). */
export function filterSummary(mineOnly, shippedOnly) {
  if (!mineOnly && !shippedOnly) return null;
  return [mineOnly ? 'Mine' : null, shippedOnly ? 'Shipped' : 'Not shipped yet'].filter(Boolean).join(' · ');
}

/** How many ideas wait for Todd's review. */
export const toReview = (list) => (list ?? []).filter((i) => Ideas.awaitingReview(i)).length;

/** Under an idea that is hidden: why (Todd sees the reason; the author sees "Waiting for review"). */
export function hiddenWhy(i) {
  return i.moderation === 'pending' ? 'Hidden: waiting for review'
    : i.moderation === 'needs_human' ? 'Hidden: needs your review'
      : i.moderation === 'rejected' ? 'Hidden: rejected' : 'Hidden';
}

/**
 * Todd's Manage list for one idea (the app's long press), in the app's order: [label, [action, value]] where action is
 * 'moderate' (true = approve), 'status' or 'hidden'. Nothing more than the app offers: no delete, no bulk actions.
 */
export function manageOptions(i) {
  const out = [];
  if (Ideas.awaitingReview(i) || Ideas.rejected(i)) {
    out.push(['Approve: show it to everyone', ['moderate', true]]);
    if (!Ideas.rejected(i)) out.push(['Reject: keep it hidden', ['moderate', false]]);
  }
  for (const s of IDEA_STATUSES) out.push([`${s === i.status ? '● ' : '○ '}${IDEA_STATUS_LABELS[s]}`, ['status', s]]);
  out.push([i.hidden ? 'Show on the board' : 'Hide from the board', ['hidden', !i.hidden]]);
  return out;
}
