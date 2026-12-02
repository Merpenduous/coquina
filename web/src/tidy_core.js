// Tidy up on the website (Todd, 2026-12-02: "AI features should come to the website"): the app's own Tidy up, run in
// the browser. Everything that decides something is the phone's code (coquina-app packages/core, at coquina-core.ref):
// the recipe database and its repositories (over SQLite, here sql.js), Tidy up's apply / undo (TidyRepository), the
// duplicate finder, the per-recipe, per-tool flags (tidyMarks.ts), the Organize / Clean up / Tidy everything
// controllers (selection, "Redo recipes already tidied", the over-50 question, batching, review, apply, undo) and
// TidyAi. The asking goes through the recipe page's AI client (ai_core.js makeWebAi: the app's AiGate and
// FunctionsAiGateway over the same `aiRequest` / `getQuota` callables), so the server meters, records and limits a
// website request exactly as a phone's, and there is one consent sheet.
//
// What is the website's own here is only the plumbing around it:
//  - My box: the person's recipes (and the plan and grocery list, which Find duplicates repoints) are copied into an
//    in-memory database, signed in, so every change the core makes is queued in its sync outbox, field by field, as on
//    the phone. The outbox is then sent through the website's pushFields (one transaction a document, `_ts` stamps).
//  - The family box and a Cooking Class's box: the core's BoxTidy, as the app's cloud.ts openBoxTidy, with sources that
//    use the same callables (familyBoxExport, updateFamilyBoxRecipe, markFamilyBoxTidy) and documents (the sharer's own
//    groups/{g}/recipes copies) as the app's familySource / groupSource.
//
// Nothing in this file reads the page's state: tidy_web.js hands it what it needs, so node --test can run it.
import { DataContainer } from '@coquina/core-src/data/dataContainer';
import { RecipeDatabase } from '@coquina/core-src/data/recipeDatabase';
import { prepareRoomDatabase } from '@coquina/core-src/data/roomSchema';
import { TidyStore } from '@coquina/core-src/data/tidyStore';
import { SyncMappers } from '@coquina/core-src/data/syncOutboxWriter';
import { SettingsStore } from '@coquina/core-src/settings/settingsStore';
import { BoxTidy } from '@coquina/core-src/tidy/boxTidy';
import { OrganizeController, CleanUpController, TidyDoneStore, TidyRunFile } from '@coquina/core-src/tidy/aiTidyRun';
import { TidyEverythingController } from '@coquina/core-src/tidy/tidyEverything';
import { TidyBackground, TidyBatchClient } from '@coquina/core-src/tidy/tidyBatch';
import { aiCallable } from './ai_core.js';
import { TidyRecords } from '@coquina/core-src/tidy/tidyMarks';
import { TidyAi } from '@coquina/core-src/ai/tidyAi';
import { FunctionsAiGateway } from '@coquina/core-src/ai/functionsAiGateway';
import { AdvancedFeatures } from '@coquina/core-src/cloud/advancedFeature';
import { FamilyOwners } from '@coquina/core-src/cloud/advancedAccount';
import { FamilyBoxLists, FAMILY_TIDY_BATCH } from '@coquina/core-src/family/familyBox';
import { GroupDocs } from '@coquina/core-src/groups/groupDocs';
import { groupRecipe } from '@coquina/core-src/groups/groups';
import { MutableStateFlow } from '@coquina/core-src/kotlin/stateFlow';
import { kx } from '@coquina/core-src/kotlin/jsonElement';
import { fromFirestore, jsonToFirestoreValue } from '@coquina/core-src/sync/firestoreValues';
import { copyRecipe } from '@coquina/core-src/model/models';

