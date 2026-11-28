// Family: one shared meal plan, grocery list and meal wishes; everyone keeps their own account and recipe box.
// Flat by design (Todd): no roles; anyone invites, edits, removes a member; anyone leaves. Membership changes go
// through the app's callables (createFamily, familyInvite, joinFamily, leaveFamily, familyStatus); the web never
// writes membership itself. See coquina_flutter\.claude\handover.md "Family data model for web".
import { h, add, toast, confirmDialog, dialog } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { renderGroups } from './groups.js';
import { call, renameFamily, createDoc, shareRecipe, photoUrlOf } from '../firebase.js';
import { normalizeInviteCode, todayEpochDay, newPlanFields, newGroceryFields, recipeSnapshot } from '../model.js';

const ui = { invite: null, busy: false };

function errText(e, fallback) {
  const m = String(e?.message || '');
  // The callables send plain-English messages for the cases a person can act on.
  if (/expired|already in a family|20 members|not found|invite/i.test(m)) return m.replace(/^.*?:\s*/, '');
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
      const f = newGroceryFields({ name: g.name, sortOrder: order++ });
      Object.assign(f, { key: g.key, name: g.name, amount: g.amount ?? null, unit: g.unit ?? null, unitText: g.unitText ?? null,
        category: g.category || 'OTHER', fromRecipes: g.fromRecipes || [], manual: !!g.manual, pantryNote: g.pantryNote ?? null,
        sources: g.sources || [] });
      await createDoc(base, 'grocery', f);
    }
    toast("Added to the family's plan and list.");
  } catch {
    toast("Couldn't copy everything. You can add the rest by hand.");
  }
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
    f.entitled === true ? null : h('div.banner.soft', { role: 'note' },
      'Family sharing starts once someone in the family has a Coquina feature pack. Until then, everyone keeps their own plan and list.'),
    h('section.panel',
      h('h2', 'Invite someone'),
      h('p.muted', 'Anyone in the family can invite. Each person signs in with their own Google or Apple account.'),
      h('button.btn', {
        onclick: async (e) => {
          e.currentTarget.disabled = true;
          try { ui.invite = await call('familyInvite', {}); drawInvite(); } catch (err) { toast(errText(err, "Couldn't make an invite. Try again.")); }
          e.currentTarget.disabled = false;
        },
      }, ui.invite ? 'Make a new invite' : 'Make an invite'),
      inviteBox),
    h('section.panel',
      h('h2', `Members (${members.length})`),
      h('ul.members', members.map((m) => h('li',
        h('span.avatar', (m.name || '?')[0].toUpperCase()),
        h('span', m.name || 'Member', m.id === uid() ? h('span.muted', ' (you)') : null),
        m.id === uid() ? null : h('button.btn.ghost.small', { onclick: () => removeMember(m) }, 'Remove'))))),
    h('section.panel',
      h('h2', 'Leave the family'),
      h('p.muted', 'Your own meal plan and grocery list come back as they were. The family keeps its plan and list.'),
      h('button.btn.ghost.danger-text', { onclick: () => leave(f, members.length) }, `Leave ${f.name || 'the family'}`)));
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
  try {
    await call('leaveFamily', {});
    ui.invite = null;
    toast('You left the family. Your own plan and list are back.');
    changed();
  } catch (e) {
    toast(errText(e, "Couldn't leave right now. Try again."));
  }
}
