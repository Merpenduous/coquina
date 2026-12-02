// The family box's titles index in stable buckets (db review DM-1, DM-2; index v 4).
//
// Before v 4 the index was families/{fid}/familyBoxIndex/{0..n}: every entry sorted by id and cut every INDEX_PART
// entries, so one add shifted entries across every part and each edit rewrote (and every member re-downloaded) all
// of them, and a part of 300 maximal entries could pass Firestore's 1 MiB limit.
//
// v 4: a bucket holds the entries whose id (24 hex characters, a hash) starts with its prefix. Doc id `b<prefix>`:
//   b                 the root bucket (prefix ''): every recipe while the box is small
//   b3, b3a, ...      deeper buckets once a bucket passes BUCKET_BYTES (or BUCKET_MAX entries): it is split in 16 by
//                     the next hex character and stays behind as a marker {split: true, entries: []}
//   {entries: [...], at, v: 4, bucket: '<prefix>'}  (a marker: {split: true, entries: [], at, v: 4, bucket})
// An edit reads the buckets on its ids' paths (one doc a level, 1 to 3 levels) and rewrites only the bucket that holds
// each changed id, so a member's listener re-downloads only that bucket (a Firestore listener only sends the docs that
// changed). Every reader takes `entries` from every doc of the collection (a marker has none) and keeps one entry per
// id, so readers built for the old numbered parts read v 4 unchanged.
//
// The old layout is converted on the first write after this deploys (the legacy parts are already complete v 3
// entries, so it is the same reads an edit took before, once), or ahead of time by tools/backfill-family-index.js.
'use strict';

const BUCKET_BYTES = 256 * 1024; // a quarter of Firestore's 1 MiB: what one edit makes each member re-download, at most
const BUCKET_MAX = 300; // entries in one bucket, at most (the old INDEX_PART)
const MAX_DEPTH = 24; // ids are 24 hex characters
const ROOT = 'b';
const HEX = '0123456789abcdef';

const docIdOf = (prefix) => `${ROOT}${prefix}`;
const isBucketId = (id) => /^b[0-9a-f]{0,24}$/.test(id);
const isLegacyId = (id) => /^[0-9]+$/.test(id);

/** Pure: a value's stored size by Firestore's rules (https://firebase.google.com/docs/firestore/storage-size). */
function sizeOf(v) {
  if (v === null || v === undefined) return 1;
  if (typeof v === 'boolean') return 1;
  if (typeof v === 'number') return 8;
  if (typeof v === 'string') return Buffer.byteLength(v, 'utf8') + 1;
  if (Array.isArray(v)) return v.reduce((s, x) => s + sizeOf(x), 0);
  if (typeof v === 'object') return Object.entries(v).reduce((s, [k, x]) => s + Buffer.byteLength(k, 'utf8') + 1 + sizeOf(x), 0);
  return 8;
}

/** Pure: a bucket doc's stored size (its fields, the 32-byte doc overhead and a generous allowance for its name). */
function bucketBytes(doc) {
  return sizeOf(doc) + 32 + 512;
}

const byId = (a, b) => (a.i < b.i ? -1 : a.i > b.i ? 1 : 0);

/** Pure: the bucket doc for [entries] at [prefix]. */
function bucketDoc(prefix, entries, at, v) {
  return { bucket: prefix, entries: [...entries].sort(byId), at, v };
}

/** Pure: does a bucket of [entries] fit? */
function fits(prefix, entries, v) {
  return entries.length <= BUCKET_MAX && bucketBytes(bucketDoc(prefix, entries, 0, v)) <= BUCKET_BYTES;
}

/**
 * Pure: the docs for [entries] under [prefix]: one bucket when they fit, else a split marker and its 16 children
 * (each built the same way). -> Map docId -> doc. Empty children are left out (a missing child reads as empty).
 */
function buildTree(prefix, entries, at, v) {
  const out = new Map();
  if (fits(prefix, entries, v) || prefix.length >= MAX_DEPTH) {
    out.set(docIdOf(prefix), bucketDoc(prefix, entries, at, v));
    return out;
  }
  out.set(docIdOf(prefix), { bucket: prefix, split: true, entries: [], at, v });
  for (const h of HEX) {
    const sub = entries.filter((e) => e.i.charAt(prefix.length) === h);
    if (sub.length) for (const [id, d] of buildTree(prefix + h, sub, at, v)) out.set(id, d);
  }
  return out;
}

/**
 * Pure: the writes for one change to the buckets that were read.
 *   leaves: Map prefix -> {exists, entries} for the bucket (not a marker) each changed id falls in
 *   change: Map id -> entry | null (drop)
 *   leafOf: id -> prefix
 * -> {sets: Map docId -> doc, deletes: Set docId}
 */