// The core's screens' helpers, for views/tidy.js (one chunk, loaded only on the Tidy page).
export { DuplicateFinder, duplicateGroupKey } from '@coquina/core-src/tidy/duplicates';
export { CleanUpLogic } from '@coquina/core-src/tidy/cleanUp';
export { TidyFilters } from '@coquina/core-src/tidy/tidyFilters';
export { TidyAi, usesLeft } from '@coquina/core-src/ai/tidyAi';
export { AiQuotas, ActionCosts } from '@coquina/core-src/cloud/cloudContracts';
export { COURSE_LABELS, recipeEquals } from '@coquina/core-src/model/models';
export { batchProgressLabel, runSizeLabel, timeLeftLabel, MANY_BATCHES_MESSAGE, AiTidyController, TidyCostWords } from '@coquina/core-src/tidy/aiTidyRun';
export { EverythingPlans, EverythingStates, SIMPLIFY_LEVELS } from '@coquina/core-src/tidy/tidyEverything';
export { TIDY_CONFIRM_OVER, tidyConfirmText, TidyRecords } from '@coquina/core-src/tidy/tidyMarks';
// Tidy up's words and Tidy everything's pantry step (coquina-app#177), for tidy_home.js.
export { TidyUpWords } from '@coquina/core-src/tidy/tidyUpWords';
export { everythingPantryStep, everythingPantryStepDue, EverythingPantryWords } from '@coquina/core-src/tidy/tidyPantry';
// Tidy in the background (Todd 2026-12-02): the app's words and threshold, for views/tidy.js.
export { TidyBatchWords, TIDY_BATCH_MIN_RECIPES } from '@coquina/core-src/tidy/tidyBatch';
export { FunctionsAiGateway, AdvancedFeatures, FamilyOwners, MutableStateFlow };

// ------------------------------------------------------------------------------------------------ SQLite (sql.js)

let sqlModule = null;
/** sql.js, the asm.js build: plain JavaScript, so the site's Content-Security-Policy needs no 'wasm-unsafe-eval'. */
export function loadSql() {
  sqlModule ??= import('sql.js/dist/sql-asm-memory-growth.js').then((m) => (m.default || m)());
  return sqlModule;
}

const sqlValue = (v) => (typeof v === 'bigint' ? Number(v) : v === undefined ? null : v);

/** The core's SqlPort over one in-memory sql.js database. */
export function sqlPort(SQL) {
  const db = new SQL.Database();
  return {
    exec: (sql) => { db.exec(sql); },
    all(sql, params = []) {
      const st = db.prepare(sql);
      try {
        if (params.length) st.bind(params.map(sqlValue));
        const rows = [];
        while (st.step()) rows.push(st.getAsObject());
        return rows;
      } finally {
        st.free();
      }
    },
    run(sql, params = []) {
      if (params.length) db.run(sql, params.map(sqlValue));
      else db.run(sql);
    },
    close: () => db.close(),
  };
}

// ------------------------------------------------------------------------------------------------ files

/** The core's FilePort over localStorage, under [prefix] (Tidy up's undo list and saved runs, per account, in this
 *  browser: on the phone they are files on the phone). Anything storage refuses throws, and the core's callers already
 *  treat a failed write as "kept for now only". */
export function storageFiles(storage, prefix) {
  const key = (p) => `${prefix}${p}`;
  const enc = new TextEncoder();
  const dec = new TextDecoder();
  const get = (p) => {
    try { return storage.getItem(key(p)); } catch { return null; }
  };
  return {
    read: (p) => { const t = get(p); return t === null ? null : enc.encode(t); },
    write: (p, bytes) => storage.setItem(key(p), dec.decode(bytes)),
    exists: (p) => get(p) !== null,
    isDirectory: () => false,
    rename(from, to) {
      const t = get(from);
      if (t === null) throw new Error(`no such file: ${from}`);
      storage.setItem(key(to), t);
      storage.removeItem(key(from));
    },
    copy(from, to) {
      const t = get(from);
      if (t === null) throw new Error(`no such file: ${from}`);
      storage.setItem(key(to), t);
    },
    delete: (p) => { try { storage.removeItem(key(p)); } catch { /* nothing to remove */ } },
    mkdirs: () => {},
    list: () => [],
  };
}

// ------------------------------------------------------------------------------------------------ advanced features

/** The app's settings, in memory, with the account's Advanced features switches (users/{uid}/settings/advanced) and
 *  the family's block (FamilyOwners.blocks), as the app's advancedAccount.ts sets them. */
export function settingsFor({ advancedDoc = null, families = [], uid = null } = {}) {
  const s = SettingsStore.inMemory();
  applyAdvanced(s, { advancedDoc, families, uid });
  return s;
}

