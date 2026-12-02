// Standalone family box (Todd, 2026-12-01: "the family box should be a standalone box, and members can add to it from
// their personal box", "select all" / "add to family recipes", and "de-duplicate family box if family members all try
// to move something into it"). It replaces the live view over every member's own box (familyBox.js lists).
//
//   families/{fid}/familyBox/{id}        one family recipe: {fields, fp, addedBy, addedByName, addedAt, updatedAt,
//                                        photoPath?}. Server only: no client reads or writes it.
//   families/{fid}/familyBoxIndex/{b..}  the titles, in buckets by id prefix (lib/boxIndex.js, v 4): {bucket, entries: [{i, t,
//                                        tg?, c?, e?, p?, m?, s?, ph?, by}], at, v}. Members read it (firestore.rules);
//                                        only the server writes it. An edit rewrites only the bucket its id is in.
//   families/{fid}/familyBox/{id}/{hash}.jpg in Storage: the recipe's photo, copied here from the adder's own backed-up
//                                        photo (server side, nothing uploads from the phone). Nobody reads it directly.
//
//   addToFamilyBox({familyId?, recipes: [{fields, photoRef?}]})   any member, ≤ MAX_ADD a call
//        -> {added, updated, duplicates: [title], invalid, results: [{outcome, id}] in the order sent}
//           outcome 'added' | 'updated' (the family copy is now this one) | 'duplicate' (another member's copy of the
//           same recipe is there; nothing changed) | 'invalid'. "Move to family recipes" removes the person's own
//           copy only for added / updated.
//   familyBoxExport({familyId?, after?})                           any member: up to EXPORT_PAGE recipes (no photos)
//        -> {recipes: [{id, fields}], next}    for "copy all the family's recipes" when leaving
//   removeFromFamilyBox({familyId?, ids})                          the member who added it, or the family's owner
//   familyBoxRecipe({familyId?, id, photo?})                       any member -> {recipe, addedBy, addedByName, photo?,
//        tidy?}   tidy (2026-12-02): the recipe's Tidy up flags, so a copy into My box or another box carries them
//   familyBoxRecipe({familyId?, id, photo?, pending: true})        one recipe (or change) waiting for the owner: the
//        owner may read any, a member only their own (pendingReadable) -> {pending: true, recipe, edit, submittedBy,
//        submittedByName, submittedAt, photo?, tidy?}. Todd (2026-12-02): the owner opens a waiting recipe from its
//        faded tile in the box and accepts or rejects it there. An older server answers without `pending`, so the app
//        can tell.
//
// A copy is the recipe as it stands (Todd, 2026-12-02: "pulls into or from your own box should pull flags and
// everything as-is (keep original, keep changes)"): every recipe field (simplifiedSteps beside the original steps
// included) and its Tidy up flags travel in both directions. A copy from another box the caller is in (fromBox) also
// brings that box's own flags, read here, so an older app that doesn't send them loses nothing.
//
//   markFamilyBoxTidy({familyId?, marks: [{id, tidy}]})           Tidy up's flags (Todd, 2026-12-01: "tidy up needs to
//        have a flag on every recipe for what's been done. We don't want people accidentally re-running 10000 recipes
//        over and over again"): which Tidy up tools already ran on each recipe, kept on the recipe as `tidy` {cleanup,
//        organize, simplify, simplify_aggressive, simplify_further: epoch ms}, beside `fields` (never in them). The same
//        people who may change a recipe may flag it; flags only ever add up (a tool once done stays done, edited or
//        not). ≤ TIDY_MAX a call -> {marked, refused, gone}. familyBoxExport hands the flags out with each recipe, and an
//        add brings the adder's own flags along (`tidy` beside `fields`).
//
//   updateFamilyBoxRecipe({familyId?, id, fields})                 the member who added it, or the owner: edits it in
//        place (same id). The owner's edit goes straight in; the adder's waits for the owner like an add (pending with
//        edit: true), since the owner approves everything that moves in. -> {id, outcome: 'updated' | 'pending'}
//
// Index entries (v 2) also carry g (up to 20 ingredient names, so search by ingredient and the protein filter work on
// the family box) and a (when it was added, for the Recent sort). An index written before v 2 is rebuilt from the box
// on its next write.
//
// Owner approval (Todd, 2026-12-01: "the family owner needs to approve everything that moves in"): a member who is
// not the owner sends to families/{fid}/familyBoxPending/{id} (server only, same id) and gets 'pending' back. The owner
// lists, approves or declines them (familyBoxPending, decideFamilyBoxPending: some or all, FAMILY_DECIDE_MAX a call);
// a member lists only their own. Approval checks duplicates again. The owner's own adds go straight in.
// A Friend Group (families.js, kind 'friends') has no approval: nobody limits anyone there, so every member's adds and
// edits go straight in, as the owner's do in a family.
//
// De-duplication: a recipe's id in the family box is a hash of what it IS (fingerprintOf: the title plus the
// ingredient names, or the title plus the source web address when it has one). The same recipe added by two members,
// or pulled into two boxes and added back by both, lands on the same id: the first add wins and later adds by others
// are reported as duplicates. The adder adding it again updates the family copy. Recipes that only share a name have
// different ingredients, so they stay apart.
'use strict';

const crypto = require('node:crypto');
const { HttpsError } = require('firebase-functions/v2/https');
const { onCall } = require('./lib/appCheck'); // App Check monitor in front of every callable
const { getFirestore } = require('firebase-admin/firestore');
const { REGION, AI_ENFORCE_APP_CHECK, WEB_ORIGINS } = require('./config');
const boxIndex = require('./lib/boxIndex');
const moveCarry = require('./lib/moveCarry');

