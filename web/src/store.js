// The signed-in person's data, kept live from Firestore. Screens read from here and re-render on change.
//
// Family (app 1.0.29+): familyMembers/{uid} names the person's family. While they are in one AND it is entitled
// (families/{fid}.entitled), the plan, grocery list and meal wishes are the family's (families/{fid}/...); otherwise
// the personal users/{uid}/plan|grocery. The recipe box is always personal.
import { Experience } from '@coquina/core-src/settings/experience';
import { runUserResets } from './user_resets.js';
import {
  watchCollection, watchDoc, familyEnabled, call, watchGroups, onSyncRefused, watchEntitlement, setLocalMode, onLocalMode,
  probeCloudSync, moveLocalToCloud, localModeUid, watchAdvanced, watchStores, watchInvites,
} from './firebase.js';
import { hasLocal } from './localstore.js';
import { familySyncsNow } from './model.js';
import { storesFromDoc } from './stores_sync.js';
import { toast } from './dom.js';

export const state = {
  user: null,
  recipes: new Map(),
  plan: new Map(),
  grocery: new Map(),
  pantry: new Map(), // users/{uid}/pantry (always the person's own, as on the phone): the grocery list's "At home"
  // Family pantry (Todd, 2026-12-01: "family should share a pantry (you should switch between 'Me' and 'Family' in
  // pantry)"): families/{fid}/pantry, read while plan and grocery are the family's (it is entitled), as the phone.
  familyPantry: new Map(),
  wishes: new Map(),
  groups: new Map(), // groups/{g} the person is in (cooking classes)
  invites: { groups: [], family: [] }, // in-app invites to the person (groupInvites, familyInvitesTo), 2026-12-01
  familyRecipes: new Map(), // families/{fid}/recipes: snapshots shared by members, by their box id
  loaded: { recipes: false, plan: false, grocery: false, family: false, friendGroups: false },
  error: null,
  // Cloud sync needs a pack (server rule): true once the server refused a save of the person's own data and the
  // ledger shows no pack. The page then works view-only for recipes, plan, pantry and grocery.
  syncBlocked: false,
  entitled: null, // from users/{uid}/entitlements/actions; null = unknown (family-allowlist accounts read as false here)
  advanced: null, // users/{uid}/settings/advanced (the account's Advanced features switches); null = not set (all on)
  // Todd (2026-12-01, "is there a reason stores aren't setup-able in web?"): users/{uid}/settings/stores, the stores
  // the app and this site share (src/stores_sync.js storesFromDoc); null = not read yet.
  stores: null,
  // "Saved in this browser" (Todd, 2026-11-30): true while the person's own recipes, plan and grocery list save in this
  // browser because the server's sync gate refuses them (no pack). Moves up to the account once a pack arrives.
  browserSaving: false,
  familyId: null,
  familyIds: [], // app 1.0.41+: every family the person is in (familyMembers/{uid}.familyIds); familyId is the current one
  familyNames: new Map(), // family id -> name, for the Me | Family toggle
  family: null, // families/{fid} data
  // Friend Groups (Todd, 2026-12-01): families/{fid} docs with kind 'friends' that share only a recipe box. They are
  // listed in familyMembers/{uid}.friendGroupIds, never become the current family, and never touch plan or grocery.
  friendGroupIds: [],
  friendGroups: new Map(), // fid -> families/{fid} data, live
  space: null, // 'users/{uid}' or 'families/{fid}': where plan and grocery live right now
  // 'families/{fid}' while the person's family shares (it is entitled), whichever plan shows: the family's meal wishes,
  // recipe snapshots and pantry are read from here (2026-12-02: the place switcher can show your own plan and list
  // while you stay in the family); null otherwise.
  familyShare: null,
};

const listeners = new Set();
let unsubs = [];
let spaceUnsubs = [];
let shareUnsubs = [];
let pending = false;

export function onStateChange(fn) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

export function changed() {
  if (pending) return;
  pending = true;
  queueMicrotask(() => {
    pending = false;
    for (const fn of listeners) fn();
  });
}

const errorText = (e) => (e?.code === 'permission-denied'
  ? 'The server refused to show some of your data. Try signing out and in again.'
  : "Couldn't reach Coquina's server. Check your connection; the page will catch up.");

