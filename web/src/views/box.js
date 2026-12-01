// Recipe box: search, course and favourite filters, cards.
import { h, add, letterTile } from '../dom.js';
import { state, recipeList } from '../store.js';
import { photoUrlOf } from '../firebase.js';
import { minutesText, totalMinutes, averageMakeMinutes } from '../model.js';
import { withRecipeMenu, recipeMoreButton } from './recipe_menu.js';

const FILTERS = [
  ['all', 'All'], ['fav', 'Favorites'], ['BREAKFAST', 'Breakfast'], ['LUNCH', 'Lunch'], ['DINNER', 'Dinner'],
  ['SNACKS', 'Snacks'],
];
const SORTS = [['recent', 'Recently added'], ['az', 'A to Z'], ['rated', 'Top rated'], ['cooked', 'Most cooked']];

const ui = { q: '', filter: 'all', sort: 'recent' };

/** Each recipe's searchable text, made once per recipe object (a changed recipe arrives as a new object), not again
 * for every recipe on every letter typed. */
const haystacks = new WeakMap();
function haystackOf(r) {
  let hay = haystacks.get(r);
  if (hay === undefined) {
    hay = [r.title, r.description, ...(r.tags || []), ...(r.ingredients || []).map((i) => i.name || i.raw)]
      .join(' ').toLowerCase();
    haystacks.set(r, hay);
  }
  return hay;
}

export function matches(r, q) {
  if (!q) return true;
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const hay = haystackOf(r);
  return words.every((w) => hay.includes(w));
}

/**
 * Runs [load] when [box] comes near the screen (at once where the browser cannot tell). A backed-up photo's address
 * is a request to Firebase Storage for each recipe: asked for every card as the recipe box was drawn, a box of 951
 * recipes sent hundreds of requests on every visit, and again for cards nobody scrolled to.
 */
const waiting = new WeakMap();
let nearScreen = null;
function whenNearScreen(box, load) {
  if (typeof IntersectionObserver !== 'function') { load(); return; }
  nearScreen ??= new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue;
      nearScreen.unobserve(e.target);
      const go = waiting.get(e.target);
      waiting.delete(e.target);
      go?.();
    }
  }, { rootMargin: '800px 0px' });
  waiting.set(box, load);
  nearScreen.observe(box);
}

export function sortRecipes(list, sort) {
  const by = {
    recent: (a, b) => (b.createdAt || 0) - (a.createdAt || 0),
    az: (a, b) => (a.title || '').localeCompare(b.title || ''),
    rated: (a, b) => (b.rating || 0) - (a.rating || 0) || (a.title || '').localeCompare(b.title || ''),
    cooked: (a, b) => (b.cookedCount || 0) - (a.cookedCount || 0) || (a.title || '').localeCompare(b.title || ''),
  }[sort];
  return [...list].sort(by);
}

/**
 * The recipe's photo over its letter tile, in [box]. The <img> goes into the page straight away and fades in once
 * loaded: a lazy image that is not in the page never loads, which kept every photo off the recipe box until
 * 2026-11-30. [lazy] for long lists, so only the photos scrolled to are downloaded.
 */
export function photoInto(box, r, { lazy = true } = {}) {
  box.classList.add('photo-box');
  box.append(letterTile(r.title));
  const load = () => photoUrlOf(r).then((url) => {
    if (!url) return;
    const i = h('img.photo', { src: url, alt: '', loading: lazy ? 'lazy' : null, referrerpolicy: 'no-referrer' });
    i.onload = () => i.classList.add('loaded');
    i.onerror = () => i.remove();
    box.append(i);
  });
  if (lazy) whenNearScreen(box, load);
  else load();
  return box;
}

export function recipeCard(r, { draggable = false, compact = false } = {}) {
  const img = photoInto(h('div.card-photo'), r);
  const mins = minutesText(totalMinutes(r));
  const avg = averageMakeMinutes(r);
  const a = h(compact ? 'a.card.compact' : 'a.card', {
    href: `#/recipe/${encodeURIComponent(r.id)}`,
    draggable: draggable ? 'true' : null,
    ondragstart: draggable ? (e) => {
      e.dataTransfer.setData('application/x-coquina-recipe', r.id);
      e.dataTransfer.effectAllowed = 'copy';
    } : null,
  },
  img,
  h('div.card-text',
    h('div.card-title', { title: r.title || null }, r.title || 'Untitled'),
    h('div.card-meta',
      r.favorite ? h('span.fav', { title: 'Favorite' }, '♥') : null,
      r.rating ? h('span.stars', '★'.repeat(r.rating)) : null,
      mins ? h('span', mins) : null,
      // Todd (2026-11-30): the average time to make it, when the app has timed a cook ("Your Avg" in the app).
      avg ? h('span.avg', { title: `Your average time to make it: ${minutesText(avg)} (${r.makeTimedCount === 1 ? 'once' : `${r.makeTimedCount} times`})` },
        `Avg ${minutesText(avg)}`) : null)));
  // Right-click (or the menu key) on the card, or its ⋯, for Add to day, Sounds good and favorites.
  return withRecipeMenu(h('div.card-wrap', a, recipeMoreButton(r, 'card-more')), r);
}

export function renderBox(main) {
  const all = recipeList();
  const grid = h('div.grid');
  const count = h('p.muted');

  const draw = () => {
    let list = all.filter((r) => matches(r, ui.q));
    if (ui.filter === 'fav') list = list.filter((r) => r.favorite);
    else if (ui.filter !== 'all') list = list.filter((r) => (r.courses || []).includes(ui.filter));
    list = sortRecipes(list, ui.sort);
    grid.replaceChildren(...list.map((r) => recipeCard(r)));
    count.textContent = list.length === all.length ? `${all.length} recipes` : `${list.length} of ${all.length} recipes`;
    if (!list.length) {
      grid.append(h('div.empty', all.length
        ? 'Nothing matches. Try another word or filter.'
        : 'Your recipe box is empty. Use + Add a recipe, or add them in the Coquina app.'));
    }
    for (const b of chips.children) b.classList.toggle('on', b.dataset.f === ui.filter);
  };

  const chips = h('div.chips', FILTERS.map(([f, label]) =>
    h('button.chip', { dataset: { f }, onclick: () => { ui.filter = f; draw(); } }, label)));

  add(main, 
    h('div.page-head',
      h('h1', 'Recipe box'),
      h('div.tools',
        h('input.search', {
          type: 'search', placeholder: 'Search recipes and ingredients', value: ui.q, 'aria-label': 'Search',
          oninput: (e) => { ui.q = e.target.value; draw(); },
        }),
        h('a.btn', { href: '#/add' }, '+ Add a recipe'),
        // Todd (2026-12-01): everyone else's recipes in the family, to pull a copy from.
        state.familyId ? h('a.btn.ghost', { href: '#/familybox' }, 'Family box') : null)),
    // Todd (2026-12-01): the sort sits at the far right of the pill bar, which keeps the header on one line.
    h('div.pillbar', chips,
      h('select.sort', { 'aria-label': 'Sort', onchange: (e) => { ui.sort = e.target.value; draw(); } },
        SORTS.map(([v, l]) => h('option', { value: v, selected: ui.sort === v ? true : null }, l)))),
    count, grid);
  if (!state.loaded.recipes) grid.append(h('div.empty', 'Loading your recipes…'));
  else draw();
}
