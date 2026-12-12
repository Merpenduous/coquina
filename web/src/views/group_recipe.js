// One Cooking Class recipe (#/groups/<gid>/recipe/<id>, Todd 2026-12-01: "yes" to group recipe pages with voting, the
// same way as the family recipe page). The app's GroupRecipeScreen: the recipe page itself (recipePage with a host),
// where your stars are your vote in the group (groups/{g}/recipes/{id}/ratings/{uid} {stars, at}), your face, heart
// and notes are your own (users/{uid}/sharedMarks/g_<gid>_<id>, the app's SharedMarks), and everyone else's votes,
// faces and hearts sit at the bottom (ratings + boxMarks). Stars, face and heart also go to setBoxMarks (never notes).
import { h, add, toast, confirmDialog } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { onUserChange } from '../user_resets.js';
import { call, pushFields, watchSharedMark, saveSharedMark, watchGroupRatings, setGroupVote } from '../firebase.js';
import { groupMarkKey, NO_MARKS, marksFrom, marksEmpty, othersFrom, groupOthers, groupAverage } from '../family_box.js';
import { recipePage, editRecipeDialog } from './recipe.js';
import { photoInto } from './box.js';
import { ContentReports } from '@coquina/core-src/safety/safety';
import { reportDialog, confirmBlock, isBlocked } from '../safety.js';

const mine = { key: null, unsub: null, marks: NO_MARKS };
const votes = { at: null, unsub: null, map: new Map(), loaded: false };
const shared = new Map(); // `${gid}/${id}` -> null (loading) | boxMarks rows

function watchMine(key) {
  if (mine.key === key) return;
  mine.unsub?.();
  Object.assign(mine, { key, unsub: null, marks: NO_MARKS });
  if (!uid()) return;
  mine.unsub = watchSharedMark(uid(), key, (data) => {
    if (mine.key !== key) return;
    mine.marks = marksFrom(data);
    changed();
  });
}

// Someone else signing in on this browser starts clean: not the last person's private marks (2026-12-12).
onUserChange(() => {
  mine.unsub?.();
  Object.assign(mine, { key: null, unsub: null, marks: NO_MARKS });
  votes.unsub?.();
  Object.assign(votes, { at: null, unsub: null, map: new Map(), loaded: false });
  shared.clear();
});

function watchVotes(gid, id) {
  const at = `${gid}/${id}`;
  if (votes.at === at) return;
  votes.unsub?.();
  Object.assign(votes, { at, unsub: null, map: new Map(), loaded: false });
  votes.unsub = watchGroupRatings(gid, id, (m) => {
    if (votes.at !== at) return;
    Object.assign(votes, { map: m, loaded: true });
    changed();
  });
}

function loadShared(gid, id) {
  const at = `${gid}/${id}`;
  if (shared.has(at)) return;
  shared.set(at, null);
  call('boxMarks', { box: 'group', boxId: gid, recipeId: id })
    .then((d) => shared.set(at, othersFrom(d)), () => shared.set(at, []))
    .finally(changed);
}