/** Points plan / grocery at [space] (re-subscribing only when it really changes). */
function useSpace(space) {
  if (space === state.space) return;
  for (const u of spaceUnsubs) u();
  spaceUnsubs = [];
  state.space = space;
  state.plan = new Map();
  state.grocery = new Map();
  state.loaded.plan = false;
  state.loaded.grocery = false;
  if (!space) { changed(); return; }
  for (const seg of ['plan', 'grocery']) {
    spaceUnsubs.push(watchCollection(space, seg, (docs) => {
      state[seg] = docs;
      state.loaded[seg] = true;
      changed();
    }, (e) => { state.error = errorText(e); changed(); }));
  }
  changed();
}

/** Points the family's meal wishes, recipe snapshots and pantry at [share] ('families/{fid}' or null). */
function useFamilyShare(share) {
  if (share === state.familyShare) return;
  for (const u of shareUnsubs) u();
  shareUnsubs = [];
  state.familyShare = share;
  state.wishes = new Map();
  state.familyRecipes = new Map();
  state.familyPantry = new Map();
  if (!share) { changed(); return; }
  const key = { mealWishes: 'wishes', recipes: 'familyRecipes', pantry: 'familyPantry' };
  for (const seg of ['mealWishes', 'recipes', 'pantry']) {
    shareUnsubs.push(watchCollection(share, seg, (docs) => {
      state[key[seg]] = docs;
      changed();
    }, (e) => { state.error = errorText(e); changed(); }));
  }
  changed();
}

// Which plan and list show (Todd, 2026-12-02: one place switcher for Recipes, Plan and Pantry; places.js): the
// family's for the place Family, the person's own for anything else, without changing the account's current family.
let planSideOf = () => 'family';
/** places.js tells the store how to read the place picked ('me' | 'family'). */
export function setPlanSideSource(fn) {
  planSideOf = fn;
}
/** The place picked changed: plan and list follow. */
export function refreshSpace() {
  pickSpace();
}

function pickSpace() {
  if (!state.user) { useFamilyShare(null); return useSpace(null); }
  // 2026-12-02: and its 12-month window (families/{fid}.syncUntil) not over, even before familyStatus has rewritten it.
  const shared = familyEnabled && state.familyId && familySyncsNow(state.family)
    && (state.family.memberUids || []).includes(state.user.uid);
  const family = shared ? `families/${state.familyId}` : null;
  useFamilyShare(family);
  useSpace(family && planSideOf() === 'family' ? family : `users/${state.user.uid}`);
}

let familyDocUnsub = null;
function watchFamily(fid) {
  familyDocUnsub?.();
  familyDocUnsub = null;
  state.family = null;
  if (!fid) { state.loaded.family = true; pickSpace(); return; }
  familyDocUnsub = watchDoc(`families/${fid}`, (data) => {
    state.family = data;
    if (data?.name) state.familyNames.set(fid, data.name);
    state.loaded.family = true;
    pickSpace();
    changed();
  }, () => { state.family = null; state.loaded.family = true; pickSpace(); changed(); });
  // Recompute "is anyone entitled" on open (the app does the same); harmless if it fails.
  call('familyStatus', {}).catch(() => {});
}

const friendUnsubs = new Map(); // fid -> unsubscribe
/** Keeps one live watch per friend group the person is in, and drops the rest. */
function watchFriendGroups(ids) {
  for (const [fid, u] of friendUnsubs) {
    if (!ids.includes(fid)) { u(); friendUnsubs.delete(fid); state.friendGroups.delete(fid); }
  }
  for (const fid of ids) {
    if (friendUnsubs.has(fid)) continue;
    friendUnsubs.set(fid, watchDoc(`families/${fid}`, (data) => {
      if (data && (data.memberUids || []).includes(state.user?.uid)) state.friendGroups.set(fid, data);
      else state.friendGroups.delete(fid);
      changed();
    }, () => { state.friendGroups.delete(fid); changed(); }));
  }
  state.loaded.friendGroups = true;
}

/** The friend groups the person is in, by name. */
export function friendGroupList() {
  return [...state.friendGroups.entries()].map(([id, d]) => ({ id, ...d }))
    .sort((a, b) => (a.name || '').localeCompare(b.name || ''));
}