const BOX = 'familyBox';
const INDEX = 'familyBoxIndex';
const PENDING = 'familyBoxPending';
const DECIDE_MAX = 150;
const MAX_ADD = 40;
const MAX_FIELDS_BYTES = 80 * 1024;
// Todd (2026-12-01): Lifestyle found nothing in the family box; diet tags (Organize adds them last) fell past the old 8-tag cut.
const MAX_TAGS = 24;
const INDEX_VERSION = 4; // 3: entries also carry courses (c) and ease (e); 4: stable buckets by id prefix (lib/boxIndex.js)
const MAX_NAMES = 60; // was 20: Have everything and the Ingredient chip need every ingredient
const PHOTO_REF = /^users\/([A-Za-z0-9_-]{1,128})\/recipes\/([A-Za-z0-9_-]{1,128})\/([0-9a-f]{32})\.jpg$/;
const MAX_PHOTO_BYTES = 512 * 1024;
// The adder's own marks never go to the family (same list as familyBox.js).
// `tidy` (2026-12-01) is the recipe's own Tidy up flags: the box keeps its own beside `fields` (markFamilyBoxTidy).
const PRIVATE_FIELDS = ['id', '_ts', '_m', 'isDeleted', 'photoRef', 'favorite', 'rating', 'easeRating', 'cookedCount',
  'makeSecondsTotal', 'makeTimedCount', 'boxId', 'notes', 'tidy'];
const TIDY_TOOLS = ['cleanup', 'organize', 'simplify', 'simplify_aggressive', 'simplify_further'];
const TIDY_MAX = 200;
const DAY_MS = 24 * 60 * 60 * 1000;

const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const callOpts = { region: REGION, enforceAppCheck: AI_ENFORCE_APP_CHECK && !inEmulator, cors: WEB_ORIGINS, timeoutSeconds: 120 };

const norm = (s) => String(s || '').toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '')
  .replace(/[^a-z0-9]+/g, ' ').trim();

/** Pure: the ingredient's name for matching ("2 cups grated cheddar" and {name: "cheddar"} both count). */
function ingredientName(i) {
  if (typeof i === 'string') return norm(i).replace(/\b\d+\b/g, '').replace(/\s+/g, ' ').trim();
  if (!i || typeof i !== 'object') return '';
  if (typeof i.name === 'string' && i.name.trim()) return norm(i.name);
  return ingredientName(i.raw);
}

