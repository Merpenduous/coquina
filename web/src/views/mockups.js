// The mockup gallery page, #/mockups (and #/mockups/<screen> for one screen). Hidden: not in the nav, and the server
// decides who sees anything (mockups.js has the design). Everything from the server is shown as text; pictures are
// shown from blob: URLs made from the bytes the callable sends (the page never links to where they are kept).
import { h, add, toast } from '../dom.js';
import { state, changed } from '../store.js';
import { call } from '../firebase.js';
import { WORDS, VERDICTS, LIMITS, statusChip, versionChip, dateLabel, whenLabel, stepVersion, makeMockupsModel,
  zoomAt, clampView, swipeStep } from '../mockups.js';

let css = false;
function styles() {
  if (css) return;
  css = true;
  document.head.append(h('link', { rel: 'stylesheet', href: '/mockups.css' }));
}

// This tab's page state: the model (per signed-in account), the version picked on each screen, unsent drafts.
let model = null;
let modelUid = null;
const ui = { sel: new Map(), drafts: new Map(), urls: new Map(), sending: new Set(), busy: new Set(), upload: {} };

function reset(uid) {
  modelUid = uid;
  model = makeMockupsModel(call);
  for (const u of ui.urls.values()) URL.revokeObjectURL(u);
  Object.assign(ui, { sel: new Map(), drafts: new Map(), urls: new Map(), sending: new Set(), busy: new Set(), upload: {} });
}

/** A blob: URL for one version's picture; null until it has arrived (then the page redraws). */
function imageUrl(id, { redraw = true } = {}) {
  if (ui.urls.has(id)) return Promise.resolve(ui.urls.get(id));
  return model.image(id).then(({ mime, data }) => {
    if (ui.urls.has(id)) return ui.urls.get(id);
    const bytes = Uint8Array.from(atob(data), (c) => c.charCodeAt(0));
    const url = URL.createObjectURL(new Blob([bytes], { type: mime }));
    ui.urls.set(id, url);
    if (redraw) changed();
    return url;
  });
}

function picture(v, onOpen) {
  const url = ui.urls.get(v.id);
  if (!url) imageUrl(v.id).catch(() => { /* the frame says so */ });
  return h('button.mk-shot', { type: 'button', onclick: onOpen, 'aria-label': `View ${v.title} full screen` },
    url ? h('img', { src: url, alt: v.title, decoding: 'async' }) : h('span.mk-shot-wait.muted', 'Loading picture…'));
}

function feedbackList(v) {
  if (!v.feedback.length) return h('p.muted.small.mk-none', WORDS.noFeedback);
  return h('ul.mk-fb', v.feedback.map((f) => h('li',
    h('div.mk-fb-head',
      h('strong', f.firstName), f.mine ? h('span.muted.small', ' (you)') : null,
      f.verdict ? h(`span.mk-verdict.${f.verdict}`, VERDICTS[f.verdict]) : null,
      h('span.muted.small.mk-when', whenLabel(f.at))),
    f.comment ? h('p.mk-comment', f.comment) : null)));
}

function feedbackForm(v) {
  const d = ui.drafts.get(v.id) || { verdict: null, comment: '' };
  const sending = ui.sending.has(v.id);
  const ready = () => Boolean(d.verdict || d.comment.trim());
  const send = h('button.btn', { type: 'button', disabled: sending || !ready(), onclick: async () => {
    ui.sending.add(v.id);
    changed();
    const r = await model.send({ id: v.id, verdict: d.verdict, comment: d.comment });
    ui.sending.delete(v.id);
    if (r.ok) {
      ui.drafts.delete(v.id);
      toast(WORDS.sent);
    } else toast(r.reason);
    changed();
  } }, sending ? 'Sending…' : 'Send feedback');
  const pick = (verdict) => h(`button.chip.mk-pick.${verdict}`, { type: 'button', 'aria-pressed': d.verdict === verdict ? 'true' : 'false',
    class: d.verdict === verdict ? 'on' : '', onclick: () => {
      ui.drafts.set(v.id, { ...d, verdict: d.verdict === verdict ? null : verdict });
      changed();
    } }, VERDICTS[verdict]);
  const id = `mk-c-${v.id}`;
  return h('div.mk-form',
    h('div.mk-picks', { role: 'group', 'aria-label': 'Your verdict' }, pick('good'), pick('change')),
    h('label.small.muted', { for: id }, WORDS.commentLabel),
    h('textarea', { id, rows: 3, maxlength: LIMITS.comment, placeholder: WORDS.commentHint, 'data-keep': id, value: d.comment,
      oninput: (e) => {
        d.comment = e.target.value;
        ui.drafts.set(v.id, d);
        send.disabled = sending || !ready();
      } }),
    h('div.mk-send', send));
}

