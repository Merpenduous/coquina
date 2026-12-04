// Copy to… (Todd, 2026-12-01; twin of coquina-app CopyTo.tsx): "Pull into my box" and "Save to my box" became one
// button that asks where: My box, the family box and each of your groups, leaving out the box you're looking at.
// Always a copy, never a move. A box that already has the recipe (the family box's rule: same title and source
// address, else same title and ingredient names) is skipped, and says so. The family box goes through the same
// addToFamilyBox call as Add, so the owner still approves what a member sends. A group gets a copy shared by you,
// with only a web photo (as the app shares one). Todd (2026-12-02): "pulls into or from your own box should pull flags
// and everything as-is (keep original, keep changes)": every copy is the recipe as it stands (family_box.js
// copiedFields), with its Tidy up flags.
import { h, dialog } from '../dom.js';
import { state, uid, friendGroupList, hiddenFeatures } from '../store.js';
import { pushFields, watchGroupRecipes } from '../firebase.js';
import { newId } from '../model.js';
import { fingerprint, copiedFields } from '../family_box.js';
import { groupShareFields } from '../recipe_page.js';
import { nameForOthers } from '../person_name.js';
import { canAddToClass, maySendToClass, TEACHER_ONLY } from '../class_share.js';

/** Where a copy can go, leaving out [here] ('mine' | 'family' | {group: id} | {friends: id}). */
export function copyDestinations(here) {
  const out = [];
  if (here !== 'mine') out.push({ key: 'mine', label: 'My box' });
  // Experience hiding Groups: only My box (a shared box's page still works from a direct link).
  if (hiddenFeatures().has('groups')) return out;
  if (state.familyId && state.family && here !== 'family') out.push({ key: 'family', label: 'Family box' });
  // Friend Groups (2026-12-01): each one's shared box.
  for (const g of friendGroupList()) if (typeof here === 'string' || here.friends !== g.id) out.push({ key: `friends:${g.id}`, label: g.name || 'Friend group' });
  const groups = [...(state.groups?.values() || [])].sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  // A Cooking Class only for its teacher (Todd, 2026-12-02: adding to a class is teacher only).
  for (const g of groups) if ((typeof here === 'string' || here.group !== g.id) && canAddToClass(g, uid())) out.push({ key: `group:${g.id}`, label: g.name || 'Group' });
  return out;
}

/** Asks where; resolves to a destination key, or null when closed. */
export function pickDestination(here) {
  const list = copyDestinations(here);
  return dialog('Copy to', (close) => h('div.copy-to',
    list.length ? h('div.pick-list', list.map((d) => h('button.pick', { type: 'button', onclick: () => close(d.key) }, d.label)))
      : h('p.muted', 'There is nowhere else to copy it. Join a family or a group first.')));
}

/** The person's own boxes already have it? */
export function inMyBox(fields) {
  const fp = fingerprint(fields);
  return [...state.recipes.values()].some((x) => fingerprint(x) === fp);
}

function groupRecipesOnce(gid) {
  return new Promise((resolve) => {
    let unsub = null;
    let done = false;
    const finish = (m) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      unsub?.();
      resolve(m);
    };
    const timer = setTimeout(() => finish(new Map()), 6000);
    unsub = watchGroupRecipes(gid, (docs) => finish(docs), () => finish(new Map()));
    if (done) unsub?.();
  });
}

/** The name the group sees (core PersonNames: first name or "A Coquina cook", never part of the email). */
function myName() {
  return nameForOthers(state.user);
}

/**
 * Your own recipe [r] shared to Cooking Class [gid] (the app's copyRecipeTo with own = true): the group's copy keeps
 * the recipe's id, so sharing it again updates that copy (and the group recipe page offers Edit), and it is skipped
 * only when ANOTHER recipe there is the same one. Returns what to tell the person.
 */
export async function shareOwnToGroup(gid, r) {
  const name = state.groups?.get(gid)?.name || 'the group';
  const fp = fingerprint(r);
  const there = await groupRecipesOnce(gid);
  if (!maySendToClass(state.groups?.get(gid), uid(), r.id, there)) return TEACHER_ONLY;
  if ([...there.values()].some((x) => x.id !== r.id && fingerprint(x) === fp)) return `${name} already has this recipe, so it was skipped.`;
  await pushFields(`groups/${gid}`, 'recipes', r.id, groupShareFields(r, { ownerUid: uid(), ownerName: myName(), now: Date.now() }));
  return `Copied to ${name}.`;
}

/** A copy of [fields] (a recipe's fields from anywhere) shared to group [gid], with Tidy up flags [tidy] (else the
 *  recipe's own `tidy`). Returns what to tell the person. */
export async function copyToGroup(gid, fields, tidy) {
  const name = state.groups?.get(gid)?.name || 'the group';
  if (!canAddToClass(state.groups?.get(gid), uid())) return TEACHER_ONLY;
  const fp = fingerprint(fields);
  const there = await groupRecipesOnce(gid);
  if ([...there.values()].some((x) => fingerprint(x) === fp)) return `${name} already has this recipe, so it was skipped.`;
  const now = Date.now();
  const f = copiedFields(fields, now, { tidy });
  delete f.photoRef; // a group never carries a backed-up photo (members couldn't read it), as in the app's GroupDocs
  await pushFields(`groups/${gid}`, 'recipes', newId(), { ...f, ownerUid: uid(), ownerName: myName(), sharedAt: now });
  return `Copied to ${name}.`;
}