/** [recipes]: the group's shared recipes (groups.js keeps them live); [copyTo](r): its Copy to…. */
export function renderGroupRecipe(main, g, id, recipes, recipesLoaded, copyTo) {
  const back = [`#/grouprecipes/${encodeURIComponent(g.id)}`, `← ${g.name || 'Group'}`];
  const r0 = recipes.get(id);
  // Someone you blocked: their shared recipes are hidden, as in the app (GroupsRepository.setBlocked).
  if (!r0 || isBlocked(r0.ownerUid)) {
    add(main, h('p.crumb', h('a', { href: back[0] }, back[1])),
      h('div.empty', recipesLoaded ? "This recipe isn't in the group any more. Whoever shared it may have taken it out." : 'Loading…'));
    return;
  }
  const me = uid();
  const key = groupMarkKey(g.id, id);
  watchMine(key);
  watchVotes(g.id, id);
  loadShared(g.id, id);
  const own = mine.key === key ? mine.marks : NO_MARKS;
  const myVote = votes.map.get(me) ?? null;
  const avg = groupAverage(votes.map);
  const isMine = r0.ownerUid === me;
  const ownCopy = isMine ? state.recipes.get(id) : null;
  const groupOwner = g.ownerUid === me;
  const groupName = g.name || 'the group';
  const names = new Map(Object.entries(g.members || {}).map(([u, m]) => [u, (m && m.name) || 'Member']));
  const rows = shared.get(`${g.id}/${id}`);
  const others = rows == null || !votes.loaded ? null : groupOthers(rows, votes.map, names, me);
  const r = { ...r0, id, rating: myVote, easeRating: own.easeRating, favorite: own.favorite, notes: own.notes, cookedCount: 0,
    photoRef: isMine ? r0.photoRef : null,
    // Your own time to make it here (Todd, 2026-12-06), as the app's SharedMarkKeys.apply.
    makeSecondsTotal: own.makeSecondsTotal || 0, makeTimedCount: own.makeTimedCount || 0 };

  const setMarks = (patch, done) => {
    const { rating, ...rest } = patch;
    let vote = myVote;
    if ('rating' in patch) {
      vote = rating ?? null;
      votes.map = new Map(votes.map);
      if (vote === null) votes.map.delete(me); else votes.map.set(me, vote);
      setGroupVote(g.id, id, me, vote).catch(() => toast("Couldn't save your vote. Check your connection and try again."));
    }
    let next = own;
    if (Object.keys(rest).length) {
      next = { ...own, ...rest, rating: null };
      mine.marks = next;
      saveSharedMark(me, key, marksEmpty(next) ? null : next, 'makeSecondsTotal' in rest || 'makeTimedCount' in rest)
        .then(() => { if (done) toast(done); })
        .catch(() => toast("Couldn't save. Check your connection and try again."));
    }
    changed();
    if ('rating' in patch || 'easeRating' in patch || 'favorite' in patch) {
      call('setBoxMarks', { box: 'group', boxId: g.id, recipeId: id, rating: vote, easeRating: next.easeRating, favorite: next.favorite }).catch(() => {});
    }
  };

  const copyBtn = h('button.btn.ghost', { type: 'button', onclick: () => copyTo(r0) }, 'Copy to…');
  // The app's + menu rows for someone else's shared recipe (1.0.13, UGC): Report this recipe, Block them.
  const who = r0.ownerName || '';
  const menu = !isMine && me ? [
    ['Report this recipe', '⚑', () => reportDialog(ContentReports.of('groupRecipe', `groups/${g.id}/recipes/${id}`,
      { targetOwnerUid: r0.ownerUid || null, excerpt: r0.title || '' }), 'Report this recipe')],
    [`Block ${who || 'them'}`, '⊘', async () => { if (await confirmBlock(r0.ownerUid, who)) location.hash = back[0]; }],
  ] : [];
  recipePage(main, r, {
    back,
    photo: photoInto(h('div.hero-photo'), r, { lazy: false, use: 'page' }),
    byline: isMine ? `You shared this in ${groupName}.` : `Shared by ${r0.ownerName || 'a member'} in ${groupName}.`,
    ratingNote: avg === null ? 'Your stars are your vote in the group. No votes yet.' : `Your stars are your vote in the group. Group average ${avg.toFixed(1)}.`,
    setMarks,
    others,
    // The sharer edits their own recipe (the group's copy is it, shared); gone from their box, there is nothing to edit.
    canChange: !!ownCopy,
    canRemove: isMine || groupOwner,
    canPlan: isMine && !!ownCopy ? true : undefined,
    edit: () => editShared(g.id, id, ownCopy),
    // Simplify on this page (the app's saveSimplified): your own recipe and the group's copy of it.
    saveSimplified: (steps) => saveSimplifiedShared(g.id, id, steps),
    // Optional ingredients' switches (2026-12-07): your own recipe and the group's copy, as Simplify.
    saveIngredients: (ingredients) => saveIngredientsShared(g.id, id, ingredients),
    remove: () => takeOut(g, id, isMine),
    removeLabel: 'Take out of the group',
    actions: [copyBtn],
    menu,
  });
}

/** Edit: your own recipe in My box, and the group's copy of it with the same change. */
async function editShared(gid, id, ownCopy) {
  if (!ownCopy) return;
  const res = await editRecipeDialog(ownCopy);
  if (!res) return;
  try {
    await pushFields(uid(), 'recipes', id, { ...res, updatedAt: Date.now() });
    await pushFields(`groups/${gid}`, 'recipes', id, res);
    toast('Saved to your recipe and the group.');
  } catch (e) {
    if (!e?.handled) toast("Couldn't save. Check your connection and try again.");
  }
}

/** The app's group saveSimplified: your own recipe's simplified steps, and the group's copy with the same change. */
async function saveSimplifiedShared(gid, id, steps) {
  if (!state.recipes.get(id)) return 'Simplified here.';
  try {
    await pushFields(uid(), 'recipes', id, { simplifiedSteps: steps, updatedAt: Date.now() });
    await pushFields(`groups/${gid}`, 'recipes', id, { simplifiedSteps: steps });
    return 'Simplified steps saved to your recipe and the group.';
  } catch {
    return 'Simplified here.';
  }
}

async function saveIngredientsShared(gid, id, ingredients) {
  if (!state.recipes.get(id)) return 'Switched here only.';
  try {
    await pushFields(uid(), 'recipes', id, { ingredients, updatedAt: Date.now() });
    await pushFields(`groups/${gid}`, 'recipes', id, { ingredients });
    return null;
  } catch {
    return 'Switched here only.';
  }
}

async function takeOut(g, id, isMine) {
  const ok = await confirmDialog('Take it out of the group?', isMine ? 'It leaves the group for everyone. Your own recipe stays in My box.' : 'It leaves the group for everyone.', 'Take out', true);
  if (!ok) return;
  try {
    await pushFields(`groups/${g.id}`, 'recipes', id, { isDeleted: true });
    toast('Taken out of the group.');
    location.hash = `#/grouprecipes/${encodeURIComponent(g.id)}`;
  } catch {
    toast("Couldn't take it out. Try again.");
  }
}
