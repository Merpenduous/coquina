// The phone's recipe search and filters (Recipes screen, coquina-app PR #33) as a block for the web: a search box; one
// row with the Filters button (count of what is on), the "Ingredients" and "Meal name" ticks and the Favorites heart;
// a count line with the sort; and the Filters panel, sections in the app's order: Course, Ease, Time, Protein,
// Lifestyle, Ingredient, Tags, the last two folded until opened. The matching itself is in ../filters.js. The control's
// parts are the ones Pantry and the List use too (list_controls.js, 2026-12-02).
import { h } from '../dom.js';
import { uid } from '../store.js';
import { recentSearches, noteRecentSearch, clearRecentSearches } from '../recent_searches.js';
import { chip, controlRow, countLine, filterPanel, filterSection, filtersButton, sortSelect } from './list_controls.js';
import {
  emptyQuery, filterCount, clearFilters, filterRecipes, offers, sortBy, SORTS, EASE, TIME, COURSES, ingredientLabel,
} from '../filters.js';

const COURSE_LABEL = { BREAKFAST: 'Breakfast', LUNCH: 'Lunch', DINNER: 'Dinner', SNACKS: 'Snacks' };
const MAX_INGREDIENT_CHIPS = 40;

/**
 * Remembered for this visit (the app keeps filters for the visit; the sort is saved).
 * key names the localStorage entry for the sort.
 */
export function finderState(key) {
  return {
    q: emptyQuery(), open: false, find: '', folded: { Ingredient: true, Tags: true }, sortKey: key,
    sort: localStorage.getItem(key) || 'recent',
  };
}

/** The search, the filter row, the count line and the panel; onChange runs after every change. */
/** [opts.extra]: more nodes in the filter row (Have everything); [opts.narrow]: a further cut of the results, for the count;
 *  [opts.afterSort]: nodes beside the sort (Rate); [opts.soundsGood]: the Sounds good section ({touch(open, picked),
 *  who(), people(), loading()}), none while signed out; [opts.recent]: Recent searches under the box (Recipes). */
export function finderControls(fs, recipes, onChange, opts = {}) {
  const wrap = h('div.finder');
  const draw = () => {
    // Typing redraws the block: keep the focus and caret in the box being typed in.
    const a = document.activeElement;
    const key = wrap.contains(a) ? a?.dataset?.keep : null;
    const caret = key ? [a.selectionStart, a.selectionEnd] : null;
    wrap.replaceChildren(...controls(fs, recipes, () => { draw(); onChange(); }, opts).filter(Boolean));
    const b = key && wrap.querySelector(`[data-keep="${key}"]`);
    if (b) {
      b.focus();
      try { b.setSelectionRange(...caret); } catch { /* type=search may refuse; the caret goes to the end */ }
    }
  };
  draw();
  wrap.redraw = draw; // for what changes outside it (Have everything's answer arriving)
  return wrap;
}

/** The recipes the finder lets through, sorted ([who]: who said Sounds good, for the Sounds good filter). */
export function finderResults(fs, recipes, who = null) {
  return sortBy(filterRecipes(recipes, fs.q, who), fs.sort);
}