export function applyAdvanced(s, { advancedDoc = null, families = [], uid = null } = {}) {
  const enabled = advancedDoc?.enabled !== false;
  const off = typeof advancedDoc?.off === 'string' ? AdvancedFeatures.encode(AdvancedFeatures.parse(advancedDoc.off)) : '';
  if (s.advancedFeaturesChosen.value !== enabled) s.setAdvancedFeaturesEnabled(enabled);
  if (s.advancedOff.value !== off) s.setAdvancedOff(off);
  s.familyBlock.value = families.some((f) => FamilyOwners.blocks(f, uid));
}

// ------------------------------------------------------------------------------------------------ the AI door

/** The app's TidyAi over an AiGate: the website's gates are the recipe page's (ai_core.js makeWebAi, through
 *  views/recipe_ai.js webAi / webAiEverything), so there is one consent sheet and one actions check. */
export function tidyAiOn(gate, uid) {
  return new TidyAi(gate, () => uid() != null, { offlineWaits: TidyAi.appOfflineWaits, batchCleanUp: true });
}

// ------------------------------------------------------------------------------------------------ the runs

/** The app's makeTidyRunsOn (cloud.ts): Organize, Clean up and Tidy everything over [data]'s recipes and flags, the
 *  done stores shared between them, a single tool blocked while Tidy everything sends. [files] null = memory only. */
export function makeRuns(data, { auth, tidyAi, everythingAi, files = null, dir = 'tidy', background = null }) {
  const done = (name, withTags = true) => new TidyDoneStore(null, null, withTags, { marks: data.tidyMarks, tool: name, clock: data.clock });
  const runFile = (name) => new TidyRunFile(files, files === null ? null : TidyRunFile.fileIn(dir, name));
  const organizeDone = done('organize');
  const cleanUpDone = done('cleanup', false);
  // Tidy in the background: [background](tool, runFile) makes the tool's TidyBackground (backgroundOn), or null.
  const bg = (tool) => (background === null ? null : background(tool, runFile(`job-${tool}`)));
  const organize = new OrganizeController({ data, auth, tidyAi, runFile: runFile('organize'), done: organizeDone, background: bg('organize') });
  const cleanUp = new CleanUpController({ data, auth, tidyAi, runFile: runFile('cleanup'), done: cleanUpDone, background: bg('cleanup') });
  const everything = new TidyEverythingController({
    data,
    tidyAi: everythingAi,
    auth,
    background: bg('everything'),
    runFile: runFile('everything'),
    cleanUpDone,
    organizeDone,
    simplifyDone: done('simplify', false),
    aggressiveDone: done('simplify_aggressive', false),
    furtherDone: done('simplify_further', false),
    busyElsewhere: () => ['RUNNING', 'WAITING'].includes(cleanUp.state.value.stage) || ['RUNNING', 'WAITING'].includes(organize.state.value.stage),
    onMarked: () => {
      cleanUp.recount();
      organize.recount();
    },
  });
  organize.blockedBy = () => everything.state.value.stage === 'RUNNING' || everything.state.value.stage === 'WAITING';
  cleanUp.blockedBy = () => everything.state.value.stage === 'RUNNING' || everything.state.value.stage === 'WAITING';
  return { organize, cleanUp, everything };
}

/**
 * Tidy in the background (Todd 2026-12-02), as the app's cloud.ts makes it: one box's jobs over the `tidyBatch`
 * callable ([raw](name, data, timeoutMs), the recipe page's callWithin), the same consent sheet ([gate] AiGate), the
 * cached actions forgotten when a job sets them aside. [box] is the server's name for the box (TidyBatchClient.boxKey).
 * [autoResume] false for a shared box: it looks for its job once its recipes are in (openSharedBox).
 * Answers (tool, runFile) -> TidyBackground, makeRuns' [background].
 */
export function backgroundOn({ raw, uid, box, gate = null, gates = [], autoResume = true, pollMs }) {
  return (tool, file) => new TidyBackground({
    client: new TidyBatchClient(aiCallable(raw), () => uid() != null, box),
    file,
    consent: () => (gate ? gate.consentGiven() : Promise.resolve(true)),
    onCharged: () => { for (const g of [gate, ...gates]) g?.forget?.(); },
    autoResume,
    ...(pollMs === undefined ? {} : { pollMs }),
  });
}

/** The server's name for a box: 'mine', 'family_<id>', 'group_<id>' (the app's). */
export const boxKeyOf = (t) => (t.kind === 'family' ? TidyBatchClient.boxKey('family', t.id || '') : t.kind === 'group' ? TidyBatchClient.boxKey('group', t.id || '') : TidyBatchClient.boxKey('mine'));