function ownerControls(g) {
  if (model.role !== 'owner') return null;
  const busy = ui.busy.has(g.id);
  const to = g.status === 'approved' ? 'open' : 'approved';
  return h('button.btn.small.ghost.mk-approve', { type: 'button', disabled: busy, onclick: async () => {
    ui.busy.add(g.id);
    changed();
    try {
      await model.setStatus(g.id, to);
      toast(to === 'approved' ? `${g.title} approved and locked.` : `${g.title} is open for feedback again.`);
    } catch {
      toast("Couldn't change that. Try again.");
    }
    ui.busy.delete(g.id);
    changed();
  } }, to === 'approved' ? 'Mark approved' : 'Reopen');
}

function screenCard(g) {
  const selId = g.versions.some((v) => v.id === ui.sel.get(g.id)) ? ui.sel.get(g.id) : g.versions[0].id;
  const v = g.versions.find((x) => x.id === selId);
  const chip = statusChip(g.status);
  const n = g.versions.length;
  const at = g.versions.indexOf(v);
  return h('article.mk-screen', { id: `mk-${g.id}` },
    h('div.mk-head',
      h('h2.mk-title', h('a', { href: `#/mockups/${encodeURIComponent(g.id)}` }, g.title)),
      h(`span.mk-status.${chip.cls}`, chip.label),
      ownerControls(g)),
    g.status === 'approved' ? h('p.small.muted.mk-locked', WORDS.locked, g.statusBy ? ` Approved by ${g.statusBy}${g.statusAt ? `, ${dateLabel(g.statusAt)}` : ''}.` : '') : null,
    n > 1 ? h('div.mk-versions.chips', { role: 'tablist', 'aria-label': `${g.title} versions, newest first` },
      g.versions.map((x, i) => h('button.chip', { type: 'button', role: 'tab', 'aria-selected': x.id === v.id ? 'true' : 'false',
        class: x.id === v.id ? 'on' : '', onclick: () => { ui.sel.set(g.id, x.id); changed(); } },
      versionChip(x), i === 0 ? h('span.count', 'newest') : null))) : null,
    h('div.mk-body',
      h('div.mk-pic', picture(v, () => openViewer(g, v.id))),
      h('div.mk-side',
        h('p.mk-vline', h('strong', v.title), h('span.muted.small', ` · ${versionChip(v)}${n > 1 ? ` · ${at + 1} of ${n}` : ''}`)),
        v.notes ? h('p.mk-notes', v.notes) : null,
        h('p.small.muted.mk-counts', `${v.counts.good} looks good · ${v.counts.change} needs changes`),
        h('h3', 'Feedback'),
        feedbackList(v),
        g.status === 'approved' ? null : feedbackForm(v))));
}

function uploadForm() {
  const f = ui.upload;
  const err = h('p.error.small', { role: 'alert' });
  const field = (key, label, attrs = {}) => h('label.mk-field', h('span.small.muted', label),
    h(attrs.rows ? 'textarea' : 'input', { value: f[key] || '', 'data-keep': `mk-up-${key}`, ...attrs,
      oninput: (e) => { f[key] = e.target.value; } }));
  const file = h('input', { type: 'file', accept: 'image/png,image/jpeg,image/webp', 'aria-label': 'Picture',
    onchange: () => { f.file = file.files?.[0] || null; } });
  // The page is redrawn when other data changes: the picked file is put back.
  if (f.file && typeof DataTransfer === 'function') {
    try { const dt = new DataTransfer(); dt.items.add(f.file); file.files = dt.files; } catch { /* the person picks it again */ }
  }
  const go = h('button.btn', { type: 'button', onclick: async () => {
    err.textContent = '';
    const picked = file.files?.[0] || f.file;
    if (!f.screen?.trim() || !f.version?.trim()) { err.textContent = 'Fill in the screen and the version.'; return; }
    if (!picked) { err.textContent = 'Pick a PNG, JPEG or WebP picture.'; return; }
    if (picked.size > LIMITS.imageBytes) { err.textContent = 'That picture is over 3 MB.'; return; }
    go.disabled = true;
    go.textContent = 'Uploading…';
    try {
      const buf = new Uint8Array(await picked.arrayBuffer());
      let bin = '';
      for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
      const r = await model.upload({ screen: f.screen, version: f.version, title: f.title || '', notes: f.notes || '', data: btoa(bin) });
      ui.upload = {};
      toast(r.replaced ? 'Picture replaced.' : r.reopened ? 'Added. That screen is open for feedback again.' : 'Mockup added.');
      changed();
    } catch (e) {
      go.disabled = false;
      go.textContent = 'Upload';
      err.textContent = e?.message && /PNG|MB|screen|version/.test(e.message) ? e.message : "Couldn't upload that. Try again.";
    }
  } }, 'Upload');
  const titles = [...new Set(model.groups.map((g) => g.title))];
  return h('details.mk-upload',
    h('summary', 'Add a mockup (owner)'),
    h('p.small.muted', 'Or upload a whole folder with tools/mockups-upload.js (docs/MOCKUPS.md). The same screen and version again replaces that picture.'),
    h('div.mk-up-grid',
      field('screen', 'Screen', { list: 'mk-screens', maxlength: LIMITS.screen, placeholder: 'Recipes tab' }),
      field('version', 'Version', { maxlength: LIMITS.version, placeholder: 'v1' }),
      field('title', 'Title (optional)', { maxlength: LIMITS.title }),
      field('notes', 'Notes (optional)', { rows: 2, maxlength: LIMITS.notes })),
    h('datalist#mk-screens', titles.map((t) => h('option', { value: t }))),
    h('div.mk-up-row', file, go), err);
}

