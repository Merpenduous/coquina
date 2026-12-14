// Family: one shared meal plan, grocery list and meal wishes; everyone keeps their own account and recipe box.
// Anyone invites, edits and leaves. The owner (the creator, or after they leave whoever joined first; server
// familyOwner) switches advanced features off or on for each other member (setMemberAdvanced, 2026-11-30) and is the
// only one who removes people (Todd, 2026-12-01; leaveFamily refuses anyone else).
// Membership changes go
// through the app's callables (createFamily, familyInvite, joinFamily, leaveFamily, familyStatus); the web never
// writes membership itself. See coquina_flutter\.claude\handover.md "Family data model for web".
import { h, add, toast, confirmDialog, dialog } from '../dom.js';
import { setFamilyAdvancedOff } from '../group_writes.js';
import { state, uid, changed } from '../store.js';
import { renderGroups, inviteInAppSection } from './groups.js';
import { copyAllFamilyRecipes, familyBoxCount, boxMemberCounts } from './family_box.js';
import { memberTable } from './members.js';
import { designateOwnerButton } from './owner_transfer.js';
import { call, renameFamily, createDoc, shareRecipe, photoUrlOf } from '../firebase.js';
import { normalizeInviteCode, todayEpochDay, newPlanFields, recipeSnapshot, familyOwner, invitablePeople, familySyncNote } from '../model.js';
import { itemOf, itemFields } from '../grocery_core.js';

const ui = { invite: null, busy: false };

function errText(e, fallback) {
  const m = String(e?.message || '');
  // The callables send plain-English messages for the cases a person can act on.
  if (/expired|already in a family|20 members|not found|invite|owner/i.test(m)) return m.replace(/^.*?:\s*/, '');
  if (e?.code === 'functions/unauthenticated') return 'Please sign out and in again, then try once more.';
  if (e?.code === 'functions/not-found' || e?.code === 'functions/internal' && /not found/i.test(m)) return fallback;
  return fallback;
}

/** After joining: put the person's own upcoming plan and open list into the family's, or keep them for later. */
export async function offerMerge(fid) {
  const today = todayEpochDay();
  const myPlan = [...state.plan.values()].filter((e) => e.epochDay >= today);
  const myList = [...state.grocery.values()].filter((g) => !g.checked);
  if (!myPlan.length && !myList.length) return;
  const ok = await confirmDialog('Bring your plan and list?',
    `You have ${myPlan.length} upcoming meal${myPlan.length === 1 ? '' : 's'} and ${myList.length} item${myList.length === 1 ? '' : 's'} on your list. Add them to the family's? Your own copies stay as they are and come back if you ever leave.`,
    "Add them to the family's");
  if (!ok) return;
  const base = `families/${fid}`;
  try {
    for (const e of myPlan) {
      const r = state.recipes.get(e.recipeId);
      if (r) await shareRecipe(fid, r.id, recipeSnapshot(r, await photoUrlOf(r).catch(() => null)), uid());
      await createDoc(base, 'plan', newPlanFields({
        epochDay: e.epochDay, kind: e.kind || 'RECIPE', title: e.title, recipeId: e.recipeId ?? null, servings: e.servings ?? null,
        note: e.note ?? null, makesExtra: !!e.makesExtra, course: e.course ?? null,
      }));
    }
    let order = 1000;
    for (const g of myList) {
      // The line as it is (not checked, not in a store), in the phone's document shape.
      await createDoc(base, 'grocery', itemFields({ ...itemOf(g), checked: false, store: null }, order++));
    }
    toast("Added to the family's plan and list.");
  } catch {
    toast("Couldn't copy everything. You can add the rest by hand.");
  }
}

/** The sync line under the family's name: plain while it is on, a soft banner to remind, pause or explain. */
function syncNoteOf(f) {
  const n = familySyncNote(f);
  if (!n.text) return null;
  if (n.kind === 'on') return h('p.muted.small.family-sync', { role: 'note' }, n.text);
  return h('div.banner.soft.family-sync', { role: 'note' }, n.text);
}

