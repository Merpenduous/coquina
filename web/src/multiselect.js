// Picking several items at once in a list grouped by category, and moving them to another category in one go (Todd,
// 2026-12-01): the pantry's categories and the grocery list's aisles. Ctrl-click (Cmd-click on a Mac) adds an item to
// the selection or takes it out, Shift-click selects everything from the last item clicked to this one, and a plain
// click does what it always did. Esc, Clear, or a click outside the list empties the selection. The selection moves
// by its "Move to" menu, or by dragging it onto a category; each item is written the same way as changing that one
// item's category by hand, so the phone sees it, and the move can be undone from the message that follows.
import { h, toast } from './dom.js';

const DRAG = 'application/x-coquina-items';
export const multiKey = (ev) => ev.ctrlKey || ev.metaKey;
/** "Ctrl" or "Cmd", for the hint. */
export const MOD_KEY = typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent || '') ? 'Cmd' : 'Ctrl';

/** The ids from [a] to [b] in [order], both ends included; just [b] when either is not in it. */
export function rangeIds(order, a, b) {
  const i = order.indexOf(a);
  const j = order.indexOf(b);
  if (i < 0 || j < 0) return [b];
  return order.slice(Math.min(i, j), Math.max(i, j) + 1);
}

/**
 * The selection after a click on [id], or null for a plain click (it is not a selecting click). Shift selects the
 * range from the anchor (Ctrl+Shift adds the range to what is already selected); Ctrl toggles one and moves the
 * anchor to it.
 */
export function clickSelect(ids, anchor, order, id, { ctrl = false, shift = false } = {}) {
  if (shift) {
    const from = anchor != null && order.includes(anchor) ? anchor : id;
    const r = rangeIds(order, from, id);
    return { ids: new Set(ctrl ? [...ids, ...r] : r), anchor: from };
  }
  if (ctrl) {
    const next = new Set(ids);
    if (next.has(id)) next.delete(id);
    else next.add(id);
    return { ids: next, anchor: id };
  }
  return null;
}

/** The items whose [field] is not already [to], with what it was, so a move can be put back. */
export function movePlan(items, field, to) {
  const norm = (v) => (v == null || v === '' ? null : v);
  return items.filter((x) => norm(x[field]) !== norm(to)).map((x) => ({ id: x.id, from: norm(x[field]) }));
}

const live = new Set();

/**
 * A selection over one list. [ids] is the page's own Set (it survives re-renders); [redraw] re-renders the page.
 * Call setOrder() on every render with the ids in the order they are shown, which also drops anything gone.
 */
export function makeSelection(name, ids, redraw) {
  const s = {
    name, ids, anchor: null, order: [], redraw,
    /** [prune]: false keeps picked items a search or filter has hidden (the recipe box); [exists] still drops gone ones. */
    setOrder(order, { prune = true, exists = null } = {}) {
      s.order = order;
      const shown = new Set(order);
      for (const id of [...ids]) if (prune ? !shown.has(id) : exists && !exists(id)) ids.delete(id);
      if (s.anchor != null && !shown.has(s.anchor)) s.anchor = null;
    },
    clear() {
      if (!ids.size) return;
      ids.clear();
      s.anchor = null;
      // Only re-render when this list is the page showing; otherwise just forget it.
      if (document.querySelector(`.ms-item[data-ms-list="${name}"]`)) redraw();
    },
  };
  live.add(s);
  return s;
}

const CONTROL = 'button, input, select, textarea, a, label';
const KEEP_NATIVE = 'a, select, textarea, input:not([type=checkbox])';

/**
 * Makes the row [el] for item [id] selectable and (unless [drag] is false) draggable; returns [el]. [native]: what
 * keeps its own Ctrl-click; the recipe box passes one without links, so Ctrl-clicking a recipe card selects it.
 */
export function selectable(el, s, id, { drag = true, native = KEEP_NATIVE } = {}) {
  const KEEP = native;
  const on = s.ids.has(id);
  el.classList.add('ms-item');
  el.classList.toggle('selected', on);
  el.setAttribute('aria-selected', on ? 'true' : 'false');
  el.dataset.msList = s.name;
  if (drag) el.draggable = true;
  // Shift- or Ctrl-click would otherwise select text across the rows.
  el.addEventListener('mousedown', (ev) => {
    if ((multiKey(ev) || ev.shiftKey) && !ev.target.closest(KEEP)) ev.preventDefault();
  });
  // Capture: ahead of the row's own buttons and checkboxes, so Ctrl-clicking "Out" or an item's name selects it
  // instead of changing it. Links, menus and text boxes keep their own Ctrl-click.
  el.addEventListener('click', (ev) => {
    const ctrl = multiKey(ev);
    if (ev.target.closest(KEEP)) return;
    if (!ctrl && !ev.shiftKey) {
      // A plain click on the row itself, not on one of its controls, is a click away from the selection.
      if (s.ids.size && !ev.target.closest(CONTROL)) s.clear();
      return;
    }
    ev.preventDefault();
    ev.stopPropagation();
    const next = clickSelect(s.ids, s.anchor, s.order, id, { ctrl, shift: ev.shiftKey });
    s.ids.clear();
    for (const x of next.ids) s.ids.add(x);
    s.anchor = next.anchor;
    s.redraw();
  }, true);
  if (drag) el.addEventListener('dragstart', (ev) => {
    if (ev.target !== el) return; // a link inside the row drags as a link
    const moving = s.ids.has(id) ? s.order.filter((x) => s.ids.has(x)) : [id];
    ev.dataTransfer.setData(DRAG, JSON.stringify({ list: s.name, ids: moving }));
    ev.dataTransfer.setData('text/plain', `${moving.length} item${moving.length === 1 ? '' : 's'}`);
    ev.dataTransfer.effectAllowed = 'move';
    el.classList.add('dragging');
    if (moving.length > 1) {
      const badge = h('div.ms-drag', `${moving.length} items`);
      document.body.append(badge);
      ev.dataTransfer.setDragImage(badge, 16, 16);
      setTimeout(() => badge.remove());
    }
  });
  el.addEventListener('dragend', () => el.classList.remove('dragging'));
  return el;
}

