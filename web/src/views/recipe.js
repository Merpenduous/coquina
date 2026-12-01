// One recipe: read it, mark favourite, rate, edit notes and title, plan it, delete it. No "Add to grocery list" here
// (Todd, 2026-11-30): the list comes from the meal plan.
import { h, add, letterTile, toast, dialog, confirmDialog } from '../dom.js';
import { state, uid, inFamilySpace } from '../store.js';
import { photoUrlOf, pushFields, deleteDoc } from '../firebase.js';
import {
  amountText, minutesText, totalMinutes, scaleAmount, mergeIngredients, mergeSteps, ingredientsToText, stepsToText,
  webLink,
} from '../model.js';
import { planRecipeDialog } from './plan.js';
import { soundsGood } from './recipe_menu.js';

export function ingredientLine(i, factor = 1) {
  const amt = amountText(scaleAmount(i.amount, factor), i.unit, i.unitText);
  if (!amt) return i.raw || i.name;
  const rest = [i.name || i.raw, i.note].filter(Boolean).join(', ');
  return `${amt} ${rest}`;
}

/** Ingredients and steps, grouped by their section headings. Shared with the cookbook. */
export function recipeBody(r, factor = 1, servingsControl = null) {
  const ings = [];
  let sec;
  for (const i of r.ingredients || []) {
    if (i.section && i.section !== sec) { sec = i.section; ings.push(h('li.section', sec)); }
    ings.push(h('li', ingredientLine(i, factor)));
  }
  const steps = [];
  sec = undefined;
  let n = 0;
  for (const s of r.steps || []) {
    if (s.section && s.section !== sec) { sec = s.section; steps.push(h('li.section', { value: null }, sec)); }
    n++;
    steps.push(h('li.step', h('span.num', String(n)), h('div', h('p', s.text), s.detail ? h('p.muted', s.detail) : null)));
  }
  return h('div.recipe-body',
    h('section.ings', h('div.row.between.ings-head', h('h2', 'Ingredients'), servingsControl), ings.length ? h('ul.ing-list', ings) : h('p.muted', 'No ingredients.')),
    h('section.steps', h('h2', 'Steps'), steps.length ? h('ol.step-list', steps) : h('p.muted', 'No steps.')));
}

export function metaLine(r) {
  const bits = [];
  if (r.prepMinutes) bits.push(`Prep ${minutesText(r.prepMinutes)}`);
  if (r.cookMinutes) bits.push(`Cook ${minutesText(r.cookMinutes)}`);
  const t = totalMinutes(r);
  if (t) bits.push(`Total ${minutesText(t)}`);
  if (r.servings) bits.push(`Serves ${r.servings}`);
  else if (r.yieldText) bits.push(r.yieldText);
  return bits;
}

function save(r, fields, done = 'Saved') {
  return pushFields(uid(), 'recipes', r.id, { ...fields, updatedAt: Date.now() })
    .then(() => done && toast(done))
    .catch(() => toast("Couldn't save. Check your connection and try again."));
}

/** Ease of Cooking faces, saddest (1, hard to make) to happiest (5, easy), as the app's EaseRow. */
const EASE_FACES = ['😫', '🙁', '😐', '🙂', '😄'];
const EASE_WORDS = ['Very hard', 'Hard', 'OK', 'Easy', 'Very easy'];

function starRow(rating, onRate) {
  return h('div.rate', { role: 'radiogroup', 'aria-label': 'Taste' },
    [1, 2, 3, 4, 5].map((n) => h('button.star', {
      class: (rating || 0) >= n ? 'on' : '', role: 'radio', 'aria-checked': rating === n ? 'true' : 'false',
      'aria-label': `${n} star${n > 1 ? 's' : ''}`,
      onclick: () => onRate(rating === n ? null : n),
    }, '★')));
}

/** Five faces; the picked one in colour, the others grey (all in colour until one is picked). Picking it again clears. */
function easeRow(ease, onPick) {
  return h('div.ease', { role: 'radiogroup', 'aria-label': 'Ease of Cooking' },
    EASE_FACES.map((f, k) => h('button.face', {
      class: ease == null || ease === k + 1 ? 'on' : '', role: 'radio', 'aria-checked': ease === k + 1 ? 'true' : 'false',
      'aria-label': `How easy: ${EASE_WORDS[k]}`, title: EASE_WORDS[k],
      onclick: () => onPick(ease === k + 1 ? null : k + 1),
    }, f)));
}

