// My collection (Todd, 2026-12-01, build plan https://claude.ai/artifact/Lhk1wV55CCe1HLmY2ry8p1): the same dashboard
// and time machine as the app's, from the app's own core (library/collectionStats.ts), so both show the same numbers.
// Free: counted in the browser from the recipes already loaded. The cook log (users/{uid}/cooks) is read once, only
// when a cooked view of the time machine is opened.
import { collection as fsCollection, getDocs } from 'firebase/firestore';
import { CollectionStatsOf, TimeMachine } from '@coquina/core-src/library/collectionStats';
import { Collections } from '@coquina/core-src/library/collections';
import { CompareLab } from '@coquina/core-src/library/compareLab';
import { recipeFromJson } from '@coquina/core-src/model/models';
import { h, add, clear, dialog, confirmDialog, toast } from '../dom.js';
import { state, recipeList, uid } from '../store.js';
import { db, localModeUid, pushFields } from '../firebase.js';
import { inChunks } from '../multiselect.js';
import { boxMemberCounts, familyBoxCount } from './family_box.js';

const ui = { view: 'dashboard', kind: 'added', year: null, path: '', smart: null, dish: null, picked: null };
let cooks = null; // [{recipeId, cookedAt}] once read; per signed-in person
let cooksOf = null;
let loadingCooks = false;

const n = (x) => x.toLocaleString('en-US');
// "1 recipe", "953 recipes" (bug hunt p4: "(1 recipes)"); the app's core countNoun, here until coquina-core.ref has it.
const countNoun = (x, one, many = `${one}s`) => `${n(x)} ${x === 1 ? one : many}`;
/** The app's core CollectionScope (bug hunt p4): the numbers are My box's, and the family box's count is named beside. */
const scopeLine = (mine, shared) => (shared.length === 0 ? null
  : [`My box: ${countNoun(mine, 'recipe')}`, ...shared.map((b) => `${b.name}: ${countNoun(b.count, 'recipe')}`)].join(' · '));
const SCOPE_NOTE = 'Everything here is from My box.';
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
    // The family box's count beside My box's (null until its titles have loaded, then the page draws again).
    const familyCounts = state.familyId ? boxMemberCounts(null) : null;
    const scope = state.loaded.recipes && familyCounts ? scopeLine(list.length, [{ name: 'Family box', count: familyBoxCount(null) }]) : null;
    clear(body,
      h('div.chips',
        h('button.chip', { class: ui.view === 'dashboard' ? 'on' : null, onclick: () => { ui.view = 'dashboard'; draw(); } }, 'Dashboard'),
        h('button.chip', { class: ui.view === 'time' ? 'on' : null, onclick: () => { ui.view = 'time'; draw(); } }, 'Time machine'),
        h('button.chip', { class: ui.view === 'folders' ? 'on' : null, onclick: () => { ui.view = 'folders'; draw(); } }, 'Collections'),
        h('button.chip', { class: ui.view === 'compare' ? 'on' : null, onclick: () => { ui.view = 'compare'; draw(); } }, 'Compare')),
      scope ? h('div.collection-scope', h('strong', scope), h('p.muted.small', SCOPE_NOTE)) : null,
      !state.loaded.recipes ? h('div.empty', 'Loading your recipes…')
        : list.length === 0 ? h('div.empty', 'Nothing to count yet. Recipes you add show up here.')
          : ui.view === 'dashboard' ? dashboard(list, log) : ui.view === 'folders' ? folders(list, draw)
            : ui.view === 'compare' ? compare(list, draw) : timeMachine(list, log, draw));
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
    s.topIngredient ? `Your most collected ingredient is ${s.topIngredient.name} (${countNoun(s.topIngredient.count, 'recipe')}).` : null,
  ].filter(Boolean);
  return h('div.stack',
    h('div.stat-grid', cards.map(([v, l]) => h('div.stat', h('strong', v), h('span.muted', l)))),
    h('h2', 'Cuisines'),
    h('div.bars', CollectionStatsOf.bars(s).map((b) =>
      h('div.bar-row', { 'aria-label': `${b.name}: ${countNoun(b.count, 'recipe')}, ${pct(b.share)}` },
        h('div.bar-label', h('span', b.name), h('span.muted', `${n(b.count)} · ${pct(b.share)}`)),
        h('div.bar-track', h('div.bar-fill', { class: b.name === 'Not sorted yet' ? 'unsorted' : null, style: { width: `${Math.max(1, Math.round(b.share * 100))}%` } }))))),
    s.noCuisine > 0 ? h('p.muted.small', 'Cuisines come from your tags. Organize in the app (an advanced feature) can fill in the rest.') : null,
    h('h2', 'Insights'),
    h('ul', insights.map((line) => h('li', line))));
}

