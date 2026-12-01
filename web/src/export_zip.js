// Back up my recipes: the phone app's own export (coquina-app packages/core CoquinaExport: a zip of manifest.json,
// recipes.json, cooks.json and, when ticked, plan.json, pantry.json, grocery.json, plus photos/recipes/<n>.jpg), built in
// this browser and downloaded as a .zip. Import a file (here or in the app) reads it back. A chunk loaded only when
// someone backs up.
//
// Photos (Todd, 2026-12-01: "make sure our export backs up the photos in the zip"): a recipe whose photo is backed up
// in the account (photoRef) gets the picture itself in the zip, fetched through photoBytes (a few at a time, ahead of
// the writer), and its `photo` names the entry. A photo saved as a web link stays a link, as in the app. The zip goes
// into a Blob in pieces, never joined into one big array.
import { CoquinaExport } from '@coquina/core-src/importer/file/coquinaBoxWriter';
import { recipeFromJson, pantryItemFromJson, groceryItemFromJson } from '@coquina/core-src/model/models';
import { planEntryFromJson } from '@coquina/core-src/model/plan';

/** Synced docs (the app's toJson plus _ts / _m / isDeleted) as app records; one that won't read is counted, not fatal. */
function decode(docs, fromJson) {
  const out = [];
  let skipped = 0;
  for (const d of docs) {
    const { _ts, _m, isDeleted, ...rest } = d;
    try { out.push(fromJson(rest)); } catch { skipped += 1; }
  }
  return { out, skipped };
}

const two = (n) => (n < 10 ? `0${n}` : `${n}`);
export const zipName = (d) => `Coquina-${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}.zip`;

const isWeb = (p) => typeof p === 'string' && /^https?:\/\//i.test(p.trim());

/**
 * The FilePort the core writes through: small files (fetched photos, one at a time) in a Map, and the zip itself as a
 * list of pieces (openWrite) that becomes a Blob.
 */
export function blobFiles() {
  const small = new Map();
  const pieces = new Map();
  return {
    pieces,
    read: (p) => (small.has(p) ? small.get(p) : null),
    write: (p, b) => void small.set(p, b),
    exists: (p) => small.has(p) || pieces.has(p),
    isDirectory: () => false,
    rename(from, to) {
      if (pieces.has(from)) { pieces.set(to, pieces.get(from)); pieces.delete(from); return; }
      if (!small.has(from)) throw new Error(`no such file: ${from}`);
      small.set(to, small.get(from));
      small.delete(from);
    },
    copy(from, to) { small.set(to, small.get(from)); },
    delete: (p) => { small.delete(p); pieces.delete(p); },
    mkdirs: () => {},
    list: () => [],
    size: (p) => (small.get(p)?.length ?? 0),
    openWrite(p) {
      const list = [];
      pieces.set(p, list);
      return { write: (b) => void list.push(b), close: () => {} };
    },
  };
}

/** Fetches refs in order, at most `lanes` at a time and up to `ahead` beyond the one the writer is waiting for. */
export function prefetcher(refs, photoBytes, lanes = 4, ahead = 8) {
  const started = new Map();
  const queue = [];
  let running = 0;
  let next = 0;
  const pump = () => {
    while (running < lanes && queue.length) {
      const { ref, resolve } = queue.shift();
      running += 1;
      Promise.resolve().then(() => photoBytes(ref)).catch(() => null)
        .then((b) => { running -= 1; resolve(b); pump(); });
    }
  };
  const start = (ref) => {
    if (!started.has(ref)) started.set(ref, new Promise((resolve) => { queue.push({ ref, resolve }); pump(); }));
    return started.get(ref);
  };
  return (ref) => {
    let at = -1;
    for (let i = next; i < refs.length; i++) if (refs[i] === ref) { at = i; break; }
    const p = start(ref);
    if (at >= 0) {
      next = at + 1;
      for (let i = next; i < Math.min(refs.length, next + ahead); i++) start(refs[i]);
    }
    return p.then((b) => { started.delete(ref); return b; });
  };
}

/**
 * Builds the backup. [data] has arrays of synced docs: recipes, and plan / pantry / grocery or null when not ticked.
 * o.photoBytes(ref) -> Promise<Uint8Array|null> fetches a backed-up photo; o.progress(done, total, bytes).
 * Returns {blob, name, result, skipped}; result counts recipes, photos, photosMissing and bytes.
 */
export async function buildExport(data, o = {}) {
  const now = o.now ?? new Date();
  const recipes = decode(data.recipes, (j) => recipeFromJson(j));
  const plan = data.plan ? decode(data.plan, planEntryFromJson) : null;
  const pantry = data.pantry ? decode(data.pantry, pantryItemFromJson) : null;
  const grocery = data.grocery ? decode(data.grocery, groceryItemFromJson) : null;
  const mine = recipes.out.filter((r) => r.boxId === 'my-box')
    .sort((a, b) => (a.createdAt - b.createdAt) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const files = blobFiles();
  const out = '/export/out.zip';
  // The photos the writer will ask for, in its order: backed up, with no web link standing in for them.
  const refs = mine.filter((r) => !isWeb(r.photo) && typeof r.photoRef === 'string' && r.photoRef).map((r) => r.photoRef);
  const fetchAhead = o.photoBytes ? prefetcher(refs, o.photoBytes) : null;
  let held = null;
  let n = 0;
  const cloudPhoto = fetchAhead ? async (ref) => {
    if (held) files.delete(held); // the last one is in the zip by now
    held = null;
    const bytes = await fetchAhead(ref);
    if (!bytes || !bytes.length) return null;
    held = `/photos/${++n}.jpg`;
    files.write(held, bytes);
    return held;
  } : undefined;
  const result = await CoquinaExport.write(files, {
    outPath: out, app: 'website', exportedAt: now.getTime(),
    recipes: mine,
    cooks: [], plan: plan?.out ?? null, pantry: pantry?.out ?? null, grocery: grocery?.out ?? null, stores: null,
  }, { cloudPhoto, progress: o.progress });
  const blob = new Blob(files.pieces.get(out), { type: 'application/zip' });
  files.pieces.clear();
  return {
    blob, name: zipName(now), result,
    skipped: recipes.skipped + (plan?.skipped || 0) + (pantry?.skipped || 0) + (grocery?.skipped || 0),
  };
}
