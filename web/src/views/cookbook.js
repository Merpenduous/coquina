// Cookbook: the recipes planned between two dates (or one recipe), with a designed cover, an optional dedication
// page, a contents page and one recipe to a page. "Save as PDF" is the browser's own print dialog, so the PDF keeps
// real, selectable text and the page's fonts.
//
// The cover design is kept in this browser only (localStorage, per account): it is a print layout, not recipe data,
// so nothing new goes to Firestore and the app is unaffected.
import { h, add, letterTile, toast } from '../dom.js';
import { state, uid } from '../store.js';
import { photoUrlOf } from '../firebase.js';
import {
  SLOTS, cookbookRecipes, isoOfEpochDay, epochDayOfIso, todayEpochDay, weekdayOf, dateOfEpochDay, epochDayOf,
} from '../model.js';
import { recipeBody, metaLine } from './recipe.js';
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

export const THEMES = {
  coral: { label: 'Coral', bg: '#F0493E', ink: '#FFFFFF', accent: '#FFE3DF' },
  cream: { label: 'Farmhouse', bg: '#F7F0E3', ink: '#3B2A1A', accent: '#B5552B' },
  midnight: { label: 'Midnight', bg: '#1F2A44', ink: '#F5EBD8', accent: '#E8B04B' },
  sage: { label: 'Sage', bg: '#DDE6D5', ink: '#24412E', accent: '#5E7F4A' },
  butter: { label: 'Butter', bg: '#FFF3C4', ink: '#4A3A12', accent: '#E07A2F' },
  berry: { label: 'Berry', bg: '#6B2142', ink: '#FCE9F0', accent: '#F4A7C0' },
  paper: { label: 'Plain white', bg: '#FFFFFF', ink: '#1E1E1E', accent: '#D7382D' },
};
const LAYOUTS = [
  ['centered', 'Centered'], ['photo-top', 'Photo on top'], ['full-photo', 'Full-page photo'], ['framed', 'Framed'],
  ['band', 'Side band'],
];
const PATTERNS = [['none', 'None'], ['dots', 'Dots'], ['stripes', 'Stripes'], ['gingham', 'Gingham'], ['scallop', 'Scallops']];
const FONTS = [['bold', 'Bold (Anton)'], ['elegant', 'Elegant (serif)'], ['friendly', 'Friendly (rounded)']];
const ORNAMENTS = [['none', 'None'], ['spoon', 'Spoon & fork'], ['leaf', 'Sprig'], ['heart', 'Heart'], ['star', 'Star']];

export const DEFAULT_DESIGN = {
  title: 'Our cookbook', subtitle: '', byline: '', dedication: '', showRange: true,
  theme: 'coral', layout: 'centered', pattern: 'none', font: 'bold', ornament: 'spoon',
  photo: { kind: 'none' }, // {kind:'recipe', recipeId} | {kind:'upload', dataUrl} | {kind:'none'}
  inside: { contents: true, photos: true, notes: true, sources: true, days: true, pageSize: 'letter' },
};

const key = () => `coquina.cookbook.${uid() || 'anon'}`;

export function loadDesign() {
  try {
    const saved = JSON.parse(localStorage.getItem(key()) || 'null');
    if (saved && typeof saved === 'object') {
      return { ...DEFAULT_DESIGN, ...saved, inside: { ...DEFAULT_DESIGN.inside, ...(saved.inside || {}) },
        photo: saved.photo || { kind: 'none' } };
    }
  } catch { /* a broken save starts over */ }
  return structuredClone(DEFAULT_DESIGN);
}

function saveDesign(d) {
  try {
    localStorage.setItem(key(), JSON.stringify(d));
  } catch {
    toast('This browser could not keep the cover photo. Try a smaller picture.');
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

const ui = { from: null, to: null, design: null, designFor: null };

/** Shrinks an uploaded picture to at most 1600 px and returns a JPEG data URL (kept only in this browser). */
function readPhoto(file) {
  return new Promise((resolve, reject) => {
    if (!file || !/^image\//.test(file.type)) { reject(new Error('not an image')); return; }
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      const scale = Math.min(1, 1600 / Math.max(img.width, img.height));
      const c = document.createElement('canvas');
      c.width = Math.round(img.width * scale);
      c.height = Math.round(img.height * scale);
      c.getContext('2d').drawImage(img, 0, 0, c.width, c.height);
      URL.revokeObjectURL(url);
      resolve(c.toDataURL('image/jpeg', 0.82));
    };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('unreadable')); };
    img.src = url;
  });
}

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