function timeMachine(all, cookLog, draw) {
  const needsCooks = ui.kind !== 'added';
  if (needsCooks) loadCooks(draw);
  // A date before 2000 is no real date in Coquina (the starters' placeholder, epoch millis 1, read "Added Dec 1969";
  // bug hunt 2026-12-02): unknown, so out of the years and the rows. The app's core does the same from #208 on.
  const known = (ms) => Number.isFinite(ms) && ms >= Date.UTC(2000, 0, 1);
  const list = all.map((r) => (known(r.createdAt) ? r : { ...r, createdAt: 0 }));
  const log = cookLog.filter((c) => known(c.cookedAt));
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

// Nested collections (2026-12-01), as the app's CollectionsPane: a collection is a tag written as a path
// ("Italian/Pasta"), so it syncs, searches and shows in the app like any tag. Browse into one; make one (then pick the
// recipes that go in it), add recipes to one, rename or move one (everything inside moves with it; slashes move it) or
// take one away (the recipes stay). Each change is a new tags list on the recipes it touches. Smart collections by
// source and website on top. ("File recipes for me" is an advanced feature, in the app.)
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
  const here = node.path;
  const crumbs = here === '' ? [] : here.split('/');
  const inHere = here === '' ? [] : Collections.recipesIn(list, here);
  const smart = here === '' ? Collections.smart(list) : null;
  const go = (p) => () => { ui.path = p; draw(); };
  const newOne = async () => {
    const name = await nameDialog(here === '' ? 'New collection' : `New collection inside ${node.name}`, 'Then pick the recipes that go in it.', '');
    const p = name === null ? null : Collections.normalize(here === '' ? name : `${here}/${name}`);
    if (p !== null) addHere(list, p, draw);
  };
  const rename = async () => {
    const to = await nameDialog('Rename or move', 'Use slashes to move it: Italian/Pasta moves it inside Italian.', here);
    if (to === null) return;
    const changes = Collections.renamed(list, here, to);
    const target = Collections.normalize(to);
    if (await saveTags(changes) && target !== null) { ui.path = target; draw(); }
  };
  const takeAway = async () => {
    const one = inHere.length === 1;
    if (!(await confirmDialog(`Take away "${node.name}"?`, `The ${inHere.length} ${one ? 'recipe stays' : 'recipes stay'} in your box; only the collection${node.children.length > 0 ? ' and the ones inside it' : ''} goes.`, 'Take it away', true))) return;
    if (await saveTags(inHere.map((r) => ({ id: r.id, tags: Collections.withoutPath(r.tags, here) })))) { ui.path = crumbs.slice(0, -1).join('/'); draw(); }
  };
  return h('div.stack',
    h('div.chips',
      h('button.chip', { class: here === '' ? 'on' : null, onclick: go('') }, 'All collections'),
      crumbs.map((c, i) => h('button.chip', { class: i === crumbs.length - 1 ? 'on' : null, onclick: go(crumbs.slice(0, i + 1).join('/')) }, c))),
    node.children.length
      ? h('ul.tm-list', node.children.map((c) => h('li', h('a', { href: '#/collection', onclick: (e) => { e.preventDefault(); go(c.path)(); } }, `📁 ${c.name}`), ' ', h('span.muted.small', n(c.count)))))
      : here === '' ? h('p.muted', 'No collections yet. Make one here, or give a recipe a tag with slashes, like Italian/Pasta/Ravioli: each part becomes a collection inside the one before.') : null,
    h('div.row.wrap.collection-actions',
      h('button.btn.ghost.small', { type: 'button', onclick: newOne }, here === '' ? 'New collection' : 'New collection inside'),
      here !== '' ? h('button.btn.ghost.small', { type: 'button', onclick: () => addHere(list, here, draw) }, 'Add recipes here') : null,
      here !== '' ? h('button.btn.ghost.small', { type: 'button', onclick: rename }, 'Rename or move') : null,
      here !== '' ? h('button.link.danger-text', { type: 'button', onclick: takeAway }, 'Take this collection away') : null),
    here !== '' ? h('h2', `${Collections.label(here)} · ${n(inHere.length)}`) : null,
    here !== '' ? h('ul.tm-list', inHere.map(recipeLink)) : null,
    smart && (smart.sources.length || smart.websites.length) ? h('h2', 'Smart collections') : null,
    smart && (smart.sources.length || smart.websites.length) ? h('p.muted.small', 'Filled in for you from where each recipe came from.') : null,
    smart ? h('ul.tm-list', [...smart.sources.slice(0, 15).map((g) => [g, 'Source']), ...smart.websites.slice(0, 15).map((g) => [g, 'Website'])].map(([g, kind]) =>
      h('li', h('a', { href: '#/collection', onclick: (e) => { e.preventDefault(); ui.smart = g; draw(); } }, g.name), ' ', h('span.muted.small', `${kind} · ${n(g.recipes.length)}`)))) : null);
}

/** A collection's name (the app's NameDialog); null when closed. */
function nameDialog(title, hint, initial) {
  return dialog(title, (close) => {
    const i = h('input', { value: initial, 'aria-label': 'Name', maxlength: 200 });
    setTimeout(() => i.focus());
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); if (Collections.normalize(i.value) !== null) close(i.value); } },
      i, h('p.muted.small', hint),
      h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'OK')));
  });
}

