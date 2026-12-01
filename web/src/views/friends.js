// Friend Group (Todd, 2026-12-01: "functionally a family group, but no one can limit or use each other's advanced
// features", then "Friend Group doesn't share meal plan or grocery list (only recipe box)"): a families/{fid} doc with
// kind 'friends'. Its page (#/friends/<fid>) is its shared recipe box, then invite, members and leave underneath; one
// recipe opens at #/friends/<fid>/<recipeId>. Membership goes through the family callables with the group's id
// (familyInvite, leaveFamily); the server keeps it in familyMembers/{uid}.friendGroupIds, apart from the family.
// No advanced-feature switches and no approval queue here: nobody limits anyone in a friend group.
import { h, toast, confirmDialog, dialog } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { call, renameFamily } from '../firebase.js';
import { familyOwner } from '../model.js';
import { renderFamilyBox, familyBoxCount, copyAllFamilyRecipes } from './family_box.js';

const invites = new Map(); // fid -> {code, expiresAt}

const plainMessage = (e) => String(e?.message || '').replace(/^.*?:\s*/, '').replace(/\s*\[\d+\]\s*$/, '');

export function renderFriendGroup(main, fid, recipeId) {
  const g = fid ? state.friendGroups.get(fid) : null;
  renderFamilyBox(main, recipeId, fid, g && !recipeId ? manage(fid, g) : null);
}

function manage(fid, g) {
  const members = Object.entries(g.members || {}).map(([id, m]) => ({ id, ...m }))
    .sort((a, b) => (a.joinedAt?.seconds ?? 0) - (b.joinedAt?.seconds ?? 0));
  const owner = familyOwner(g);
  const iOwn = owner === uid();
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
  return h('div.friend-manage',
    h('section.panel',
      h('div.row', h('h2', g.name || 'Friend group'), h('span.gc-kind', 'Friend Group'),
        h('button.btn.ghost.small', { style: 'margin-left:auto', onclick: () => rename(fid, g.name) }, 'Rename')),
      h('p.muted', 'Everyone shares one recipe box: add from your own box, and pull a copy of anything into yours. '
        + 'Meal plans and grocery lists stay your own, and everyone keeps their own advanced features.')),
    h('section.panel',
      h('h2', 'Invite someone'),
      h('p.muted', 'Anyone in the group can invite. Joining never takes anyone out of their family.'),
      h('button.btn', {
        onclick: async (e) => {
          const b = e.currentTarget;
          b.disabled = true;
          try { invites.set(fid, await call('familyInvite', { familyId: fid })); drawInvite(); changed(); } catch (err) { toast(plainMessage(err) || "Couldn't make an invite. Try again."); }
          b.disabled = false;
        },
      }, invites.has(fid) ? 'Make a new invite' : 'Make an invite'),
      inviteBox),
    h('section.panel',
      h('h2', `Members (${members.length})`),
      h('ul.members', members.map((m) => h('li',
        h('span.avatar', (m.name || '?')[0].toUpperCase()),
        h('span.member-name', m.name || 'Member', m.id === uid() ? h('span.muted', ' (you)') : null,
          m.id === owner ? h('span.muted', ' · started it') : null),
        iOwn && m.id !== uid() ? h('button.btn.ghost.small', { onclick: () => removeMember(fid, m) }, 'Remove') : null)))),
    h('section.panel',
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