/** Pure: a web address without its scheme, "www.", query or trailing slash. */
function cleanUrl(u) {
  if (typeof u !== 'string' || !/^https?:\/\//i.test(u)) return '';
  try {
    const x = new URL(u);
    return `${x.hostname.replace(/^www\./, '')}${x.pathname.replace(/\/+$/, '')}`.toLowerCase();
  } catch {
    return '';
  }
}

/** Pure: what makes two recipes the same one. */
function fingerprintOf(fields) {
  const title = norm(fields && fields.title);
  const url = cleanUrl(fields && fields.sourceUrl);
  if (url) return `u|${title}|${url}`;
  const names = [...new Set((Array.isArray(fields && fields.ingredients) ? fields.ingredients : []).map(ingredientName).filter(Boolean))].sort();
  return `i|${title}|${names.join(',')}`;
}

/** Pure: the family box id for a fingerprint (24 hex characters). */
const idOf = (fp) => crypto.createHash('sha256').update(fp).digest('hex').slice(0, 24);

/** Pure: the fields a member may put in the family box, or null when it isn't a recipe. */
function cleanFields(fields) {
  if (!fields || typeof fields !== 'object' || Array.isArray(fields)) return null;
  if (typeof fields.title !== 'string' || !fields.title.trim()) return null;
  const out = {};
  for (const [k, v] of Object.entries(fields)) if (!PRIVATE_FIELDS.includes(k) && v !== undefined) out[k] = v;
  if (typeof out.photo === 'string' && !/^https?:\/\//.test(out.photo)) delete out.photo;
  out.title = out.title.trim().slice(0, 200);
  if (Buffer.byteLength(JSON.stringify(out)) > MAX_FIELDS_BYTES) return null;
  return out;
}

/** Pure: Tidy up's flags as a phone sends them -> {tool: epoch ms} with only the known tools and sane times (none: null). */
function cleanTidy(v, now = Date.now()) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const out = {};
  for (const t of TIDY_TOOLS) {
    const x = v[t];
    if (typeof x === 'number' && Number.isFinite(x) && x > 0 && x <= now + DAY_MS) out[t] = Math.trunc(x);
  }
  return Object.keys(out).length ? out : null;
}

/** Pure: two flag records together (a tool done in either is done; the later time kept). Null when neither has any. */
function mergeTidy(a, b) {
  const x = cleanTidy(a, Infinity);
  const y = cleanTidy(b, Infinity);
  if (!x) return y;
  if (!y) return x;
  const out = {};
  for (const t of TIDY_TOOLS) if (x[t] !== undefined || y[t] !== undefined) out[t] = Math.max(x[t] || 0, y[t] || 0);
  return out;
}

/** Pure: what familyBoxRecipe hands out for one box doc (photo apart): its fields, who added it and its flags. */
function boxRecipeOut(d) {
  const out = { recipe: d && d.fields, addedBy: (d && d.addedBy) || null, addedByName: (d && d.addedByName) || null };
  const tidy = cleanTidy(d && d.tidy);
  if (tidy) out.tidy = tidy;
  return out;
}

/** Pure: a base64 JPEG sent with a recipe, as bytes; null when it isn't one or is too big. */
function jpegBytes(b64) {
  if (typeof b64 !== 'string' || b64.length === 0 || b64.length > Math.ceil(MAX_PHOTO_BYTES / 3) * 4 + 4) return null;
  const bytes = Buffer.from(b64, 'base64');
  if (bytes.length < 4 || bytes.length > MAX_PHOTO_BYTES || bytes[0] !== 0xff || bytes[1] !== 0xd8) return null;
  return bytes;
}

/** Pure: one index entry. */
function entryOf(id, fields, by, hasPhoto, addedAt) {
  const n = (v) => (Number.isFinite(v) && v > 0 ? Math.trunc(v) : null);
  const m = n(fields.totalMinutes) ?? (n(fields.prepMinutes) || n(fields.cookMinutes) ? (n(fields.prepMinutes) || 0) + (n(fields.cookMinutes) || 0) : null);
  const e = { i: id, t: String(fields.title).slice(0, 140), by };
  const tg = (Array.isArray(fields.tags) ? fields.tags : []).filter((x) => typeof x === 'string').slice(0, MAX_TAGS).map((x) => x.slice(0, 40));
  if (tg.length) e.tg = tg;
  if (m) e.m = m;
  if (n(fields.servings)) e.s = n(fields.servings);
  if (hasPhoto || (typeof fields.photo === 'string' && /^https?:\/\//.test(fields.photo))) e.ph = true;
  const g = [...new Set((Array.isArray(fields.ingredients) ? fields.ingredients : []).map(ingredientName).filter(Boolean))]
    .slice(0, MAX_NAMES).map((x) => x.slice(0, 40));
  if (g.length) e.g = g;
  // Todd (2026-12-01): the Course and Ease filter chips found nothing in the family box: the index had no courses/ease.
  const c = (Array.isArray(fields.courses) ? fields.courses : []).filter((x) => ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].includes(x));
  if (c.length) e.c = [...new Set(c)];
  if (typeof fields.protein === 'string' && fields.protein.trim()) e.p = fields.protein.trim().slice(0, 30);
  if (Number.isFinite(fields.easeRating) && fields.easeRating >= 1 && fields.easeRating <= 5) e.e = Math.trunc(fields.easeRating);
  if (Number.isFinite(addedAt) && addedAt > 0) e.a = Math.trunc(addedAt);
  return e;
}

/** Pure: may [uid] remove a family recipe added by [addedBy] from [family]? */
function decideRemove({ family, uid, addedBy, ownerUid }) {
  const members = family && Array.isArray(family.memberUids) ? family.memberUids : [];
  if (!members.includes(uid)) return { ok: false, code: 'permission-denied', message: "You're not in that family any more." };
  if (uid !== addedBy && uid !== ownerUid) {
    return { ok: false, code: 'permission-denied', message: "Only the person who added it, or the family's owner, can remove it." };
  }
  return { ok: true };
}

const db = () => getFirestore();

/** The caller's family (the named one if they are in it, else their current one) and its data. */
async function familyOf(request) {
  if (!request.auth || !request.auth.uid) throw new HttpsError('unauthenticated', 'Sign in first.');
  const uid = request.auth.uid;
  const { pickFamily } = require('./families');
  const mine = await db().collection('familyMembers').doc(uid).get();
  const fid = pickFamily(mine.exists ? mine.data() : null, (request.data || {}).familyId);
  if (!fid) throw new HttpsError('not-found', "You're not in a family.");
  const snap = await db().collection('families').doc(fid).get();
  const family = snap.exists ? snap.data() : null;
  if (!family || !(family.memberUids || []).includes(uid)) throw new HttpsError('permission-denied', "You're not in that family any more.");
  return { uid, fid, family, ref: snap.ref };
}

/** Rewrites the index in [tx] after [change] (entries map: id -> entry | null to drop): only the buckets the changed
 * ids are in (lib/boxIndex.js). An old numbered index is converted on its first write; one older than v 3 is rebuilt
 * from the box itself (tools/backfill-family-index.js converts every box ahead of time instead). */
async function rewriteIndex(tx, famRef, change) {
  const rebuild = async () => {
    const all = new Map();
    const box = await tx.get(famRef.collection(BOX));
    for (const d of box.docs) {
      const f = d.get('fields');
      if (f && typeof f.title === 'string') all.set(d.id, entryOf(d.id, f, d.get('addedBy') || null, !!d.get('photoPath'), d.get('addedAt')));
    }
    return all;
  };
  return boxIndex.rewriteBuckets(tx, famRef.collection(INDEX), change, { version: INDEX_VERSION, rebuild });
}

/** Pure: a recipe's {familyId, id} source box, or null when it doesn't look like one. */
function fromBoxOf(v) {
  if (!v || typeof v !== 'object') return null;
  const familyId = typeof v.familyId === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(v.familyId) ? v.familyId : null;
  const id = typeof v.id === 'string' && /^[0-9a-f]{24}$/.test(v.id) ? v.id : null;
  return familyId && id ? { familyId, id } : null;
}

/** Copies the photo of [from] (a box recipe) into [destDir] when [uid] is a member of that box. Returns the new path. */
async function copyBoxPhoto(from, uid, destDir) {
  const src = await db().collection('families').doc(from.familyId).get();
  if (!src.exists || !(src.get('memberUids') || []).includes(uid)) return null;
  const rec = await src.ref.collection(BOX).doc(from.id).get();
  const path = rec.exists ? rec.get('photoPath') : null;
  if (typeof path !== 'string' || !path.startsWith(`families/${from.familyId}/${BOX}/${from.id}/`)) return null;
  const { getStorage } = require('firebase-admin/storage');
  const bucket = getStorage().bucket();
  const dest = `${destDir}/${path.split('/').pop()}`;
  const [exists] = await bucket.file(dest).exists();
  if (!exists) {
    // Already a box photo (it went through the same checks once), so only a sanity cap here.
    const [meta] = await bucket.file(path).getMetadata();
    if (!(Number(meta.size) > 0 && Number(meta.size) <= 8 * 1024 * 1024)) return null;
    await bucket.file(path).copy(bucket.file(dest));
  }
  return dest;
}

/** The Tidy up flags of [from] (a box recipe) when [uid] is a member of that box, else null. */
async function boxTidyOf(from, uid) {
  const src = await db().collection('families').doc(from.familyId).get();
  if (!src.exists || !(src.get('memberUids') || []).includes(uid)) return null;
  const rec = await src.ref.collection(BOX).doc(from.id).get();
  return rec.exists ? cleanTidy(rec.get('tidy')) : null;
}

const addToFamilyBox = onCall(callOpts, async (request) => {
  const { uid, fid, family, ref: famRef } = await familyOf(request);
  const list = (request.data || {}).recipes;
  if (!Array.isArray(list) || list.length === 0 || list.length > MAX_ADD) {
    throw new HttpsError('invalid-argument', `Send 1 to ${MAX_ADD} recipes at a time.`);
  }
  const name = (family.members && family.members[uid] && family.members[uid].name) || 'Member';
  const wanted = new Map(); // id -> {fields, fp, photoRef}
  const order = []; // per recipe sent: its id, or null when invalid
  let invalid = 0;
  for (const r of list) {
    const fields = cleanFields(r && r.fields);
    if (!fields) { invalid++; order.push(null); continue; }
    const fp = fingerprintOf(fields);
    const id = idOf(fp);
    order.push(id);
    // A move carries the mover's own marks, cook history and Rate answers to the recipe in its new home (lib/moveCarry.js).
    const carry = r.move === true ? moveCarry.carryOf(r.fields, r.ownId) : null;
    if (!wanted.has(id)) wanted.set(id, { fields, fp, photoRef: r.photoRef, move: r.move === true, photoJpeg: typeof r.photoJpeg === 'string' ? r.photoJpeg : null, fromBox: fromBoxOf(r && r.fromBox), tidy: cleanTidy(r && r.tidy), carry });
  }
  // A copy from another box brings that box's flags too (2026-12-02), together with any the caller sent.
  await Promise.all([...wanted.values()].filter((w) => w.fromBox && w.fromBox.familyId !== fid).map(async (w) => {
    const theirs = await boxTidyOf(w.fromBox, uid).catch(() => null);
    w.tidy = mergeTidy(w.tidy, theirs);
  }));
  // Photos first (best effort): the adder's own backed-up photo, copied inside the bucket.
  const photos = new Map();
  const { getStorage } = require('firebase-admin/storage');
  await Promise.all([...wanted].map(async ([id, w]) => {
    // 2026-12-01 (Todd: "make sure friend groups see the pictures too"): a copy from another family or friend group
    // box the caller is in brings that box's photo along (server to server; nobody gains a read they didn't have).
    if (w.fromBox && w.fromBox.familyId !== fid) {
      const dest = await copyBoxPhoto(w.fromBox, uid, `families/${fid}/${BOX}/${id}`).catch((e) => {
        console.warn('family box photo copy skipped', e && e.code);
        return null;
      });
      if (dest) { photos.set(id, dest); return; }
    }
    const m = typeof w.photoRef === 'string' ? PHOTO_REF.exec(w.photoRef) : null;
    if (!m || m[1] !== uid) {
      // 2026-12-01: a photo that is only on the phone comes along in the call itself (a JPEG, at most 512 KB).
      const bytes = jpegBytes(w.photoJpeg);
      if (!bytes) return;
      try {
        const hash = crypto.createHash('sha256').update(bytes).digest('hex').slice(0, 32);
        const dest = `families/${fid}/${BOX}/${id}/${hash}.jpg`;
        await getStorage().bucket().file(dest).save(bytes, { contentType: 'image/jpeg', resumable: false });
        photos.set(id, dest);
      } catch (e) {
        console.warn('family box photo upload skipped', e && e.code);
      }
      return;
    }
    try {
      const bucket = getStorage().bucket();
      const dest = `families/${fid}/${BOX}/${id}/${m[3]}.jpg`;
      const [exists] = await bucket.file(dest).exists();
      if (!exists) {
        const [meta] = await bucket.file(w.photoRef).getMetadata();
        if (!(Number(meta.size) > 0 && Number(meta.size) <= MAX_PHOTO_BYTES)) return;
        await bucket.file(w.photoRef).copy(bucket.file(dest));
      }
      photos.set(id, dest);
    } catch (e) {
      console.warn('family box photo skipped', e && e.code);
    }
  }));
  const { familyOwner, isFriends } = require('./families');
  const isOwner = familyOwner(family) === uid || isFriends(family);
  const result = await db().runTransaction(async (tx) => {
    const refs = [...wanted.keys()].map((id) => famRef.collection(BOX).doc(id));
    const snaps = refs.length ? await tx.getAll(...refs) : [];
    const pendRefs = isOwner ? [] : [...wanted.keys()].map((id) => famRef.collection(PENDING).doc(id));
    const pendSnaps = pendRefs.length ? await tx.getAll(...pendRefs) : [];
    // The mover's marks already on these box recipes (an owner's or a Friend Group member's move lands now).
    const carried = isOwner ? [...wanted].filter(([, w]) => moveCarry.hasMarks(w.carry)).map(([id]) => id) : [];
    const carryRefs = new Map(carried.map((id) => [id, moveCarry.refsOf(db(), uid, fid, id)]));
    const carrySnaps = carried.length ? await tx.getAll(...carried.map((id) => carryRefs.get(id).marks)) : [];
    const markSnap = new Map(carried.map((id, k) => [id, carrySnaps[k]]));
    const out = { added: 0, updated: 0, pending: 0, duplicates: [], invalid };
    const outcome = new Map();
    const change = new Map();
    const writes = [];
    const carries = [];
    snaps.forEach((s, k) => {
      const id = refs[k].id;
      const w = wanted.get(id);
      const photoPath = photos.get(id) || (s.exists ? s.get('photoPath') : null) || null;
      if (s.exists && s.get('addedBy') !== uid && (family.memberUids || []).includes(s.get('addedBy'))) {
        out.duplicates.push(String(s.get('fields.title') || w.fields.title));
        outcome.set(id, 'duplicate');
        return;
      }
      if (!isOwner) {
        const p = pendSnaps[k];
        if (p.exists && p.get('submittedBy') !== uid) {
          out.duplicates.push(String(p.get('fields.title') || w.fields.title));
          outcome.set(id, 'duplicate');
          return;
        }
        const pend = { fields: w.fields, fp: w.fp, submittedBy: uid, submittedByName: name, submittedAt: Date.now(), move: w.move };
        if (photos.get(id)) pend.photoPath = photos.get(id);
        if (w.tidy) pend.tidy = w.tidy;
        // Waits with it, server only (never handed out): applied when the owner approves (decideFamilyBoxPending).
        if (w.carry) pend.carry = w.carry;
        writes.push([pendRefs[k], pend, false]);
        out.pending++;
        outcome.set(id, 'pending');
        return;
      }
      const doc = { fields: w.fields, fp: w.fp, addedBy: uid, addedByName: name, updatedAt: Date.now() };
      if (photoPath) doc.photoPath = photoPath;
      // Flags only add up: merged into what the box has (set with merge merges the map key by key).
      if (w.tidy) doc.tidy = w.tidy;
      if (!s.exists) { doc.addedAt = Date.now(); out.added++; } else out.updated++;
      outcome.set(id, s.exists ? 'updated' : 'added');
      writes.push([refs[k], doc, s.exists]);
      change.set(id, entryOf(id, w.fields, uid, !!photoPath, s.exists ? s.get('addedAt') : doc.addedAt));
      if (w.carry) carries.push([id, w.carry]);
    });
    if (change.size > 0) await rewriteIndex(tx, famRef, change);
    for (const [r, d, existed] of writes) tx.set(r, d, { merge: existed });
    // After every read: the mover's marks and cook history onto the recipe in its new home.
    for (const [id, c] of carries) if (carryRefs.has(id)) moveCarry.writeCarry(tx, carryRefs.get(id), markSnap.get(id), c);
    out.rateMoves = carries.filter(([, c]) => c.ownId).map(([id, c]) => [c.ownId, moveCarry.markKey(fid, id)]);
    // A recipe sent twice in one call: the second is a duplicate of the first.
    const seen = new Set();
    out.results = order.map((id) => {
      if (id === null) return { outcome: 'invalid', id: null };
      const o = seen.has(id) ? 'duplicate' : outcome.get(id);
      seen.add(id);
      return { outcome: o, id };
    });
    return out;
  });
  // Rate's answers on the moved recipes follow them (best effort; the move itself is done).
  const rateMoves = result.rateMoves || [];
  delete result.rateMoves;
  if (rateMoves.length) await moveCarry.moveRateVotes(db(), uid, rateMoves);
  return result;
});

const removeFromFamilyBox = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const ids = (request.data || {}).ids;
  if (!Array.isArray(ids) || ids.length === 0 || ids.length > 200 || !ids.every((x) => typeof x === 'string' && /^[0-9a-f]{24}$/.test(x))) {
    throw new HttpsError('invalid-argument', 'Say which recipes.');
  }
  const { familyOwner } = require('./families');
  const ownerUid = familyOwner(family);
  const removed = await db().runTransaction(async (tx) => {
    const refs = ids.map((id) => famRef.collection(BOX).doc(id));
    const snaps = await tx.getAll(...refs);
    const change = new Map();
    const gone = [];
    for (const s of snaps) {
      if (!s.exists) { change.set(s.id, null); continue; }
      const d = decideRemove({ family, uid, addedBy: s.get('addedBy'), ownerUid });
      if (!d.ok) throw new HttpsError(d.code, d.message);
      change.set(s.id, null);
      gone.push(s);
    }
    await rewriteIndex(tx, famRef, change);
    for (const s of gone) tx.delete(s.ref);
    return gone.map((s) => s.get('photoPath')).filter(Boolean);
  });
  const { getStorage } = require('firebase-admin/storage');
  await Promise.all(removed.map((p) => getStorage().bucket().file(p).delete().catch(() => {})));
  return { removed: ids.length };
});