/** One person's face, read only. */
function easeFace(ease) {
  const word = EASE_WORDS[ease - 1];
  return h('span.face-one', { title: `How easy: ${word}`, 'aria-label': `How easy: ${word}` }, EASE_FACES[ease - 1]);
}

export function renderRecipe(main, id) {
  const r = state.recipes.get(id);
  if (!r) {
    add(main, h('div.empty', state.loaded.recipes ? 'That recipe is not in your box any more.' : 'Loading…'),
      h('p', h('a', { href: '#/box' }, 'Back to your recipe box')));
    return;
  }
  recipePage(main, r, null);
}

/**
 * The recipe page, for one of your own ([host] null) or a family box recipe (Todd, 2026-12-01: the same page as your
 * own, with your own voting on it and the family's at the bottom, as the app's RecipeScreen with a SharedRecipeHost).
 * [r] is what to show (for a family recipe: the family's copy with your own marks laid over it). A host:
 *   { back: [href, label], photo: element | null, byline, setMarks(patch), others: null | [{uid, name, rating,
 *     easeRating, favorite}], canChange, edit(), remove(), removeLabel, actions: [elements] }
 */
export function recipePage(main, r, host) {
  let photo = host?.photo || null;
  if (!photo) {
    const box = h('div.hero-photo', letterTile(r.title));
    photoUrlOf(r).then((url) => {
      if (!url) return;
      const i = h('img', { src: url, alt: '', referrerpolicy: 'no-referrer' });
      i.onload = () => box.replaceChildren(i);
    });
    photo = box;
  }
  const mark = (patch, done = null) => (host ? host.setMarks(patch, done) : save(r, patch, done));

  const want = scaleFor.get(r.id) ?? r.servings;
  const factor = r.servings && want ? want / r.servings : 1;
  const servingsControl = r.servings ? h('div.scaler', { 'aria-label': 'Servings' },
    h('button.icon.small', { 'aria-label': 'Fewer servings', onclick: () => setServings(r, Math.max(1, want - 1)) }, '−'),
    h('span', `${want} serving${want === 1 ? '' : 's'}`),
    h('button.icon.small', { 'aria-label': 'More servings', onclick: () => setServings(r, Math.min(100, want + 1)) }, '+'),
    want !== r.servings ? h('button.link.small', { onclick: () => setServings(r, r.servings) }, 'Reset') : null) : null;

  // A family recipe's notes are your own (only you see them); Edit changes the family's copy.
  const notes = h('textarea.notes', { rows: 4, placeholder: host ? 'Your notes (only you see these)' : 'Your notes',
    value: r.notes || '', 'data-keep': host ? 'shared-notes' : 'notes' });
  const notesBtn = h('button.btn.small', { onclick: () => mark({ notes: host ? notes.value.trim() : notes.value }, 'Notes saved') }, 'Save notes');
  const back = host?.back || ['#/box', '← Recipe box'];
  const inFamily = inFamilySpace();
  const mayChange = !host || host.canChange;

  add(main,
    h('p.crumb', h('a', { href: back[0] }, back[1])),
    h('article.recipe',
      h('header.recipe-head',
        photo,
        h('div.recipe-title',
          h('h1', r.title || 'Untitled'),
          r.description ? h('p.lede', r.description) : null,
          h('p.meta', metaLine(r).join(' · ')),
          (r.courses || []).length ? h('p.tags', r.courses.map((c) => h('span.tag', c[0] + c.slice(1).toLowerCase()))) : null,
          (r.tags || []).length ? h('p.tags', r.tags.map((t) => h('span.tag.soft', t))) : null,
          // Security review (1.0.38): only an http(s) source becomes a link (a shared or family recipe's sourceUrl is
          // someone else's text), and a malformed one no longer throws and blanks the whole page.
          webLink(r.sourceUrl) ? h('p.muted', 'From ', h('a', { href: webLink(r.sourceUrl).href, target: '_blank',
            rel: 'noopener noreferrer' }, r.sourceName || webLink(r.sourceUrl).hostname)) : null,
          host?.byline ? h('p.muted', host.byline) : null,
          // Todd (2026-11-30): "Taste" stars and "Ease of Cooking" faces, as on the phone.
          h('div.marks',
            h('div.mark-row', h('span.mark-label', 'Taste'), starRow(r.rating, (n) => mark({ rating: n }))),
            h('div.mark-row', h('span.mark-label', 'Ease of Cooking'), easeRow(r.easeRating, (e) => mark({ easeRating: e })))),
          h('div.row.wrap',
            h('button.btn', { class: r.favorite ? 'on' : 'ghost', 'aria-pressed': r.favorite ? 'true' : 'false',
              onclick: () => mark({ favorite: !r.favorite }) }, r.favorite ? '♥ Favorite' : '♡ Favorite'),
            (r.steps || []).length ? h('button.btn', { onclick: () => cookMode(r, factor) }, 'Cook mode') : null,
            inFamily ? h('button.btn.ghost', { onclick: () => soundsGood(r) }, '👍 Sounds good') : null,
            // A family recipe isn't in your box, so it goes on the family's plan (with its snapshot), as in the app.
            !host || inFamily ? h('button.btn', { onclick: () => planRecipeDialog(r) }, 'Add to meal plan') : null,
            ...(host?.actions || []),
            host ? null : h('button.btn.ghost', { onclick: () => { location.hash = `#/cookbook?recipe=${encodeURIComponent(r.id)}`; } },
              'Save as PDF'),
            mayChange ? h('button.btn.ghost', { onclick: () => (host ? host.edit() : editDialog(r)) }, 'Edit') : null,
            mayChange ? h('button.btn.ghost.danger-text', { onclick: () => (host ? host.remove() : remove(r)) },
              host ? host.removeLabel : 'Delete') : null))),
      recipeBody(r, factor, servingsControl),
      h('section.notes-box', h('h2', 'Notes'), notes, h('div.row.end', notesBtn)),
      host ? othersSection(host.others) : null,
      r.cookedCount ? h('p.muted', `Made ${r.cookedCount} time${r.cookedCount > 1 ? 's' : ''}.`) : null));
}

