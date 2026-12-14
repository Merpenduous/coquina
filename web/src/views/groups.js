// Groups (app 1.0.32): the family card on top, then your other groups; "Create a group" asks Family, Friend Group,
// Cooking Class or Meal Train (Friend Group, 2026-12-01: a families/{fid} doc with kind 'friends' that shares only a
// recipe box; its page is views/friends.js); one "Join with a code" box takes a family invite or a group invite (family first, as the app does).
// Family = the families/{fid} model (callables). Cooking Class = the long-standing groups/{g} docs (client batches under
// the existing rules; joining one uses the joinGroup callable). Meal Train arrives with app 1.0.33.
import { h, add, toast, dialog, confirmDialog } from '../dom.js';
import { pickPlace } from '../places.js';
import { state, uid, friendGroupList, recipeList, inFamilyShare, changed } from '../store.js';
import { onUserChange } from '../user_resets.js';
import { canAddToClass, classTile, notYetShared, TEACHER_ONLY } from '../class_share.js';
import { myClassVotes, removeClassMember, shareToClass } from '../group_writes.js';
import {
  call, createGroup, rotateGroupInvite, leaveGroup, deleteGroup, renameGroup, watchGroupRecipes, createDoc, familyEnabled,
  dismissInvite, readSharedMark, readGroupVote,
} from '../firebase.js';
import { normalizeInviteCode, formatCodeInput, looksLikeEmail, emailInviteSent, invitablePeople, familySyncsNow, syncUntilMs } from '../model.js';
import { offerMerge } from './family.js';
import { photoInto } from './box.js';
import { planOnHold } from './plan.js';
import { boxPills } from './box_pills.js';
import { renderGroupRecipe } from './group_recipe.js';
import { groupTrainsSection, createTrainDialog, renderTrain } from './mealtrain.js';
import { MEAL_TRAINS_ON } from '../features.js';
import { copyToGroup, inMyBox, pickDestination } from './copy_to.js';
import { addFieldsToFamily, sharedMarksNow } from './family_box.js';
import { copiedFields, sharedCountsByOwner, groupMarkKey, marksFrom, marksEmpty } from '../family_box.js';
import { memberTable } from './members.js';
import { renderBoxFinder } from './box_finder.js';
import { isBlocked } from '../safety.js';
import { designateOwnerButton } from './owner_transfer.js';
import { nameForOthers } from '../person_name.js';

const ui = { groupId: null, recipes: new Map(), recipesFor: null, recipesLoaded: false, unsub: null };

/** The group's shared recipes, kept live while its pages are open. */
function watchRecipes(gid) {
  if (ui.recipesFor === gid) return;
  ui.unsub?.();
  ui.recipes = new Map();
  ui.recipesLoaded = false;
  ui.recipesFor = gid;
  ui.unsub = watchGroupRecipes(gid, (docs) => { ui.recipes = docs; ui.recipesLoaded = true; changed(); }, () => {});
}

// Sign-out ends the listener (the rules refuse it), so the next sign-in on this tab must start a new one, and must not
// be shown the last person's list.
onUserChange(() => {
  ui.unsub?.();
  Object.assign(ui, { recipes: new Map(), recipesFor: null, recipesLoaded: false, unsub: null });
});

/** The group's recipes without those of anyone you blocked (the app's GroupsRepository.setBlocked hides them). */
function visibleRecipes() {
  return [...ui.recipes.values()].filter((r) => !isBlocked(r.ownerUid));
}

/** A Cooking Class's shared recipes for a cookbook (Todd, 2026-12-01: groups make cookbooks too): starts watching
 *  them if need be; the page redraws when they arrive. */
export function groupRecipesNow(gid) {
  watchRecipes(gid);
  return { loaded: ui.recipesLoaded, recipes: visibleRecipes() };
}

/** The name the group sees (core PersonNames: first name or "A Coquina cook", never part of the email). */
function myName() {
  return nameForOthers(state.user);
}

const plainMessage = (e) => String(e?.message || '').replace(/^.*?:\s*/, '');

