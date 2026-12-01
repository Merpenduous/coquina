// Groups (app 1.0.32): the family card on top, then your other groups; "Create a group" asks Family, Friend Group,
// Cooking Class or Meal Train (Friend Group, 2026-12-01: a families/{fid} doc with kind 'friends' that shares only a
// recipe box; its page is views/friends.js); one "Join with a code" box takes a family invite or a group invite (family first, as the app does).
// Family = the families/{fid} model (callables). Cooking Class = the long-standing groups/{g} docs (client batches under
// the existing rules; joining one uses the joinGroup callable). Meal Train arrives with app 1.0.33.
import { h, add, toast, dialog, confirmDialog } from '../dom.js';
import { state, uid, friendGroupList } from '../store.js';
import {
  call, createGroup, rotateGroupInvite, leaveGroup, deleteGroup, renameGroup, watchGroupRecipes, createDoc, familyEnabled,
} from '../firebase.js';
import { normalizeInviteCode, formatCodeInput, newRecipeFields } from '../model.js';
import { offerMerge } from './family.js';
import { photoInto } from './box.js';
import { groupTrainsSection, createTrainDialog, renderTrain } from './mealtrain.js';
import { MEAL_TRAINS_ON } from '../features.js';

const ui = { groupId: null, recipes: new Map(), recipesFor: null, unsub: null };

function myName() {
  return state.user?.displayName?.split(' ')[0] || state.user?.email?.split('@')[0] || 'Me';
}

const plainMessage = (e) => String(e?.message || '').replace(/^.*?:\s*/, '');

/** One code box for every invite: a family's first, then a group's. */
export async function joinWithCode(raw) {
  const code = normalizeInviteCode(raw);
  if (!code) { toast('An invite code is 8 letters and numbers with a hyphen in the middle, like ABCD-2345.'); return false; }
  if (familyEnabled) {
    try {
      const res = await call('joinFamily', { code });
      toast(res.alreadyMember ? `You're already in ${res.name}.` : `Welcome to ${res.name}!`);
      // A friend group shares only recipes: no plan or list to bring along.
      if (res.kind === 'friends') { location.hash = `#/friends/${encodeURIComponent(res.familyId)}`; return true; }
      if (!res.alreadyMember) offerMerge(res.familyId);
      location.hash = '#/family';
      return true;
    } catch (e) {
      const m = plainMessage(e);
      // Only "no such family invite" falls through to groups; anything else is the answer.
      if (e?.code !== 'functions/not-found') {
        toast(/expired|already in a family|members/i.test(m) ? m : "Couldn't join with that code. Check it, or ask for a new invite.", { ms: 7000 });
        return false;
      }
    }
  }
  try {
    const res = await call('joinGroup', { code });
    const gid = res?.groupId || res?.id;
    toast(res?.name ? `You joined ${res.name}.` : 'You joined the group.');
    location.hash = gid ? `#/groups/${encodeURIComponent(gid)}` : '#/groups';
    return true;
  } catch (e) {
    const m = plainMessage(e);
    toast(e?.code === 'functions/not-found' || e?.code === 'functions/invalid-argument'
      ? "That code doesn't match any family or group. Check it, or ask for a new invite."
      : e?.code === 'functions/internal' && !m ? "Couldn't reach the server. Try again in a minute."
        : m || "Couldn't join with that code.", { ms: 7000 });
    return false;
  }
}