/** Is any of the runs going, applying or waiting in a review (then the box is kept as it is)? */
export function runsBusy(runs) {
  const one = (s) => s.stage === 'RUNNING' || s.stage === 'WAITING' || s.stage === 'REVIEW' || s.busy;
  return one(runs.organize.state.value) || one(runs.cleanUp.state.value) || one(runs.everything.state.value);
}

export function closeRuns(runs) {
  runs.organize.close();
  runs.cleanUp.close();
  runs.everything.close?.();
}

// ------------------------------------------------------------------------------------------------ My box

const docFields = (doc) => {
  const { id: _id, ...rest } = doc || {};
  return fromFirestore(rest).fields;
};

/**
 * My box as the phone has it: an in-memory recipe database holding the person's recipes with their flags, and the plan
 * and grocery list Find duplicates repoints, signed in as them so the core queues what it changes. [docs] are the
 * Firestore documents (id -> data) the page already has.
 */
export function openMyBox({ SQL, uid, recipes, plan = new Map(), grocery = new Map(), settings, files = null, clock = () => Date.now() }) {
  const sql = sqlPort(SQL);
  const scratch = sqlPort(SQL);
  prepareRoomDatabase(sql, scratch, { wal: false });
  const user = new MutableStateFlow(null);
  const data = new DataContainer(new RecipeDatabase(sql), settings, {
    clock,
    auth: { signedInUser: user },
    tidyStore: new TidyStore(files, files === null ? null : 'tidy-up.json'),
  });
  // Loaded signed out: nothing here is a change to send.
  const list = [];
  const flags = [];
  for (const [id, d] of recipes) {
    const f = docFields(d);
    const r = SyncMappers.decodeRecipe(id, f);
    if (r === null) continue;
    list.push(r);
    flags.push([id, SyncMappers.tidyOf(f)]);
  }
  data.recipes.saveAll(list);
  const at = clock();
  for (const [id, t] of flags) if (t !== null) data.tidyMarks.put(id, t, at);
  const entries = [];
  for (const [id, d] of plan) {
    const e = SyncMappers.decodePlan(id, docFields(d));
    if (e !== null) entries.push(e);
  }
  if (entries.length) data.plan.upsertAll(entries);
  const items = [];
  for (const [id, d] of grocery) {
    const f = docFields(d);
    const g = SyncMappers.decodeGrocery(id, f);
    if (g !== null) items.push([g, SyncMappers.intOrNull(f.get(SyncMappers.SORT_ORDER)) ?? 0]);
  }
  if (items.length) data.grocery.replaceAll(items.sort((a, b) => a[1] - b[1]).map((x) => x[0]));
  data.db.syncOutbox.clear();
  user.value = { uid };
  return data;
}

/**
 * Sends what the core queued in My box's outbox (the phone's sync, FirestoreSyncService.drainOnce, in miniature): each
 * document's fields, latest last, through [push](collectionPath, docId, firestoreFields). The plan and grocery list go
 * where the page has them ([planSpace]: the person's own or the family's). A document that fails stays queued and is
 * tried again; after [maxAttempts] it is dropped and counted.
 */
export class OutboxSender {
  constructor(data, { push, planSpace = null, quietMs = 300, retryMs = 5000, maxAttempts = 3 }) {
    this.data = data;
    this.push = push;
    this.planSpace = planSpace;
    this.quietMs = quietMs;
    this.retryMs = retryMs;
    this.maxAttempts = maxAttempts;
    this.state = new MutableStateFlow({ sent: 0, failed: 0, waiting: 0 }, (a, b) => a.sent === b.sent && a.failed === b.failed && a.waiting === b.waiting);
    this.timer = null;
    this.flushing = null;
    this.again = false;
    this.closed = false;
    this.sub = data.db.syncOutbox.observeCount((n) => {
      this.state.value = { ...this.state.value, waiting: n };
      if (n > 0) this.soon(this.quietMs);
    });
  }

  soon(ms) {
    if (this.closed || this.timer !== null) return;
    this.timer = setTimeout(() => {
      this.timer = null;
      void this.flush();
    }, ms);
  }