/** Pure: may [uid] read a recipe waiting for approval that [submittedBy] sent? The owner reads every one (to decide),
 *  a member only their own (the same people familyBoxPending lists it to). */
function pendingReadable({ uid, ownerUid, submittedBy }) {
  return typeof uid === 'string' && uid !== '' && (uid === ownerUid || uid === submittedBy);
}

/** Pure: the reply for one waiting recipe (familyBoxRecipe with pending: true). */
function pendingReply(data) {
  const d = data || {};
  return {
    pending: true, recipe: d.fields || null, edit: d.edit === true, submittedBy: d.submittedBy || null,
    submittedByName: d.submittedByName || 'Member', submittedAt: Number.isFinite(d.submittedAt) ? d.submittedAt : 0,
    // The same names the box copy has, so a reader that only knows those still works.
    addedBy: d.submittedBy || null, addedByName: d.submittedByName || 'Member',
    // Its Tidy up flags, as the box copy has them (2026-12-02: copies carry everything as-is).
    ...(cleanTidy(d.tidy) ? { tidy: cleanTidy(d.tidy) } : {}),
  };
}

/** Pure: the numbers a waiting recipe's tile shows (minutes, servings), as its index entry would carry them. */
function pendingTileOf(fields) {
  const f = fields || {};
  const e = typeof f.title === 'string' ? entryOf('x', f, null, false, null) : {};
  const out = {};
  if (e.m) out.m = e.m;
  if (e.s) out.s = e.s;
  return out;
}