export function renderFamily(main, codeFromLink) {
  const f = state.family;
  const fid = state.familyId;

  if (!state.loaded.family) {
    add(main, h('div.page-head', h('h1', 'Family')), h('div.empty', 'Loading…'));
    return;
  }

  // ---------------------------------------------------------------- not in a family: Groups is where you start or join one
  if (!fid || !f) {
    if (codeFromLink) { location.replace(`#/groups/join/${codeFromLink}`); return; }
    renderGroups(main);
    return;
  }
  // ---------------------------------------------------------------- in a family
  const members = Object.entries(f.members || {}).map(([id, m]) => ({ id, ...m }))
    .sort((a, b) => (a.joinedAt?.seconds ?? a.joinedAt ?? 0) - (b.joinedAt?.seconds ?? b.joinedAt ?? 0));
  const owner = familyOwner(f);
  const iOwn = owner === uid();
  // Todd (2026-12-01): "show the number of recipes they added to the group" (the family box's titles, by who added each).
  const counts = boxMemberCounts();
  const offUids = Array.isArray(f.advancedOffUids) ? f.advancedOffUids : [];
  const inviteBox = h('div.invite');
  const drawInvite = () => {
    const i = ui.invite;
    if (!i) { inviteBox.replaceChildren(); return; }
    const pretty = `${i.code.slice(0, 4)}-${i.code.slice(4)}`;
    const webLink = `${location.origin}/family/${i.code}`;
    inviteBox.replaceChildren(
      h('p', 'Invite code: ', h('strong.code', pretty)),
      h('p.muted.small', `Works for 14 days. They type it under Groups > Join with a code, in the app or here, or open a link:`),
      h('div.row.wrap',
        h('button.btn.small', { onclick: () => copy(webLink) }, 'Copy website link'),
        i.link ? h('button.btn.ghost.small', { onclick: () => copy(i.link) }, 'Copy app link') : null,
        h('button.btn.ghost.small', { onclick: () => copy(pretty) }, 'Copy code'),
        navigator.share ? h('button.btn.ghost.small', {
          onclick: () => navigator.share({ title: `Join ${f.name} on Coquina`, text: `Join our family on Coquina with code ${pretty}`, url: webLink }).catch(() => {}),
        }, 'Share…') : null));
  };
  drawInvite();

  add(main,
    h('p.crumb', h('a', { href: '#/groups' }, '← Groups')),
    h('div.page-head', h('h1', f.name || 'Family'),
      h('div.tools', h('button.btn.ghost.small', { onclick: () => rename(fid, f.name) }, 'Rename'))),
    // 2026-12-02: the 12-month sync window, with a gentle reminder before it pauses (the app's family screen says the same).
    syncNoteOf(f),
    h('section.panel',
      h('h2', 'Invite someone'),
      h('p.muted', 'Anyone in the family can invite. Each person signs in with their own Google or Apple account.'),
      h('button.btn', {
        onclick: async (e) => {
          const b = e.currentTarget; // null once the handler has awaited
          b.disabled = true;
          try { ui.invite = await call('familyInvite', {}); drawInvite(); } catch (err) { toast(errText(err, "Couldn't make an invite. Try again.")); }
          b.disabled = false;
        },
      }, ui.invite ? 'Make a new invite' : 'Make an invite'),
      inviteBox,
      // 2026-12-01: only the owner invites inside Coquina (familyInviteTo / inviteByEmail refuse anyone else).
      iOwn ? inviteInAppSection({
        people: invitablePeople([...(state.groups?.values() || [])], null, f.memberUids || [], uid()),
        inviteOne: (toUid) => call('familyInviteTo', { familyId: fid, toUid }),
        inviteEmail: (email) => call('inviteByEmail', { family: true, familyId: fid, email }),
        note: 'They see the invite on their Groups page, here or in the app, with Join or No thanks.',
      }) : h('p.muted.small', "Only the family's owner can invite people inside Coquina. Anyone can share a code.")),
    h('section.panel',
      h('h2', `Members (${members.length})`),
      // Todd (2026-12-02): the recipes each person added to the family box, in one column everyone lines up in.
      memberTable(members.map((m) => ({
        id: m.id, name: m.name,
        badges: [m.id === uid() ? '(you)' : null, m.id === owner ? '· owner' : null,
          !iOwn && offUids.includes(m.id) && m.id !== owner ? '· advanced features off' : null],
        actions: [
          m.id === owner ? designateOwnerButton({ kind: 'family', groupId: fid, members, ownerUid: owner, me: uid() }) : null,
          ...(iOwn && m.id !== uid() ? [h('label.member-switch', { title: 'Advanced features for this person' },
            h('span.muted.small', 'Advanced'),
            h('input', { type: 'checkbox', role: 'switch', checked: !offUids.includes(m.id),
              'aria-label': `Advanced features for ${m.name || 'this member'}`,
              onchange: (e) => setAdvanced(m, e.currentTarget) })),
          h('button.btn.ghost.small', { onclick: () => removeMember(m) }, 'Remove')] : []),
        ],
      })), counts),
      iOwn && members.length > 1 ? h('p.muted.small', "As the family's owner, you can turn advanced features off for "
        + "anyone here. They can't turn them back on themselves.") : null),
    wholeFamilySwitch(fid, f, iOwn),
    h('section.panel',
      h('h2', 'Leave the family'),
      h('p.muted', 'Your own meal plan and grocery list come back as they were. The family keeps its plan and list.'),
      h('button.btn.ghost.danger-text', { onclick: () => leave(f, members.length) }, `Leave ${f.name || 'the family'}`)));
}

