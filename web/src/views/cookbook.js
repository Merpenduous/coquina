// Cookbook: the recipes planned between two dates (or one recipe), with a designed cover, an optional dedication
// page, a contents page and one recipe to a page. "Save as PDF" makes a real PDF file in the browser
// (cookbook_pdf.js, loaded on demand): selectable text, the site's fonts, and a contents page that links to each recipe.
//
// The cover design is kept in this browser only (localStorage, per account): it is a print layout, not recipe data,
// so nothing new goes to Firestore and the app is unaffected.
//
// Groups make cookbooks too (Todd, 2026-12-01): #/cookbook?box=family | friends:<fid> | group:<gid> is a book of a
// shared box (the family's, a Friend Group's or a Cooking Class's): every recipe in it, or one tag's. Any member can
// make one; it is a PDF they keep or send, nothing is stored, and it costs nothing (no AI).
import { h, add, letterTile, toast } from '../dom.js';
import { state, uid, friendGroupList, hiddenFeatures } from '../store.js';
import { photoUrlOf, auth } from '../firebase.js';
import {
  SLOTS, cookbookRecipes, isoOfEpochDay, epochDayOfIso, todayEpochDay, weekdayOf, dateOfEpochDay, epochDayOf,
  boxCookbook, boxTags, groupCookbookTitle,
} from '../model.js';
import { familyPhotoUrl } from '../family_photos.js';
import { familyBoxRecipes } from './family_box.js';
import { groupRecipesNow } from './groups.js';
import { recipeBody, metaLine, ingredientLine } from './recipe.js';
import { dayLabel, entryRecipe } from './plan.js';

/** The person's recipes plus, for family plan entries of recipes not in their box, the snapshot the entry carries. */
function recipesWithSnapshots() {
  const m = new Map(state.recipes);
  for (const e of state.plan.values()) {
    if (e.recipeId && !m.has(e.recipeId)) { const r = entryRecipe(e); if (r) m.set(e.recipeId, r); }
  }
  return m;
}

const SLOT_LABEL = Object.fromEntries(SLOTS.map((s) => [s.wire, s.label]));

/** Where a cookbook's recipes can come from: the meal plan (by dates), then each shared box the person is in, unless
 *  Experience hides Groups. */
export function cookbookSources() {
  const out = [{ key: 'plan', label: 'My meal plan', kind: 'plan', name: '' }];
  if (hiddenFeatures().has('groups')) return out;
  if (state.familyId && state.family) {
    const name = state.family.name || '';
    out.push({ key: 'family', label: `${name || 'Family'} (family recipes)`, kind: 'family', id: state.familyId, name });
  }
  for (const g of friendGroupList()) out.push({ key: `friends:${g.id}`, label: g.name || 'Friend group', kind: 'friends', id: g.id, name: g.name || '' });
  const groups = [...(state.groups?.values() || [])].sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  for (const g of groups) out.push({ key: `group:${g.id}`, label: g.name || 'Group', kind: 'group', id: g.id, name: g.name || '' });
  return out;
}

/** A shared box's recipes as read for the book (the family's and a Friend Group's through the server, a few pages a
 *  box; kept a few minutes so going back and forth doesn't read it again). */
const boxRead = { key: null, at: 0, recipes: null, count: 0, error: null };
const BOX_FRESH_MS = 5 * 60 * 1000;

/** The recipes of [src] (null while they load). */
function boxRecipes(src) {
  if (src.kind === 'group') {
    const g = groupRecipesNow(src.id);
    return g.loaded ? g.recipes : null;
  }
  if (boxRead.key === src.key && (boxRead.recipes === null || Date.now() - boxRead.at < BOX_FRESH_MS)) return boxRead.recipes;
  Object.assign(boxRead, { key: src.key, at: Date.now(), recipes: null, count: 0, error: null });
  const key = src.key;
  familyBoxRecipes(src.kind === 'friends' ? src.id : null, (n) => {
    if (boxRead.key === key) { boxRead.count = n; ui.refresh?.(); }
  }).then((rs) => {
    if (boxRead.key === key) Object.assign(boxRead, { recipes: rs, at: Date.now() });
  }, (e) => {
    console.error(e);
    if (boxRead.key === key) Object.assign(boxRead, { recipes: [], at: 0, error: "Couldn't read the recipes. Check your connection and try again." });
  }).finally(() => ui.refresh?.());
  return null;
}

