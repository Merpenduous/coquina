// One recipe: read it, mark favourite, rate, edit notes and title, plan it, put it on the grocery list, delete it.
import { h, add, letterTile, toast, dialog, confirmDialog } from '../dom.js';
import { state, uid, inFamilySpace, space, familySpaceId } from '../store.js';
import { photoUrlOf, pushFields, deleteDoc, createDoc, shareRecipe } from '../firebase.js';
import {
  amountText, minutesText, totalMinutes, scaleAmount, mergeIngredients, mergeSteps, ingredientsToText, stepsToText,
  recipeSnapshot, newWishFields, webLink,
} from '../model.js';
import { planRecipeDialog } from './plan.js';
import { addRecipeToGrocery } from './grocery.js';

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

export function renderRecipe(main, id) {
  const r = state.recipes.get(id);
  if (!r) {
    add(main, h('div.empty', state.loaded.recipes ? 'That recipe is not in your box any more.' : 'Loading…'),
      h('p', h('a', { href: '#/box' }, 'Back to your recipe box')));
    return;
  }
  const photo = h('div.hero-photo', letterTile(r.title));
  photoUrlOf(r).then((url) => {
    if (!url) return;
    const i = h('img', { src: url, alt: '', referrerpolicy: 'no-referrer' });
    i.onload = () => photo.replaceChildren(i);
  });

  const stars = h('div.rate', { role: 'radiogroup', 'aria-label': 'Your rating' },
    [1, 2, 3, 4, 5].map((n) => h('button.star', {
      class: (r.rating || 0) >= n ? 'on' : '', role: 'radio', 'aria-checked': r.rating === n ? 'true' : 'false',
      'aria-label': `${n} star${n > 1 ? 's' : ''}`,
      onclick: () => save(r, { rating: r.rating === n ? null : n }, null),
    }, '★')));

  const want = scaleFor.get(r.id) ?? r.servings;
  const factor = r.servings && want ? want / r.servings : 1;
  const servingsControl = r.servings ? h('div.scaler', { 'aria-label': 'Servings' },
    h('button.icon.small', { 'aria-label': 'Fewer servings', onclick: () => setServings(r, Math.max(1, want - 1)) }, '−'),
    h('span', `${want} serving${want === 1 ? '' : 's'}`),
    h('button.icon.small', { 'aria-label': 'More servings', onclick: () => setServings(r, Math.min(100, want + 1)) }, '+'),
    want !== r.servings ? h('button.link.small', { onclick: () => setServings(r, r.servings) }, 'Reset') : null) : null;

  const notes = h('textarea.notes', { rows: 4, placeholder: 'Your notes', value: r.notes || '', 'data-keep': 'notes' });
  const notesBtn = h('button.btn.small', { onclick: () => save(r, { notes: notes.value }, 'Notes saved') }, 'Save notes');

  add(main, 
    h('p.crumb', h('a', { href: '#/box' }, '← Recipe box')),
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
          h('div.row.wrap',
            h('button.btn', { class: r.favorite ? 'on' : 'ghost', 'aria-pressed': r.favorite ? 'true' : 'false',
              onclick: () => save(r, { favorite: !r.favorite }, null) }, r.favorite ? '♥ Favorite' : '♡ Favorite'),
            stars),
          h('div.row.wrap',
            (r.steps || []).length ? h('button.btn', { onclick: () => cookMode(r, factor) }, 'Cook mode') : null,
            inFamilySpace() ? h('button.btn.ghost', { onclick: () => soundsGood(r) }, '👍 Sounds good') : null,
            h('button.btn', { onclick: () => planRecipeDialog(r) }, 'Add to meal plan'),
            h('button.btn.ghost', { onclick: () => addRecipeToGrocery(r) }, 'Add to grocery list'),
            h('button.btn.ghost', { onclick: () => { location.hash = `#/cookbook?recipe=${encodeURIComponent(r.id)}`; } },
              'Save as PDF'),
            h('button.btn.ghost', { onclick: () => editDialog(r) }, 'Edit'),
            h('button.btn.ghost.danger-text', { onclick: () => remove(r) }, 'Delete')))),
      recipeBody(r, factor, servingsControl),
      h('section.notes-box', h('h2', 'Notes'), notes, h('div.row.end', notesBtn)),
      r.cookedCount ? h('p.muted', `Made ${r.cookedCount} time${r.cookedCount > 1 ? 's' : ''}.`) : null));
}

/** Servings chosen on this page, per recipe (display only; the recipe's own servings don't change). */
const scaleFor = new Map();
function setServings(r, n) {
  scaleFor.set(r.id, n);
  dispatchEvent(new HashChangeEvent('hashchange'));
}

/** Everything the app lets you edit, in one form. Unchanged ingredient and step lines keep their original objects. */
async function editDialog(r) {
  const res = await dialog('Edit recipe', (close) => {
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
  if (res) save(r, res);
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
/** Family: wish for this recipe (it shows in everyone's Meal wishes, with a snapshot so anyone can plan it). */
async function soundsGood(r) {
  const already = [...state.wishes.values()].some((w) => w.recipeId === r.id && w.wishedBy === uid() && w.plannedFor == null);
  if (already) { toast("Already on the family's meal wishes."); return; }
  try {
    const snapshot = recipeSnapshot(r, await photoUrlOf(r).catch(() => null));
    const me = state.family?.members?.[uid()]?.name || state.user?.displayName?.split(' ')[0] || 'Someone';
    await shareRecipe(familySpaceId(), r.id, snapshot, uid());
    await createDoc(space(), 'mealWishes', newWishFields({ recipeId: r.id, title: r.title, uid: uid(), name: me, now: Date.now() }));
    toast(`Added ${r.title} to the family's meal wishes`);
  } catch {
    toast("Couldn't add the wish. Check your connection.");
  }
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
