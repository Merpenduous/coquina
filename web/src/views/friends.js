// Friend Group (Todd, 2026-12-01: "functionally a family group, but no one can limit or use each other's advanced
// features", then "Friend Group doesn't share meal plan or grocery list (only recipe box)"): a families/{fid} doc with
// kind 'friends'. Its recipe box is #/friends/<fid> (reached from its pill on Recipes; one recipe opens at
// #/friends/<fid>/<recipeId>). Clicking it under Groups opens #/friendgroup/<fid>, laid out like the family page (Todd,
// 2026-12-01: "it shouldn't show you the recipe stuff... it should just be the same as family"): invite, invite
// someone in Coquina, members and leave. Membership goes through the family callables with the group's id
// (familyInvite, leaveFamily); the server keeps it in familyMembers/{uid}.friendGroupIds, apart from the family.
// No advanced-feature switches and no approval queue here: nobody limits anyone in a friend group.
import { h, add, toast, confirmDialog, dialog } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { call, renameFamily } from '../firebase.js';
import { familyOwner, invitablePeople } from '../model.js';
import { memberRecipeCountText } from '../family_box.js';
import { renderFamilyBox, familyBoxCount, copyAllFamilyRecipes, watchBoxOf, boxMemberCounts } from './family_box.js';
import { inviteInAppSection } from './groups.js';
import { designateOwnerButton } from './owner_transfer.js';

const invites = new Map(); // fid -> {code, expiresAt}

const plainMessage = (e) => String(e?.message || '').replace(/^.*?:\s*/, '').replace(/\s*\[\d+\]\s*$/, '');

/** #/friends/<fid>[/<recipeId>]: the group's recipe box (or one recipe in it). */
export function renderFriendGroup(main, fid, recipeId) {
  renderFamilyBox(main, recipeId, fid, null);
}

/** #/friendgroup/<fid>: the group itself, like the family page: invite, members, leave. */
export function renderFriendGroupPage(main, fid) {
  const g = fid ? state.friendGroups.get(fid) : null;
  if (!g) {
    add(main, h('p.crumb', h('a', { href: '#/groups' }, '← Groups')),
      h('div.empty', state.loaded.friendGroups ? "You're not in that friend group." : 'Loading…'));
    return;
  }
  watchBoxOf(fid); // so Leave knows how many recipes it could copy first
  add(main, manage(fid, g));
}