/** A recipe's photo to show: a family or Friend Group recipe's through the server, anyone else's as recipe.js does. */
const photoOf = (r) => (r._familyId ? familyPhotoUrl(r._familyId, r.id) : photoUrlOf(r));

/** The preview shows this many recipe pages; the PDF has them all. */
const PREVIEW_PAGES = 24;
/** Past this many recipes, the summary says a smaller book (one tag) saves faster. */
const BIG_BOOK = 150;

export const THEMES = {
  coral: { label: 'Coral', bg: '#F0493E', ink: '#FFFFFF', accent: '#FFE3DF' },
  cream: { label: 'Farmhouse', bg: '#F7F0E3', ink: '#3B2A1A', accent: '#B5552B' },
  midnight: { label: 'Midnight', bg: '#1F2A44', ink: '#F5EBD8', accent: '#E8B04B' },
  sage: { label: 'Sage', bg: '#DDE6D5', ink: '#24412E', accent: '#5E7F4A' },
  butter: { label: 'Butter', bg: '#FFF3C4', ink: '#4A3A12', accent: '#E07A2F' },
  berry: { label: 'Berry', bg: '#6B2142', ink: '#FCE9F0', accent: '#F4A7C0' },
  paper: { label: 'Plain white', bg: '#FFFFFF', ink: '#1E1E1E', accent: '#D7382D' },
};
const LAYOUTS = [['centered', 'Centered'], ['framed', 'Framed'], ['band', 'Side band']];
const PATTERNS = [['none', 'None'], ['dots', 'Dots'], ['stripes', 'Stripes'], ['gingham', 'Gingham'], ['scallop', 'Scallops']];
const FONTS = [['bold', 'Bold (Anton)'], ['elegant', 'Elegant (serif)'], ['friendly', 'Friendly (rounded)']];
const ORNAMENTS = [['none', 'None'], ['spoon', 'Spoon & fork'], ['leaf', 'Sprig'], ['heart', 'Heart'], ['star', 'Star']];

export const DEFAULT_DESIGN = {
  title: '', // '' = defaultTitle(), which follows the person's family
  titles: {}, // a group cookbook's own title, by source key ('' or missing = the group's default)
  subtitle: '', byline: '', dedication: '', showRange: true,
  theme: 'coral', layout: 'centered', pattern: 'none', font: 'bold', ornament: 'spoon',
  inside: { contents: true, photos: true, notes: true, sources: true, days: true, pageSize: 'letter' },
};

const key = () => `coquina.cookbook.${uid() || 'anon'}`;

