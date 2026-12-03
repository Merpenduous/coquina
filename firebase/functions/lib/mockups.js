// The mockup gallery (Todd 2026-12-03, approved): a hidden website page (#/mockups) where the owner and the people he
// names look at screen mockups (images Claude makes of planned app screens) and leave feedback on each until a screen
// is approved (locked). Pure parts here; the callable and the uploads are in ../mockups.js.
//
// Nothing here is in a public place:
//   Firestore  ops/mockups                    {reviewerUids: [uid]}   who besides the owner may use the page (set by
//                                                                     tools/mockups-reviewers.js, which Todd runs)
//              ops/mockups/screens/{screen}   {title, status: 'open'|'approved', statusAt, statusBy, updatedAt}
//              ops/mockups/versions/{id}      {screen, screenTitle, version, title, notes, path, mime, bytes,
//                                              createdAt, updatedAt, uploadedBy}
//              ops/mockups/feedback/{auto}    {mockupId, screen, uid, firstName, verdict, comment, at}
//   Storage    mockups/{screen}/{version}.{png|jpg|webp}
// No rule in firestore.rules matches ops/* and storage.rules ends in a deny-all, so no client can read or write any of
// it: only the Admin SDK (the callable, Todd's scripts) can. No rules change, no new service, no IAM change.
'use strict';

const { isAdmin } = require('./feedbackDigest');

const MOCKUPS = Object.freeze({
  configDoc: 'ops/mockups',
  screens: 'ops/mockups/screens',
  versions: 'ops/mockups/versions',
  feedback: 'ops/mockups/feedback',
  storagePrefix: 'mockups/',
  /** Biggest image kept (a phone screenshot as PNG is usually 100 KB to 1.5 MB). The callable sends it as base64. */
  maxImageBytes: 3 * 1024 * 1024,
  /** What the page lists at most (newest first). */
  maxVersionsListed: 500,
  maxFeedbackListed: 1000,
  maxReviewers: 10,
  limits: Object.freeze({ screen: 60, version: 30, title: 120, notes: 1000, comment: 1000, firstName: 30 }),
  verdicts: Object.freeze(['good', 'change']),
});

