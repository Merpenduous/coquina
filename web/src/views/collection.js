// My collection (Todd, 2026-12-01, build plan https://claude.ai/artifact/Lhk1wV55CCe1HLmY2ry8p1): the same dashboard
// and time machine as the app's, from the app's own core (library/collectionStats.ts), so both show the same numbers.
// Free: counted in the browser from the recipes already loaded. The cook log (users/{uid}/cooks) is read once, only
// when a cooked view of the time machine is opened.
import { collection as fsCollection, getDocs } from 'firebase/firestore';
import { CollectionStatsOf, TimeMachine } from '@coquina/core-src/library/collectionStats';
import { Collections } from '@coquina/core-src/library/collections';
import { recipeFromJson } from '@coquina/core-src/model/models';
import { h, add, clear } from '../dom.js';
import { state, recipeList } from '../store.js';
import { db, localModeUid } from '../firebase.js';

const ui = { view: 'dashboard', kind: 'added', year: null, path: '', smart: null };
let cooks = null; // [{recipeId, cookedAt}] once read; per signed-in person
let cooksOf = null;
let loadingCooks = false;

const n = (x) => x.toLocaleString('en-US');
const pct = (share) => `${Math.round(share * 100)}%`;

function recipes() {
  const out = [];
  for (const doc of recipeList()) {
    // Synced docs carry _ts / _m / isDeleted beside the app's fields (as export_zip.js decode()).
    const { _ts, _m, isDeleted, ...rest } = doc; // eslint-disable-line no-unused-vars
    try {
      out.push(recipeFromJson({ ...rest, id: doc.id }));
    } catch {
      // a document an older or newer app wrote that the core can't read: left out of the counts
    }
  }
  return out;
}

async function loadCooks(redraw) {
  const uid = state.user?.uid ?? null;
  if (uid === null || loadingCooks || (cooks !== null && cooksOf === uid)) return;
  if (localModeUid() === uid) { cooks = []; cooksOf = uid; return; } // saved in this browser: no cook log here
  loadingCooks = true;
  try {
    const snap = await getDocs(fsCollection(db, 'users', uid, 'cooks'));
    cooks = snap.docs
      .map((d) => ({ recipeId: String(d.get('recipeId') ?? ''), cookedAt: Number(d.get('cookedAt') ?? 0) }))
      .filter((c) => c.recipeId !== '' && c.cookedAt > 0);
  } catch {
    cooks = [];
  }
  cooksOf = uid;
  loadingCooks = false;
  redraw();
}

export function renderCollection(main) {
  const body = h('div.collection');
  const draw = () => {
    const list = recipes();
    const log = cooksOf === (state.user?.uid ?? null) && cooks !== null ? cooks : [];
    clear(body,
      h('div.chips',
        h('button.chip', { class: ui.view === 'dashboard' ? 'on' : null, onclick: () => { ui.view = 'dashboard'; draw(); } }, 'Dashboard'),
        h('button.chip', { class: ui.view === 'time' ? 'on' : null, onclick: () => { ui.view = 'time'; draw(); } }, 'Time machine'),
        h('button.chip', { class: ui.view === 'folders' ? 'on' : null, onclick: () => { ui.view = 'folders'; draw(); } }, 'Collections')),
      !state.loaded.recipes ? h('div.empty', 'Loading your recipes…')
        : list.length === 0 ? h('div.empty', 'Nothing to count yet. Recipes you add show up here.')
          : ui.view === 'dashboard' ? dashboard(list, log) : ui.view === 'folders' ? folders(list, draw) : timeMachine(list, log, draw));
  };
  add(main, h('h1', 'My collection'), body);
  draw();
}

function dashboard(list, log) {
  const last = new Map();
  for (const c of log) last.set(c.recipeId, Math.max(last.get(c.recipeId) ?? 0, c.cookedAt));
  const s = CollectionStatsOf.of(list, last, Date.now());
  const cards = [[n(s.total), 'Total recipes'], [n(s.cooked), 'Cooked'], [n(s.favorites), 'Favorites'], [n(s.tags), 'Tags']];
  const insights = [
    s.notCooked === 0 ? 'You have cooked every recipe in your box.' : `${n(s.notCooked)} ${s.notCooked === 1 ? "recipe hasn't" : "recipes haven't"} been cooked yet.`,
    s.addedThisYear > 0 ? `${n(s.addedThisYear)} added this year.` : null,
    s.sameTitleGroups > 0 ? `${n(s.sameTitleGroups)} ${s.sameTitleGroups === 1 ? 'title appears' : 'titles appear'} more than once.` : null,
    s.noSource > 0 ? `${n(s.noSource)} ${s.noSource === 1 ? 'recipe has' : 'recipes have'} no source.` : null,
    s.topIngredient ? `Your most collected ingredient is ${s.topIngredient.name} (${n(s.topIngredient.count)} recipes).` : null,
  ].filter(Boolean);
  return h('div.stack',
    h('div.stat-grid', cards.map(([v, l]) => h('div.stat', h('strong', v), h('span.muted', l)))),
    h('h2', 'Cuisines'),
    h('div.bars', CollectionStatsOf.bars(s).map((b) =>
      h('div.bar-row', { 'aria-label': `${b.name}: ${n(b.count)} recipes, ${pct(b.share)}` },
        h('div.bar-label', h('span', b.name), h('span.muted', `${n(b.count)} · ${pct(b.share)}`)),
        h('div.bar-track', h('div.bar-fill', { class: b.name === 'Not sorted yet' ? 'unsorted' : null, style: { width: `${Math.max(1, Math.round(b.share * 100))}%` } }))))),
    s.noCuisine > 0 ? h('p.muted.small', 'Cuisines come from your tags. Organize in the app (an advanced feature) can fill in the rest.') : null,
    h('h2', 'Insights'),
    h('ul', insights.map((line) => h('li', line))));
}

