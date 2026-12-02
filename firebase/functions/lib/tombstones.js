// Deleted documents keep no content (privacy policy: "Deleted data is removed within 30 days").
//
// Every synced collection deletes softly: a delete is `isDeleted: true` with its own stamp in `_ts`, so other devices
// learn of it through the per-field merge. Until 2026-12-02 the rest of the document stayed as it was, so a deleted
// recipe kept its title, ingredients, steps and notes for ever. This module is the one place that says what a deleted
// document may still hold, and it is shared by
//   - the nightly cleanup (index.js tombstoneCleanup): scrubs any tombstone that still has content (older app builds,
//     tombstones written before this change) and, once Todd turns it on, hard-deletes tombstones older than
//     PURGE_AFTER_DAYS;
//   - the one-off backfill (tools/scrub-tombstones.js), which does the same scrub across every account now.
// The phones (coquina-app packages/core/src/sync/tombstones.ts) and the website (web/src/model.js tombstoneWrite)
// write the same shape when they delete.
//
// THE TOMBSTONE SHAPE (what a deleted document may hold):
//   isDeleted: true, _ts: {every field: stamp}, _m (server time, the delta-synced collections), id (if present)
//   every other field: null, stamped with the delete's own stamp (_ts.isDeleted), EXCEPT
//     - fields an app build needs to read the document at all get an empty value instead of null:
//         recipes.title '', pantry.name '', plan.title '', grocery.key '' and grocery.name ''
//       (the phones' decoders require them; with null an installed build could not apply the delete at all);
//     - plan.epochDay and plan.kind stay (required by the decoder, and not content: a day number and RECIPE/NOTE);
//     - recipes.photoRef stays until the tombstone is purged: the phones' 30-day photo sweep reads it from the
//       deleted row to remove the backed-up photo from Storage (the purge removes that folder too);
//     - groups/{g}/recipes keep ownerUid (the rules check it on every write).
// Stamping every cleared field AT the delete's stamp matters: the merge revives a deleted document when any field is
// newer than the delete, so a cleared field must never be stamped later than isDeleted. A field already newer than the
// delete means the document is really alive (the next merge revives it): such a document is left alone.
'use strict';

const DELETED = 'isDeleted';
const TS = '_ts';
const MODIFIED = '_m';
const DAY_MS = 24 * 60 * 60 * 1000;

/** Hard-delete a tombstone once its delete is this old (by the server's `_m` and the delete's own stamp). The phones read
 * every collection whole at least every 30 days (SyncCursors.FULL_EVERY), and before pushing anything they re-read a
 * collection whole and drop rows the server no longer has when their last whole read is older than 90 days
 * (SyncCursors.RECONCILE_AFTER), so 180 days leaves a 90-day margin for clocks and timing. The website reads whole
 * every 30 days too (web/src/delta.js FULL_EVERY_MS) and has no offline queue. */
const PURGE_AFTER_DAYS = 180;

/** Fields every tombstone keeps. */
const ALWAYS_KEEP = Object.freeze([DELETED, TS, MODIFIED, 'id']);

/** Per collection (the last path segment): fields kept as they are, and required fields given an empty value. */
const SPECS = Object.freeze({
  recipes: { keep: ['photoRef'], blank: { title: '' } },
  pantry: { keep: [], blank: { name: '' } },
  plan: { keep: ['epochDay', 'kind'], blank: { title: '' } },
  grocery: { keep: [], blank: { key: '', name: '' } },
  mealWishes: { keep: [], blank: {} },
  cooks: { keep: [], blank: {} },
  groupRecipes: { keep: ['ownerUid'], blank: {} },
});

/** Where soft deletes live, as [parent collection, child collection, spec name]. Nothing else is touched. */
const SOFT_DELETE_COLLECTIONS = Object.freeze({
  users: ['recipes', 'pantry', 'plan', 'grocery', 'cooks'],
  families: ['plan', 'grocery', 'pantry', 'mealWishes'],
  groups: ['recipes'],
});

/** The spec for a document under {parent}/{id}/{collection}, or null when that collection has no soft deletes. */
function specFor(parent, collection) {
  const list = SOFT_DELETE_COLLECTIONS[parent];
  if (!list || !list.includes(collection)) return null;
  return parent === 'groups' ? SPECS.groupRecipes : SPECS[collection];
}

/** isDeleted read like the phones (kotlinx booleanOrNull): true, or "true" in any case. */
function isDeleted(data) {
  const v = data && data[DELETED];
  return v === true || (typeof v === 'string' && v.toLowerCase() === 'true');
}

