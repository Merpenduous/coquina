// Right-click menu on a recipe in a list (Todd, 2026-11-30): Add to day, Sounds good (family only)
// and Add to / Remove from favorites (Add to grocery list was dropped the same day: the list comes from the plan),
// from the app's + menu on a recipe page, each doing what the
// website's own recipe page buttons do. Also opens from the keyboard (the menu key or Shift+F10 on a focused recipe)
// and from a small ⋯ button, because touch screens have no right-click. Shift+right-click, or right-clicking selected
// text, still gives the browser's own menu so copy works.
import { h, toast } from '../dom.js';
import { SOUNDS_GOOD_ON } from '../features.js';
import { state, uid, inFamilyShare, familyShare, familyShareId, hiddenFeatures } from '../store.js';
import { photoUrlOf, pushFields, createDoc, shareRecipe } from '../firebase.js';
import { familyWish, wishWaiting } from '../rate_writes.js';
import { planRecipeDialog } from './plan.js';

/** The family's Sounds good on [r] (a snapshot so anyone can plan it, then the wish), as the app's FamilyService.wish.
 *  False when the person already has one waiting for it; throws when it didn't reach. Also Rate's thumbs up. */
export async function sendSoundsGood(r) {
  const me = uid();
  if (wishWaiting(state.wishes.values(), r.id, me)) return false;
  const name = state.family?.members?.[me]?.name || state.user?.displayName?.split(' ')[0] || 'Someone';
  const w = familyWish({ recipe: r, me, name, now: Date.now(), photoUrl: await photoUrlOf(r).catch(() => null) });
  // The family's wishes, whichever plan shows (the place switcher can show your own while you stay in the family).
  await shareRecipe(familyShareId(), w.recipeId, w.snapshot, me);
  await createDoc(familyShare(), 'mealWishes', w.wish);
  return true;
}

/** Family: wish for this recipe (it shows in everyone's Meal wishes, with a snapshot so anyone can plan it). */
export async function soundsGood(r) {
  try {
    if (await sendSoundsGood(r)) toast(`Added ${r.title} to the family's meal wishes`);
    else toast("Already on the family's meal wishes.");
  } catch {
    toast("Couldn't add the wish. Check your connection.");
  }
}

/** The heart, with the app's own message. */
export function toggleFavorite(r) {
  const on = !r.favorite;
  return pushFields(uid(), 'recipes', r.id, { favorite: on, updatedAt: Date.now() })
    .then(() => toast(on ? 'Added to favorites.' : 'Removed from favorites.'))
    .catch(() => toast("Couldn't save. Check your connection and try again."));
}

/** The menu's choices for a recipe, read fresh so the favorite label is current. */
export function recipeActions(r0) {
  const r = state.recipes.get(r0.id) || r0;
  return [
    hiddenFeatures().has('plan') ? null : ['Add to day', '📅', () => planRecipeDialog(r)],
    SOUNDS_GOOD_ON && inFamilyShare() ? ['Sounds good', '👍', () => soundsGood(r)] : null,
    [r.favorite ? 'Remove from favorites' : 'Add to favorites', r.favorite ? '♥' : '♡', () => toggleFavorite(r)],
  ].filter(Boolean);
}

let openMenu = null;

function closeMenu(refocus = true) {
  if (!openMenu) return;
  const { el, from, owner, cleanup } = openMenu;
  openMenu = null;
  cleanup();
  el.remove();
  owner?.classList.remove('menu-open');
  if (refocus && from?.isConnected) from.focus({ preventScroll: true });
}

/**
 * Opens the menu for [r] at (x, y) in the window; [from] gets the focus back when it closes. [owner] (the card or row)
 * keeps its hover look while the menu is open: without that the card dropped back as the pointer moved onto the menu
 * and rose again on the way off, and the photos flickered (Todd, 2026-11-30: "pictures seem to strobe").
 */
export function showRecipeMenu(r, x, y, from = null, owner = null) {
  showMenu(recipeActions(r), r.title || 'Recipe', x, y, from, owner);
}

/** The same menu with any [actions] ([label, icon, run]); the recipe page's More uses it, and the plan's hold menu,
 *  which shows its [heading] ("Tuesday dinner: Chicken soup") above the rows, as the app's menu does. */
