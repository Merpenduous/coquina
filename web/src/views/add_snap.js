// Snap a recipe on the Add page (parity audit P46, P47; Todd 2026-12-02: "AI features should come to the website"):
// "Snap a cookbook page" and "Scan a handwritten card", as the app's SnapScreen. Up to three photos, from the camera
// (<input capture>) or the person's files; each can be turned and cropped, and the crop box opens straight after a
// photo is added, as in the app. Read it sends them to Claude through the website's advanced features (recipe_ai.js
// webAi: the app's AiGate, so the AI consent, actions, limits and family switches are the app's) as the app's `scan`
// request; the answer fills the Add form, where the person checks it before it is saved to the box they are adding to.
// The first photo, as taken, becomes the recipe's photo (in My box). The app's free on-phone reader has no website
// counterpart, so the website offers Snap with Advanced features on, and says so otherwise.
import { h, toast, dialog } from '../dom.js';
import { state } from '../store.js';
import { webAi, advancedNow } from './recipe_ai.js';
import { advancedOffSet, getActionsLink, AiWords, ActionCosts, SnapWords } from '../ai_core.js';
import { FULL_CROP, readBitmap, turnedSize, drawPrepared, preparedBase64 } from '../snap_photo.js';

/** Kept across redraws of the page (the family and groups arriving redraw it). */
const snap = { mode: 'cookbook', photos: [], busy: false, message: null, quota: null };

/** Snap is on: signed in, Advanced features on and Snap not switched off (the app's snapOn). */
export function snapOn() {
  return !!state.user && advancedNow() && !advancedOffSet(state.advanced).has('snap');
}

/** Started from the + menu's "Snap a cookbook page" / "Scan a handwritten card". */
export function setSnapMode(mode) {
  if (mode === 'handwritten' || mode === 'cookbook') snap.mode = mode;
}

/**
 * The Snap panel. [onDraft](src) gets the Add form's fields (add_core.js snapDraft) plus `_photoFile` (the first photo).
 */