/** A stamp as millis (numbers; a long stored as a string by an old writer), else 0. */
function stampOf(v) {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string' && /^-?\d+$/.test(v)) return Number(v);
  return 0;
}

/** `_m` as millis (a Firestore Timestamp, or anything with toMillis / seconds), else null. */
function modifiedMillis(v) {
  if (v == null) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v.seconds === 'number') return v.seconds * 1000 + Math.floor((v.nanoseconds || 0) / 1e6);
  if (typeof v._seconds === 'number') return v._seconds * 1000 + Math.floor((v._nanoseconds || 0) / 1e6);
  return null;
}

/**
 * Pure: what a document needs to become a clean tombstone. Returns
 *   {kind: 'live'}          not deleted (or an edit newer than the delete: really alive, left alone)
 *   {kind: 'clean'}         already holds nothing but the allowed fields
 *   {kind: 'scrub', fields, at} `fields` = {field: its cleared value}, each to be stamped `at` (the delete's stamp);
 *                           updateArgs() turns it into a ref.update() call
 */
function scrubPlan(data, spec) {
  if (!data || !spec || !isDeleted(data)) return { kind: 'live' };
  const ts = data[TS] && typeof data[TS] === 'object' ? data[TS] : {};
  const deletedAt = stampOf(ts[DELETED]);
  for (const [k, v] of Object.entries(ts)) {
    if (k !== DELETED && k in data && stampOf(v) > deletedAt) return { kind: 'live' };
  }
  const keep = new Set([...ALWAYS_KEEP, ...spec.keep]);
  const fields = {};
  for (const [k, v] of Object.entries(data)) {
    if (keep.has(k)) continue;
    const want = Object.prototype.hasOwnProperty.call(spec.blank, k) ? spec.blank[k] : null;
    // A field already cleared (and stamped no later than the delete) needs nothing.
    if (v === want && stampOf(ts[k]) <= deletedAt) continue;
    fields[k] = want;
  }
  return Object.keys(fields).length ? { kind: 'scrub', fields, at: deletedAt } : { kind: 'clean' };
}

/**
 * The `_m` a scrub writes, as [seconds, nanoseconds], or null to leave `_m` alone. The purge's clock is `_m` (server
 * time of the delete), so the scrub must not move it; but the family stamp trigger (functions/familyStamps.js, coquina
 * #143) stamps `_m` = now on any write to families/{fid}/mealWishes (and recipes) that leaves `_m` unchanged, which
 * would push the purge back by up to PURGE_AFTER_DAYS. So:
 *   - a doc with `_m`: one microsecond later than it was (the trigger sees a changed `_m` and skips; the purge clock
 *     stays at the delete; a delta reader whose cursor is before the delete still gets the cleared doc);
 *   - a family meal wish without `_m` (written before the trigger): `_m` = the delete's own stamp (the trigger skips a
 *     write that sets `_m`);
 *   - anything else without `_m` (cook docs, group recipes): left without one.
 */
function modifiedForScrub(data, parent, collection) {
  const m = data && data[MODIFIED];
  const ms = modifiedMillis(m);
  if (ms !== null) {
    const sec = typeof m.seconds === 'number' ? m.seconds : (typeof m._seconds === 'number' ? m._seconds : Math.floor(ms / 1000));
    const ns = typeof m.nanoseconds === 'number' ? m.nanoseconds : (typeof m._nanoseconds === 'number' ? m._nanoseconds : (ms % 1000) * 1e6);
    const n = ns + 1000;
    return n >= 1e9 ? [sec + 1, n - 1e9] : [sec, n];
  }
  if (parent === 'families' && collection === 'mealWishes') {
    const at = stampOf((data && data[TS] && data[TS][DELETED]) || 0);
    if (at > 0) return [Math.floor(at / 1000), (at % 1000) * 1e6];
  }
  return null;
}

/** A scrub plan as the arguments of ref.update / batch.update after the ref: FieldPaths, so any field name works and
 * `_ts` is merged key by key (its other stamps stay). [m]: modifiedForScrub's answer. */
function updateArgs(plan, m = null) {
  const { FieldPath, Timestamp } = require('firebase-admin/firestore');
  const args = [];
  for (const [k, v] of Object.entries(plan.fields)) args.push(new FieldPath(k), v, new FieldPath(TS, k), plan.at);
  if (m) args.push(new FieldPath(MODIFIED), new Timestamp(m[0], m[1]));
  return args;
}

/** Pure: has this tombstone been deleted for at least [days] (by both the server's `_m`, when there is one, and the
 * delete's own stamp, so neither a fast phone clock nor a missing `_m` purges early)? */