export function showMenu(actions, label, x, y, from = null, owner = null, heading = null) {
  closeMenu(false);
  owner?.classList.add('menu-open');
  const items = actions.map(([text, icon, run]) => h('button.ctx-item', {
    type: 'button', role: 'menuitem', tabindex: '-1',
    onclick: () => { closeMenu(); run(); },
  }, h('span.ctx-icon', { 'aria-hidden': 'true' }, icon), text));
  const el = h('div.ctx-menu', { role: 'menu', 'aria-label': label }, heading ? h('div.ctx-title', { 'aria-hidden': 'true' }, heading) : null, items);
  document.body.append(el);
  // Keep it on screen.
  const { width, height } = el.getBoundingClientRect();
  // Just past the pointer, as a desktop menu opens, so the pointer starts inside it and not on its edge.
  el.style.left = `${Math.max(8, Math.min(x + 2, innerWidth - width - 8))}px`;
  el.style.top = `${Math.max(8, Math.min(y + 2, innerHeight - height - 8))}px`;

  const move = (d) => {
    const i = items.indexOf(document.activeElement);
    items[(i + d + items.length) % items.length].focus();
  };
  const onKey = (e) => {
    if (e.key === 'Escape') { e.preventDefault(); closeMenu(); }
    else if (e.key === 'ArrowDown') { e.preventDefault(); move(1); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); move(-1); }
    else if (e.key === 'Home') { e.preventDefault(); items[0].focus(); }
    else if (e.key === 'End') { e.preventDefault(); items[items.length - 1].focus(); }
    else if (e.key === 'Tab') { e.preventDefault(); closeMenu(); }
  };
  const onDown = (e) => { if (!el.contains(e.target)) closeMenu(false); };
  const onAway = () => closeMenu(false);
  el.addEventListener('keydown', onKey);
  el.addEventListener('contextmenu', (e) => e.preventDefault());
  // The press that opened it is already over, so outside presses count at once; the rest wait a tick.
  addEventListener('pointerdown', onDown, true);
  const t = setTimeout(() => {
    addEventListener('scroll', onAway, true);
    addEventListener('resize', onAway);
    addEventListener('hashchange', onAway);
    addEventListener('blur', onAway);
  });
  openMenu = {
    el, from, owner,
    cleanup: () => {
      clearTimeout(t);
      removeEventListener('pointerdown', onDown, true);
      removeEventListener('scroll', onAway, true);
      removeEventListener('resize', onAway);
      removeEventListener('hashchange', onAway);
      removeEventListener('blur', onAway);
    },
  };
  items[0].focus({ preventScroll: true });
}

function selectionInside(el) {
  const s = getSelection();
  return !!s && !s.isCollapsed && s.toString().trim() !== '' && s.containsNode(el, true);
}

/** Right-click, the menu key and Shift+F10 on [el] (or anything focused inside it) open the recipe menu. */
export function withRecipeMenu(el, r) {
  const home = () => el.querySelector('a, button') || el; // where the focus goes back to
  el.addEventListener('contextmenu', (e) => {
    if (e.shiftKey || selectionInside(el)) return; // the browser's own menu
    e.preventDefault();
    if (e.clientX || e.clientY) showRecipeMenu(r, e.clientX, e.clientY, home(), el);
    else { const b = el.getBoundingClientRect(); showRecipeMenu(r, b.left + 12, b.top + 12, home(), el); } // from the keyboard
  });
  el.addEventListener('keydown', (e) => {
    if (!(e.key === 'F10' && e.shiftKey) && e.key !== 'ContextMenu') return;
    e.preventDefault();
    const b = (document.activeElement && el.contains(document.activeElement) ? document.activeElement : el).getBoundingClientRect();
    showRecipeMenu(r, b.left + 12, b.bottom, el.contains(document.activeElement) ? document.activeElement : home(), el);
  });
  return el;
}

/** The visible ⋯ that opens the same menu: for touch screens and anyone who doesn't right-click. */
export function recipeMoreButton(r, extraClass = '') {
  const b = h('button.icon.small.more', {
    type: 'button', class: extraClass, 'aria-label': `More for ${r.title || 'this recipe'}`, 'aria-haspopup': 'menu',
    title: 'More',
    onclick: (e) => {
      e.preventDefault();
      e.stopPropagation();
      const box = b.getBoundingClientRect();
      showRecipeMenu(r, box.right - 220, box.bottom + 4, b, b.closest('.card-wrap, .side-item'));
    },
  }, '⋯');
  return b;
}
