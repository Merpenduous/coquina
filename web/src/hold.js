// A long press, the website's way (Todd, 2026-12-02: the app's "long press should pull up add to day" and the Plan's
// hold menu). A press held on a touch screen (or with a pen) for HOLD_MS without moving runs [run], and the tap that
// would follow does not also click; a right-click, the keyboard's menu key or Shift+F10 run it too, unless
// [touchOnly] (a card whose right-click already opens the recipe menu). Shift+right-click, or a right-click on selected
// text, keeps the browser's own menu so copy still works. [run] gets where to open a menu: {x, y} in the window.
export const HOLD_MS = 500;
/** How far a finger may drift (px) and still be holding, not scrolling. */
const SLOP = 10;

export function onHold(el, run, { touchOnly = false } = {}) {
  let timer = null;
  let start = null;
  let heldAt = 0;
  let wasDraggable = null;
  const stop = () => {
    clearTimeout(timer);
    timer = null;
    start = null;
    if (wasDraggable !== null) { el.setAttribute('draggable', wasDraggable); wasDraggable = null; }
  };
  const fire = (x, y) => { heldAt = Date.now(); run({ x, y }); };
  el.addEventListener('pointerdown', (e) => {
    if (e.pointerType === 'mouse' || e.button !== 0) return;
    stop();
    start = { x: e.clientX, y: e.clientY };
    // A touch press is a hold here, not the start of a drag (the menu's Move to another day does that job).
    if (el.getAttribute('draggable') === 'true') { wasDraggable = 'true'; el.setAttribute('draggable', 'false'); }
    timer = setTimeout(() => { const s = start; stop(); fire(s.x, s.y); }, HOLD_MS);
  });
  el.addEventListener('pointermove', (e) => {
    if (start && Math.hypot(e.clientX - start.x, e.clientY - start.y) > SLOP) stop();
  });
  for (const ev of ['pointerup', 'pointercancel', 'pointerleave']) el.addEventListener(ev, () => { if (timer) stop(); });
  const justHeld = () => Date.now() - heldAt < 800;
  // The click a held press would end in, and the browser's own long-press menu (Android sends one), are not wanted.
  el.addEventListener('click', (e) => { if (justHeld()) { e.preventDefault(); e.stopImmediatePropagation(); heldAt = 0; } }, true);
  el.addEventListener('contextmenu', (e) => {
    if (justHeld() || timer) { e.preventDefault(); e.stopPropagation(); return; }
    if (touchOnly || e.shiftKey || selectionInside(el)) return;
    e.preventDefault();
    e.stopPropagation();
    const b = el.getBoundingClientRect();
    if (e.clientX || e.clientY) run({ x: e.clientX, y: e.clientY });
    else run({ x: b.left + 12, y: b.bottom }); // from the keyboard
  });
  if (!touchOnly) {
    el.addEventListener('keydown', (e) => {
      if (!(e.key === 'F10' && e.shiftKey) && e.key !== 'ContextMenu') return;
      e.preventDefault();
      e.stopPropagation();
      const b = el.getBoundingClientRect();
      run({ x: b.left + 12, y: b.bottom });
    });
  }
  return el;
}

function selectionInside(el) {
  const s = getSelection();
  return !!s && !s.isCollapsed && s.toString().trim() !== '' && s.containsNode(el, true);
}