/** Todd (2026-12-01): everyone else's stars, faces and hearts at the bottom of a family recipe (notes never shared). */
function othersSection(others) {
  const head = h('h2', 'Everyone else');
  if (others == null) return h('section.others', head, h('p.muted', 'Loading the family’s votes…'));
  if (!others.length) return h('section.others', head, h('p.muted', 'Nobody else in the family has rated it yet.'));
  return h('section.others', head,
    h('ul.plain.others-list', others.map((p) => h('li.mark-row',
      h('span.others-name', p.name),
      p.rating ? h('span.stars', { 'aria-label': `${p.rating} of 5 stars` }, '★'.repeat(p.rating), h('span.dim', '★'.repeat(5 - p.rating))) : null,
      p.easeRating ? easeFace(p.easeRating) : null,
      p.favorite ? h('span.fav', { title: 'A favorite', 'aria-label': 'A favorite' }, '♥') : null))));
}

/** Servings chosen on this page, per recipe (display only; the recipe's own servings don't change). */
const scaleFor = new Map();
function setServings(r, n) {
  scaleFor.set(r.id, n);
  dispatchEvent(new HashChangeEvent('hashchange'));
}

/** Everything the app lets you edit, in one form. Unchanged ingredient and step lines keep their original objects. */
async function editDialog(r) {
  const res = await editRecipeDialog(r);
  if (res) save(r, res);
}