/** Reads a family's name once (a member may read families/{fid}). */
function loadFamilyName(id) {
  if (state.familyNames.has(id)) return;
  state.familyNames.set(id, '');
  const unsub = watchDoc(`families/${id}`, (data) => {
    unsub?.();
    if (data?.name) { state.familyNames.set(id, data.name); changed(); }
  }, () => {});
}

/**
 * Todd's change (app/web 1.0.43): "a toggle to go between family and me". The family the toggle's Family side goes
 * to: the current one, else the one last shown on this browser, else the first.
 */
export function toggleFamilyId() {
  if (state.familyId) return state.familyId;
  const last = state.user ? localStorage.getItem(`coquina.lastFamily.${state.user.uid}`) : null;
  return last && state.familyIds.includes(last) ? last : (state.familyIds[0] || null);
}

/** Switches this ACCOUNT's current family (null = just me), as the phones do; the watcher re-routes the plan and list. */
export function switchFamily(familyId) {
  return call('switchFamily', { familyId: familyId || null });
}

export function setUser(user) {
  runUserResets(); // pages forget what they held for the person before (user_resets.js)
  for (const u of unsubs) u();
  unsubs = [];
  familyDocUnsub?.();
  familyDocUnsub = null;
  state.user = user;
  state.recipes = new Map();
  state.pantry = new Map();
  state.loaded = { recipes: false, plan: false, grocery: false, family: !familyEnabled, groups: false, friendGroups: !familyEnabled };
  state.groups = new Map();
  state.invites = { groups: [], family: [] };
  state.error = null;
  state.syncBlocked = false;
  state.entitled = null;
  state.advanced = null;
  state.stores = null;
  state.browserSaving = false;
  setLocalMode(null);
  savingCheckedFor = null;
  state.familyId = null;
  state.familyIds = [];
  state.familyNames = new Map();
  state.family = null;
  watchFriendGroups([]);
  state.loaded.friendGroups = !familyEnabled;
  state.friendGroupIds = [];
  state.space = undefined;
  state.familyShare = undefined;
  useFamilyShare(null);
  useSpace(null);
  if (user) {
    unsubs.push(watchCollection(user.uid, 'recipes', (docs) => {
      state.recipes = docs;
      state.loaded.recipes = true;
      changed();
    }, (e) => { state.error = errorText(e); changed(); }));
    unsubs.push(watchCollection(user.uid, 'pantry', (docs) => {
      state.pantry = docs;
      changed();
    }, () => {}));
    unsubs.push(watchEntitlement(user.uid, (d) => {
      state.entitled = !!d && ((d.bought || 0) > 0 || (d.used || 0) > 0 || (d.balance || 0) > 0);
      if (state.entitled) state.syncBlocked = false; // bought a pack: saving works again
      chooseSaving(user.uid);
      changed();
    }));
    unsubs.push(watchAdvanced(user.uid, (d) => { state.advanced = d; changed(); }));
    unsubs.push(watchStores(user.uid, (d) => { state.stores = storesFromDoc(d); changed(); }));
    unsubs.push(watchGroups(user.uid, (groups) => { state.groups = groups; state.loaded.groups = true; changed(); },
      () => { state.loaded.groups = true; changed(); }));
    unsubs.push(watchInvites(user.uid, 'groupInvites', (l) => { state.invites = { ...state.invites, groups: l }; changed(); }));
    if (familyEnabled) {
      unsubs.push(watchInvites(user.uid, 'familyInvitesTo', (l) => { state.invites = { ...state.invites, family: l }; changed(); }));
    }
    if (familyEnabled) {
      unsubs.push(watchDoc(`familyMembers/${user.uid}`, (data) => {
        const fid = data?.familyId || null;
        state.familyIds = Array.isArray(data?.familyIds) ? data.familyIds.filter((x) => typeof x === 'string')
          : (fid ? [fid] : []);
        if (fid) localStorage.setItem(`coquina.lastFamily.${user.uid}`, fid);
        for (const id of state.familyIds) loadFamilyName(id);
        state.friendGroupIds = Array.isArray(data?.friendGroupIds) ? data.friendGroupIds.filter((x) => typeof x === 'string' && x) : [];
        watchFriendGroups(state.friendGroupIds);
        if (fid !== state.familyId || !state.loaded.family) {
          state.familyId = fid;
          watchFamily(fid);
        }
        changed();
      }, () => { state.familyId = null; watchFamily(null); changed(); }));
    } else {
      pickSpace();
    }
  }
  changed();
}