/** The cover itself (used for the preview and the printed page). */
export function coverPage(d, rangeText, book) {
  const t = THEMES[d.theme] || THEMES.coral;
  const cover = h('section.page.cv', {
    class: `cv-${d.layout} cv-pat-${d.pattern} cv-font-${d.font}`,
    style: { '--cv-bg': t.bg, '--cv-ink': t.ink, '--cv-accent': t.accent },
  });
  const photo = h('div.cv-photo');
  let hasPhoto = false;
  if (d.photo?.kind === 'upload' && d.photo.dataUrl) {
    photo.append(h('img', { src: d.photo.dataUrl, alt: '' }));
    hasPhoto = true;
  } else if (d.photo?.kind === 'recipe' && state.recipes.has(d.photo.recipeId)) {
    hasPhoto = true;
    photoUrlOf(state.recipes.get(d.photo.recipeId)).then((url) => {
      if (url) photo.replaceChildren(h('img', { src: url, alt: '', referrerpolicy: 'no-referrer' }));
      else photo.remove();
    });
  }
  if (!hasPhoto) cover.classList.add('cv-nophoto');
  const text = h('div.cv-text',
    d.ornament !== 'none' ? ornament(d.ornament) : null,
    h('h1.cv-title', d.title || 'Our cookbook'),
    d.subtitle ? h('p.cv-subtitle', d.subtitle) : null,
    d.showRange && rangeText ? h('p.cv-range', rangeText) : null,
    h('div.cv-rule'),
    d.byline ? h('p.cv-byline', d.byline) : null,
    book ? h('p.cv-count', `${book.length} recipe${book.length === 1 ? '' : 's'}`) : null);
  add(cover, hasPhoto ? photo : null, text, h('div.cv-brand', 'Made with Coquina'));
  return cover;
}