function notFound(page) {
  page.append(h('h1', WORDS.notFoundTitle), h('p', WORDS.notFound), h('p', h('a', { href: '#/box' }, 'Go to your recipes')));
  return page;
}

export function renderMockups(main, arg) {
  styles();
  const uid = state.user?.uid ?? null;
  if (!model || modelUid !== uid) reset(uid);
  if (model.status === 'idle') model.load().then(() => changed());
  const page = h('div.mk-page');
  main.append(page);
  if (model.status === 'notfound') return notFound(page);
  page.append(h('h1', WORDS.title));
  if (model.status === 'failed') {
    return add(page, h('p', WORDS.failed), h('button.btn', { type: 'button', onclick: () => { model.load().then(() => changed()); changed(); } }, 'Try again'));
  }
  if (model.status !== 'ready') return add(page, h('p.muted', 'Loading…'));
  add(page, h('p.muted.mk-intro', WORDS.intro), h('p.small.muted.mk-private', WORDS.privacy));
  const one = arg ? model.groups.find((g) => g.id === arg) : null;
  const groups = one ? [one] : model.groups;
  if (one) page.append(h('p', h('a', { href: '#/mockups' }, '‹ All screens')));
  if (!groups.length) page.append(h('p', WORDS.none));
  else if (!one) {
    page.append(h('nav.mk-index.chips', { 'aria-label': 'Screens' }, groups.map((g) => h('a.chip', { href: `#/mockups/${encodeURIComponent(g.id)}` },
      g.title, h(`span.mk-dot.${statusChip(g.status).cls}`, { 'aria-label': statusChip(g.status).label })))));
  }
  add(page, groups.map(screenCard));
  if (model.role === 'owner') page.append(uploadForm());
  return page;
}

// ------------------------------------------------------------------------------------------ the full-screen viewer

/** Full screen, one screen's versions: pinch / wheel / double-tap zoom, drag to pan, swipe or arrow keys between
 *  versions (newest first: left = older). A <dialog>, so the page behind is left alone while it is open. */