async function createDialog() {
  const kind = await dialog('Create a group', (close) => h('div.kinds',
    familyEnabled ? h('button.kind', { onclick: () => close('family'), disabled: state.familyId ? true : null },
      h('strong', 'Family'), h('span', state.familyId ? "You're already in a family." : 'One shared meal plan, grocery list and meal wishes for your household.')) : null,
    familyEnabled ? h('button.kind', { onclick: () => close('friends') },
      h('strong', 'Friend Group'), h('span', 'One shared recipe box with friends. Everyone keeps their own meal plan, grocery list and advanced features.')) : null,
    h('button.kind', { onclick: () => close('class') },
      h('strong', 'Cooking Class'), h('span', 'Share recipes with a group, rate them together and cook along.')),
    MEAL_TRAINS_ON ? h('button.kind', { onclick: () => close('train') },
      h('strong', 'Meal Train'), h('span', 'A sign-up calendar where people pick a day to bring someone a meal.')) : null));
  if (kind === 'train' && MEAL_TRAINS_ON) { createTrainDialog(null); return; }
  if (!kind) return;
  const name = await dialog(kind === 'family' ? 'Name your family' : 'Name your group', (close) => {
    const i = h('input', { maxlength: kind === 'family' || kind === 'friends' ? 60 : 40, required: true,
      placeholder: kind === 'family' ? 'e.g. The Clarks' : kind === 'friends' ? 'e.g. Life Together' : 'e.g. Tuesday cooking class' });
    setTimeout(() => i.focus());
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); if (i.value.trim()) close(i.value.trim()); } },
      i, h('div.row.end', h('button.btn', { type: 'submit' }, 'Create')));
  });
  if (!name) return;
  try {
    if (kind === 'family') {
      await call('createFamily', { name });
      toast(`${name} is ready. Invite someone next.`);
      location.hash = '#/family';
    } else if (kind === 'friends') {
      const res = await call('createFamily', { name, kind: 'friends' });
      toast(`${name} is ready. Invite someone, then add recipes from your box.`);
      location.hash = `#/friends/${encodeURIComponent(res.familyId)}`;
    } else {
      const id = await createGroup(name, { uid: uid(), name: myName(), photoUrl: state.user?.photoURL || null });
      toast(`${name} is ready. Share its invite code.`);
      location.hash = `#/groups/${encodeURIComponent(id)}`;
    }
  } catch (e) {
    toast(plainMessage(e) || "Couldn't create it. Try again in a minute.");
  }
}

function familyCard() {
  if (!familyEnabled) return null;
  const f = state.family;
  if (state.familyId && f) {
    const n = (f.memberUids || []).length;
    return h('a.group-card.family', { href: '#/family' },
      h('span.gc-kind', 'Family'),
      h('strong.gc-name', f.name || 'Family'),
      h('span.muted', `${n} member${n === 1 ? '' : 's'} · ${f.entitled === true ? 'sharing one meal plan and grocery list' : 'sharing starts once someone has a feature pack'}`));
  }
  return h('div.group-card.family.empty-card',
    h('span.gc-kind', 'Family'),
    h('strong.gc-name', 'No family yet'),
    h('span.muted', 'Create a Family group, or join one with a code below, to share one meal plan and grocery list.'));
}

