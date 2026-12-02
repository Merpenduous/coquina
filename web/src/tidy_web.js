// Tidy up's boxes on the website: one per box (My box, the family box, a Cooking Class's box), each made from the
// page's state when Tidy up is opened and kept while a run is going or waiting in its review (as the app keeps its
// tidyRuns and openBoxTidy). The logic is the app's core (tidy_core.js, loaded only on the Tidy page).
import { state, changed, uid, space } from './store.js';
import { call, callWithin, pushFields, watchFamilyBoxIndex, watchGroupRecipes } from './firebase.js';
import { webAi, webAiEverything, advancedNow } from './views/recipe_ai.js';

let core = null;
let coreFailed = false;
let coreLoading = null;
/** tidy_core.js and sql.js, once. Null until loaded. */
export function tidyCore() {
  if (core || coreLoading) return core;
  coreLoading = import('./tidy_core.js')
    .then(async (m) => {
      const SQL = await m.loadSql();
      core = { ...m, SQL };
    })
    .catch((e) => {
      console.error(e);
      coreFailed = true;
    })
    .finally(() => {
      coreLoading = null;
      changed();
    });
  return null;
}
export const tidyCoreFailed = () => coreFailed;

// ------------------------------------------------------------------------------------------------ the AI door

let ai = null; // {uid, tidyAi, everythingAi}
let authFlow = null;

function storage() {
  try { return globalThis.localStorage || null; } catch { return null; }
}

/** The signed-in person as the controllers' auth (they re-check the actions left when it changes). */
function webAuth(c) {
  authFlow ??= new c.MutableStateFlow(null);
  const me = uid() ?? null;
  if ((authFlow.value?.uid ?? null) !== me) authFlow.value = me === null ? null : { uid: me };
  return { signedInUser: authFlow };
}

/** Tidy up asks through the recipe page's gates (one consent sheet, one actions check), as the app's single cloud. */
function aiNow(c) {
  const me = uid() ?? null;
  if (ai && ai.uid === me) return ai;
  ai = { uid: me, tidyAi: c.tidyAiOn(webAi().gate, uid), everythingAi: c.tidyAiOn(webAiEverything().gate, uid) };
  return ai;
}

/** The families whose switches can turn advanced features off for this person. */
function familyDocs() {
  return [state.family, ...state.friendGroups.values()].filter(Boolean);
}

/** Advanced features on for this person: the recipe page's check (ai_core.js advancedOn). */
export const advancedOn = () => advancedNow();

/** Simplify switched off one by one (Tidy everything leaves it out). */
export function simplifyOn(c) {
  return !c.AdvancedFeatures.parse(typeof state.advanced?.off === 'string' ? state.advanced.off : '').has('simplify');
}

// ------------------------------------------------------------------------------------------------ the boxes

/** {kind: 'me'} | {kind: 'family'} | {kind: 'group', id, name}, from the page's ?box= ('family', 'group:<id>'). */
export function targetOf(param) {
  if (param === 'family' && state.familyId && state.family) return { kind: 'family', id: state.familyId };
  if (param && param.startsWith('group:')) {
    const id = param.slice('group:'.length);
    const g = state.groups?.get(id);
    if (g) return { kind: 'group', id, name: g.name || 'the group' };
    return { kind: 'missing' };
  }
  if (param) return { kind: 'missing' };
  return { kind: 'me' };
}

export const boxParam = (t) => (t.kind === 'family' ? 'family' : t.kind === 'group' ? `group:${t.id}` : null);
const keyOf = (t) => `${uid()}|${t.kind}|${t.id || ''}`;

const sessions = new Map();
let opening = 0;
/** Tidy up was opened (from a box, not from one of its own tools): its box is read again unless a run holds it. */
export function opened() {
  opening++;
}

function readyForMe() {
  return state.loaded.recipes && state.loaded.plan && state.loaded.grocery;
}

function firstSnapshot(watch) {
  return new Promise((resolve, reject) => {
    let unsub = null;
    let done = false;
    const finish = (fn, v) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      queueMicrotask(() => unsub?.());
      fn(v);
    };
    const timer = setTimeout(() => finish(reject, new Error("Couldn't read the box. Try again.")), 20000);
    unsub = watch((v) => finish(resolve, v), (e) => finish(reject, e));
  });
}