async function photoBase64(path) {
  if (typeof path !== 'string' || !path) return null;
  try {
    const { getStorage } = require('firebase-admin/storage');
    const [bytes] = await getStorage().bucket().file(path).download();
    if (bytes.length > 0 && bytes.length <= MAX_PHOTO_BYTES) return bytes.toString('base64');
  } catch (e) {
    console.warn('family box photo not sent', e && e.code);
  }
  return null;
}

const familyBoxRecipe = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const id = (request.data || {}).id;
  if (typeof id !== 'string' || !/^[0-9a-f]{24}$/.test(id)) throw new HttpsError('invalid-argument', 'Say which recipe.');
  if ((request.data || {}).pending === true) {
    const p = await famRef.collection(PENDING).doc(id).get();
    const { familyOwner } = require('./families');
    // Someone else's waiting recipe reads as gone to a member, the same as one already decided.
    if (!p.exists || !pendingReadable({ uid, ownerUid: familyOwner(family), submittedBy: p.get('submittedBy') })) {
      throw new HttpsError('not-found', "That recipe isn't waiting for approval any more.");
    }
    const out = pendingReply(p.data());
    if ((request.data || {}).photo === true) {
      const b = await photoBase64(p.get('photoPath'));
      if (b) out.photo = b;
    }
    return out;
  }
  const snap = await famRef.collection(BOX).doc(id).get();
  if (!snap.exists) throw new HttpsError('not-found', "That recipe isn't in the family box any more.");
  // Its Tidy up flags too (2026-12-02), so a copy carries them (Todd: "pull flags and everything as-is").
  const out = boxRecipeOut(snap.data());
  const path = (request.data || {}).photo === true ? snap.get('photoPath') : null;
  if (typeof path === 'string' && path) {
    try {
      const { getStorage } = require('firebase-admin/storage');
      const [bytes] = await getStorage().bucket().file(path).download();
      if (bytes.length > 0 && bytes.length <= MAX_PHOTO_BYTES) out.photo = bytes.toString('base64');
    } catch (e) {
      console.warn('family box photo not sent', e && e.code);
    }
  }
  return out;
});