let savingCheckedFor = null;

/**
 * Where this person's own recipes, plan and grocery list save: the cloud with a pack (moving anything saved in this
 * browser up first), else this browser. A pack-less account on the family allowlist can still save to the cloud, and
 * the website can't read the allowlist, so it asks the server once (probeCloudSync).
 */
async function chooseSaving(uid) {
  if (state.entitled) {
    savingCheckedFor = uid;
    return moveUp(uid);
  }
  if (savingCheckedFor === uid) return;
  savingCheckedFor = uid;
  const cloudOk = await probeCloudSync(uid);
  if (state.user?.uid !== uid) return;
  if (cloudOk === true) return moveUp(uid);
  // Refused, or no answer (offline): keep saving here if this browser already holds their things.
  if (cloudOk === false || hasLocal(uid)) setLocalMode(uid);
}

async function moveUp(uid) {
  setLocalMode(null);
  if (!hasLocal(uid)) return;
  try {
    const n = await moveLocalToCloud(uid);
    if (n) toast(`Moved ${n} thing${n === 1 ? '' : 's'} saved in this browser to your account. They sync everywhere now.`, { ms: 8000 });
  } catch {
    toast("Couldn't move everything saved in this browser to your account yet. It's still here; Coquina will try again next time.", { ms: 8000 });
  }
}

onLocalMode((uid) => {
  state.browserSaving = !!uid && uid === state.user?.uid;
  if (state.browserSaving) state.syncBlocked = false;
  changed();
});

onSyncRefused(() => {
  if (state.syncBlocked || localModeUid()) return;
  state.syncBlocked = true;
  changed();
});

/** Saving to the person's own recipes / plan / pantry / grocery is refused by the server (no pack). */
export function viewOnly() {
  return !state.browserSaving && state.syncBlocked && !(state.space || '').startsWith('families/');
}

export function uid() {
  return state.user?.uid;
}

/** Where plan and grocery writes go right now: the person's own space or the family's. */
export function space() {
  return state.space || (state.user ? `users/${state.user.uid}` : null);
}

/** The family's id while plan and grocery are the family's, else null. */
export function familySpaceId() {
  return inFamilySpace() ? state.space.slice('families/'.length) : null;
}

export function inFamilySpace() {
  return !!state.space && state.space.startsWith('families/');
}

/** The person's family shares (wishes, snapshots, pantry), whichever plan shows. */
export function inFamilyShare() {
  return !!state.familyShare;
}

/** 'families/{fid}' while the family shares, else null: where meal wishes and recipe snapshots go. */
export function familyShare() {
  return state.familyShare || null;
}

/** The family's id while it shares, else null. */
export function familyShareId() {
  return state.familyShare ? state.familyShare.slice('families/'.length) : null;
}

// ------------------------------------------------------------------ family pantry: the place switcher's Me | Family
/** 'family' while the family's pantry is there to show (the family is entitled) and Family is the place picked
 * (places.js, Todd 2026-12-02: Recipes, Plan and Pantry show the same place); else 'me'. The Pantry page and Have
 * everything use this side's pantry. */
export function pantrySide() {
  return inFamilyShare() && planSideOf() === 'family' ? 'family' : 'me';
}

/** Where a side's pantry documents live: the person's uid (users/{uid}/pantry) or `families/{fid}`. */
export function pantryOwner(side = pantrySide()) {
  return side === 'family' && inFamilyShare() ? state.familyShare : uid();
}

/** The documents of a side's pantry (id -> data). */
export function pantryDocs(side = pantrySide()) {
  return side === 'family' && inFamilyShare() ? state.familyPantry : state.pantry;
}

/** Experience (2026-12-01): the free features this person hides (users/{uid}/settings/advanced `experience`); never
 * chosen hides nothing. The page follows it. It is changed in the app's Settings > Experience or on the website's
 * Account page (views/account.js experiencePanel); either one follows the account to the other. */
export function hiddenFeatures() {
  return Experience.parseHidden(typeof state.advanced?.experience === 'string' ? state.advanced.experience : null);
}

/** Recipes as an array. */
export function recipeList() {
  return [...state.recipes.values()];
}