function manage(fid, g) {
  const members = Object.entries(g.members || {}).map(([id, m]) => ({ id, ...m }))
    .sort((a, b) => (a.joinedAt?.seconds ?? 0) - (b.joinedAt?.seconds ?? 0));
  const owner = familyOwner(g);
  const iOwn = owner === uid();
  // Todd (2026-12-01): "show the number of recipes they added to the group" (the box's titles, by who added each).
  const counts = boxMemberCounts(fid);
  const inviteBox = h('div.invite');
  const drawInvite = () => {
    const i = invites.get(fid);
    if (!i) { inviteBox.replaceChildren(); return; }
    const pretty = `${i.code.slice(0, 4)}-${i.code.slice(4)}`;
    const webLink = `${location.origin}/join/${i.code}`;
    inviteBox.replaceChildren(
      h('p', 'Invite code: ', h('strong.code', pretty)),
      h('p.muted.small', 'Works for 14 days. They type it under Groups > Join with a code, in the app or here, or open the link.'),
      h('div.row.wrap',
        h('button.btn.small', { onclick: () => copy(webLink) }, 'Copy website link'),
        h('button.btn.ghost.small', { onclick: () => copy(pretty) }, 'Copy code'),
        navigator.share ? h('button.btn.ghost.small', {
          onclick: () => navigator.share({ title: `Join ${g.name} on Coquina`, text: `Join our friend group on Coquina with code ${pretty}`, url: webLink }).catch(() => {}),
        }, 'Share…') : null));
  };
  drawInvite();
  return h('div.friend-page',
    h('p.crumb', h('a', { href: '#/groups' }, '← Groups')),
    h('div.page-head', h('h1', g.name || 'Friend group'),
      h('div.tools', h('button.btn.ghost.small', { onclick: () => rename(fid, g.name) }, 'Rename'))),
    h('p.muted', 'A friend group shares one recipe box (its pill on Recipes). Meal plans and grocery lists stay your own, '
      + 'and everyone keeps their own advanced features.'),
    h('section.panel',
      h('h2', 'Invite someone'),
      h('p.muted', 'Anyone in the group can invite. Each person signs in with their own Google or Apple account, and joining never takes anyone out of their family.'),
      h('button.btn', {
        onclick: async (e) => {
          const b = e.currentTarget;
          b.disabled = true;
          try { invites.set(fid, await call('familyInvite', { familyId: fid })); drawInvite(); changed(); } catch (err) { toast(plainMessage(err) || "Couldn't make an invite. Try again."); }
          b.disabled = false;
        },
      }, invites.has(fid) ? 'Make a new invite' : 'Make an invite'),
      inviteBox,
      // As in a family, only the owner (who started it, or whom they named) invites inside Coquina (familyInviteTo / inviteByEmail).
      iOwn ? inviteInAppSection({
        people: invitablePeople([...(state.groups?.values() || [])], null, g.memberUids || [], uid()),
        inviteOne: (toUid) => call('familyInviteTo', { familyId: fid, toUid }),
        inviteEmail: (email) => call('inviteByEmail', { family: true, familyId: fid, email }),
        note: 'They see the invite on their Groups page, here or in the app, with Join or No thanks.',
      }) : h('p.muted.small', "Only the group's owner can invite people inside Coquina. Anyone can share a code.")),
    h('section.panel',
      h('h2', `Members (${members.length})`),
      h('ul.members', members.map((m) => h('li',
        h('span.avatar', (m.name || '?')[0].toUpperCase()),
        h('span.member-name', m.name || 'Member', m.id === uid() ? h('span.muted', ' (you)') : null,
          m.id === owner ? h('span.muted', ' · owner') : null),
        counts ? h('span.muted.small', memberRecipeCountText(counts.get(m.id) || 0)) : null,
        m.id === owner ? designateOwnerButton({ kind: 'friends', groupId: fid, members, ownerUid: owner, me: uid() }) : null,
        iOwn && m.id !== uid() ? h('button.btn.ghost.small', { onclick: () => removeMember(fid, m) }, 'Remove') : null)))),
    h('section.panel',
      h('h2', 'Leave the group'),
      h('p.muted', 'Your own recipes stay in My box. You can be invited back any time.'),
      h('button.btn.ghost.danger-text', { onclick: () => leave(fid, g, members.length) }, `Leave ${g.name || 'the group'}`)));
}

async function copy(text) {
  try { await navigator.clipboard.writeText(text); toast('Copied'); } catch { toast(text, { ms: 10000 }); }
}

async function rename(fid, current) {
  const name = await dialog('Rename the group', (close) => {
    const i = h('input', { value: current || '', maxlength: 60, required: true });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); if (i.value.trim()) close(i.value.trim()); } },
      i, h('div.row.end', h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (name && name !== current) renameFamily(fid, name).catch(() => toast("Couldn't rename it."));
}

async function removeMember(fid, m) {
  const ok = await confirmDialog(`Remove ${m.name || 'this member'}?`, 'They keep their own account and recipes, and can be invited back later.', 'Remove', true);
  if (!ok) return;
  try { await call('leaveFamily', { familyId: fid, uid: m.id }); toast(`${m.name || 'Member'} was removed.`); } catch (e) { toast(plainMessage(e) || "Couldn't remove them. Try again."); }
}

async function leave(fid, g, count) {
  const ok = await confirmDialog(`Leave ${g.name || 'the group'}?`, count <= 1
    ? "You're the last member, so the group and its shared recipe box are deleted."
    : 'You can be invited back any time.', 'Leave', true);
  if (!ok) return;
  const n = familyBoxCount(fid);
  if (n > 0 && await confirmDialog('Copy the group recipes first?',
    `The group box has ${n} recipe${n === 1 ? '' : 's'}. Copy them into your own box before you leave? Ones you already have are skipped; photos don't come along. This is your only chance.`,
    'Copy, then leave')) {
    try {
      const copied = await copyAllFamilyRecipes((k) => { if (k % 25 === 0) toast(`Copying… ${k} so far`); }, fid);
      toast(`Copied ${copied} recipe${copied === 1 ? '' : 's'} into your box.`);
    } catch (e) {
      toast(plainMessage(e) || "Couldn't copy them. You're still in the group; try again.");
      return;
    }
  }
  try {
    await call('leaveFamily', { familyId: fid });
    invites.delete(fid);
    toast(`You left ${g.name || 'the group'}.`);
    location.hash = '#/groups';
  } catch (e) {
    toast(plainMessage(e) || "Couldn't leave right now. Try again.");
  }
}