/** Photos asked for in one familyBoxPhotos call (each at most 512 KB, so a reply stays well under 10 MB). */
const PHOTOS_MAX = 12;

/** Pure: a website photo's https address, or null (anything else is never handed out). */
function webPhotoOf(p) {
  if (typeof p !== 'string' || p.length > 2048 || !/^https:\/\//i.test(p)) return null;
  try { return new URL(p).protocol === 'https:' ? p : null; } catch { return null; }
}

/** Pure: the ids a familyBoxPhotos call may ask for (box ids only, no repeats, at most PHOTOS_MAX). */
function photoIdsOf(data) {
  const ids = Array.isArray((data || {}).ids) ? data.ids : [];
  return [...new Set(ids.filter((x) => typeof x === 'string' && /^[0-9a-f]{24}$/.test(x)))].slice(0, PHOTOS_MAX);
}

/** Pure: the thumbnail size a familyBoxPhotos call asks for ('small' | 'medium'), or null for the original. */
function photoSizeOf(data) {
  const z = (data || {}).size;
  return z === 'small' || z === 'medium' ? z : null;
}

/**
 * Family box photos to show (Todd, 2026-12-01: the imported recipes showed no photos). A member asks for the photos
 * of up to 12 family recipes and gets {photos: {id: {h, b} | {u}}}: h = the stored file's content hash (its name), b =
 * the JPEG in base64; u = a website photo's address (nothing stored). Membership is checked here, as for every family
 * box call: the Storage objects stay server-only, no rule changes. The phone and the website keep each photo, so one
 * is fetched once.
 *
 * size (2026-12-02, photos ready for scale): 'small' (grids) or 'medium' (the recipe page) hands out that WebP
 * thumbnail instead, as {h, b, z: size, t: 'image/webp'}, when it has been made (lib/photoThumbs.js); otherwise the
 * original as before (no z). Without size (every app and website from before), exactly as before.
 */
const familyBoxPhotos = onCall(callOpts, async (request) => {
  const { ref: famRef } = await familyOf(request);
  const ids = photoIdsOf(request.data);
  if (!ids.length) return { photos: {} };
  const size = photoSizeOf(request.data);
  const snaps = await db().getAll(...ids.map((id) => famRef.collection(BOX).doc(id)), { fieldMask: ['photoPath', 'fields.photo'] });
  const { getStorage } = require('firebase-admin/storage');
  const { thumbNameOf } = require('./lib/photoThumbs');
  const bucket = getStorage().bucket();
  const photos = {};
  await Promise.all(snaps.map(async (s) => {
    const path = s.exists ? s.get('photoPath') : null;
    const web = s.exists ? webPhotoOf(s.get('fields.photo')) : null;
    if (!path && web) { photos[s.id] = { u: web }; return; }
    if (typeof path !== 'string' || !path.startsWith(`${famRef.path}/${BOX}/`)) return;
    const h = path.slice(path.lastIndexOf('/') + 1).replace(/\.jpg$/, '');
    const thumb = size ? thumbNameOf(path, size) : null;
    if (thumb) {
      try {
        const [bytes] = await bucket.file(thumb).download();
        if (bytes.length > 0 && bytes.length <= MAX_PHOTO_BYTES) {
          photos[s.id] = { h, b: bytes.toString('base64'), z: size, t: 'image/webp' };
          return;
        }
      } catch {
        // Not made yet (or never will be): the original below.
      }
    }
    try {
      const [bytes] = await bucket.file(path).download();
      if (bytes.length > 0 && bytes.length <= MAX_PHOTO_BYTES) {
        photos[s.id] = { h, b: bytes.toString('base64') };
      }
    } catch (e) {
      console.warn('family box photo not sent', e && e.code);
    }
  }));
  return { photos };
});

/** Pure: the owner sees every waiting recipe, a member only their own. */
function visiblePending(rows, uid, isOwner) {
  return rows.filter((r) => isOwner || r.submittedBy === uid);
}

const familyBoxPending = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const { familyOwner } = require('./families');
  const isOwner = familyOwner(family) === uid;
  const q = isOwner ? famRef.collection(PENDING) : famRef.collection(PENDING).where('submittedBy', '==', uid);
  const snap = await q.select('fields.title', 'fields.totalMinutes', 'fields.prepMinutes', 'fields.cookMinutes', 'fields.servings', 'submittedBy', 'submittedByName', 'submittedAt', 'move', 'photoPath', 'edit').get();
  // m, s (2026-12-02): minutes and servings for the waiting recipe's tile in the box, as an index entry has them.
  const rows = snap.docs.map((d) => ({
    id: d.id, title: String(d.get('fields.title') || ''), submittedBy: d.get('submittedBy'), submittedByName: d.get('submittedByName') || 'Member',
    submittedAt: d.get('submittedAt') || 0, move: d.get('move') === true, ph: !!d.get('photoPath'), edit: d.get('edit') === true,
    ...pendingTileOf(d.get('fields')),
  }));
  return { owner: isOwner, pending: visiblePending(rows, uid, isOwner).sort((a, b) => a.submittedAt - b.submittedAt) };
});