function controls(fs, recipes, changed, opts = {}) {
  const q = fs.q;
  const set = (patch) => { fs.q = { ...fs.q, ...patch }; changed(); };
  const toggleIn = (kind, v) => {
    const s = new Set(q[kind]);
    if (s.has(v)) s.delete(v); else s.add(v);
    set({ [kind]: s });
  };
  const count = filterCount(q);
  const sg = opts.soundsGood || null;
  sg?.touch(fs.open, q.people?.size > 0);
  const who = sg ? sg.who() : null;
  const results = finderResults(fs, recipes, who);
  const shown = (opts.narrow ? opts.narrow(results) : results).length;

  // Todd (2026-12-07): "recently searched". A search is remembered on Enter and on leaving the box (a click on a recipe
  // leaves it). Typing redraws the block and drops the old box, so a blur from a box no longer on the page is not one.
  const remember = opts.recent ? (text) => noteRecentSearch(uid(), text) : null;
  const search = h('input.search', {
    type: 'search', placeholder: 'Search recipes', value: q.text, 'aria-label': 'Search recipes', 'data-keep': 'finder-q',
    oninput: (e) => { fs.q = { ...fs.q, text: e.target.value }; changed(); },
    onkeydown: remember ? (e) => { if (e.key === 'Enter') remember(e.target.value); } : null,
    onblur: remember ? (e) => { if (e.target.isConnected) remember(e.target.value); } : null,
  });
  const recent = remember && !q.text.trim() ? recentStrip(fs, changed) : null;
  const tick = (field, label) => h('label.tick', h('input', {
    type: 'checkbox', checked: q.fields.includes(field),
    onchange: () => set({ fields: q.fields.includes(field) ? q.fields.filter((f) => f !== field) : [...q.fields, field] }),
  }), label);
  const row = controlRow(
    filtersButton({ count, open: fs.open, onToggle: () => { fs.open = !fs.open; changed(); } }),
    ...(opts.extra || []),
    // The ticks and the heart stay together at the right; on a narrow screen they wrap to their own line as one. The
    // ticks show only while the search box has text (bug hunt 2026-12-03, #17, as on the phone).
    h('span.finder-end',
      ...(q.text.trim() ? [tick('INGREDIENTS', 'Ingredients'), tick('NAME', 'Meal name')] : []),
      h('button.icon.heart', {
        type: 'button', class: q.favorites ? 'on' : '', 'aria-pressed': q.favorites ? 'true' : 'false',
        'aria-label': q.favorites ? 'Showing favorites only. Click to show all.' : 'Show favorites only',
        title: q.favorites ? 'Favorites only' : 'Show favorites only',
        onclick: () => set({ favorites: !q.favorites }),
      }, q.favorites ? '♥' : '♡')));
  const counted = countLine(shown === recipes.length ? `${recipes.length} recipes` : `${shown} of ${recipes.length} recipes`,
    sortSelect({ options: SORTS, value: fs.sort, onChange: (v) => { fs.sort = v; localStorage.setItem(fs.sortKey, fs.sort); changed(); } }),
    ...(opts.afterSort || []));

  return [search, recent, row, fs.open ? panel(fs, recipes, set, toggleIn, changed, sg) : null, counted];
}

/** The empty box's recent searches, one pill line under it; shown only while the box (or the line) has focus (CSS).
 *  A pill runs that search again; Clear forgets them all. mousedown keeps the focus in the box, so the line stays. */
function recentStrip(fs, changed) {
  const list = recentSearches(uid());
  if (!list.length) return null;
  const keep = (e) => e.preventDefault();
  return h('div.recent-searches', { role: 'group', 'aria-label': 'Recent searches' },
    h('span.muted.small', 'Recent'),
    ...list.map((term) => h('button.chip', {
      type: 'button', title: `Search for ${term}`, onmousedown: keep,
      onclick: () => {
        // The caret goes after the words (the redraw keeps the focused box's caret).
        const box = document.activeElement;
        if (box?.dataset?.keep === 'finder-q') { box.value = term; box.setSelectionRange?.(term.length, term.length); }
        fs.q = { ...fs.q, text: term };
        noteRecentSearch(uid(), term);
        changed();
      },
    }, term)),
    h('button.btn.ghost.small', {
      type: 'button', onmousedown: keep, 'aria-label': 'Clear recent searches',
      onclick: () => { clearRecentSearches(uid()); changed(); },
    }, 'Clear'));
}

