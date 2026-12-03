// The mockup gallery (Todd 2026-12-03, approved): a hidden page, #/mockups, where the owner and the reviewers he names
// look at screen mockups (pictures of planned app screens) and leave feedback on each until a screen is approved
// (locked). Not in the nav. Everything comes from the mockupReview callable (firebase/functions/mockups.js), which
// answers only the owner's verified account and the uids on the server-only reviewer list; anyone else gets
// "not-found" and this page says "Not found". The pictures and the feedback live server-only (Firestore ops/mockups/*,
// Storage mockups/*), never in this public repo. Pure parts (node tests them); the page is views/mockups.js.

export const WORDS = Object.freeze({
  title: 'Mockups',
  notFoundTitle: 'Not found',
  notFound: "There's nothing at this address.",
  failed: "Couldn't load the mockups. Check your connection and try again.",
  intro: 'Planned app screens. Tap a picture to see it full screen: pinch or double-tap to zoom, swipe or use the arrow '
    + 'keys for the other versions. Leave feedback under each one.',
  privacy: 'Private: only the owner and the reviewers he adds can open this page.',
  none: 'No mockups yet.',
  locked: 'Approved and locked. The owner can reopen it.',
  sent: 'Thanks, feedback sent.',
  sendFailed: "Couldn't send that. Check your connection and try again.",
  lockedNow: 'This screen was just approved and locked.',
  noFeedback: 'No feedback on this version yet.',
  commentLabel: 'Comment',
  commentHint: 'What should change, or what works?',
});

export const VERDICTS = Object.freeze({ good: '👍 Looks good', change: '✏️ Needs changes' });
export const LIMITS = Object.freeze({ comment: 1000, imageBytes: 3 * 1024 * 1024, screen: 60, version: 30, title: 120, notes: 1000 });
export const MAX_ZOOM = 6;

/** The status chip: Open, or Approved (locked). */
export function statusChip(status) {
  return status === 'approved' ? { label: 'Approved (locked)', cls: 'approved' } : { label: 'Open', cls: 'open' };
}

const ms = (iso) => {
  const t = Date.parse(iso ?? '');
  return Number.isFinite(t) ? t : 0;
};

/** Newest first: by when it was uploaded, then by the version label ("v10" after "v9"). */
export function newestFirst(a, b) {
  return ms(b.createdAt) - ms(a.createdAt)
    || String(b.version ?? '').localeCompare(String(a.version ?? ''), 'en', { numeric: true, sensitivity: 'base' });
}

/** "Dec 3, 2026" (a date only), "" when there is none. */
export function dateLabel(iso, locale = 'en-US', timeZone) {
  const t = ms(iso);
  if (!t) return '';
  return new Date(t).toLocaleDateString(locale, { month: 'short', day: 'numeric', year: 'numeric', ...(timeZone ? { timeZone } : {}) });
}

/** "Dec 3, 2026, 3:04 PM": when someone said something. */
export function whenLabel(iso, locale = 'en-US', timeZone) {
  const t = ms(iso);
  if (!t) return 'just now';
  return new Date(t).toLocaleString(locale, { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit',
    ...(timeZone ? { timeZone } : {}) });
}

/** "v2 · Dec 3, 2026". */
export const versionChip = (v, locale, timeZone) => [v.version, dateLabel(v.createdAt, locale, timeZone)].filter(Boolean).join(' · ');

/**
 * The gallery: one group per screen, each with its versions newest first and each version's feedback in the order it
 * was said. Screens still open come first, then approved ones; within each, the most recently updated first.
 */
export function groupMockups({ screens = [], versions = [], feedback = [] } = {}) {
  const said = new Map();
  for (const f of feedback) {
    if (!said.has(f.mockupId)) said.set(f.mockupId, []);
    said.get(f.mockupId).push(f);
  }
  for (const list of said.values()) list.sort((a, b) => ms(a.at) - ms(b.at));
  const groups = new Map();
  for (const s of screens) groups.set(s.id, { ...s, versions: [] });
  for (const v of versions) {
    if (!groups.has(v.screen)) groups.set(v.screen, { id: v.screen, title: v.screen, status: 'open', versions: [] });
    const fb = said.get(v.id) || [];
    groups.get(v.screen).versions.push({ ...v, feedback: fb,
      counts: { good: fb.filter((f) => f.verdict === 'good').length, change: fb.filter((f) => f.verdict === 'change').length } });
  }
  const out = [...groups.values()].filter((g) => g.versions.length > 0);
  for (const g of out) {
    g.versions.sort(newestFirst);
    g.latestAt = g.versions[0].createdAt;
  }
  return out.sort((a, b) => (a.status === 'approved') - (b.status === 'approved') || ms(b.latestAt) - ms(a.latestAt)
    || String(a.title).localeCompare(String(b.title)));
}

/** The version [step] places from [id] in a newest-first list (+1 older, -1 newer), clamped; null when there is none. */
export function stepVersion(versions, id, step) {
  const i = versions.findIndex((v) => v.id === id);
  const j = i + step;
  return i < 0 || j < 0 || j >= versions.length ? null : versions[j].id;
}