const decideFamilyBoxPending = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const { familyOwner } = require('./families');
  if (familyOwner(family) !== uid) throw new HttpsError('permission-denied', "Only the family's owner can approve recipes.");
  const d = request.data || {};
  const approve = d.approve === true;
  let ids;
  if (d.all === true) {
    ids = (await famRef.collection(PENDING).select().limit(DECIDE_MAX).get()).docs.map((x) => x.id);
  } else {
    ids = d.ids;
    if (!Array.isArray(ids) || ids.length === 0 || ids.length > DECIDE_MAX || !ids.every((x) => typeof x === 'string' && /^[0-9a-f]{24}$/.test(x))) {
      throw new HttpsError('invalid-argument', 'Say which recipes.');
    }
  }
  if (ids.length === 0) return { approved: 0, declined: 0, duplicates: [], left: 0 };
  const dropPhotos = [];
  const rateMoves = new Map(); // submitter -> [[ownId, box key]]
  const out = await db().runTransaction(async (tx) => {
    const pRefs = ids.map((id) => famRef.collection(PENDING).doc(id));
    const bRefs = ids.map((id) => famRef.collection(BOX).doc(id));
    const pSnaps = await tx.getAll(...pRefs);
    const bSnaps = approve ? await tx.getAll(...bRefs) : [];
    // A move's carry (the mover's marks and cook history, lib/moveCarry.js): their marks already on the box recipe.
    const carried = approve ? pSnaps.map((p, k) => [p, k]).filter(([p]) => p.exists && moveCarry.hasMarks(p.get('carry'))) : [];
    const carryRefs = new Map(carried.map(([p, k]) => [k, moveCarry.refsOf(db(), p.get('submittedBy'), famRef.id, ids[k])]));
    const carrySnaps = carried.length ? await tx.getAll(...carried.map(([, k]) => carryRefs.get(k).marks)) : [];
    const markSnap = new Map(carried.map(([, k], j) => [k, carrySnaps[j]]));
    const res = { approved: 0, declined: 0, duplicates: [] };
    const change = new Map();
    const sets = [];
    const carries = [];
    pSnaps.forEach((p, k) => {
      if (!p.exists) return;
      const by = p.get('submittedBy');
      const b = approve ? bSnaps[k] : null;
      const isEdit = p.get('edit') === true;
      // An edit of a recipe that has left the box meanwhile doesn't bring it back.
      const editGone = isEdit && approve && !b.exists;
      const takenByOther = !isEdit && b && b.exists && b.get('addedBy') !== by && (family.memberUids || []).includes(b.get('addedBy'));
      if (!approve || takenByOther || editGone || !(family.memberUids || []).includes(by)) {
        if (takenByOther) res.duplicates.push(String(p.get('fields.title') || ''));
        else res.declined++;
        const ph = p.get('photoPath');
        if (ph && !(b && b.exists && b.get('photoPath') === ph)) dropPhotos.push(ph);
        return;
      }
      const fields = p.get('fields');
      const photoPath = p.get('photoPath') || (b.exists ? b.get('photoPath') : null) || null;
      // An edit keeps who added it; an add becomes the submitter's.
      const addedBy = isEdit ? b.get('addedBy') : by;
      const addedByName = isEdit ? (b.get('addedByName') || 'Member') : (p.get('submittedByName') || 'Member');
      const doc = { fields, fp: p.get('fp'), addedBy, addedByName, updatedAt: Date.now(), approvedBy: uid };
      if (photoPath) doc.photoPath = photoPath;
      const tidy = cleanTidy(p.get('tidy'));
      if (tidy) doc.tidy = tidy;
      if (!b.exists) doc.addedAt = Date.now();
      sets.push([bRefs[k], doc, b.exists]);
      change.set(ids[k], entryOf(ids[k], fields, addedBy, !!photoPath, b.exists ? b.get('addedAt') : doc.addedAt));
      res.approved++;
      const carry = !isEdit && p.get('move') === true ? p.get('carry') : null;
      if (carry && typeof carry === 'object') carries.push([k, by, carry]);
    });
    if (change.size > 0) await rewriteIndex(tx, famRef, change);
    for (const [r, doc, existed] of sets) tx.set(r, doc, { merge: existed });
    for (const r of pRefs) tx.delete(r);
    // After every read: the mover's marks onto the approved recipe; Rate's answers follow once it's committed.
    rateMoves.clear();
    for (const [k, by, c] of carries) {
      if (carryRefs.has(k)) moveCarry.writeCarry(tx, carryRefs.get(k), markSnap.get(k), c);
      if (typeof c.ownId === 'string') rateMoves.set(by, [...(rateMoves.get(by) || []), [c.ownId, moveCarry.markKey(famRef.id, ids[k])]]);
    }
    return res;
  });
  for (const [by, moves] of rateMoves) await moveCarry.moveRateVotes(db(), by, moves);
  const { getStorage } = require('firebase-admin/storage');
  await Promise.all(dropPhotos.map((ph) => getStorage().bucket().file(ph).delete().catch(() => {})));
  const left = (await famRef.collection(PENDING).count().get()).data().count;
  return { ...out, left };
});

/** Pure: may [uid] change a family recipe added by [addedBy]? The same people who may remove it. */
function decideEdit(o) {
  const d = decideRemove(o);
  if (!d.ok && d.message.startsWith('Only')) return { ...d, message: "Only the person who added it, or the family's owner, can change it." };
  return d;
}

const updateFamilyBoxRecipe = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const d = request.data || {};
  if (typeof d.id !== 'string' || !/^[0-9a-f]{24}$/.test(d.id)) throw new HttpsError('invalid-argument', 'Say which recipe.');
  const fields = cleanFields(d.fields);
  if (!fields) throw new HttpsError('invalid-argument', 'Give it a title (and keep it under 80 KB).');
  const { familyOwner, isFriends } = require('./families');
  const ownerUid = familyOwner(family);
  const name = (family.members && family.members[uid] && family.members[uid].name) || 'Member';
  const straightIn = uid === ownerUid || isFriends(family);
  return db().runTransaction(async (tx) => {
    const ref = famRef.collection(BOX).doc(d.id);
    const pRef = famRef.collection(PENDING).doc(d.id);
    const [s, p] = await tx.getAll(ref, pRef);
    if (!s.exists) throw new HttpsError('not-found', "That recipe isn't in the family box any more.");
    const ok = decideEdit({ family, uid, addedBy: s.get('addedBy'), ownerUid });
    if (!ok.ok) throw new HttpsError(ok.code, ok.message);
    // Photos aren't changed here: the family copy keeps the photo it has, and a web photo it had.
    const kept = s.get('fields.photo');
    if (fields.photo === undefined && typeof kept === 'string' && /^https?:\/\//.test(kept)) fields.photo = kept;
    const fp = fingerprintOf(fields);
    if (straightIn) {
      const change = new Map([[d.id, entryOf(d.id, fields, s.get('addedBy') || null, !!s.get('photoPath'), s.get('addedAt'))]]);
      await rewriteIndex(tx, famRef, change);
      tx.set(ref, { fields, fp, updatedAt: Date.now(), editedBy: uid }, { merge: true });
      // A change the adder sent that is still waiting: the owner's own edit replaces it.
      if (p.exists && p.get('edit') === true) tx.delete(pRef);
      return { id: d.id, outcome: 'updated' };
    }
    if (p.exists && p.get('submittedBy') !== uid) throw new HttpsError('failed-precondition', "Someone else's change to this recipe is waiting for the owner.");
    tx.set(pRef, { fields, fp, submittedBy: uid, submittedByName: name, submittedAt: Date.now(), move: false, edit: true });
    return { id: d.id, outcome: 'pending' };
  });
});