/** Add recipes to collection [path] (the app's RecipePicker): your recipes not in it yet, searchable, then Add. */
async function addHere(list, path, draw) {
  const target = Collections.normalize(path) ?? path;
  const outside = list.filter((r) => !r.tags.some((x) => Collections.parts(x) !== null && Collections.isIn(x, target)))
    .sort((a, b) => a.title.localeCompare(b.title));
  const picked = new Set();
  const ids = await dialog(`Add to ${Collections.label(target)}`, (close) => {
    const q = h('input.search', { type: 'search', placeholder: 'Search your recipes', 'aria-label': 'Search your recipes' });
    const rows = h('div.pick-list.share-list');
    const go = h('button.btn', { type: 'submit' }, 'Add');
    const sync = () => { go.textContent = picked.size ? `Add ${picked.size}` : 'Add'; };
    const fill = () => {
      const w = q.value.trim().toLowerCase();
      rows.replaceChildren(...outside.filter((r) => !w || r.title.toLowerCase().includes(w)).map((r) =>
        h('label.check.share-row', h('input', { type: 'checkbox', checked: picked.has(r.id), onchange: (e) => {
          if (e.currentTarget.checked) picked.add(r.id); else picked.delete(r.id);
          sync();
        } }), h('span', r.title))));
      if (!rows.children.length) rows.append(h('p.muted', outside.length ? 'No recipes match.' : 'Every recipe is in it already.'));
    };
    q.addEventListener('input', fill);
    fill();
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); close([...picked]); } }, q, rows,
      h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), go));
  }, { wide: true });
  if (ids === null) return;
  const byId = new Map(list.map((r) => [r.id, r]));
  const ok = await saveTags(ids.map((id) => ({ id, tags: Collections.withPath(byId.get(id)?.tags ?? [], target) })));
  if (ok && ids.length > 0) { ui.path = target; draw(); }
}

/** New tags for some recipes ({id, tags}); true when every one saved. */
async function saveTags(changes) {
  if (!changes.length) return true;
  const failed = await inChunks(changes, (c) => pushFields(uid(), 'recipes', c.id, { tags: c.tags }));
  if (failed.length) toast(`Couldn't save ${failed.length} of them. Check your connection and try again.`);
  return failed.length === 0;
}

// Comparison lab (2026-12-01), the fourth view, as the app's ComparePane: versions of the same dish found by their
// titles (core library/compareLab.ts), up to five side by side: what every version uses, the lines only some have (in
// bold), oven temperatures, times and steps. Free. ("What makes each one different?" is an advanced feature, in the app.)
function compare(list, draw) {
  const groups = CompareLab.groups(list);
  const open = ui.dish ? groups.find((g) => g.name === ui.dish) : null;
  if (!open) {
    ui.dish = null;
    if (!groups.length) {
      return h('div.empty', h('strong', 'No versions to compare yet'), h('br'),
        'When two or more recipes are the same dish (like three chocolate chip cookies), they show up here.');
    }
    return h('div.stack',
      h('p.muted', 'Recipes that look like versions of the same dish. Pick one to see them side by side.'),
      h('ul.tm-list', groups.slice(0, 200).map((g) => h('li', h('a', { href: '#/collection',
        onclick: (e) => { e.preventDefault(); ui.dish = g.name; ui.picked = g.recipes.slice(0, 5).map((r) => r.id); draw(); } }, g.name),
      ' ', h('span.muted.small', `${g.recipes.length} versions`)))));
  }
  const picked = (ui.picked || []).filter((id) => open.recipes.some((r) => r.id === id));
  const versions = picked.map((id) => open.recipes.find((r) => r.id === id));
  const { shared, columns } = CompareLab.columns(versions);
  return h('div.stack',
    h('div.chips', h('button.chip', { onclick: () => { ui.dish = null; draw(); } }, '← All dishes')),
    h('h2', open.name),
    open.recipes.length > 5 ? h('div.chips.small', h('span.muted.small', `Pick up to five (${open.recipes.length} versions):`),
      open.recipes.map((r) => {
        const on = picked.includes(r.id);
        return h('button.chip', { type: 'button', class: on ? 'on' : null, 'aria-pressed': on ? 'true' : 'false', onclick: () => {
          ui.picked = on ? picked.filter((x) => x !== r.id) : picked.length >= 5 ? picked : [...picked, r.id];
          draw();
        } }, r.title);
      })) : null,
    h('p.muted', `${shared.length ? `All of them use: ${shared.join(', ')}.` : 'They share no ingredients.'} Lines in bold are in only some versions.`),
    h('div.compare-cols', columns.map((c, i) => h('section.compare-col',
      h('span.muted.small.compare-n', `VERSION ${i + 1}`),
      h('a.compare-title', { href: `#/recipe/${encodeURIComponent(c.recipe.id)}` }, c.recipe.title),
      h('p.muted.small', [c.minutes !== null ? `${c.minutes} min` : null, c.temperatures.length ? c.temperatures.join(', ') : null, `${c.steps} steps`].filter(Boolean).join(' · ')),
      h('ul.compare-lines', c.ingredients.map((x) => h('li', { class: x.sharedByAll ? null : 'only-some' }, x.line)))))));
}