export function snapPanel(onDraft) {
  const panel = h('section.panel.wide.snap-panel', { id: 'add-snap' });
  // (null parts are left out: replaceChildren would show them as the text "null")
  const draw = () => panel.replaceChildren(...(snapOn() ? body().filter((x) => x != null) : [h('h2', 'Snap a recipe'), h('p.muted', 'Snap a cookbook page or scan a handwritten card. On the website, Claude reads the photo, so Snap needs Advanced features. Turn them on in Settings > Advanced features (Account).')]));

  const body = () => {
    const modes = h('div.chips.snap-modes', { role: 'radiogroup', 'aria-label': 'What are you snapping?' },
      [['handwritten', 'Handwritten card'], ['cookbook', 'Cookbook page']].map(([m, label]) => h('button.chip', {
        type: 'button', role: 'radio', class: snap.mode === m ? 'on' : '', 'aria-checked': String(snap.mode === m),
        onclick: () => { snap.mode = m; draw(); },
      }, label)));
    const tiles = h('ul.snap-photos', { 'aria-label': 'Photos' }, snap.photos.map((p, i) => tile(p, i)));
    const camera = h('input', { type: 'file', accept: 'image/*', capture: 'environment', hidden: true, onchange: (e) => pick(e.target) });
    const files = h('input', { type: 'file', accept: 'image/*', multiple: true, hidden: true, onchange: (e) => pick(e.target) });
    const getMore = h('span.snap-get-more');
    // Packs-only economics (Todd 2026-12-02): the price before the click, from the server (getQuota `costs`).
    const priceLine = () => (snap.mode === 'handwritten' ? SnapWords.handwritten : SnapWords.cookbook)(ActionCosts.snapWords(snap.quota));
    const price = h('p.muted.small.snap-price', priceLine());
    webAi().gate.remaining().then((q) => {
      if (q) {
        snap.quota = q;
        price.textContent = priceLine();
      }
      const g = getActionsLink(q);
      getMore.replaceChildren(g === 'button' ? h('a.btn.small', { href: '#/account' }, AiWords.getActions)
        : g === 'link' ? h('a.get-actions', { href: '#/account' }, AiWords.getActions) : '');
    }).catch(() => {});
    const read = h('button.btn', { type: 'button', disabled: snap.photos.length === 0 || snap.busy ? true : null, onclick: () => readIt() },
      snap.busy ? 'Reading…' : 'Read it');
    return [
      h('h2', 'Snap a recipe'),
      modes,
      price,
      snap.photos.length ? tiles : null,
      snap.photos.length < 3 ? h('div.row.wrap.snap-add',
        h('button.btn.ghost', { type: 'button', disabled: snap.busy ? true : null, onclick: () => camera.click() }, 'Take a photo'),
        h('button.btn.ghost', { type: 'button', disabled: snap.busy ? true : null, onclick: () => files.click() }, 'From photos'),
        camera, files) : null,
      snap.message ? h('p.note.warn', { role: 'status' }, snap.message) : h('p.visually-hidden', { role: 'status' }, snap.busy ? 'Reading…' : ''),
      h('p.muted.small', "You check everything before it's saved. Amounts are never guessed: hard-to-read lines are marked [?]."),
      h('div.row.between.snap-foot', getMore, read),
    ];
  };

  const tile = (p, i) => h('li.snap-photo',
    h('div.snap-thumb', thumb(p)),
    h('div.row.snap-tools',
      h('button.icon', { type: 'button', 'aria-label': `Turn photo ${i + 1}`, title: 'Turn', onclick: () => { p.turns = (p.turns + 1) % 4; p.crop = FULL_CROP; draw(); } }, '↻'),
      h('button.icon', { type: 'button', 'aria-label': `Crop photo ${i + 1}`, title: 'Crop', onclick: () => crop(p) }, '⌗'),
      h('button.icon', { type: 'button', 'aria-label': `Remove photo ${i + 1}`, title: 'Remove', onclick: () => { snap.photos.splice(i, 1); p.bitmap.close?.(); draw(); } }, '✕')));

  async function pick(input) {
    const list = [...(input.files || [])].slice(0, 3 - snap.photos.length);
    input.value = '';
    if (!list.length) return;
    snap.message = null;
    const added = [];
    for (const file of list) {
      const bitmap = await readBitmap(file);
      if (!bitmap) { toast("That picture can't be used. Try a JPEG or PNG photo."); continue; }
      const p = { file, bitmap, turns: 0, crop: FULL_CROP };
      snap.photos.push(p);
      added.push(p);
    }
    draw();
    // Todd 2026-12-01 (the app): the crop box opens straight after the shot; Cancel keeps the whole photo.
    if (added.length === 1) crop(added[0]);
  }

  async function crop(p) {
    const c = await cropDialog(p);
    if (c) { p.crop = c; draw(); }
  }

  async function readIt() {
    if (!snap.photos.length || snap.busy) return;
    snap.busy = true;
    snap.message = null;
    draw();
    try {
      const { snapAsk, SNAP_SIDE, SNAP_QUALITY, SnapWords } = await import('../add_core.js');
      const images = [];
      for (const p of snap.photos) {
        try { const b = await preparedBase64(p.bitmap, p.turns, p.crop, SNAP_SIDE, SNAP_QUALITY); if (b) images.push(b); } catch { /* left out */ }
      }
      if (!images.length) { snap.message = SnapWords.cantOpen; return; }
      const r = await snapAsk(webAi().gate, snap.mode, images);
      if (r.kind === 'message') { snap.message = r.text; return; }
      const first = snap.photos[0].file;
      for (const p of snap.photos) p.bitmap.close?.();
      snap.photos = [];
      onDraft({ ...r.src, _photoFile: first });
    } catch {
      snap.message = "Couldn't make a recipe from that. Try a clearer photo.";
    } finally {
      snap.busy = false;
      if (panel.isConnected) draw();
    }
  }

  draw();
  return panel;
}