function panel(fs, recipes, set, toggleIn, changed, sg = null) {
  const q = fs.q;
  const box = offers(recipes);
  const section = (title, chips, empty) => filterSection({
    title, chips, empty, folded: !!fs.folded[title],
    onFold: () => { fs.folded = { ...fs.folded, [title]: !fs.folded[title] }; changed(); },
  });

  const courses = COURSES.map((c) => chip(COURSE_LABEL[c], q.courses.has(c), () => toggleIn('courses', c)));
  const ease = EASE.map(([v, l]) => chip(l, q.ease === v, () => set({ ease: q.ease === v ? null : v })));
  const time = TIME.map(([v, l]) => chip(l, q.time === v, () => set({ time: q.time === v ? null : v })));
  const proteins = [...box.proteins, ...[...q.proteins].filter((p) => !box.proteins.includes(p))]
    .map((p) => chip(p, q.proteins.has(p), () => toggleIn('proteins', p)));
  const offeredDiets = new Set(box.diets.map((d) => d.key));
  const diets = [...box.diets, ...[...q.diets].filter((k) => !offeredDiets.has(k)).map((k) => ({ key: k, label: k }))]
    .map((d) => chip(d.label, q.diets.has(d.key), () => toggleIn('diets', d.key)));

  // Ingredient: its own find box; picked ones first; at most 40 shown.
  const needle = fs.find.trim().toLowerCase();
  const allIngs = [...box.ingredients, ...[...q.ingredients].filter((k) => !box.ingredients.includes(k))];
  const matching = allIngs.filter((k) => q.ingredients.has(k) || !needle || ingredientLabel(k).toLowerCase().includes(needle));
  const ings = [...matching.filter((k) => q.ingredients.has(k)), ...matching.filter((k) => !q.ingredients.has(k))]
    .slice(0, MAX_INGREDIENT_CHIPS).map((k) => chip(ingredientLabel(k), q.ingredients.has(k), () => toggleIn('ingredients', k)));
  const ingSection = section('Ingredient', ings, needle ? 'No ingredient matches' : 'No ingredients yet');
  if (!fs.folded.Ingredient) {
    ingSection.insertBefore(h('input.search.find-ing', {
      type: 'search', placeholder: 'Find an ingredient', value: fs.find, 'aria-label': 'Find an ingredient', 'data-keep': 'finder-ing',
      oninput: (e) => { fs.find = e.target.value; changed(); },
    }), ingSection.children[1] || null);
  }

  // Todd (2026-12-02): "sounds good filter by people in family or group". Several people mean any of them.
  const people = sg ? sg.people() : [];
  const picked = q.people || new Set();
  const peopleChips = [
    ...people.map((p) => chip(p.name, picked.has(p.uid), () => toggleIn('people', p.uid))),
    ...[...picked].filter((u) => !people.some((p) => p.uid === u)).map((u) => chip(u === '*' ? 'Anyone' : 'Someone', true, () => toggleIn('people', u))),
  ];

  const tagNames = [...box.tags, ...[...q.tags].filter((t) => !box.tags.some((b) => b.toLowerCase() === t.toLowerCase()))];
  const tags = [
    ...tagNames.map((t) => chip(t, q.tags.has(t), () => toggleIn('tags', t))),
    chip('Under 30', q.under30, () => set({ under30: !q.under30 })),
  ];

  return filterPanel({
    // Todd (2026-12-01): Clear all also empties the search box (Favorites, the heart, stays). The panel stays open, so
    // something else can be picked straight away (bug hunt 2026-12-03, #16, as on the phone).
    showClear: !!(filterCount(q) || q.text),
    onClear: () => { fs.q = { ...clearFilters(q), text: '' }; changed(); },
    sections: [
    section('Course', courses),
    sg ? section('Sounds good', peopleChips, sg.loading() ? 'Checking…' : 'Nobody has said Sounds good on these yet. Thumbs up in Rate adds yours.') : null,
    section('Ease', ease),
    section('Time', time),
    section('Protein', proteins, 'No recipes in your box yet'),
    section('Lifestyle', diets),
    ingSection,
    section('Tags', tags)],
  });
}