function subscribeAll(s) {
  const flows = [s.runs.organize.state, s.runs.cleanUp.state, s.runs.everything.state, s.runs.organize.doneCounts, s.runs.cleanUp.doneCounts];
  if (s.box) flows.push(s.box.state);
  if (s.sender) flows.push(s.sender.state);
  s.subs = flows.map((f) => f.subscribe(() => changed()));
}

async function closeSession(s) {
  for (const x of s.subs || []) x.close();
  try { await s.box?.close(); } catch { /* the box tried its last save */ }
  try { await s.sender?.close(); } catch { /* left queued writes are tried no more */ }
  core?.closeRuns(s.runs);
}

function busy(s) {
  return core.runsBusy(s.runs) || (s.sender && s.sender.state.value.waiting > 0);
}

function build(c, t) {
  const me = uid();
  const settings = c.settingsFor({ advancedDoc: state.advanced, families: familyDocs(), uid: me });
  const { tidyAi, everythingAi } = aiNow(c);
  const auth = webAuth(c);
  // Tidy in the background (Todd 2026-12-02): 50 or more recipes go to the server as one job for this box, as in the app.
  const background = c.backgroundOn({ raw: callWithin, uid, box: c.boxKeyOf(t), gate: webAiEverything().gate, gates: [webAi().gate],
    autoResume: t.kind === 'me' });
  if (t.kind === 'me') {
    const s = storage();
    const files = s ? c.storageFiles(s, `coquina.tidy.${me}.`) : null;
    const data = c.openMyBox({ SQL: c.SQL, uid: me, recipes: state.recipes, plan: state.plan, grocery: state.grocery, settings, files });
    const sender = new c.OutboxSender(data, { push: (owner, segment, id, fields) => pushFields(owner, segment, id, fields), planSpace: () => space() });
    const runs = c.makeRuns(data, { auth, tidyAi, everythingAi, files, dir: 'tidy', background });
    return { key: keyOf(t), target: t, settings, data, box: null, sender, runs, opening };
  }
  const source = t.kind === 'family'
    ? c.familySource({
      fid: t.id, call, me,
      isOwner: () => c.FamilyOwners.ownerOf(state.family) === uid(),
      indexEntries: async () => (await firstSnapshot((ok, bad) => watchFamilyBoxIndex(t.id, ok, bad))).flatMap((p) => (Array.isArray(p?.entries) ? p.entries : [])),
    })
    : c.groupSource({
      gid: t.id, name: t.name, me,
      docs: () => firstSnapshot((ok, bad) => watchGroupRecipes(t.id, ok, bad)),
      push: (owner, segment, id, fields) => pushFields(owner, segment, id, fields),
    });
  const made = c.openSharedBox({ SQL: c.SQL, source, settings, auth, tidyAi, everythingAi, background });
  made.started.then(() => changed(), () => changed());
  return { key: keyOf(t), target: t, settings, data: made.data, box: made.box, sender: null, runs: made.runs, opening };
}

/**
 * The box's Tidy up for [t], or null while it is being made. A new opening reads the box again (closing the old one),
 * unless a run is going or waiting in its review there.
 */
export function sessionFor(t) {
  const c = tidyCore();
  if (!c || !uid()) return null;
  if (ai && ai.uid !== uid()) forgetSessions();
  webAuth(c);
  const key = keyOf(t);
  const have = sessions.get(key);
  if (have && (have.opening === opening || busy(have))) {
    c.applyAdvanced(have.settings, { advancedDoc: state.advanced, families: familyDocs(), uid: uid() });
    return have;
  }
  if (t.kind === 'me' && !readyForMe()) return null;
  if (have) {
    sessions.delete(key);
    void closeSession(have);
  }
  const s = build(c, t);
  sessions.set(key, s);
  subscribeAll(s);
  return s;
}

/** Signing out (or another account): every box is let go. */
export function forgetSessions() {
  for (const s of sessions.values()) void closeSession(s);
  sessions.clear();
  ai = null;
}