function timeMachine(list, log, draw) {
  const needsCooks = ui.kind !== 'added';
  if (needsCooks) loadCooks(draw);
  const years = TimeMachine.years(list, log);
  const year = ui.year !== null && years.includes(ui.year) ? ui.year : (years[0] ?? new Date().getFullYear());
  const view = ui.kind === 'notMade' ? { kind: 'notMade', years: 5 } : { kind: ui.kind, year };
  const rows = TimeMachine.rows(view, list, log, Date.now());
  const kinds = [['added', 'Saved'], ['cooked', 'Cooked'], ['mostCooked', 'Most cooked'], ['notMade', 'Not made in 5 years']];
  const waiting = needsCooks && (cooks === null || cooksOf !== (state.user?.uid ?? null));
  return h('div.stack',
    h('div.chips', kinds.map(([k, label]) => h('button.chip', { class: ui.kind === k ? 'on' : null, onclick: () => { ui.kind = k; draw(); } }, label))),
    ui.kind !== 'notMade' ? h('div.chips', years.map((y) => h('button.chip', { class: y === year ? 'on' : null, onclick: () => { ui.year = y; draw(); } }, String(y)))) : null,
    h('h2', `${TimeMachine.label(view)} · ${n(rows.length)}`),
    waiting ? h('div.empty', 'Reading your cooks…')
      : rows.length === 0 ? h('div.empty', ui.kind === 'added' ? 'No recipes were saved that year.' : ui.kind === 'notMade' ? 'Everything you have cooked was made in the last five years.' : 'Cooks you log with "I made this" in the app show up here.')
        : h('ul.tm-list', rows.map((r) => h('li', h('a', { href: `#/recipe/${encodeURIComponent(r.recipe.id)}` }, r.recipe.title), ' ', h('span.muted.small', r.note)))));
}

// Nested collections (2026-12-01), as the app's: a collection is a tag written as a path ("Italian/Pasta"). Browsing
// here; making, renaming and filling them is in the app (My collection > Collections) or by typing such a tag.
function folders(list, draw) {
  const recipeLink = (r) => h('li', h('a', { href: `#/recipe/${encodeURIComponent(r.id)}` }, r.title));
  if (ui.smart) {
    const g = ui.smart;
    return h('div.stack',
      h('div.chips', h('button.chip', { onclick: () => { ui.smart = null; draw(); } }, '← Collections')),
      h('h2', `${g.name} · ${n(g.recipes.length)}`),
      h('ul.tm-list', g.recipes.map(recipeLink)));
  }
  const tree = Collections.tree(list);
  const node = Collections.find(tree, ui.path) ?? tree;
  const crumbs = node.path === '' ? [] : node.path.split('/');
  const inHere = node.path === '' ? [] : Collections.recipesIn(list, node.path);
  const smart = node.path === '' ? Collections.smart(list) : null;
  const go = (p) => () => { ui.path = p; draw(); };
  return h('div.stack',
    h('div.chips',
      h('button.chip', { class: node.path === '' ? 'on' : null, onclick: go('') }, 'All collections'),
      crumbs.map((c, i) => h('button.chip', { class: i === crumbs.length - 1 ? 'on' : null, onclick: go(crumbs.slice(0, i + 1).join('/')) }, c))),
    node.children.length
      ? h('ul.tm-list', node.children.map((c) => h('li', h('a', { href: '#/collection', onclick: (e) => { e.preventDefault(); go(c.path)(); } }, `📁 ${c.name}`), ' ', h('span.muted.small', n(c.count)))))
      : node.path === '' ? h('p.muted', 'No collections yet. Give a recipe a tag with slashes, like Italian/Pasta/Ravioli, or make one in the app (My collection > Collections).') : null,
    node.path !== '' ? h('h2', `${Collections.label(node.path)} · ${n(inHere.length)}`) : null,
    node.path !== '' ? h('ul.tm-list', inHere.map(recipeLink)) : null,
    smart && (smart.sources.length || smart.websites.length) ? h('h2', 'Smart collections') : null,
    smart ? h('ul.tm-list', [...smart.sources.slice(0, 15).map((g) => [g, 'Source']), ...smart.websites.slice(0, 15).map((g) => [g, 'Website'])].map(([g, kind]) =>
      h('li', h('a', { href: '#/collection', onclick: (e) => { e.preventDefault(); ui.smart = g; draw(); } }, g.name), ' ', h('span.muted.small', `${kind} · ${n(g.recipes.length)}`)))) : null);
}