/** The edit form; resolves to the changed fields, or null. Also edits a family recipe (family_box.js). */
export function editRecipeDialog(r) {
  return dialog('Edit recipe', (close) => {
    const title = h('input', { value: r.title || '', maxlength: 200, required: true });
    const desc = h('textarea', { rows: 2, value: r.description || '' });
    const num = (v) => h('input', { type: 'number', min: 0, max: 10000, value: v ?? '' });
    const servings = num(r.servings);
    const prep = num(r.prepMinutes);
    const cook = num(r.cookMinutes);
    const tags = h('input', { value: (r.tags || []).join(', '), placeholder: 'comma, separated' });
    const ings = h('textarea', { rows: 9, value: ingredientsToText(r.ingredients) });
    const steps = h('textarea', { rows: 9, value: stepsToText(r.steps) });
    const courses = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].map((c) =>
      h('label.check', h('input', { type: 'checkbox', value: c, checked: (r.courses || []).includes(c) }),
        c[0] + c.slice(1).toLowerCase()));
    const int = (el) => { const v = parseInt(el.value, 10); return Number.isInteger(v) && v > 0 ? v : null; };
    return h('form.form', {
      onsubmit: (e) => {
        e.preventDefault();
        const t = title.value.trim();
        if (!t) return;
        const out = {
          title: t,
          description: desc.value.trim(),
          servings: int(servings), prepMinutes: int(prep), cookMinutes: int(cook),
          tags: tags.value.split(',').map((x) => x.trim()).filter(Boolean),
          courses: courses.map((l) => l.querySelector('input')).filter((i) => i.checked).map((i) => i.value),
        };
        // Only send the lists when their text really changed, so the app's own parsing is never disturbed.
        if (ings.value.trim() !== ingredientsToText(r.ingredients).trim()) out.ingredients = mergeIngredients(r.ingredients, ings.value);
        if (steps.value.trim() !== stepsToText(r.steps).trim()) {
          out.steps = mergeSteps(r.steps, steps.value);
          out.simplifiedSteps = null; // a simplified version of the old steps would no longer match
        }
        close(out);
      },
    },
    h('label', 'Title', title), h('label', 'Description', desc),
    h('div.row.wrap', h('label', 'Servings', servings), h('label', 'Prep minutes', prep), h('label', 'Cook minutes', cook)),
    h('fieldset', h('legend', 'Meals'), h('div.row.wrap', courses)),
    h('label', 'Ingredients, one per line', ings),
    h('label', 'Steps, one per line', steps),
    h('p.muted.small', 'A line ending in ":" starts an ingredient section; "## Name" starts a step section.'),
    h('label', 'Tags', tags),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'),
      h('button.btn', { type: 'submit' }, 'Save')));
  }, { wide: true });
}

/** Cook mode: one big step at a time, arrows or buttons to move, the screen kept awake where the browser allows. */
async function cookMode(r, factor) {
  const steps = r.steps || [];
  let i = 0;
  let lock = null;
  try { lock = await navigator.wakeLock?.request('screen'); } catch { /* not offered: fine */ }
  const d = h('dialog.cook');
  const num = h('div.cook-num');
  const sec = h('div.cook-sec');
  const text = h('p.cook-text');
  const prev = h('button.btn.ghost', { onclick: () => go(-1) }, '← Back');
  const next = h('button.btn', { onclick: () => go(1) }, 'Next →');
  const close = () => { lock?.release?.().catch(() => {}); d.close(); d.remove(); removeEventListener('keydown', keys); };
  const go = (dir) => {
    i = Math.max(0, Math.min(steps.length - 1, i + dir));
    num.textContent = `Step ${i + 1} of ${steps.length}`;
    sec.textContent = steps[i].section || '';
    text.textContent = steps[i].text;
    prev.disabled = i === 0;
    next.textContent = i === steps.length - 1 ? 'Done' : 'Next →';
    next.onclick = i === steps.length - 1 ? close : () => go(1);
  };
  const keys = (e) => {
    if (e.key === 'ArrowRight' || e.key === ' ') { e.preventDefault(); if (i < steps.length - 1) go(1); }
    if (e.key === 'ArrowLeft') go(-1);
  };
  d.addEventListener('cancel', (e) => { e.preventDefault(); close(); });
  d.append(h('div.cook-body',
    h('div.cook-top', h('strong', r.title), h('button.icon', { 'aria-label': 'Close cook mode', onclick: close }, '×')),
    h('div.cook-main',
      h('aside.cook-ings', h('h3', 'Ingredients'), h('ul', (r.ingredients || []).map((x) => h('li', ingredientLine(x, factor))))),
      h('div.cook-step', num, sec, text, h('div.row', prev, next)))));
  document.body.append(d);
  d.showModal();
  addEventListener('keydown', keys);
  go(0);
}
async function remove(r) {
  const ok = await confirmDialog('Delete this recipe?', `"${r.title}" goes from your recipe box on every device.`,
    'Delete', true);
  if (!ok) return;
  await deleteDoc(uid(), 'recipes', r.id).catch(() => toast("Couldn't delete. Try again."));
  location.hash = '#/box';
  toast('Recipe deleted', {
    action: 'Undo',
    onAction: () => pushFields(uid(), 'recipes', r.id, { isDeleted: false }),
  });
}