/** A feedback request, checked like the server: {ok, data} or {ok: false, reason}. */
export function feedbackRequest({ id, verdict, comment }) {
  const v = verdict || null;
  if (v && !(v in VERDICTS)) return { ok: false, reason: 'Pick Looks good or Needs changes.' };
  const c = String(comment ?? '').trim().slice(0, LIMITS.comment);
  if (!v && !c) return { ok: false, reason: 'Pick Looks good or Needs changes, or write a comment.' };
  return { ok: true, data: { step: 'feedback', id, verdict: v, comment: c } };
}

/** What went wrong with a callable, for the page: 'notfound' | 'locked' | 'invalid' | 'failed'. */
export function errorKind(e) {
  const code = String(e?.code || '').replace(/^functions\//, '');
  if (code === 'not-found' || code === 'permission-denied' || code === 'unauthenticated') return 'notfound';
  if (code === 'failed-precondition') return 'locked';
  if (code === 'invalid-argument') return 'invalid';
  return 'failed';
}

// --------------------------------------------------------------------------------- zoom and pan (the full-screen view)
// A view is {scale, tx, ty}: the picture is scaled about its centre, then moved by (tx, ty) px. Points are relative to
// the stage's centre.

const clamp = (x, lo, hi) => Math.min(hi, Math.max(lo, x));

/** Zooms to [scale] keeping the picture point under (px, py) where it is. */
export function zoomAt(view, scale, px, py) {
  const s = clamp(scale, 1, MAX_ZOOM);
  const k = s / view.scale;
  return { scale: s, tx: px - (px - view.tx) * k, ty: py - (py - view.ty) * k };
}

/** Keeps the picture covering the stage while zoomed (no flying off), and centred at scale 1. [img] = its fitted size. */
export function clampView(view, img, box) {
  if (view.scale <= 1.001) return { scale: 1, tx: 0, ty: 0 };
  const mx = Math.max(0, (img.w * view.scale - box.w) / 2);
  const my = Math.max(0, (img.h * view.scale - box.h) / 2);
  return { scale: view.scale, tx: clamp(view.tx, -mx, mx), ty: clamp(view.ty, -my, my) };
}

/** A finished one-finger drag at scale 1: +1 = older (swiped left), -1 = newer (swiped right), 0 = neither. */
export function swipeStep(dx, dy) {
  if (Math.abs(dx) < 60 || Math.abs(dy) > Math.abs(dx) * 0.75) return 0;
  return dx < 0 ? 1 : -1;
}

// ------------------------------------------------------------------------------------------------------- the model

/**
 * The page's data and its calls. [call] = firebase.js call (tests pass a fake). status: idle | loading | ready |
 * notfound | failed. Images are fetched once each and kept for the tab's life.
 */
export function makeMockupsModel(call) {
  const m = {
    status: 'idle', role: null, me: null, screens: [], versions: [], feedback: [], groups: [],
    images: new Map(),
    regroup() {
      m.groups = groupMockups(m);
      return m.groups;
    },
    async load() {
      m.status = 'loading';
      try {
        const r = await call('mockupReview', { step: 'list' });
        Object.assign(m, { role: r?.role === 'owner' ? 'owner' : 'reviewer', me: r?.me || null,
          screens: Array.isArray(r?.screens) ? r.screens : [], versions: Array.isArray(r?.versions) ? r.versions : [],
          feedback: Array.isArray(r?.feedback) ? r.feedback : [] });
        m.regroup();
        m.status = 'ready';
      } catch (e) {
        m.status = errorKind(e) === 'notfound' ? 'notfound' : 'failed';
      }
      return m.status;
    },
    /** {mime, data} for one version, asked once (a failed ask can be retried). */
    image(id) {
      if (!m.images.has(id)) {
        const p = call('mockupReview', { step: 'image', id }).then((r) => ({ mime: r.mime, data: r.data }));
        p.catch(() => m.images.delete(id));
        m.images.set(id, p);
      }
      return m.images.get(id);
    },
    /** Sends feedback; on success it is in m.feedback and the groups. {ok} or {ok: false, kind, reason}. */
    async send(input) {
      const req = feedbackRequest(input);
      if (!req.ok) return { ok: false, kind: 'invalid', reason: req.reason };
      try {
        const r = await call('mockupReview', req.data);
        m.feedback = [r.feedback, ...m.feedback];
        m.regroup();
        return { ok: true, feedback: r.feedback };
      } catch (e) {
        const kind = errorKind(e);
        if (kind === 'locked') {
          const v = m.versions.find((x) => x.id === input.id);
          m.screens = m.screens.map((s) => (v && s.id === v.screen ? { ...s, status: 'approved' } : s));
          m.regroup();
        }
        return { ok: false, kind, reason: kind === 'locked' ? WORDS.lockedNow : kind === 'invalid' ? (e?.message || WORDS.sendFailed) : WORDS.sendFailed };
      }
    },
    /** Owner: 'approved' (locks) or 'open'. */
    async setStatus(screen, status) {
      const r = await call('mockupReview', { step: 'status', screen, status });
      m.screens = m.screens.map((s) => (s.id === screen ? { ...s, ...r.screen } : s));
      m.regroup();
      return r.screen;
    },
    /** Owner: one picture ({screen, version, title?, notes?, data: base64}). Reloads the list after. */
    async upload(entry) {
      const r = await call('mockupReview', { step: 'upload', ...entry });
      m.images.delete(r.id);
      await m.load();
      return r;
    },
  };
  return m;
}