function purgeDue(data, nowMs, days = PURGE_AFTER_DAYS) {
  if (!isDeleted(data)) return false;
  const ts = data[TS] && typeof data[TS] === 'object' ? data[TS] : {};
  const deletedAt = stampOf(ts[DELETED]);
  if (deletedAt <= 0) return false;
  const cutoff = nowMs - days * DAY_MS;
  const m = modifiedMillis(data[MODIFIED]);
  return deletedAt <= cutoff && (m === null || m <= cutoff);
}

/** The one Storage folder a recipe's backed-up photo lives in (users/{uid}/recipes/{id}/), or null. */
function photoFolderOf(ref) {
  const parts = ref.path.split('/');
  if (parts.length !== 4 || parts[0] !== 'users' || parts[2] !== 'recipes') return null;
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(parts[1]) || !/^[A-Za-z0-9_-]{1,128}$/.test(parts[3])) return null;
  return `users/${parts[1]}/recipes/${parts[3]}/`;
}

/**
 * Walks every soft-delete collection and scrubs (and, with purge, hard-deletes) tombstones. Reads only documents with
 * isDeleted == true (a single-field equality: no new index). Counts only: nothing it logs or returns names a person or
 * a document. [opts]: write (false = dry run), purge (hard-delete old tombstones), nowMs, days, bucket (Storage; the
 * photo folder of a purged recipe goes with it), log (per-collection progress, counts only).
 */
async function cleanTombstones(db, opts = {}) {
  const { write = false, purge = false, nowMs = Date.now(), days = PURGE_AFTER_DAYS, bucket = null } = opts;
  const counts = { parents: 0, tombstones: 0, scrubbed: 0, alreadyClean: 0, alive: 0, purged: 0, photoFolders: 0, failed: 0 };
  for (const [parent, collections] of Object.entries(SOFT_DELETE_COLLECTIONS)) {
    // listDocuments also finds a parent that has subcollections but no document of its own (users/{uid} often).
    const parents = await db.collection(parent).listDocuments();
    for (const p of parents) {
      counts.parents += 1;
      for (const c of collections) {
        const spec = specFor(parent, c);
        // Both shapes the apps have written: a boolean, and (very old writers) the string "true".
        const snaps = await Promise.all([true, 'true'].map((v) => p.collection(c).where(DELETED, '==', v).get()));
        const docs = snaps.flatMap((s) => s.docs);
        if (!docs.length) continue;
        let batch = write ? db.batch() : null;
        let inBatch = 0;
        const flush = async () => {
          if (batch && inBatch) await batch.commit();
          batch = write ? db.batch() : null;
          inBatch = 0;
        };
        for (const d of docs) {
          counts.tombstones += 1;
          const data = d.data();
          if (purge && purgeDue(data, nowMs, days)) {
            counts.purged += 1;
            if (!write) continue;
            try {
              // ratings (group recipes) and anything else under it go too
              await db.recursiveDelete(d.ref);
              const folder = parent === 'users' && c === 'recipes' ? photoFolderOf(d.ref) : null;
              if (folder && bucket) {
                await bucket.deleteFiles({ prefix: folder }).catch((e) => { if (!(e && (e.code === 404 || e.code === '404'))) throw e; });
                counts.photoFolders += 1;
              }
            } catch (e) {
              counts.failed += 1;
              console.error('tombstone purge failed', e && e.code);
            }
            continue;
          }
          const plan = scrubPlan(data, spec);
          if (plan.kind === 'live') { counts.alive += 1; continue; }
          if (plan.kind === 'clean') { counts.alreadyClean += 1; continue; }
          counts.scrubbed += 1;
          if (!write) continue;
          // `_m` moves by one microsecond at most (modifiedForScrub): the purge clock stays at the delete, and the
          // family stamp trigger leaves the write alone.
          batch.update(d.ref, ...updateArgs(plan, modifiedForScrub(data, parent, c)));
          inBatch += 1;
          if (inBatch >= 400) await flush();
        }
        try {
          await flush();
        } catch (e) {
          counts.failed += 1;
          console.error('tombstone scrub failed', e && e.code);
        }
      }
    }
  }
  return counts;
}

module.exports = {
  PURGE_AFTER_DAYS, SPECS, SOFT_DELETE_COLLECTIONS, ALWAYS_KEEP, specFor, isDeleted, scrubPlan, updateArgs, modifiedForScrub, purgeDue, photoFolderOf,
  cleanTombstones, modifiedMillis,
};