export function renderCookbook(main, params) {
  if (ui.from == null) { ui.from = weekStartOf(todayEpochDay()); ui.to = ui.from + 6; }
  if (ui.designFor !== uid()) { ui.design = loadDesign(); ui.designFor = uid(); }
  const d = ui.design;
  const single = params.get('recipe');
  const singleRecipe = single ? state.recipes.get(single) : null;

  const preview = h('div.cb-preview');
  const pages = h('div.book');
  const summary = h('p.muted.cb-summary');

  const bookNow = () => (singleRecipe
    ? [{ recipe: singleRecipe, days: [] }]
    : cookbookRecipes([...state.plan.values()], recipesWithSnapshots(), ui.from, ui.to));
  const rangeText = () => (ui.from === ui.to ? dayLabel(ui.from, true)
    : `${shortDate(ui.from)} – ${shortDate(ui.to)}`);

  const draw = () => {
    const book = bookNow();
    setPageSize(d.inside.pageSize);
    preview.replaceChildren(h('div.cb-cover-frame', coverPage(d, rangeText(), book)));
    summary.textContent = singleRecipe ? '' : book.length
      ? `${book.length} recipe${book.length > 1 ? 's' : ''} planned from ${dayLabel(ui.from, true)} to ${dayLabel(ui.to, true)}.`
      : `Nothing with a recipe is planned from ${dayLabel(ui.from, true)} to ${dayLabel(ui.to, true)}. Pick other dates, or plan some meals first.`;
    pages.replaceChildren(...(book.length ? [
      singleRecipe ? null : coverPage(d, rangeText(), book),
      !singleRecipe && d.dedication.trim() ? h('section.page.dedication', h('p', d.dedication.trim())) : null,
      !singleRecipe && d.inside.contents ? contentsPage(book, d) : null,
      ...book.map((b, i) => recipePage(b, i + 1, !!singleRecipe, d)),
    ].filter(Boolean) : [h('div.empty', 'No recipes to print yet.')]));
    printBtn.disabled = !book.length;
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

  const text = (label, field, opts = {}) => {
    const el = h(opts.area ? 'textarea' : 'input', {
      value: d[field] || '', maxlength: opts.max || 80, placeholder: opts.placeholder || '', rows: opts.area ? 3 : null,
      'data-keep': `cb-${field}`,
    });
    el.addEventListener('input', () => change(() => { d[field] = el.value; }));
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

  const withPhotos = [...state.recipes.values()].filter((r) => (r.photo && /^https?:/i.test(r.photo)) || r.photoRef)
    .sort((a, b) => (a.title || '').localeCompare(b.title || ''));
  const photoSel = h('select', { 'aria-label': 'Cover photo' },
    h('option', { value: 'none' }, 'No photo'),
    d.photo?.kind === 'upload' ? h('option', { value: 'upload', selected: true }, 'My uploaded picture') : null,
    withPhotos.length ? h('optgroup', { label: 'From a recipe' }, withPhotos.map((r) =>
      h('option', { value: `r:${r.id}`, selected: d.photo?.kind === 'recipe' && d.photo.recipeId === r.id ? true : null }, r.title))) : null);
  photoSel.addEventListener('change', () => change(() => {
    const v = photoSel.value;
    if (v === 'none') d.photo = { kind: 'none' };
    else if (v.startsWith('r:')) d.photo = { kind: 'recipe', recipeId: v.slice(2) };
  }));
  const upload = h('input', { type: 'file', accept: 'image/*', class: 'visually-hidden', id: 'cb-upload' });
  upload.addEventListener('change', async () => {
    try {
      const dataUrl = await readPhoto(upload.files[0]);
      change(() => { d.photo = { kind: 'upload', dataUrl }; });
      redraw();
    } catch {
      toast("That file isn't a picture this browser can read.");
    }
  });

  const printBtn = h('button.btn', { onclick: () => window.print() }, 'Save as PDF / Print');
  const redraw = () => { main.replaceChildren(); renderCookbook(main, params); };

  const controls = singleRecipe ? h('div.cb-controls',
    h('p', 'Printing one recipe: ', h('strong', singleRecipe.title)),
    toggle('Photo', 'photos'), toggle('Notes', 'notes'), toggle('Source link', 'sources'),
    h('label', 'Paper', pageSizeSelect()),
    h('p', h('a', { href: '#/cookbook' }, 'Make a whole cookbook from your meal plan instead')))
    : h('div.cb-controls',
      h('details.cb-group', { open: true }, h('summary', 'Which recipes'),
        h('div.chips.small', rangePresets().map(([label, f, t]) =>
          h('button.chip', { type: 'button', onclick: () => setRange(f, t) }, label))),
        h('div.row', h('label', 'From', from), h('label', 'To', to)),
        summary),
      h('details.cb-group', { open: true }, h('summary', 'Cover words'),
        text('Title', 'title', { placeholder: 'Our cookbook', max: 60 }),
        text('Subtitle', 'subtitle', { placeholder: 'e.g. Thanksgiving week', max: 80 }),
        text('Byline', 'byline', { placeholder: 'e.g. From the kitchen of the Clarks', max: 80 }),
        (() => {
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
        choice('Little picture', 'ornament', ORNAMENTS),
        h('div.field', h('span.field-label', 'Cover photo'), photoSel,
          h('label.btn.ghost.small', { for: 'cb-upload' }, 'Upload a picture…'), upload,
          h('p.muted.small', 'An uploaded picture stays in this browser; it is not sent anywhere.'))),
      h('details.cb-group', h('summary', 'Inside pages'),
        toggle('Contents page', 'contents'), toggle('Recipe photos', 'photos'), toggle('Your notes', 'notes'),
        toggle('Source links', 'sources'), toggle('Which days each recipe is planned', 'days'),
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
    h('div.page-head.no-print',
      h('h1', singleRecipe ? 'Print a recipe' : 'Cookbook'),
      h('div.tools', printBtn)),
    h('p.muted.no-print', singleRecipe ? 'Check the page below, then choose "Save as PDF" in the print dialog.'
      : 'Design the cover on the left; the whole book is below. In the print dialog choose "Save as PDF", and switch on "Background graphics" so the cover colors print.'),
    h('div.cb-layout.no-print', controls, singleRecipe ? null : preview),
    h('h2.no-print.cb-pages-head', 'Pages'),
    pages);
  draw();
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
    photoUrlOf(r).then((url) => {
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