/** The app's "Advanced features for the whole family" (families/{fid}.advancedOff; firestore.rules let only the owner
 *  change it): off hides the AI helpers for everyone in the family, the owner included. Others see how it stands. */
function wholeFamilySwitch(fid, f, iOwn) {
  const off = f.advancedOff === true;
  const note = (off ? "Off for everyone in the family, you included. Nothing is sent from anyone's phone."
    : 'On. Turning this off hides clean up, simplify, organize and the rest for everyone in the family, you included.')
    + (iOwn ? '' : " Only the family's owner can change this.");
  return h('section.panel',
    h('label.switch-row.flush',
      h('span.switch-text', h('strong', 'Advanced features for the whole family'), h('span.muted.small', note)),
      iOwn ? h('input', { type: 'checkbox', role: 'switch', checked: !off, 'aria-label': 'Advanced features for the whole family',
        onchange: (e) => setWholeFamily(fid, e.currentTarget) }) : h('strong.muted', off ? 'Off' : 'On')));
}

async function setWholeFamily(fid, input) {
  const on = input.checked;
  input.disabled = true;
  try {
    await setFamilyAdvancedOff(fid, !on);
    toast(on ? 'Advanced features are on for the family.' : 'Advanced features are off for everyone in the family.');
  } catch (e) {
    input.checked = !on;
    toast(errText(e, "Couldn't change that. Try again."));
  }
  input.disabled = false;
}

async function copy(text) {
  try { await navigator.clipboard.writeText(text); toast('Copied'); } catch { toast(text, { ms: 10000 }); }
}

async function rename(fid, current) {
  const name = await dialog('Rename the family', (close) => {
    const i = h('input', { value: current || '', maxlength: 60, required: true });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); if (i.value.trim()) close(i.value.trim()); } },
      i, h('div.row.end', h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (name && name !== current) renameFamily(fid, name).catch(() => toast("Couldn't rename it."));
}

async function setAdvanced(m, input) {
  const on = input.checked;
  input.disabled = true;
  try {
    await call('setMemberAdvanced', { familyId: state.familyId, uid: m.id, on });
    toast(on ? `Advanced features are on for ${m.name || 'them'}.` : `Advanced features are off for ${m.name || 'them'}.`);
  } catch (e) {
    input.checked = !on;
    toast(errText(e, "Couldn't change that. Try again."));
  }
  input.disabled = false;
}

async function removeMember(m) {
  const ok = await confirmDialog(`Remove ${m.name || 'this member'}?`, 'They keep their own account and recipes, and can be invited back later.', 'Remove', true);
  if (!ok) return;
  try { await call('leaveFamily', { uid: m.id }); toast(`${m.name || 'Member'} was removed.`); } catch (e) { toast(errText(e, "Couldn't remove them. Try again.")); }
}

async function leave(f, count) {
  const ok = await confirmDialog(`Leave ${f.name || 'the family'}?`, count <= 1
    ? "You're the last member, so the family and its shared plan and list are deleted."
    : 'You can be invited back any time.', 'Leave', true);
  if (!ok) return;
  // Todd (2026-12-01): one chance to copy the family box into your own box before you go.
  const n = familyBoxCount();
  if (n > 0 && await confirmDialog('Copy the family recipes first?',
    `The family box has ${n} recipe${n === 1 ? '' : 's'}. Copy them into your own box before you leave? Ones you already have are skipped; photos don't come along. This is your only chance.`,
    'Copy, then leave')) {
    try {
      const copied = await copyAllFamilyRecipes((k) => { if (k % 25 === 0) toast(`Copying… ${k} so far`); });
      toast(`Copied ${copied} recipe${copied === 1 ? '' : 's'} into your box.`);
    } catch (e) {
      toast(errText(e, "Couldn't copy them. You're still in the family; try again."));
      return;
    }
  }
  try {
    await call('leaveFamily', {});
    ui.invite = null;
    toast('You left the family. Your own plan and list are back.');
    changed();
  } catch (e) {
    toast(errText(e, "Couldn't leave right now. Try again."));
  }
}