  /** Where a queued path goes on the website: users/{uid}/plan|grocery follow the page's plan space. */
  target(collection) {
    const parts = collection.split('/');
    const segment = parts.pop();
    let owner = parts.join('/');
    if ((segment === 'plan' || segment === 'grocery') && this.planSpace) owner = this.planSpace();
    return [owner, segment];
  }

  async flush() {
    if (this.flushing !== null) {
      this.again = true;
      return this.flushing;
    }
    this.flushing = (async () => {
      do {
        this.again = false;
        let failedNow = false;
        for (;;) {
          const rows = this.data.db.syncOutbox.next(200);
          if (rows.length === 0) break;
          // One write a document: its rows merged in order (a later row's field wins, as its stamp would).
          const docs = new Map();
          for (const r of rows) {
            const k = `${r.collection}\u0000${r.docId}`;
            const d = docs.get(k) ?? { collection: r.collection, docId: r.docId, fields: {}, ids: [], attempts: 0 };
            for (const [f, v] of kx.parse(r.fieldsJson).content) d.fields[f] = jsonToFirestoreValue(v);
            d.ids.push(r.id);
            d.attempts = Math.max(d.attempts, r.attempts);
            docs.set(k, d);
          }
          let progressed = false;
          for (const d of docs.values()) {
            const [owner, segment] = this.target(d.collection);
            try {
              await this.push(owner, segment, d.docId, d.fields);
              this.data.db.syncOutbox.delete(d.ids);
              this.state.value = { ...this.state.value, sent: this.state.value.sent + 1 };
              progressed = true;
            } catch {
              if (d.attempts + 1 >= this.maxAttempts) {
                this.data.db.syncOutbox.delete(d.ids);
                this.state.value = { ...this.state.value, failed: this.state.value.failed + 1 };
                progressed = true;
              } else {
                for (const id of d.ids) this.data.db.syncOutbox.markAttempt(id);
                failedNow = true;
              }
            }
          }
          if (!progressed || failedNow) break;
        }
        if (failedNow && !this.closed) {
          setTimeout(() => void this.flush(), this.retryMs);
          break;
        }
      } while (this.again && !this.closed);
    })();
    try {
      await this.flushing;
    } finally {
      this.flushing = null;
    }
  }

  async close() {
    if (this.timer !== null) clearTimeout(this.timer);
    this.timer = null;
    this.sub.close();
    await this.flush();
    this.closed = true;
  }
}

// ------------------------------------------------------------------------------------------------ shared boxes

/** A shared box's memory-only container (BoxTidy.container), on sql.js. */
export function boxContainer(SQL, settings, clock) {
  return BoxTidy.container(sqlPort(SQL), sqlPort(SQL), settings, clock);
}

/**
 * The family box (or a Friend Group's, if the app ever offers it there), as the app's cloud.ts familySource: the
 * recipes this person may change (every one for the owner, their own for anyone else), whole, through familyBoxExport;
 * an edit through updateFamilyBoxRecipe (the owner's goes straight in, a member's waits for the owner's approval); the
 * flags through markFamilyBoxTidy (server only, so every member sees them).
 *
 * [indexEntries]() resolves to the box's titles index entries ({i, by, ...}); [isOwner]() is the owner check.
 */