function planChange(leaves, change, leafOf, at, v) {
  const byLeaf = new Map();
  for (const [id, e] of change) {
    const p = leafOf(id);
    if (!byLeaf.has(p)) byLeaf.set(p, new Map((leaves.get(p) || { entries: [] }).entries.map((x) => [x.i, x])));
    if (e === null) byLeaf.get(p).delete(id);
    else byLeaf.get(p).set(id, e);
  }
  const sets = new Map();
  const deletes = new Set();
  for (const [p, m] of byLeaf) {
    const entries = [...m.values()];
    if (entries.length === 0) {
      if ((leaves.get(p) || {}).exists) deletes.add(docIdOf(p));
      continue;
    }
    for (const [id, d] of buildTree(p, entries, at, v)) sets.set(id, d);
  }
  return { sets, deletes };
}

/** Pure: every entry in a snapshot's docs (either layout), one per id. Readers do the same. */
function entriesOfDocs(docs) {
  const all = new Map();
  for (const d of docs) for (const e of (d && Array.isArray(d.entries) ? d.entries : [])) if (e && typeof e.i === 'string' && !all.has(e.i)) all.set(e.i, e);
  return all;
}

/**
 * Rewrites the buckets in [tx] after [change] (Map id -> entry | null). Reads only the buckets on the changed ids'
 * paths. [rebuild] (async, in the transaction) gives every entry from the box itself; it is only used to convert an old
 * index older than v 3, which tools/backfill-family-index.js makes unnecessary.
 * All reads happen before any write, as a transaction needs.
 */
async function rewriteBuckets(tx, indexCol, change, { version, rebuild }) {
  const at = Date.now();
  const [root, legacy0] = await tx.getAll(indexCol.doc(docIdOf('')), indexCol.doc('0'));
  if (legacy0.exists) return convert(tx, indexCol, change, { version, rebuild, at });
  // Walk down from the root: the bucket an id falls in is the first doc on its path that isn't a split marker.
  const leafOfId = new Map();
  const leaves = new Map();
  let level = new Map([['', root]]); // prefix -> snapshot
  let pending = [...change.keys()];
  for (let depth = 0; pending.length; depth++) {
    const next = [];
    for (const id of pending) {
      const p = id.slice(0, depth);
      const s = level.get(p);
      if (s && s.exists && s.get('split') === true && depth < MAX_DEPTH) { next.push(id); continue; }
      leafOfId.set(id, p);
      if (!leaves.has(p)) leaves.set(p, { exists: !!(s && s.exists), entries: s && s.exists ? (s.get('entries') || []) : [] });
    }
    pending = next;
    if (!pending.length) break;
    const want = [...new Set(pending.map((id) => id.slice(0, depth + 1)))];
    const snaps = await tx.getAll(...want.map((p) => indexCol.doc(docIdOf(p))));
    level = new Map(want.map((p, k) => [p, snaps[k]]));
  }
  const { sets, deletes } = planChange(leaves, change, (id) => leafOfId.get(id), at, version);
  for (const [id, d] of sets) tx.set(indexCol.doc(id), d);
  for (const id of deletes) if (!sets.has(id)) tx.delete(indexCol.doc(id));
  return { sets: sets.size, deletes: deletes.size, converted: false };
}

/** The first write after v 4 deploys: the old numbered parts become buckets (and any half-written v 4 docs go). */
async function convert(tx, indexCol, change, { version, rebuild, at }) {
  const snap = await tx.get(indexCol);
  const legacy = snap.docs.filter((d) => isLegacyId(d.id));
  // The numbered parts are always a complete index (each write rewrote all of them), so they win over buckets.
  const all = legacy.every((d) => d.get('v') === 3) ? entriesOfDocs(legacy.map((d) => d.data())) : await rebuild();
  for (const [id, e] of change) {
    if (e === null) all.delete(id);
    else all.set(id, e);
  }
  const tree = all.size ? buildTree('', [...all.values()], at, version) : new Map();
  for (const [id, d] of tree) tx.set(indexCol.doc(id), d);
  for (const d of snap.docs) if (!tree.has(d.id)) tx.delete(d.ref);
  return { sets: tree.size, deletes: snap.docs.filter((d) => !tree.has(d.id)).length, converted: true };
}

module.exports = {
  BUCKET_BYTES, BUCKET_MAX, MAX_DEPTH, sizeOf, bucketBytes, buildTree, planChange, entriesOfDocs, rewriteBuckets,
  docIdOf, isBucketId, isLegacyId, fits,
};