function openViewer(group, startId) {
  let id = startId;
  let view = { scale: 1, tx: 0, ty: 0 };
  const img = h('img.mk-v-img', { alt: '', draggable: 'false' });
  const stage = h('div.mk-v-stage', img);
  const label = h('p.mk-v-label');
  const older = h('button.btn.ghost.mk-v-nav', { type: 'button', onclick: () => go(1) }, 'Older ›');
  const newer = h('button.btn.ghost.mk-v-nav', { type: 'button', onclick: () => go(-1) }, '‹ Newer');
  const d = h('dialog.mk-viewer', { 'aria-label': `${group.title} mockups` },
    h('div.mk-v-top', h('strong.mk-v-title', group.title), label,
      h('button.icon.mk-v-close', { type: 'button', 'aria-label': 'Close', onclick: () => d.close() }, '×')),
    stage,
    h('div.mk-v-bottom', newer, h('span.small.mk-v-hint', 'Pinch or double-tap to zoom'), older));

  const fitted = () => ({ w: img.offsetWidth, h: img.offsetHeight });
  const box = () => ({ w: stage.clientWidth, h: stage.clientHeight });
  const apply = (next, { clampIt = true, animate = false } = {}) => {
    view = clampIt ? clampView(next, fitted(), box()) : next;
    img.style.transition = animate ? 'transform .18s ease-out' : 'none';
    img.style.transform = `translate(${view.tx}px, ${view.ty}px) scale(${view.scale})`;
  };
  const point = (x, y) => {
    const r = stage.getBoundingClientRect();
    return [x - r.left - r.width / 2, y - r.top - r.height / 2];
  };

  function show() {
    const i = group.versions.findIndex((v) => v.id === id);
    const v = group.versions[i];
    label.textContent = `${versionChip(v)} · ${i + 1} of ${group.versions.length}${i === 0 ? ' · newest' : ''}`;
    newer.disabled = i <= 0;
    older.disabled = i >= group.versions.length - 1;
    img.alt = v.title;
    apply({ scale: 1, tx: 0, ty: 0 });
    const url = ui.urls.get(id);
    if (url) img.src = url;
    else {
      img.removeAttribute('src');
      imageUrl(id, { redraw: false }).then((u) => { if (id === v.id) img.src = u; }).catch(() => toast("Couldn't load that picture."));
    }
  }
  function go(step) {
    const next = stepVersion(group.versions, id, step);
    if (!next) return;
    id = next;
    ui.sel.set(group.id, id);
    show();
  }

  // Pointers: two = pinch (zoom about the midpoint, follow it); one = pan when zoomed, swipe when not.
  const pts = new Map();
  let gesture = null;
  let lastTap = { t: 0, x: 0, y: 0 };
  const begin = () => {
    const p = [...pts.values()];
    if (p.length === 2) {
      const mid = point((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2);
      gesture = { kind: 'pinch', view, dist: Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y) || 1, mid };
    } else if (p.length === 1) gesture = { kind: 'drag', view, x: p[0].x, y: p[0].y, moved: false };
  };
  stage.addEventListener('pointerdown', (e) => {
    stage.setPointerCapture?.(e.pointerId);
    pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
    begin();
  });
  stage.addEventListener('pointermove', (e) => {
    if (!pts.has(e.pointerId) || !gesture) return;
    pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
    const p = [...pts.values()];
    if (gesture.kind === 'pinch' && p.length === 2) {
      const dist = Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y);
      const mid = point((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2);
      const z = zoomAt(gesture.view, gesture.view.scale * (dist / gesture.dist), gesture.mid[0], gesture.mid[1]);
      apply({ scale: z.scale, tx: z.tx + mid[0] - gesture.mid[0], ty: z.ty + mid[1] - gesture.mid[1] });
    } else if (gesture.kind === 'drag' && p.length === 1) {
      const dx = p[0].x - gesture.x;
      const dy = p[0].y - gesture.y;
      if (Math.abs(dx) + Math.abs(dy) > 6) gesture.moved = true;
      // Zoomed: pan. Not zoomed: the picture follows the finger sideways, as a hint of the swipe.
      if (gesture.view.scale > 1) apply({ ...gesture.view, tx: gesture.view.tx + dx, ty: gesture.view.ty + dy });
      else apply({ scale: 1, tx: dx, ty: 0 }, { clampIt: false });
    }
  });
  const end = (e) => {
    if (!pts.has(e.pointerId)) return;
    const g = gesture;
    const last = pts.get(e.pointerId);
    pts.delete(e.pointerId);
    if (g?.kind === 'drag' && pts.size === 0) {
      const dx = last.x - g.x;
      const dy = last.y - g.y;
      if (g.view.scale <= 1 && g.moved) {
        const step = swipeStep(dx, dy);
        if (step && stepVersion(group.versions, id, step)) go(step);
        else apply({ scale: 1, tx: 0, ty: 0 }, { animate: true });
      } else if (!g.moved) {
        // A double tap (or double click) toggles 2.5x about that point.
        const now = Date.now();
        if (now - lastTap.t < 320 && Math.hypot(e.clientX - lastTap.x, e.clientY - lastTap.y) < 30) {
          const [px, py] = point(e.clientX, e.clientY);
          apply(view.scale > 1 ? { scale: 1, tx: 0, ty: 0 } : zoomAt(view, 2.5, px, py), { animate: true });
          lastTap = { t: 0, x: 0, y: 0 };
        } else lastTap = { t: now, x: e.clientX, y: e.clientY };
      }
    }
    gesture = null;
    if (pts.size) begin(); // one finger left after a pinch: carry on as a drag
  };
  stage.addEventListener('pointerup', end);
  stage.addEventListener('pointercancel', end);
  stage.addEventListener('wheel', (e) => {
    e.preventDefault();
    const [px, py] = point(e.clientX, e.clientY);
    apply(zoomAt(view, view.scale * (e.deltaY < 0 ? 1.2 : 1 / 1.2), px, py));
  }, { passive: false });
  d.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowRight') { e.preventDefault(); go(1); }
    else if (e.key === 'ArrowLeft') { e.preventDefault(); go(-1); }
    else if (e.key === '+' || e.key === '=') apply(zoomAt(view, view.scale * 1.25, 0, 0), { animate: true });
    else if (e.key === '-') apply(zoomAt(view, view.scale / 1.25, 0, 0), { animate: true });
    else if (e.key === '0') apply({ scale: 1, tx: 0, ty: 0 }, { animate: true });
  });
  d.addEventListener('close', () => { d.remove(); changed(); });
  img.addEventListener('load', () => apply(view));
  document.body.append(d);
  d.showModal();
  show();
}