/** "The Clarks" -> "Clark", "The Joneses" -> "Jones", "Smith Family" -> "Smith"; a name without "The" is kept as is. */
export function familySurname(name) {
  let n = String(name || '').trim().replace(/\s+/g, ' ').replace(/\s+family$/i, '').trim();
  const plural = /^the\s/i.test(n);
  n = n.replace(/^the\s+/i, '').trim();
  if (plural) {
    if (/(s|x|z|ch|sh)es$/i.test(n)) n = n.slice(0, -2);
    else if (/s'$/i.test(n)) n = n.slice(0, -2);
    else if (/[^s]s$/i.test(n)) n = n.slice(0, -1);
  }
  return n;
}

/** The cover title when none is typed: "Clark Family Cookbook" for someone in a family, "Our cookbook" otherwise. */
export function defaultTitle(familyName = state.familyId
  ? (state.family?.name || state.familyNames.get(state.familyId) || '') : null) {
  if (familyName == null) return 'Our cookbook';
  const surname = familySurname(familyName);
  return (surname ? `${surname} Family Cookbook` : 'Our Family Cookbook').slice(0, 60);
}

/** Shrinks the title so its longest word fits across the cover, and so a long title takes fewer lines. */
export function titleScale(title, layout) {
  const longest = Math.max(1, ...String(title).split(/\s+/).map((w) => w.length));
  let s = Math.min(1, (layout === 'centered' ? 12 : 10.5) / longest);
  if (title.length > 44) s = Math.min(s, 0.62);
  else if (title.length > 26) s = Math.min(s, 0.78);
  return Math.max(0.4, Math.round(s * 100) / 100);
}

export function loadDesign() {
  try {
    const saved = JSON.parse(localStorage.getItem(key()) || 'null');
    if (saved && typeof saved === 'object') {
      const d = { ...DEFAULT_DESIGN, ...saved, inside: { ...DEFAULT_DESIGN.inside, ...(saved.inside || {}) } };
      if (!d.titles || typeof d.titles !== 'object') d.titles = {};
      delete d.photo; // the cover photo was dropped (2026-11-30); the next save frees the space an upload took
      if (!LAYOUTS.some(([v]) => v === d.layout)) d.layout = 'centered'; // the two photo layouts went with it
      if (typeof d.title !== 'string' || d.title === 'Our cookbook') d.title = ''; // the old default follows the family now
      return d;
    }
  } catch { /* a broken save starts over */ }
  return structuredClone(DEFAULT_DESIGN);
}

function saveDesign(d) {
  try {
    localStorage.setItem(key(), JSON.stringify(d));
  } catch {
    toast('This browser could not keep the cover design.');
  }
}

function weekStartOf(day) { return day - ((weekdayOf(day) + 6) % 7); } // Monday

function rangePresets() {
  const t = todayEpochDay();
  const w = weekStartOf(t);
  const { y, m } = dateOfEpochDay(t);
  const monthStart = epochDayOf(y, m, 1);
  const monthEnd = epochDayOf(m === 12 ? y + 1 : y, m === 12 ? 1 : m + 1, 1) - 1;
  const nm = m === 12 ? [y + 1, 1] : [y, m + 1];
  const nmStart = epochDayOf(nm[0], nm[1], 1);
  const nmEnd = epochDayOf(nm[1] === 12 ? nm[0] + 1 : nm[0], nm[1] === 12 ? 1 : nm[1] + 1, 1) - 1;
  return [
    ['This week', w, w + 6], ['Next week', w + 7, w + 13], ['Next 2 weeks', t, t + 13],
    ['This month', monthStart, monthEnd], ['Next month', nmStart, nmEnd], ['Last 30 days', t - 30, t],
  ];
}

const ui = { from: null, to: null, design: null, designFor: null, refresh: null, tag: '', tagFor: null };

/** A Firestore change while the designer is open: the page is not rebuilt (that would drop typing), only redrawn. */
export function refreshCookbook() { ui.refresh?.(); }

const ORNAMENT_SVG = {
  spoon: '<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M22 6c-5 0-8 7-8 13 0 5 3 8 6 9v30a2 2 0 0 0 4 0V28c3-1 6-4 6-9 0-6-3-13-8-13zM40 6v14c0 3 2 5 4 6v32a2 2 0 0 0 4 0V26c2-1 4-3 4-6V6h-3v13h-2V6h-2v13h-2V6z" fill="currentColor"/></svg>',
  leaf: '<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M32 58V22M32 30c-10-2-16-10-16-20 10 0 16 8 16 20zm0 10c10-2 16-10 16-20-10 0-16 8-16 20z" stroke="currentColor" stroke-width="3" fill="none" stroke-linecap="round"/></svg>',
  heart: '<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M32 54S8 40 8 24a12 12 0 0 1 24-4 12 12 0 0 1 24 4c0 16-24 30-24 30z" fill="currentColor"/></svg>',
  star: '<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M32 6l7 17 18 1-14 12 5 18-16-10-16 10 5-18L7 24l18-1z" fill="currentColor"/></svg>',
};

function ornament(name) {
  if (!ORNAMENT_SVG[name]) return null;
  const s = h('span.cv-ornament');
  s.innerHTML = ORNAMENT_SVG[name]; // fixed markup from this file, never user text
  return s;
}

/** The cover title when none is typed, for [src] (a source from cookbookSources; none = the meal plan). */
export function sourceDefaultTitle(src) {
  if (!src || src.kind === 'plan') return defaultTitle();
  return src.kind === 'family' ? defaultTitle(src.name) : groupCookbookTitle(src.name);
}

/** The cover title: what the person typed for this book, else its default. */
export function titleOf(d, src) {
  const typed = !src || src.kind === 'plan' ? d.title : d.titles?.[src.key];
  return String(typed || '').trim() || sourceDefaultTitle(src);
}

/** The cover itself (used for the preview and the printed page). */
export function coverPage(d, rangeText, book, src = null) {
  const t = THEMES[d.theme] || THEMES.coral;
  const cover = h('section.page.cv', {
    class: `cv-${d.layout} cv-pat-${d.pattern} cv-font-${d.font}`,
    style: { '--cv-bg': t.bg, '--cv-ink': t.ink, '--cv-accent': t.accent },
  });
  const title = titleOf(d, src);
  const text = h('div.cv-text',
    d.ornament !== 'none' ? ornament(d.ornament) : null,
    h('h1.cv-title', { style: { '--cv-title-scale': String(titleScale(title, d.layout)) } }, title),
    d.subtitle ? h('p.cv-subtitle', d.subtitle) : null,
    d.showRange && rangeText ? h('p.cv-range', rangeText) : null,
    h('div.cv-rule'),
    d.byline ? h('p.cv-byline', d.byline) : null,
    book ? h('p.cv-count', `${book.length} recipe${book.length === 1 ? '' : 's'}`) : null);
  add(cover, text, h('div.cv-brand', 'Made with Coquina'));
  return cover;
}

export function renderCookbook(main, params) {
  if (ui.from == null) { ui.from = weekStartOf(todayEpochDay()); ui.to = ui.from + 6; }
  if (ui.designFor !== uid()) { ui.design = loadDesign(); ui.designFor = uid(); }
  const d = ui.design;
  const single = params.get('recipe');
  const singleRecipe = single ? state.recipes.get(single) : null;
  const redraw = () => { main.replaceChildren(); renderCookbook(main, params); };
  // A group's book: its source, once the person's family and groups are known.
  const boxKey = singleRecipe ? null : params.get('box');
  const sources = cookbookSources();
  const src = boxKey ? sources.find((x) => x.key === boxKey) || null : sources[0];
  if (boxKey && !src) {
    const loading = !(state.loaded.family && state.loaded.friendGroups && state.loaded.groups);
    add(main, h('p.crumb', h('a', { href: '#/cookbook' }, '← Cookbook')),
      h('div.empty', loading ? 'Loading…' : "That group isn't one of yours any more, so there's no cookbook to make from it."));
    ui.refresh = () => { if (main.isConnected) redraw(); else ui.refresh = null; };
    return;
  }
  const isBox = src.kind !== 'plan';
  if (ui.tagFor !== src.key) { ui.tag = ''; ui.tagFor = src.key; }

  const preview = h('div.cb-preview');
  const pages = h('div.book');
  const summary = h('p.muted.cb-summary');

  const tagBox = h('div.chips.small.cb-tags');
  const bookNow = () => {
    if (singleRecipe) return [{ recipe: singleRecipe, days: [] }];
    if (isBox) return boxCookbook(boxRecipes(src) || [], ui.tag);
    return cookbookRecipes([...state.plan.values()], recipesWithSnapshots(), ui.from, ui.to);
  };
  const rangeText = () => (isBox ? '' : ui.from === ui.to ? dayLabel(ui.from, true)
    : `${shortDate(ui.from)} – ${shortDate(ui.to)}`);
  const n = (k) => `${k} recipe${k === 1 ? '' : 's'}`;
  const where = src.name || (src.kind === 'family' ? 'the family box' : 'the group');
  const boxSummary = (book) => {
    const all = boxRecipes(src);
    if (all === null) return src.kind !== 'group' && boxRead.count ? `Reading the recipes in ${where}… ${boxRead.count} so far` : `Reading the recipes in ${where}…`;
    if (boxRead.error && src.kind !== 'group' && boxRead.key === src.key) return boxRead.error;
    if (!all.length) return `Nothing in ${where} yet, so there's nothing to put in a book.`;
    const s = ui.tag ? `${n(book.length)} tagged ${ui.tag}, out of ${all.length} in ${where}.` : `All ${n(book.length)} in ${where}.`;
    return book.length > BIG_BOOK ? `${s} A book this big takes a while to save; pick a tag for a smaller one.` : s;
  };
  // Only recipes tagged: All, then each tag in the box (redrawn once the box has been read).
  const drawTags = () => {
    if (!isBox) return;
    const tags = boxTags(boxRecipes(src) || []);
    if (ui.tag && !tags.some((t) => t.toLowerCase() === ui.tag.toLowerCase())) ui.tag = '';
    const chip = (label, value) => h(`button.chip${ui.tag === value ? '.on' : ''}`, {
      type: 'button', 'aria-pressed': ui.tag === value ? 'true' : 'false', onclick: () => { ui.tag = value; draw(); },
    }, label);
    tagBox.replaceChildren(...(tags.length ? [chip('All', ''), ...tags.map((t) => chip(t, t))] : [h('span.muted', 'No tags in this box.')]));
  };

  const draw = () => {
    const book = bookNow();
    setPageSize(d.inside.pageSize);
    drawTags();
    preview.replaceChildren(h('div.cb-cover-frame', coverPage(d, rangeText(), book, src)));
    summary.textContent = singleRecipe ? '' : isBox ? boxSummary(book) : book.length
      ? `${book.length} recipe${book.length > 1 ? 's' : ''} planned from ${dayLabel(ui.from, true)} to ${dayLabel(ui.to, true)}.`
      : `Nothing with a recipe is planned from ${dayLabel(ui.from, true)} to ${dayLabel(ui.to, true)}. Pick other dates, or plan some meals first.`;
    const shown = book.slice(0, PREVIEW_PAGES);
    pages.replaceChildren(...(book.length ? [
      singleRecipe ? null : coverPage(d, rangeText(), book, src),
      !singleRecipe && d.dedication.trim() ? h('section.page.dedication', h('p', d.dedication.trim())) : null,
      !singleRecipe && d.inside.contents ? contentsPage(book, d) : null,
      ...shown.map((b, i) => recipePage(b, i + 1, !!singleRecipe, d)),
      book.length > shown.length ? h('p.muted.no-print.cb-more', `…and ${n(book.length - shown.length)} more in the PDF.`) : null,
    ].filter(Boolean) : [h('div.empty', 'No recipes to save yet.')]));
    if (!busy) pdfBtn.disabled = !book.length;
  };
  const change = (fn) => { fn(); saveDesign(d); draw(); };

  // --- controls
  const from = h('input', { type: 'date', value: isoOfEpochDay(ui.from), 'aria-label': 'From' });
  const to = h('input', { type: 'date', value: isoOfEpochDay(ui.to), 'aria-label': 'To' });
  const setRange = (f, t) => {
    [ui.from, ui.to] = f <= t ? [f, t] : [t, f];
    from.value = isoOfEpochDay(ui.from);
    to.value = isoOfEpochDay(ui.to);
    draw();
  };
  const onDate = () => {
    const f = epochDayOfIso(from.value);
    const t = epochDayOfIso(to.value);
    if (f != null && t != null) setRange(f, t);
  };
  from.addEventListener('change', onDate);
  to.addEventListener('change', onDate);

  let titleInput = null;
  const text = (label, field, opts = {}) => {
    const groupTitle = field === 'title' && isBox; // a group's book keeps its own title
    const el = h(opts.area ? 'textarea' : 'input', {
      value: (groupTitle ? d.titles[src.key] : d[field]) || '', maxlength: opts.max || 80, placeholder: opts.placeholder || '', rows: opts.area ? 3 : null,
      'data-keep': `cb-${field}`,
    });
    el.addEventListener('input', () => change(() => { if (groupTitle) d.titles[src.key] = el.value; else d[field] = el.value; }));
    if (field === 'title') titleInput = el;
    return h('label', label, el);
  };
  const choice = (label, field, options) => {
    const sel = h('select', options.map(([v, l]) => h('option', { value: v, selected: d[field] === v ? true : null }, l)));
    sel.addEventListener('change', () => change(() => { d[field] = sel.value; }));
    return h('label', label, sel);
  };
  const toggle = (label, field) => {
    const box = h('input', { type: 'checkbox', checked: !!d.inside[field] });
    box.addEventListener('change', () => change(() => { d.inside[field] = box.checked; }));
    return h('label.check', box, label);
  };

  const swatches = h('div.swatches', { role: 'radiogroup', 'aria-label': 'Colors' },
    Object.entries(THEMES).map(([k, t]) => {
      const b = h('button.swatch', {
        type: 'button', role: 'radio', 'aria-checked': d.theme === k ? 'true' : 'false', title: t.label,
        'aria-label': t.label, class: d.theme === k ? 'on' : '', style: { background: t.bg, color: t.ink, borderColor: t.accent },
      }, 'Aa');
      b.addEventListener('click', () => {
        change(() => { d.theme = k; });
        for (const s of swatches.children) { s.classList.toggle('on', s === b); s.setAttribute('aria-checked', s === b ? 'true' : 'false'); }
      });
      return b;
    }));

  let busy = false;
  const pdfBtn = h('button.btn', { type: 'button' }, 'Save as PDF');
  pdfBtn.addEventListener('click', async () => {
    const book = bookNow();
    if (!book.length || busy) return;
    busy = true;
    pdfBtn.disabled = true;
    const say = (t) => { pdfBtn.textContent = t; };
    try {
      say('Getting ready…');
      const { makeCookbookPdf } = await import('../cookbook_pdf.js');
      const title = titleOf(d, src);
      const name = (singleRecipe ? singleRecipe.title : title) || 'Cookbook';
      await makeCookbookPdf({
        cover: singleRecipe ? null : {
          theme: THEMES[d.theme] || THEMES.coral, layout: d.layout, pattern: d.pattern, font: d.font,
          title, titleScale: titleScale(title, d.layout), subtitle: d.subtitle.trim(), byline: d.byline.trim(),
          range: d.showRange ? rangeText() : '', count: `${book.length} recipe${book.length === 1 ? '' : 's'}`,
          ornamentSvg: ORNAMENT_SVG[d.ornament] || null,
        },
        dedication: singleRecipe ? '' : d.dedication.trim(),
        contents: !singleRecipe && d.inside.contents,
        pageSize: d.inside.pageSize,
        inside: d.inside,
        book: book.map((b) => ({
          recipe: b.recipe, meta: metaLine(b.recipe), ingredientLine: (i) => ingredientLine(i),
          daysLong: b.days.map((x) => dayLabel(x.epochDay)).join(', '),
          daysShort: b.days.map((x) => `${dayLabel(x.epochDay)} ${SLOT_LABEL[x.slot].toLowerCase()}`).join(' · '),
        })),
        photo: pdfPhoto,
        progress: say,
        fileName: `${name.replace(/[\\/:*?"<>|]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80) || 'Cookbook'}.pdf`,
      });
    } catch (e) {
      console.error(e);
      toast("Couldn't make the PDF. Check your connection and try again.");
    } finally {
      busy = false;
      say('Save as PDF');
      pdfBtn.disabled = !bookNow().length;
    }
  });
  // Which book: the meal plan or one of the person's shared boxes (only shown to someone in a family or a group).
  const sourcePick = sources.length > 1 ? (() => {
    const sel = h('select', { 'aria-label': 'Recipes from' }, sources.map((x) => h('option', { value: x.key, selected: x.key === src.key ? true : null }, x.label)));
    sel.addEventListener('change', () => { location.hash = sel.value === 'plan' ? '#/cookbook' : `#/cookbook?box=${encodeURIComponent(sel.value)}`; });
    return h('label', 'Recipes from', sel);
  })() : null;

  const controls = singleRecipe ? h('div.cb-controls',
    h('p', 'Saving one recipe: ', h('strong', singleRecipe.title)),
    toggle('Photo', 'photos'), toggle('Notes', 'notes'), toggle('Source link', 'sources'),
    h('label', 'Paper', pageSizeSelect()),
    h('p', h('a', { href: '#/cookbook' }, 'Make a whole cookbook from your meal plan instead')))
    : h('div.cb-controls',
      h('details.cb-group', { open: true }, h('summary', 'Which recipes'),
        sourcePick,
        isBox ? null : h('div.chips.small', rangePresets().map(([label, f, t]) =>
          h('button.chip', { type: 'button', onclick: () => setRange(f, t) }, label))),
        isBox ? null : h('div.row', h('label', 'From', from), h('label', 'To', to)),
        isBox ? h('div.field', h('span.field-label', 'Only recipes tagged'), tagBox) : null,
        summary),
      h('details.cb-group', { open: true }, h('summary', 'Cover words'),
        text('Title', 'title', { placeholder: sourceDefaultTitle(src), max: 60 }),
        text('Subtitle', 'subtitle', { placeholder: 'e.g. Thanksgiving week', max: 80 }),
        text('Byline', 'byline', { placeholder: 'e.g. From the kitchen of the Clarks', max: 80 }),
        isBox ? null : (() => {
          const box = h('input', { type: 'checkbox', checked: d.showRange });
          box.addEventListener('change', () => change(() => { d.showRange = box.checked; }));
          return h('label.check', box, 'Show the dates on the cover');
        })(),
        text('Dedication page (optional)', 'dedication', { area: true, max: 400, placeholder: 'For Grandma, who taught us all to cook.' })),
      h('details.cb-group', { open: true }, h('summary', 'Cover look'),
        h('div.field', h('span.field-label', 'Colors'), swatches),
        choice('Layout', 'layout', LAYOUTS),
        choice('Title lettering', 'font', FONTS),
        choice('Pattern', 'pattern', PATTERNS),
        choice('Little picture', 'ornament', ORNAMENTS)),
      h('details.cb-group', h('summary', 'Inside pages'),
        toggle('Contents page', 'contents'), toggle('Recipe photos', 'photos'), isBox ? null : toggle('Your notes', 'notes'),
        toggle('Source links', 'sources'), isBox ? null : toggle('Which days each recipe is planned', 'days'),
        h('label', 'Paper', pageSizeSelect())),
      h('div.row.wrap',
        h('button.btn.ghost.small', {
          type: 'button',
          onclick: () => { ui.design = structuredClone(DEFAULT_DESIGN); saveDesign(ui.design); redraw(); },
        }, 'Start the design over')));

  function pageSizeSelect() {
    const s = h('select', h('option', { value: 'letter', selected: d.inside.pageSize === 'letter' ? true : null }, 'US Letter'),
      h('option', { value: 'a4', selected: d.inside.pageSize === 'a4' ? true : null }, 'A4'));
    s.addEventListener('change', () => change(() => { d.inside.pageSize = s.value; }));
    return s;
  }

  add(main,
    // Todd (2026-12-01): no "Cookbook" title or explainer; one recipe's page (reached from the recipe) keeps its own.
    h('div.page-head.no-print',
      singleRecipe ? h('h1', 'Save a recipe') : null,
      h('div.tools', pdfBtn)),
    singleRecipe ? h('p.muted.no-print', 'Check the page below, then press "Save as PDF".') : null,
    h('div.cb-layout.no-print', controls, singleRecipe ? null : preview),
    h('h2.no-print.cb-pages-head', 'Pages'),
    pages);
  draw();
  // The title box shows the default title until the person types their own (then d.title holds it).
  const showDefaultTitle = () => {
    if (!titleInput) return;
    titleInput.placeholder = sourceDefaultTitle(src);
    const typed = isBox ? d.titles[src.key] : d.title;
    if (!typed && document.activeElement !== titleInput) titleInput.value = sourceDefaultTitle(src);
  };
  showDefaultTitle();
  ui.refresh = () => {
    if (!main.isConnected) { ui.refresh = null; return; }
    showDefaultTitle();
    draw();
  };
}

/** A recipe's photo as a JPEG data URL for the PDF, or null. Photos live on other sites (or in Firebase Storage), which a
 *  page may not read, so they come through this site's own /api/photo (signed-in only), then a canvas re-encodes them:
 *  pdfmake takes only JPEG and PNG. */
async function pdfPhoto(recipe) {
  const url = await photoOf(recipe);
  if (!url) return null;
  // A family box photo already in this browser (an object URL) is read as is; a web address goes through /api/photo.
  const local = /^(blob|data):/i.test(url);
  const token = local ? null : await auth.currentUser?.getIdToken();
  const res = await fetch(local ? url : `/api/photo?url=${encodeURIComponent(url)}`, {
    headers: token ? { Authorization: `Bearer ${token}` } : {}, signal: AbortSignal.timeout(20000),
  });
  if (!res.ok) return null;
  const bmp = await createImageBitmap(await res.blob());
  const scale = Math.min(1, 1000 / Math.max(bmp.width, bmp.height));
  const c = document.createElement('canvas');
  c.width = Math.max(1, Math.round(bmp.width * scale));
  c.height = Math.max(1, Math.round(bmp.height * scale));
  const g = c.getContext('2d');
  g.fillStyle = '#fff';
  g.fillRect(0, 0, c.width, c.height);
  g.drawImage(bmp, 0, 0, c.width, c.height);
  bmp.close?.();
  return c.toDataURL('image/jpeg', 0.85);
}

/** @page size cannot read a CSS variable, so the chosen paper goes in its own small style element. */
function setPageSize(size) {
  let el = document.getElementById('page-size');
  if (!el) { el = document.createElement('style'); el.id = 'page-size'; document.head.append(el); }
  el.textContent = `@media print { @page { size: ${size === 'a4' ? 'A4' : 'letter'}; } @page cover { size: ${size === 'a4' ? 'A4' : 'letter'}; margin: 0; } }`;
}

function shortDate(day) {
  const { y, m, d } = dateOfEpochDay(day);
  return `${['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][m - 1]} ${d}, ${y}`;
}

function contentsPage(book, d) {
  return h('section.page.contents-page',
    h('h2.contents-title', 'Contents'),
    h('ol.contents', book.map((b, i) => h('li',
      h('span.c-title', b.recipe.title), h('span.c-dots'), h('span.c-page', String(i + 1)),
      d.inside.days && b.days.length
        ? h('div.c-days', b.days.map((x) => `${dayLabel(x.epochDay)} ${SLOT_LABEL[x.slot].toLowerCase()}`).join(' · '))
        : null))));
}

function recipePage({ recipe: r, days }, n, single, d) {
  const photo = d.inside.photos ? h('div.p-photo') : null;
  if (photo) {
    photo.append(letterTile(r.title));
    photoOf(r).then((url) => {
      if (!url) { photo.remove(); return; }
      const i = h('img', { src: url, alt: '', referrerpolicy: 'no-referrer' });
      i.onload = () => photo.replaceChildren(i);
      i.onerror = () => photo.remove();
    });
  }
  return h('article.page.p-recipe',
    h('header.p-head',
      h('div',
        single ? null : h('div.p-num', String(n)),
        h('h2.p-title', r.title),
        r.description ? h('p.p-lede', r.description) : null,
        h('p.p-meta', metaLine(r).join(' · ')),
        d.inside.days && days.length ? h('p.p-days', 'Planned: ', days.map((x) => dayLabel(x.epochDay)).join(', ')) : null),
      photo),
    recipeBody(r),
    d.inside.notes && r.notes ? h('section.p-notes', h('h3', 'Notes'), h('p', r.notes)) : null,
    d.inside.sources && r.sourceUrl ? h('p.p-source', `Source: ${r.sourceName ? r.sourceName + ' · ' : ''}${r.sourceUrl}`) : null);
}