export function renderGroups(main, arg, rest = []) {
  if (MEAL_TRAINS_ON && arg && arg !== 'join' && rest[0] === 'train' && rest[1]) {
    const g = state.groups?.get(arg);
    if (!g) { add(main, h('div.empty', state.loaded.groups ? "You're not in that group." : 'Loading…')); return; }
    return renderTrain(main, g, rest[1]);
  }
  if (arg && arg !== 'join') return renderGroup(main, arg);
  const groups = [...(state.groups?.values() || [])].sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  const friends = friendGroupList();
  // maxlength was 12, which cut off a pasted link; the hyphen goes in by itself as you type (Todd 2026-12-01).
  const code = h('input', { placeholder: 'ABCD-2345', maxlength: 300, 'aria-label': 'Invite code', autocapitalize: 'characters', 'data-keep': 'g-code' });
  code.addEventListener('input', () => { const f = formatCodeInput(code.value); if (f !== code.value) code.value = f; });
  const preset = /^#\/groups\/join\/([A-Za-z0-9-]{8,9})$/.exec(location.hash);
  if (preset) code.value = formatCodeInput(preset[1]);

  add(main,
    h('div.page-head', h('div.tools', h('button.btn', { onclick: createDialog }, '+ Create a group'))),
    familyCard(),
    h('h2.groups-head', 'Your groups'),
    groups.length || friends.length ? h('div.group-list',
      friends.map((g) => {
        const n = (g.memberUids || []).length;
        return h('a.group-card', { href: `#/friends/${encodeURIComponent(g.id)}` },
          h('span.gc-kind', 'Friend Group'), h('strong.gc-name', g.name || 'Friends'),
          h('span.muted', `${n} member${n === 1 ? '' : 's'} · sharing one recipe box`));
      }),
      groups.map((g) => {
        const n = (g.memberUids || []).length;
        return h('a.group-card', { href: `#/groups/${encodeURIComponent(g.id)}` },
          h('span.gc-kind', 'Cooking Class'), h('strong.gc-name', g.name || 'Group'),
          h('span.muted', `${n} member${n === 1 ? '' : 's'}${g.ownerUid === uid() ? ' · you run it' : ''}`));
      })) : h('p.muted', state.loaded.groups ? 'No other groups yet.' : 'Loading…'),
    h('section.panel', h('h2', 'Join with a code'),
      h('p.muted', 'A family invite or a group invite. Type the code with its hyphen, like ABCD-2345 (the hyphen goes in by itself), or paste the link you were sent.'),
      h('form.addbar', {
        onsubmit: async (e) => {
          e.preventDefault();
          const v = code.value.trim().replace(/^.*\/(join|family)\//, '');
          const btn = e.currentTarget.querySelector('button');
          btn.disabled = true;
          if (await joinWithCode(v)) code.value = '';
          btn.disabled = false;
        },
      }, code, h('button.btn', { type: 'submit' }, 'Join'))));
  if (preset) setTimeout(() => code.focus());
}

/** One cooking-class group: members, invite (owner), shared recipes, leave / delete. */
function renderGroup(main, gid) {
  const g = state.groups?.get(gid);
  if (!g) {
    add(main, h('p.crumb', h('a', { href: '#/groups' }, '← Groups')), h('div.empty', state.loaded.groups ? "You're not in that group." : 'Loading…'));
    return;
  }
  if (ui.recipesFor !== gid) {
    ui.unsub?.();
    ui.recipes = new Map();
    ui.recipesFor = gid;
    ui.unsub = watchGroupRecipes(gid, (docs) => { ui.recipes = docs; dispatchEvent(new HashChangeEvent('hashchange')); }, () => {});
  }
  const owner = g.ownerUid === uid();
  const members = Object.entries(g.members || {}).map(([id, m]) => ({ id, ...m }))
    .sort((a, b) => (a.role === 'owner' ? -1 : 0) - (b.role === 'owner' ? -1 : 0) || (a.name || '').localeCompare(b.name || ''));
  const shared = [...ui.recipes.values()].sort((a, b) => (a.title || '').localeCompare(b.title || ''));
  const expires = g.inviteExpiresAt?.toMillis?.() ?? null;
  const live = g.inviteCode && (!expires || expires > Date.now());
  const pretty = live ? `${g.inviteCode.slice(0, 4)}-${g.inviteCode.slice(4)}` : null;

  add(main,
    h('p.crumb', h('a', { href: '#/groups' }, '← Groups')),
    h('div.page-head', h('h1', g.name || 'Group'),
      owner ? h('div.tools', h('button.btn.ghost.small', { onclick: () => renameDialog(g) }, 'Rename')) : null),
    h('section.panel', h('h2', 'Invite'),
      pretty ? h('div',
        h('p', 'Invite code: ', h('strong.code', pretty)),
        h('p.muted.small', `Good until ${new Date(expires).toLocaleDateString()}. They can type it under Groups > Join with a code, here or in the app.`),
        h('div.row.wrap',
          h('button.btn.small', { onclick: () => copy(`${location.origin}/join/${g.inviteCode}`) }, 'Copy website link'),
          h('button.btn.ghost.small', { onclick: () => copy(pretty) }, 'Copy code'))) : h('p.muted', 'No live invite code.'),
      owner ? h('button.btn.ghost.small', {
        onclick: async () => { try { await rotateGroupInvite(g, uid()); toast('New invite code made; the old one stops working.'); } catch { toast("Couldn't make a new code."); } },
      }, 'Make a new code') : null),
    h('section.panel', h('h2', `Shared recipes (${shared.length})`),
      shared.length ? h('ul.shared-recipes', shared.map((r) => h('li',
        photoInto(h('span.sr-tile'), r),
        h('span', h('strong', r.title || 'Untitled'), h('span.muted.small', r.ownerName ? ` shared by ${r.ownerName}` : '')),
        r.ownerUid === uid() ? h('span.muted.small', 'yours') : h('button.btn.ghost.small', { onclick: () => saveToBox(r) }, 'Save to my box'))))
        : h('p.muted', 'Nothing shared yet. Recipes are shared to a group from the app.')),
    MEAL_TRAINS_ON ? groupTrainsSection(g) : null,
    h('section.panel', h('h2', `Members (${members.length})`),
      h('ul.members', members.map((m) => h('li',
        h('span.avatar', (m.name || '?')[0].toUpperCase()),
        h('span', m.name || 'Member', m.role === 'owner' ? h('span.muted', ' · runs the group') : null, m.id === uid() ? h('span.muted', ' (you)') : null))))),
    h('section.panel',
      owner
        ? (members.length <= 1
          ? h('button.btn.ghost.danger-text', { onclick: () => removeGroup(g) }, 'Delete this group')
          : h('p.muted', 'You run this group, so it stays while others are in it. Members can leave any time.'))
        : h('button.btn.ghost.danger-text', { onclick: () => leave(g) }, `Leave ${g.name || 'the group'}`)));
}

async function copy(text) {
  try { await navigator.clipboard.writeText(text); toast('Copied'); } catch { toast(text, { ms: 10000 }); }
}

async function renameDialog(g) {
  const name = await dialog('Rename the group', (close) => {
    const i = h('input', { value: g.name || '', maxlength: 40, required: true });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); if (i.value.trim()) close(i.value.trim()); } },
      i, h('div.row.end', h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (name && name !== g.name) renameGroup(g.id, name).catch(() => toast("Couldn't rename it."));
}

async function leave(g) {
  if (!(await confirmDialog(`Leave ${g.name}?`, 'You can join again with an invite code.', 'Leave', true))) return;
  try { await leaveGroup(g.id, uid()); location.hash = '#/groups'; toast(`You left ${g.name}.`); } catch { toast("Couldn't leave right now."); }
}

async function removeGroup(g) {
  if (!(await confirmDialog(`Delete ${g.name}?`, "You're its only member. Its shared recipes go with it.", 'Delete', true))) return;
  try { await deleteGroup(g); location.hash = '#/groups'; toast('Group deleted.'); } catch { toast("Couldn't delete it."); }
}

/** A group's shared copy into the person's own box, as a new recipe. */
async function saveToBox(r) {
  try {
    const f = newRecipeFields({
      title: r.title, description: r.description, photo: typeof r.photo === 'string' && /^https?:/i.test(r.photo) ? r.photo : null,
      prepMinutes: r.prepMinutes, cookMinutes: r.cookMinutes, totalMinutes: r.totalMinutes, servings: r.servings,
      yieldText: r.yieldText, sourceUrl: r.sourceUrl, sourceName: r.sourceName, ingredients: r.ingredients || [],
      steps: r.steps || [], tags: r.tags || [], courses: r.courses || [], notes: '',
    }, Date.now());
    const id = await createDoc(uid(), 'recipes', f);
    toast(`Saved "${r.title}" to your recipe box`, { action: 'Open', onAction: () => { location.hash = `#/recipe/${encodeURIComponent(id)}`; } });
  } catch {
    toast("Couldn't save it. Check your connection.");
  }
}