/** A small preview of a photo, turned and cropped as it will be sent. */
function thumb(p) {
  const c = drawPrepared(p.bitmap, p.turns, p.crop, 300);
  c.setAttribute('aria-hidden', 'true');
  return c;
}

/** Drag the corners to crop (the app's CropDialog). Answers [left, top, right, bottom] as 0..1, or null for Cancel. */
function cropDialog(p) {
  let c = [...p.crop];
  return dialog('Crop to the recipe', (close) => {
    const t = turnedSize(p.bitmap.width, p.bitmap.height, p.turns);
    const view = drawPrepared(p.bitmap, p.turns, FULL_CROP, 900);
    view.className = 'crop-image';
    const frame = h('div.crop-frame', { style: { aspectRatio: `${t.w} / ${t.h}`, width: `min(100%, calc(60vh * ${(t.w / t.h).toFixed(4)}))` } });
    const box = h('div.crop-box');
    const handles = [0, 1, 2, 3].map((corner) => h('span.crop-handle', { role: 'slider', tabindex: '0', 'aria-label': `Crop corner ${corner + 1}` }));
    const place = () => {
      box.style.left = `${c[0] * 100}%`; box.style.top = `${c[1] * 100}%`;
      box.style.width = `${(c[2] - c[0]) * 100}%`; box.style.height = `${(c[3] - c[1]) * 100}%`;
      const at = [[c[0], c[1]], [c[2], c[1]], [c[0], c[3]], [c[2], c[3]]];
      handles.forEach((el, i) => { el.style.left = `${at[i][0] * 100}%`; el.style.top = `${at[i][1] * 100}%`; });
    };
    const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
    const move = (corner, x, y) => {
      if (corner === 0 || corner === 2) c[0] = clamp(x, 0, c[2] - 0.1);
      if (corner === 1 || corner === 3) c[2] = clamp(x, c[0] + 0.1, 1);
      if (corner === 0 || corner === 1) c[1] = clamp(y, 0, c[3] - 0.1);
      if (corner === 2 || corner === 3) c[3] = clamp(y, c[1] + 0.1, 1);
      place();
    };
    handles.forEach((el, corner) => {
      el.addEventListener('pointerdown', (e) => {
        e.preventDefault();
        el.setPointerCapture(e.pointerId);
        const r = frame.getBoundingClientRect();
        const onMove = (ev) => move(corner, (ev.clientX - r.left) / r.width, (ev.clientY - r.top) / r.height);
        const done = () => { el.removeEventListener('pointermove', onMove); el.removeEventListener('pointerup', done); el.removeEventListener('pointercancel', done); };
        el.addEventListener('pointermove', onMove);
        el.addEventListener('pointerup', done);
        el.addEventListener('pointercancel', done);
      });
      // Arrow keys move a corner 2% at a time.
      el.addEventListener('keydown', (e) => {
        const d = { ArrowLeft: [-0.02, 0], ArrowRight: [0.02, 0], ArrowUp: [0, -0.02], ArrowDown: [0, 0.02] }[e.key];
        if (!d) return;
        e.preventDefault();
        const x = corner === 0 || corner === 2 ? c[0] : c[2];
        const y = corner === 0 || corner === 1 ? c[1] : c[3];
        move(corner, x + d[0], y + d[1]);
      });
    });
    frame.append(h('div.crop-clip', view, box), ...handles);
    place();
    return h('div.crop-sheet',
      h('p.muted.small', "Drag the corners in to just the recipe, so the facing page and what's behind the book aren't read."),
      frame,
      h('div.row.end',
        h('button.btn.ghost', { type: 'button', onclick: () => { c = [...FULL_CROP]; place(); } }, 'Reset'),
        h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'),
        h('button.btn', { type: 'button', onclick: () => close(c) }, 'Done')));
  });
}