/** Pure: the marks a markFamilyBoxTidy call may make ({id, tidy} with a box id and at least one known tool; one per id,
 * flags of a repeated id together), or null when the call itself is malformed. */
function tidyMarksOf(data, now = Date.now()) {
  const list = (data || {}).marks;
  if (!Array.isArray(list) || list.length === 0 || list.length > TIDY_MAX) return null;
  const out = new Map();
  for (const m of list) {
    const id = m && typeof m.id === 'string' && /^[0-9a-f]{24}$/.test(m.id) ? m.id : null;
    const tidy = cleanTidy(m && m.tidy, now);
    if (id && tidy) out.set(id, { ...(out.get(id) || {}), ...tidy });
  }
  return out;
}

const markFamilyBoxTidy = onCall(callOpts, async (request) => {
  const { uid, family, ref: famRef } = await familyOf(request);
  const marks = tidyMarksOf(request.data);
  if (!marks) throw new HttpsError('invalid-argument', `Send 1 to ${TIDY_MAX} recipes at a time.`);
  if (marks.size === 0) return { marked: 0, refused: 0, gone: 0 };
  const { familyOwner } = require('./families');
  const ownerUid = familyOwner(family);
  return db().runTransaction(async (tx) => {
    const ids = [...marks.keys()];
    const snaps = await tx.getAll(...ids.map((id) => famRef.collection(BOX).doc(id)));
    const out = { marked: 0, refused: 0, gone: 0 };
    snaps.forEach((s, k) => {
      if (!s.exists) { out.gone++; return; }
      // The same people who may change it (decideEdit): its adder, or the owner.
      if (!decideEdit({ family, uid, addedBy: s.get('addedBy'), ownerUid }).ok) { out.refused++; return; }
      // Merged key by key: a tool once flagged stays flagged; only `tidy` changes (not updatedAt, not the index).
      tx.set(s.ref, { tidy: marks.get(ids[k]) }, { merge: true });
      out.marked++;
    });
    return out;
  });
});

const EXPORT_PAGE = 200;
const familyBoxExport = onCall(callOpts, async (request) => {
  const { ref: famRef } = await familyOf(request);
  const after = (request.data || {}).after;
  let q = famRef.collection(BOX).orderBy('__name__').limit(EXPORT_PAGE);
  if (typeof after === 'string' && /^[0-9a-f]{24}$/.test(after)) q = q.startAfter(after);
  const snap = await q.get();
  const recipes = snap.docs.map((d) => {
    const tidy = cleanTidy(d.get('tidy'));
    return tidy ? { id: d.id, fields: d.get('fields'), tidy } : { id: d.id, fields: d.get('fields') };
  });
  return { recipes, next: snap.size === EXPORT_PAGE ? snap.docs[snap.size - 1].id : null };
});

/** The last member left: the family box and its photos go with the family. */
/**
 * Account deletion (2026-12-02): the recipes [uid] sent to the family box that still wait for the owner go, with their
 * name on them (submittedByName) and the photo copied for them (unless the box itself uses that photo). Returns how
 * many. The box recipes they added stay: they are the family's now.
 */
async function deletePendingOf(fid, uid) {
  const famRef = db().collection('families').doc(fid);
  const snap = await famRef.collection(PENDING).where('submittedBy', '==', uid).get();
  if (snap.empty) return 0;
  const drop = [];
  for (const p of snap.docs) {
    const ph = p.get('photoPath');
    if (ph) {
      const b = await famRef.collection(BOX).doc(p.id).get();
      if (!(b.exists && b.get('photoPath') === ph)) drop.push(ph);
    }
  }
  for (let i = 0; i < snap.docs.length; i += 400) {
    const batch = db().batch();
    snap.docs.slice(i, i + 400).forEach((d) => batch.delete(d.ref));
    await batch.commit();
  }
  if (drop.length) {
    const { getStorage } = require('firebase-admin/storage');
    await Promise.all(drop.map((ph) => getStorage().bucket().file(ph).delete().catch(() => {})));
  }
  return snap.size;
}

async function deleteFamilyBoxPhotos(fid) {
  const { getStorage } = require('firebase-admin/storage');
  await getStorage().bucket().deleteFiles({ prefix: `families/${fid}/${BOX}/` }).catch(() => {});
}

module.exports = {
  addToFamilyBox, removeFromFamilyBox, updateFamilyBoxRecipe, markFamilyBoxTidy, cleanTidy, mergeTidy, boxRecipeOut, tidyMarksOf, TIDY_MAX, TIDY_TOOLS, familyBoxRecipe, familyBoxPhotos, familyBoxExport, familyBoxPending, decideFamilyBoxPending, deleteFamilyBoxPhotos, deletePendingOf,
  visiblePending, pendingReadable, pendingReply, pendingTileOf, photoIdsOf, photoSizeOf, webPhotoOf, PHOTOS_MAX, PENDING, DECIDE_MAX, decideEdit, INDEX_VERSION,
  fingerprintOf, idOf, cleanFields, fromBoxOf, jpegBytes, entryOf, decideRemove, MAX_NAMES, MAX_TAGS, ingredientName, cleanUrl, BOX, INDEX, MAX_ADD,
};