/** One code box for every invite: a family's first, then a group's. */
export async function joinWithCode(raw, kind = null) {
  const code = normalizeInviteCode(raw);
  if (!code) { toast('An invite code is 8 letters and numbers with a hyphen in the middle, like ABCD-2345.'); return false; }
  if (familyEnabled && kind !== 'group') {
    try {
      const res = await call('joinFamily', { code });
      toast(res.alreadyMember ? `You're already in ${res.name}.` : `Welcome to ${res.name}!`);
      // A friend group shares only recipes: no plan or list to bring along.
      if (res.kind === 'friends') { location.hash = `#/friends/${encodeURIComponent(res.familyId)}`; return true; }
      if (!res.alreadyMember) offerMerge(res.familyId);
      // Recipes, Plan and Pantry show the family just joined (the place switcher, places.js), as in the app.
      pickPlace('family');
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
      pickPlace('family');
      toast(`${name} is ready. Invite someone next.`);
      location.hash = '#/family';
    } else if (kind === 'friends') {
      const res = await call('createFamily', { name, kind: 'friends' });
      toast(`${name} is ready. Invite someone, then add recipes from your box.`);
      location.hash = `#/friendgroup/${encodeURIComponent(res.familyId)}`;
    } else {
      const id = await createGroup(name, { uid: uid(), name: myName(), photoUrl: state.user?.photoURL || null });
      toast(`${name} is ready. Share its invite code.`);
      location.hash = `#/groups/${encodeURIComponent(id)}`;
    }
  } catch (e) {
    toast(plainMessage(e) || "Couldn't create it. Try again in a minute.");
  }
}

/** In-app invites to you (2026-12-01): Join (the same join as a typed code, then the invite is cleared) or No thanks. */
function invitesPanel() {
  const gi = state.invites?.groups || [];
  const fi = familyEnabled ? (state.invites?.family || []) : [];
  if (!gi.length && !fi.length) return null;
  const row = (text, note, join, no) => h('li',
    h('span', h('strong', text), note ? h('span.muted.small', ` ${note}`) : null),
    h('span.row', h('button.btn.small', { onclick: join }, 'Join'), h('button.btn.ghost.small', { onclick: no }, 'No thanks')));
  return h('section.panel', h('h2', 'Invites for you'),
    h('ul.invites', [
      ...fi.map((i) => i.kind === 'friends' ? row(`${i.fromName || 'Someone'} invited you to their friend group, ${i.familyName || 'a group'}`,
        'A friend group shares one recipe box. Your meal plan and grocery list stay your own.',
        async () => { if (await joinWithCode(i.code)) dismissInvite('familyInvitesTo', i.id).catch(() => {}); },
        () => dismissInvite('familyInvitesTo', i.id).catch(() => toast("Couldn't clear it. Try again."))) : row(`${i.fromName || 'Someone'} invited you to their family, ${i.familyName || 'a family'}`,
        'A family shares one meal plan and one grocery list. You keep your own recipes.',
        async () => { if (await joinWithCode(i.code)) dismissInvite('familyInvitesTo', i.id).catch(() => {}); },
        () => dismissInvite('familyInvitesTo', i.id).catch(() => toast("Couldn't clear it. Try again.")))),
      ...gi.map((i) => row(`${i.fromName || 'Someone'} invited you to ${i.groupName || 'a group'}`, null,
        async () => { if (await joinWithCode(i.code, 'group')) dismissInvite('groupInvites', i.id).catch(() => {}); },
        () => dismissInvite('groupInvites', i.id).catch(() => toast("Couldn't clear it. Try again.")))),
    ]));
}

/** "Invite someone in Coquina": people you already share a group or family with, and anyone by email. */
export function inviteInAppSection({ people, inviteOne, inviteEmail, note }) {
  const email = h('input', { type: 'email', placeholder: 'name@example.com', 'aria-label': 'Their email', autocapitalize: 'none', autocomplete: 'off', maxlength: 254 });
  const out = h('p.muted.small', note);
  const say = (m) => { out.textContent = m; };
  return h('div.invite-in-app',
    h('h3', 'Invite someone in Coquina'),
    people.length ? h('ul.members', people.map((p) => h('li',
      h('span.avatar', (p.name || '?')[0].toUpperCase()), h('span.member-name', p.name),
      h('button.btn.ghost.small', {
        onclick: async (e) => {
          const b = e.currentTarget;
          b.disabled = true;
          try { await inviteOne(p.uid); say(`Invited ${p.name}. They'll see it in Coquina under Groups.`); } catch (err) { say(plainMessage(err) || "Couldn't send that invite."); }
          b.disabled = false;
        },
      }, 'Invite')))) : null,
    h('form.addbar', {
      onsubmit: async (e) => {
        e.preventDefault();
        const v = email.value.trim();
        if (!looksLikeEmail(v)) { say("That email doesn't look right."); return; }
        const btn = e.currentTarget.querySelector('button');
        btn.disabled = true;
        try { await inviteEmail(v); email.value = ''; say(emailInviteSent(v)); } catch (err) { say(plainMessage(err) || "Couldn't send that invite."); }
        btn.disabled = false;
      },
    }, email, h('button.btn', { type: 'submit' }, 'Invite by email')),
    out);
}

