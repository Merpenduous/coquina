// Designate owner (Todd, 2026-12-02: "make a 'designate owner' button on the current owner, and it would make another
// person the owner/manager of the group"). The button sits on the owner's own row of a members list and only the
// current owner sees it: a Family, a Friend Group or a Cooking Class. It opens a picker of the other members, then an
// in-page confirm, then the transferGroupOwner callable (firebase/functions/owners.js). The page redraws by itself:
// the family, friend group and class docs are watched live.
import { h, toast, dialog, confirmDialog } from '../dom.js';
import { call } from '../firebase.js';
import { changed } from '../store.js';
import { refreshPending } from './family_box.js';

const plainMessage = (e) => String(e?.message || '').replace(/^.*?:\s*/, '').replace(/\s*\[\d+\]\s*$/, '');

/** What the new owner takes on, said for each kind (a Friend Group and a Cooking Class have no approval queue). */
export function ownerHandoverText(kind) {
  if (kind === 'family') return "You'll become a regular member and they'll approve recipes and manage the family.";
  if (kind === 'friends') return "You'll become a regular member and they'll manage the group: invite people in Coquina and remove members.";
  return "You'll become a regular member and they'll run the group: rename it, make invite codes and remove members.";
}

/**
 * The "Designate owner" button for the owner's own row, or null for anyone else (or when nobody else is in it).
 * [kind] 'family' | 'friends' | 'class'; [members] [{id, name}]; [ownerUid] who owns it now; [me] the signed-in uid.
 */
export function designateOwnerButton({ kind, groupId, members, ownerUid, me }) {
  if (!me || ownerUid !== me) return null;
  const others = members.filter((m) => m.id !== me);
  if (!others.length) return null;
  return h('button.btn.ghost.small.designate-owner', {
    type: 'button', title: 'Make someone else the owner', onclick: () => designateOwner({ kind, groupId, others }),
  }, 'Designate owner');
}

async function designateOwner({ kind, groupId, others }) {
  const word = kind === 'family' ? 'family' : 'group';
  const picked = await dialog('Designate a new owner', (close) => h('div.owner-pick',
    h('p.muted', `Who should run the ${word}?`),
    h('ul.members', others.map((m) => h('li',
      h('span.avatar', (m.name || '?')[0].toUpperCase()),
      h('span.member-name', m.name || 'Member'),
      h('button.btn.small', { type: 'button', onclick: () => close(m), 'aria-label': `Make ${m.name || 'this member'} the owner` }, 'Choose'))))));
  if (!picked) return;
  const name = picked.name || 'this member';
  const ok = await confirmDialog(`Make ${name} the owner?`, ownerHandoverText(kind),`Make ${name} the owner`);
  if (!ok) return;
  try {
    await call('transferGroupOwner', { groupId, newOwnerUid: picked.id, kind });
    toast(`${name} is the owner now.`);
    if (kind === 'family') refreshPending(); // the approval list is theirs now
    changed();
  } catch (e) {
    toast(plainMessage(e) || "Couldn't change the owner. Try again.");
  }
}