/** Makes [el] (a category's section, or a list's chip) take dropped items of [s]; onDrop(ids). Returns [el]. */
export function dropTarget(el, s, onDrop) {
  el.classList.add('ms-target');
  const ours = (ev) => [...(ev.dataTransfer?.types || [])].includes(DRAG);
  el.addEventListener('dragover', (ev) => {
    if (!ours(ev)) return;
    ev.preventDefault();
    ev.dataTransfer.dropEffect = 'move';
    el.classList.add('over');
  });
  el.addEventListener('dragleave', (ev) => { if (!el.contains(ev.relatedTarget)) el.classList.remove('over'); });
  el.addEventListener('drop', (ev) => {
    el.classList.remove('over');
    if (!ours(ev)) return;
    ev.preventDefault();
    let d = null;
    try { d = JSON.parse(ev.dataTransfer.getData(DRAG)); } catch { return; }
    if (d?.list !== s.name || !Array.isArray(d.ids) || !d.ids.length) return;
    onDrop(d.ids);
  });
  return el;
}

/** A "Move to…" menu over [options] ([value, label] pairs); onPick(value, label). */
export function moveMenu(options, onPick, { placeholder = 'Move to…', ariaLabel = 'Move selected to' } = {}) {
  return h('select.small.ms-move', {
    'aria-label': ariaLabel,
    onchange: (e) => {
      const v = e.target.value;
      if (v === '-') return;
      onPick(v, options.find(([o]) => o === v)?.[1] ?? v);
    },
  }, h('option', { value: '-' }, placeholder), options.map(([v, l]) => h('option', { value: v }, l)));
}

/**
 * Moves [items] to [to] by writing [field] on each with write(id, value), then offers Undo, which writes the old
 * values back. Items already there are left alone.
 */
export async function moveItems(items, field, to, label, write) {
  const plan = movePlan(items, field, to);
  if (!plan.length) {
    toast(items.length === 1 ? `Already in ${label}` : `Those are already in ${label}`);
    return;
  }
  try {
    await Promise.all(plan.map((p) => write(p.id, to)));
  } catch (e) {
    toast(e?.code === 'local-full' ? e.message : "Couldn't move them all. Check your connection.");
    return;
  }
  const n = plan.length;
  toast(`Moved ${n} item${n === 1 ? '' : 's'} to ${label}`, {
    action: 'Undo', ms: 8000,
    onAction: () => Promise.all(plan.map((p) => write(p.id, p.from)))
      .catch(() => toast("Couldn't put them all back. Check your connection.")),
  });
}

/** Runs fn(item) over [items], [size] at a time, calling onProgress(done) after each run. Returns the items it failed on. */
export async function inChunks(items, fn, { size = 25, onProgress = null } = {}) {
  const failed = [];
  for (let i = 0; i < items.length; i += size) {
    await Promise.all(items.slice(i, i + size).map(async (x) => {
      try { await fn(x); } catch { failed.push(x); }
    }));
    onProgress?.(Math.min(items.length, i + size));
  }
  return failed;
}

/** How to select, for when nothing is selected. */
export function selectionHint(what = 'items') {
  return `${MOD_KEY}-click ${what} to pick several, Shift-click for a run of them, then drag them onto a category or use Move to.`;
}

if (typeof document !== 'undefined') {
  document.addEventListener('keydown', (ev) => {
    if (ev.key !== 'Escape' || document.querySelector('dialog[open]')) return;
    for (const s of live) s.clear();
  });
  // A click anywhere but the list, its selection bar, a dialog or a message empties the selection. On click, after
  // whatever was clicked has done its job: emptying it on the way down would re-render the page under the pointer.
  document.addEventListener('click', (ev) => {
    if (ev.button !== 0) return;
    const t = ev.target;
    if (!(t instanceof Element) || !t.isConnected || t.closest('.ms-item, .ms-bar, .ms-keep, dialog, #toasts, .ctx-menu')) return;
    for (const s of live) s.clear();
  });
}