function familyCard() {
  if (!familyEnabled) return null;
  const f = state.family;
  if (state.familyId && f) {
    const n = (f.memberUids || []).length;
    return h('a.group-card.family', { href: '#/family' },
      h('span.gc-kind', 'Family'),
      h('strong.gc-name', f.name || 'Family'),
      h('span.muted', `${n} member${n === 1 ? '' : 's'} · ${familySyncsNow(f) ? 'sharing one meal plan and grocery list' : syncUntilMs(f) != null ? 'family sync paused' : 'sharing starts once someone has a feature pack'}`));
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
  // One shared recipe on the recipe page (Todd, 2026-12-01), with your vote and everyone else's at the bottom.
  if (arg && arg !== 'join' && rest[0] === 'recipe' && rest[1]) {
    const g = state.groups?.get(arg);
    if (!g) { add(main, h('p.crumb', h('a', { href: '#/groups' }, '← Groups')), h('div.empty', state.loaded.groups ? "You're not in that group." : 'Loading…')); return; }
    watchRecipes(arg);
    return renderGroupRecipe(main, g, rest[1], ui.recipes, ui.recipesLoaded, (r) => copyShared(arg, r));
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
    invitesPanel(),
    familyCard(),
    h('h2.groups-head', 'Your groups'),
    groups.length || friends.length ? h('div.group-list',
      friends.map((g) => {
        const n = (g.memberUids || []).length;
        return h('a.group-card', { href: `#/friendgroup/${encodeURIComponent(g.id)}` },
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
  watchRecipes(gid);
  const owner = g.ownerUid === uid();
  const members = Object.entries(g.members || {}).map(([id, m]) => ({ id, ...m }))
    .sort((a, b) => (a.role === 'owner' ? -1 : 0) - (b.role === 'owner' ? -1 : 0) || (a.name || '').localeCompare(b.name || ''));
  const shared = [...ui.recipes.values()].sort((a, b) => (a.title || '').localeCompare(b.title || ''));
  // Todd (2026-12-01): "show the number of recipes they added to the group" (shared by each member; none until loaded).
  const counts = ui.recipesLoaded ? sharedCountsByOwner(shared) : null;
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
      }, 'Make a new code') : null,
      // 2026-12-01: invite inside Coquina (the server refuses without a live code, so only then).
      pretty ? inviteInAppSection({
        people: invitablePeople([...(state.groups?.values() || [])].filter((o) => o.id !== g.id), state.family, g.memberUids || [], uid()),
        inviteOne: (toUid) => call('inviteToGroup', { groupId: g.id, toUid }),
        inviteEmail: (email) => call('inviteByEmail', { groupId: g.id, email }),
        note: 'They see the invite on their Groups page, here or in the app, with Join or No thanks.',
      }) : null),
    // Todd (2026-12-01): the recipes live under the group's pill on Recipes; this page is only the group itself.
    h('p.muted', `${shared.length} shared recipe${shared.length === 1 ? '' : 's'}: `,
      h('a', { href: `#/grouprecipes/${encodeURIComponent(gid)}` }, `see them under Recipes`), '.'),
    // Only the class's teacher adds recipes (Todd, 2026-12-02); Designate owner hands that on.
    canAddToClass(g, uid())
      ? h('div.row', h('button.btn.small', { type: 'button', onclick: () => shareRecipesDialog(g) }, 'Share recipes'))
      : h('p.muted.teacher-only', TEACHER_ONLY),
    MEAL_TRAINS_ON ? groupTrainsSection(g) : null,
    h('section.panel', h('h2', `Members (${members.length})`),
      // Todd (2026-12-02): the recipes each member shared into the group, in one column every member lines up in.
      memberTable(members.map((m) => ({
        id: m.id, name: m.name,
        badges: [m.role === 'owner' ? '· runs the group' : null, m.id === uid() ? '(you)' : null],
        actions: [m.id === g.ownerUid ? designateOwnerButton({ kind: 'class', groupId: g.id, members, ownerUid: g.ownerUid, me: uid() }) : null,
          owner && m.id !== uid() ? h('button.btn.ghost.small.danger-text', { type: 'button', onclick: () => removeMember(g, m) }, 'Remove') : null],
      })), counts)),
    h('section.panel',
      owner
        ? (members.length <= 1
          ? h('button.btn.ghost.danger-text', { onclick: () => removeGroup(g) }, 'Delete this group')
          : h('p.muted', 'You run this group, so it stays while others are in it. Members can leave any time. To leave it yourself, use Designate owner next to your name first.'))
        : h('button.btn.ghost.danger-text', { onclick: () => leave(g) }, `Leave ${g.name || 'the group'}`)));
}

async function copy(text) {
  try { await navigator.clipboard.writeText(text); toast('Copied'); } catch { toast(text, { ms: 10000 }); }
}

/** #/grouprecipes/<gid> (Todd, 2026-12-01: "on group recipes, don't show any of the settings stuff, that should stay on
 * group page"): a Cooking Class's shared recipes under its pill, with nothing about the group itself. */
const gr = { q: '' };
export function renderGroupRecipes(main, gid) {
  const g = state.groups?.get(gid);
  if (!g) {
    add(main, boxPills(gid), h('div.empty', state.loaded.groups ? "You're not in that group." : 'Loading…'));
    return;
  }
  watchRecipes(gid);
  const votes = myClassVotes(gid, uid(), [...ui.recipes.keys()]);
  const marks = sharedMarksNow();
  const all = visibleRecipes().map((r) => classTile(r, marks.get(groupMarkKey(gid, r.id)), votes.get(r.id)));
  // The same Recipes screen as My box and the family box (box_finder.js); a group's recipes are whole recipes, so every
  // filter reads them as they are, with your own stars and heart laid over them.
  renderBoxFinder(main, {
    boxKey: gid, recipes: all, loaded: ui.recipesLoaded, loading: 'Loading…',
    empty: canAddToClass(g, uid()) ? 'Nothing shared yet. Use + to add a recipe here, or share one from the app.' : `Nothing here yet. ${TEACHER_ONLY}`,
    card: (t) => {
      const r = t._doc;
      // Todd (2026-12-02): a long press (or right-click, the menu key, Shift+F10) is Add to day, as the app's long press
      // on a tile; offered where its page offers Add to meal plan (your own shared recipe, or while in a family).
      const mayPlan = (r.ownerUid === uid() && state.recipes.has(r.id)) || inFamilyShare();
      const wrap = (el) => (mayPlan ? planOnHold(el, () => ({ ...r, id: r.id })) : el);
      return wrap(h('div.card-wrap',
        h('a.card', { href: `#/groups/${encodeURIComponent(gid)}/recipe/${encodeURIComponent(r.id)}` },
          photoInto(h('div.card-photo'), r),
          h('div.card-text',
            h('div.card-title', { title: r.title || '' }, r.title || 'Untitled'),
            // Your heart and stars (your vote), as on My box's cards and the app's tiles.
            h('div.card-meta', t.favorite ? h('span.fav', { title: 'Favorite' }, '♥') : null,
              t.rating ? h('span.stars', { title: 'Your vote' }, '★'.repeat(t.rating)) : null,
              h('span', r.ownerUid === uid() ? 'yours' : (r.ownerName || '')),
              h('button.btn.ghost.small', { type: 'button', onclick: (e) => { e.preventDefault(); e.stopPropagation(); copyShared(gid, r); } }, 'Copy to…'))))));
    },
    // Groups make cookbooks too (Todd, 2026-12-01): any member, from the whole box or one tag.
    tools: [all.length ? h('a.btn.ghost.small', { href: `#/cookbook?box=${encodeURIComponent(`group:${gid}`)}` }, 'Make a cookbook') : null],
  });
}

/** The owner takes someone out (the app's words): they stop seeing the group and need a new code to come back. */
async function removeMember(g, m) {
  const name = m.name || 'this member';
  if (!(await confirmDialog(`Remove ${name}?`, "They'll stop seeing the group's box. They can rejoin only with a new invite code.", 'Remove', true))) return;
  try { await removeClassMember(g, m.id, uid()); toast(`${name} was removed.`); } catch { toast("Couldn't remove them. Try again."); }
}

/** Share recipes (the app's ShareRecipesScreen): pick recipes of yours the group doesn't have yet; each goes in as a
 *  copy shared by you. */
async function shareRecipesDialog(g) {
  if (!canAddToClass(g, uid())) return toast(TEACHER_ONLY);
  const mine = notYetShared(recipeList(), [...(ui.recipesFor === g.id ? ui.recipes.values() : [])]);
  const picked = new Set();
  const ids = await dialog(`Share with ${g.name || 'the group'}`, (close) => {
    if (!mine.length) return h('p', 'Every recipe of yours is already in this group.');
    const q = h('input.search', { type: 'search', placeholder: 'Search your recipes', 'aria-label': 'Search your recipes' });
    const list = h('div.pick-list.share-list');
    const go = h('button.btn', { type: 'button', disabled: true, onclick: () => close([...picked]) }, 'Share');
    const toggleAll = h('button.btn.ghost.small', { type: 'button' });
    const sync = () => {
      go.disabled = picked.size === 0;
      go.textContent = picked.size ? `Share ${picked.size}` : 'Share';
      toggleAll.textContent = picked.size === mine.length ? 'Select none' : 'Select all';
    };
    const draw = () => {
      const w = q.value.trim().toLowerCase();
      list.replaceChildren(...mine.filter((r) => !w || String(r.title || '').toLowerCase().includes(w)).map((r) =>
        h('label.check.share-row', h('input', { type: 'checkbox', checked: picked.has(r.id), onchange: (e) => {
          if (e.currentTarget.checked) picked.add(r.id); else picked.delete(r.id);
          sync();
        } }), h('span', r.title || 'Untitled'))));
    };
    toggleAll.onclick = () => {
      if (picked.size === mine.length) picked.clear(); else for (const r of mine) picked.add(r.id);
      draw();
      sync();
    };
    q.addEventListener('input', draw);
    draw();
    sync();
    return h('div.form',
      h('p.muted', 'The group gets a copy. Your favorite, notes and rating stay yours.'),
      h('div.row.between.wrap', q, toggleAll), list,
      h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), go));
  });
  if (!ids || !ids.length) return;
  const chosen = mine.filter((r) => ids.includes(r.id));
  try {
    const n = await shareToClass(g.id, chosen, { ownerUid: uid(), ownerName: myName(), existing: ui.recipesFor === g.id ? ui.recipes : new Map() });
    toast(`Shared ${n} recipe${n === 1 ? '' : 's'} with "${g.name || 'the group'}".`);
  } catch (e) {
    toast(e?.message === TEACHER_ONLY ? TEACHER_ONLY : "Couldn't share them. Check your connection and try again.");
  }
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

/** Copy to… (Todd, 2026-12-01; was Save to my box): My box, the family box or another group. Skips a box that
 * already has it; the family box goes through Add, so the owner approves a member's copy. */
async function copyShared(gid, r) {
  const key = await pickDestination({ group: gid });
  if (!key) return;
  try {
    if (key === 'mine') {
      if (inMyBox(r)) toast('My box already has this recipe, so it was skipped.');
      else await saveToBox(gid, r);
    } else if (key === 'family' || key.startsWith('friends:')) {
      // As it stands, with the class copy's Tidy up flags (2026-12-02).
      toast(await addFieldsToFamily([copiedFields(r, Date.now())], null, key === 'family' ? null : key.slice('friends:'.length)));
    } else {
      toast(await copyToGroup(key.slice('group:'.length), r));
    }
  } catch {
    toast("Couldn't copy it. Check your connection.");
  }
}

/** A group's shared copy into the person's own box, as a new recipe: exactly as it stands, with its Tidy up flags
 *  (Todd, 2026-12-02: "pull flags and everything as-is"), and your own marks on it (your vote as the stars, your face,
 *  heart and notes), as the app's Copy to > My box makes it. */
async function saveToBox(gid, r) {
  try {
    const [mark, vote] = await Promise.all([readSharedMark(uid(), groupMarkKey(gid, r.id)), readGroupVote(gid, r.id, uid())]);
    const marks = { ...marksFrom(mark), rating: vote };
    const f = copiedFields(r, Date.now(), { marks: marksEmpty(marks) ? null : marks });
    const id = await createDoc(uid(), 'recipes', f);
    toast(`Copied "${r.title}" to My box`, { action: 'Open', onAction: () => { location.hash = `#/recipe/${encodeURIComponent(id)}`; } });
  } catch {
    toast("Couldn't save it. Check your connection.");
  }
}