export function familySource({ fid, call, me, isOwner, indexEntries, friends = false }) {
  let tidy = new Map();
  let ids = new Set();
  return {
    name: friends ? 'the group box' : 'the family box',
    get note() {
      return isOwner()
        ? 'Tidies every family recipe. As the family owner, your changes go straight into the family box.'
        : "Tidies only the family recipes you added. Your changes go to the family's owner for approval; until then everyone sees the old version.";
    },
    async load() {
      const owner = isOwner();
      const mine = new Set((await indexEntries()).filter((e) => e && typeof e.i === 'string' && (owner || (e.by ?? null) === me)).map((e) => e.i));
      const out = [];
      tidy = new Map();
      if (mine.size === 0) {
        ids = mine;
        return out;
      }
      let after = null;
      do {
        const d = (await call('familyBoxExport', after === null ? { familyId: fid } : { familyId: fid, after })) || {};
        for (const x of Array.isArray(d.recipes) ? d.recipes : []) {
          if (typeof x?.id !== 'string' || !mine.has(x.id) || x.fields === null || typeof x.fields !== 'object') continue;
          const r = FamilyBoxLists.decode(x.id, x.fields);
          if (r === null) continue;
          out.push(r);
          const t = TidyRecords.clean(TidyRecords.parse(x.tidy));
          if (t !== null) tidy.set(x.id, t);
        }
        after = typeof d.next === 'string' ? d.next : null;
      } while (after !== null);
      ids = new Set(out.map((r) => r.id));
      return out;
    },
    async save(r) {
      if (!ids.has(r.id)) throw new Error('That recipe is no longer in the family box.');
      const fields = FamilyBoxLists.fieldsOf(copyRecipe(r, { photoRef: null }));
      const d = (await call('updateFamilyBoxRecipe', { familyId: fid, id: r.id, fields })) || {};
      return d.outcome === 'pending' ? 'pending' : 'updated';
    },
    tidyOf: (id) => tidy.get(id) ?? null,
    async saveTidy(marks) {
      const list = marks.filter(([id]) => ids.has(id)).map(([id, t]) => ({ id, tidy: TidyRecords.toJson(t) }));
      for (let at = 0; at < list.length; at += FAMILY_TIDY_BATCH) {
        await call('markFamilyBoxTidy', { familyId: fid, marks: list.slice(at, at + FAMILY_TIDY_BATCH) });
      }
    },
  };
}

/**
 * A Cooking Class group, as the app's cloud.ts groupSource: only the recipes this person shared there (the sharer
 * alone may change a group's copy); a change shares the recipe again (GroupDocs.shareFields, every field); the flags
 * are the `tidy` field of their own copies. [docs]() resolves to the group's recipe documents (id -> data).
 */
export function groupSource({ gid, name, me, docs, push, clock = () => Date.now() }) {
  let tidy = new Map();
  let mine = new Map();
  return {
    name,
    note: `Tidies only the recipes you shared in ${name}, and updates the group's copies. Your own recipes in My box stay as they are. Recipes other people shared can only be changed by them.`,
    async load() {
      tidy = new Map();
      mine = new Map();
      const out = [];
      for (const [id, d] of await docs()) {
        if (!d || d.ownerUid !== me || d.isDeleted === true) continue;
        const { id: _id, ...data } = d;
        const g = GroupDocs.parseRecipe(gid, id, GroupDocs.jsonFields(data), {});
        if (g === null) continue;
        mine.set(id, g);
        if (g.tidy) tidy.set(id, g.tidy);
        out.push(g.recipe);
      }
      return out;
    },
    async save(r) {
      const was = mine.get(r.id);
      if (!was) throw new Error('That recipe is no longer shared in the group.');
      const shared = groupRecipe(gid, copyRecipe(r, { boxId: gid }), me, { ownerName: was.ownerName, sharedAt: clock(), votes: {}, tidy: was.tidy ?? null });
      const fields = {};
      for (const [k, v] of GroupDocs.shareFields(shared)) fields[k] = jsonToFirestoreValue(v);
      await push(`groups/${gid}`, 'recipes', r.id, fields);
      return 'updated';
    },
    tidyOf: (id) => tidy.get(id) ?? null,
    async saveTidy(marks) {
      for (const [id, t] of marks) {
        if (!mine.has(id)) continue;
        await push(`groups/${gid}`, 'recipes', id, { tidy: TidyRecords.toJson(t) });
        tidy.set(id, t);
      }
    },
  };
}

/** A shared box's Tidy up, as the app's openBoxTidy: its container, BoxTidy over [source], and the three runs. */
export function openSharedBox({ SQL, source, settings, auth, tidyAi, everythingAi, clock = () => Date.now(), quietMs, background = null }) {
  const data = boxContainer(SQL, settings, clock);
  const box = new BoxTidy(data, source, quietMs === undefined ? {} : { quietMs });
  const runs = makeRuns(data, { auth, tidyAi, everythingAi, background });
  const started = box.start().then(() => {
    // The box filled after the runs were made: read it again for the pick lists, not only the counts.
    runs.organize.reloadRecipes();
    runs.cleanUp.reloadRecipes();
    runs.organize.recount();
    runs.cleanUp.recount();
    runs.everything.replan();
    // Now a background tidy of this box can be matched to its recipes.
    void runs.everything.resumeBackground();
    void runs.cleanUp.resumeBackground();
    void runs.organize.resumeBackground();
  });
  return { data, box, runs, started };
}