const EXT = Object.freeze({ 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' });
const ID_RX = /^[a-z0-9](?:[a-z0-9-]{0,58}[a-z0-9])?--[a-z0-9](?:[a-z0-9-]{0,28}[a-z0-9])?$/;
const SCREEN_RX = /^[a-z0-9](?:[a-z0-9-]{0,58}[a-z0-9])?$/;

/** "Recipes tab" -> "recipes-tab"; "v2.1" -> "v2-1". '' when nothing usable is left. */
function slug(value, max) {
  const s = String(value ?? '').normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
  return s.slice(0, max).replace(/-+$/, '');
}

/** One line of text, trimmed and capped; control characters dropped. [multiline] keeps line breaks (notes, comments). */
function cleanText(value, max, { multiline = false } = {}) {
  if (typeof value !== 'string') return '';
  const s = multiline
    ? value.replace(/\r\n?/g, '\n').replace(/[\u0000-\u0009\u000B-\u001F\u007F]/g, '').replace(/\n{3,}/g, '\n\n')
    : value.replace(/[\u0000-\u001F\u007F]+/g, ' ').replace(/\s+/g, ' ');
  return s.trim().slice(0, max).trim();
}

/**
 * One manifest entry ({screen, version, title?, notes?, file?}), checked: {ok, entry} or {ok: false, reason}. The id
 * is "<screen slug>--<version slug>", so uploading the same screen and version again replaces that image.
 */
function entryOf(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  const L = MOCKUPS.limits;
  const screen = cleanText(r.screen, L.screen);
  const version = cleanText(typeof r.version === 'number' ? String(r.version) : r.version, L.version);
  if (!screen) return { ok: false, reason: 'Each mockup needs a "screen" (for example "Recipes tab").' };
  if (!version) return { ok: false, reason: `"${screen}" needs a "version" (for example "v1").` };
  const screenId = slug(screen, L.screen);
  const versionId = slug(version, L.version);
  if (!screenId || !versionId) return { ok: false, reason: `"${screen}" / "${version}": use letters or digits.` };
  const title = cleanText(r.title, L.title) || `${screen} ${version}`;
  const notes = cleanText(r.notes, L.notes, { multiline: true });
  return { ok: true, entry: { id: `${screenId}--${versionId}`, screenId, screen, versionId, version, title, notes } };
}

/** The image type from its first bytes (never from a name or a claimed type): png, jpeg or webp, else null. */
function sniffMime(bytes) {
  const b = bytes || [];
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47 && b[4] === 0x0d && b[5] === 0x0a) return 'image/png';
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'image/jpeg';
  if (b.length >= 12 && String.fromCharCode(b[0], b[1], b[2], b[3]) === 'RIFF'
    && String.fromCharCode(b[8], b[9], b[10], b[11]) === 'WEBP') return 'image/webp';
  return null;
}

/** Why these bytes can't be a mockup, or null when they can. */
function imageProblem(bytes) {
  if (!bytes || !bytes.length) return 'The image is empty.';
  if (bytes.length > MOCKUPS.maxImageBytes) return `The image is over ${MOCKUPS.maxImageBytes / 1024 / 1024} MB.`;
  if (!sniffMime(bytes)) return 'Only PNG, JPEG or WebP images.';
  return null;
}

const storagePath = (entry, mime) => `${MOCKUPS.storagePrefix}${entry.screenId}/${entry.versionId}.${EXT[mime]}`;
const isMockupId = (id) => typeof id === 'string' && ID_RX.test(id);
const isScreenId = (id) => typeof id === 'string' && SCREEN_RX.test(id);

/** The first name from the signed-in account's display name ("Todd Example" -> "Todd"); null when there is none. */
function firstNameOf(token) {
  const name = typeof token?.name === 'string' ? token.name : '';
  const first = name.trim().split(/\s+/)[0] || '';
  const clean = first.normalize('NFC').replace(/[^\p{L}\p{M}'’-]/gu, '').slice(0, MOCKUPS.limits.firstName);
  return clean || null;
}

/** Who this is on the page: 'owner' (the verified address every owner-only feature uses), 'reviewer' (a uid in
 *  ops/mockups reviewerUids), or null (the page answers "Not found"). */
function roleOf(auth, config) {
  if (!auth || typeof auth.uid !== 'string' || !auth.uid) return null;
  if (isAdmin(auth.token)) return 'owner';
  const list = Array.isArray(config?.reviewerUids) ? config.reviewerUids : [];
  return list.includes(auth.uid) ? 'reviewer' : null;
}

/** Is this the owner's verified account? (Then ops/mockups is not even read.) */
const isAdminToken = (token) => isAdmin(token);

/** The name shown next to what someone said: their first name, else "Owner" / "Reviewer". */
const nameFor = (token, role) => firstNameOf(token) || (role === 'owner' ? 'Owner' : 'Reviewer');

/** A feedback request ({id, verdict, comment}), checked: {ok, feedback} or {ok: false, reason}. */
function feedbackOf(data) {
  const d = data && typeof data === 'object' ? data : {};
  if (!isMockupId(d.id)) return { ok: false, reason: 'Which mockup?' };
  const verdict = d.verdict == null || d.verdict === '' ? null : d.verdict;
  if (verdict !== null && !MOCKUPS.verdicts.includes(verdict)) return { ok: false, reason: 'Looks good or Needs changes?' };
  const comment = cleanText(d.comment, MOCKUPS.limits.comment, { multiline: true });
  if (!verdict && !comment) return { ok: false, reason: 'Pick Looks good or Needs changes, or write a comment.' };
  return { ok: true, feedback: { mockupId: d.id, verdict, comment } };
}

/** reviewerUids after adding or removing one (no duplicates, capped). */
function reviewersAfter(list, uid, op) {
  const now = (Array.isArray(list) ? list : []).filter((x) => typeof x === 'string' && x);
  if (op === 'remove') return now.filter((x) => x !== uid);
  if (now.includes(uid)) return now;
  if (now.length >= MOCKUPS.maxReviewers) throw new Error(`At most ${MOCKUPS.maxReviewers} reviewers.`);
  return [...now, uid];
}

const millis = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : null);
const iso = (t) => { const m = millis(t); return m == null ? null : new Date(m).toISOString(); };

/** What the page gets for one screen, version and feedback doc (never a uid but the caller's own "mine"). */
function screenOut(id, d) {
  return { id, title: cleanText(d.title, MOCKUPS.limits.screen) || id, status: d.status === 'approved' ? 'approved' : 'open',
    statusAt: iso(d.statusAt), statusBy: d.statusBy || null, updatedAt: iso(d.updatedAt) };
}
function versionOut(id, d) {
  return { id, screen: d.screen, version: d.version, title: d.title, notes: d.notes || '', mime: d.mime,
    bytes: Number(d.bytes) || 0, createdAt: iso(d.createdAt), updatedAt: iso(d.updatedAt), uploadedBy: d.uploadedBy || null };
}
function feedbackOut(id, d, uid) {
  return { id, mockupId: d.mockupId, screen: d.screen, firstName: d.firstName || 'Reviewer',
    verdict: MOCKUPS.verdicts.includes(d.verdict) ? d.verdict : null, comment: d.comment || '', at: iso(d.at), mine: d.uid === uid };
}

module.exports = { MOCKUPS, EXT, slug, cleanText, entryOf, sniffMime, imageProblem, storagePath, isMockupId, isScreenId,
  firstNameOf, roleOf, isAdminToken, nameFor, feedbackOf, reviewersAfter, millis, iso, screenOut, versionOut, feedbackOut };
