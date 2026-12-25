// One recipe: read it, mark favourite, rate, edit notes and title, plan it, delete it. No "Add to grocery list" here
// (Todd, 2026-11-30): the list comes from the meal plan.
// 2026-12-02 (app/website parity, Todd: "everything from your findings is approved to build"): Show simplified / Show
// original, tick off ingredients, Metric units, "Your Avg", "I made this", Share, Add tags, Copy to… on your own
// recipe, the app's full editor (photo, Source, Total, Notes, tag chips), all as the app's RecipeScreen does them.
// 2026-12-02 (Todd: "AI features should come to the website"): Simplify and standardize, Standardize ingredients and
// Adapt to my preferences, where the app has them (views/recipe_ai.js, views/adapt.js).
import { h, add, letterTile, toast, dialog, confirmDialog } from '../dom.js';
import { EASE_FACES_ON, SOUNDS_GOOD_ON } from '../features.js';
import { state, uid, inFamilyShare, hiddenFeatures, recipeList, pantryDocs, pantryOwner } from '../store.js';
import { photoUrlOf, photoSourcesOf, pushFields, deleteDoc, uploadRecipePhoto } from '../firebase.js';
import {
  amountText, minutesText, totalMinutes, scaleAmount, mergeIngredients, mergeSteps, ingredientsToText, stepsToText,
  webLink, averageMakeMinutes, parseMakeMinutes, makeAverageFields, addMakeFields,
} from '../model.js';
import {
  shareTextOf, hasTag, withTag, boxTagsOf, shownSteps, hasSimplified, madeItMessage, drawFields, sourceLinkOf, unitSystem,
} from '../recipe_page.js';
import { IngredientFormatter } from '@coquina/core-src/units/units';
import { displayFull } from '@coquina/core-src/model/units';
import { ingredientFromJson } from '@coquina/core-src/model/models';
import { splitIngredients, isOn, isOptional, setOn, withOptional, OPTIONAL_HEADING } from '../optional_ingredients.js';
import { planRecipeDialog } from './plan.js';
import { soundsGood, showMenu } from './recipe_menu.js';
import { copyDestinations, pickDestination, shareOwnToGroup } from './copy_to.js';
import { addToFamily } from './family_box.js';
import { aiParts } from './recipe_ai.js';
import { inviteFor, clearInvite, INVITE_BUTTON, inviteText, inviteHint } from '../mealtime.js';

/**
 * One ingredient as shown: the app's IngredientFormatter (scaled, in the chosen units, US kitchen fractions or metric
 * decimals), in this browser's units (Account > Metric units) unless [system] is given. A line the core can't read
 * shows as the website always showed it.
 */
export function ingredientLine(i, factor = 1, system = unitSystem()) {
  try {
    return displayFull(IngredientFormatter.display(ingredientFromJson(i), factor, system));
  } catch {
    const amt = amountText(scaleAmount(i.amount, factor), i.unit, i.unitText);
    if (!amt) return i.raw || i.name;
    const rest = [i.name || i.raw, i.note].filter(Boolean).join(', ');
    return `${amt} ${rest}`;
  }
}

/**
 * Ingredients and steps, grouped by their section headings. Shared with the cookbook. On the recipe page ([page]):
 * tap an ingredient to tick it off while reading (the app's ticked set, kept while the page is open), and, when the
 * recipe has simplified steps, Show simplified / Show original above the steps.
 */
export function recipeBody(r, factor = 1, servingsControl = null, page = null) {
  const ings = [];
  let sec;
  // Todd (2026-12-07): optional ingredients under their own heading, each with an on/off switch on the recipe page
  // (the app's RecipeScreen); the stored list keeps its order.
  const { main, optional } = splitIngredients(r.ingredients);
  const row = ({ ingredient: i, index: k }) => {
    const off = !isOn(i);
    const sw = page && isOptional(i) ? h('input.switch.opt-switch', {
      type: 'checkbox', role: 'switch', checked: !off, disabled: !page.canSwitch, 'aria-label': `Use ${i.name || i.raw}`,
      title: page.canSwitch ? '' : 'Only the person who added this recipe can switch these.',
      onclick: (e) => e.stopPropagation(),
      onchange: (e) => { li.classList.toggle('opt-off', !e.currentTarget.checked); page.setOn(k, e.currentTarget.checked); },
    }) : null;
    if (!page) { ings.push(h('li', ingredientLine(i, factor))); return; }
    const on = page.ticked.has(k);
    const li = h('li.ing-tick', {
      class: [on ? 'ticked' : '', off ? 'opt-off' : ''].filter(Boolean).join(' '), role: 'checkbox', tabindex: '0', 'aria-checked': on ? 'true' : 'false',
      onclick: () => toggle(),
      onkeydown: (e) => { if (e.target === li && (e.key === ' ' || e.key === 'Enter')) { e.preventDefault(); toggle(); } },
    }, h('span.tick-box', { 'aria-hidden': 'true' }), h('span.tick-text', ingredientLine(i, factor)), sw);
    const toggle = () => {
      const now = !page.ticked.has(k);
      if (now) page.ticked.add(k); else page.ticked.delete(k);
      li.classList.toggle('ticked', now);
      li.setAttribute('aria-checked', now ? 'true' : 'false');
    };
    ings.push(li);
  };
  for (const x of main) {
    if (x.ingredient.section && x.ingredient.section !== sec) { sec = x.ingredient.section; ings.push(h('li.section', sec)); }
    row(x);
  }
  if (optional.length) {
    ings.push(h('li.section', OPTIONAL_HEADING));
    if (page) ings.push(h('li.opt-hint.muted.small', page.canSwitch ? "Switch off what you'll skip. It stays off the grocery list." : 'Only the person who added this recipe can switch these.'));
    optional.forEach(row);
  }
  const steps = [];
  sec = undefined;
  let n = 0;
  for (const s of shownSteps(r, !!page?.simplified)) {
    if (s.section && s.section !== sec) { sec = s.section; steps.push(h('li.section', { value: null }, sec)); }
    n++;
    steps.push(h('li.step', h('span.num', String(n)), h('div', h('p', s.text), s.detail ? h('p.muted', s.detail) : null)));
  }
  // The app's STEPS header: "Show simplified" / "Show original" (a switch) whenever the recipe has simplified steps and
  // Advanced features are off; with them on, the Simplify and standardize card (views/recipe_ai.js) takes its place.
  const simplifyLink = page && !page.simplifyOn && hasSimplified(r) ? h('button.link.small', {
    type: 'button', role: 'switch', 'aria-checked': page.simplified ? 'true' : 'false', onclick: page.toggleSimplified,
  }, page.simplified ? 'Show original' : 'Show simplified') : null;
  return h('div.recipe-body',
    h('section.ings', h('div.row.between.ings-head', h('h2', 'Ingredients'), servingsControl), page?.ingsExtra || null,
      ings.length ? h('ul.ing-list', ings) : h('p.muted', 'No ingredients.')),
    h('section.steps', h('div.row.between.steps-head', h('h2', 'Steps'), simplifyLink), page?.stepsExtra || null,
      steps.length ? h('ol.step-list', steps) : h('p.muted', 'No steps.')));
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

/** Five faces; the picked one in colour, the others grey. Not rated yet: all five grey (bug hunt 2026-12-03, #21: all
 *  five in colour looked rated). Picking it again clears. */
function easeRow(ease, onPick) {
  return h('div.ease', { role: 'radiogroup', 'aria-label': 'Ease of Cooking' },
    EASE_FACES.map((f, k) => h('button.face', {
      class: ease === k + 1 ? 'on' : '', role: 'radio', 'aria-checked': ease === k + 1 ? 'true' : 'false',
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

/** What the page remembers while it is open (the app keeps these in the screen's state): the ticked ingredients and
 *  Show simplified, for the recipe on screen; another recipe starts afresh. With them the advanced features' own
 *  (views/recipe_ai.js): a Simplify or Standardize under way, their Keep / Undo, and a shared recipe's simplified steps
 *  shown here only ([localSteps], undefined = none). */
const FRESH = () => ({ ticked: new Set(), simplified: false, simplifying: false, undo: null, standardizing: false, stdUndo: null, localSteps: undefined, localIngs: undefined, notesDraft: undefined });
const view = { key: null, ...FRESH() };
function viewFor(key) {
  if (view.key !== key) Object.assign(view, { key, ...FRESH() });
  return view;
}

/**
 * The recipe page, for one of your own ([host] null) or a family box recipe (Todd, 2026-12-01: the same page as your
 * own, with your own voting on it and the family's at the bottom, as the app's RecipeScreen with a SharedRecipeHost).
 * [r] is what to show (for a family recipe: the family's copy with your own marks laid over it). A host:
 *   { back: [href, label], photo: element | null, byline, setMarks(patch), others: null | [{uid, name, rating,
 *     easeRating, favorite}], ratingNote?, canChange, canRemove? (else canChange), canPlan? (else in the family space),
 *     edit(), remove(), removeLabel, actions: [elements], menu?: [[label, icon, run]] (More, as the app's + menu rows) }
 * No Cook mode on the website (Todd, 2026-12-01: "no one is using a laptop to cook"); the app keeps it.
 */
export function recipePage(main, r, host) {
  const back = host?.back || ['#/box', '← Recipe box'];
  const v = viewFor(`${back[0]}|${r.id}`);
  // A shared recipe simplified on this page (views/recipe_ai.js): shown here until the box has it.
  if (host && v.localSteps !== undefined) r = { ...r, simplifiedSteps: v.localSteps };
  if (host && v.localIngs !== undefined) r = { ...r, ingredients: v.localIngs };
  let photo = host?.photo || null;
  if (!photo) {
    const box = h('div.hero-photo', letterTile(r.title));
    // The medium thumbnail (or the original on a large, sharp screen; srcset), not always the original (2026-12-02).
    photoSourcesOf(r, 'page').then((got) => {
      if (!got) return;
      const i = h('img', { src: got.src, srcset: got.srcset, sizes: got.sizes, alt: '', decoding: 'async', referrerpolicy: 'no-referrer' });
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
  // Typed notes are kept in the page's state until they are saved: a redraw (a star, a switch, a change from another
  // device) rebuilds this box, and only the focused field's text is carried over, so a tap elsewhere lost them.
  if (v.notesDraft !== undefined && v.notesDraft.trim() === (r.notes || '').trim()) v.notesDraft = undefined;
  const notes = h('textarea.notes', { rows: 4, placeholder: host ? 'Your notes (only you see these)' : 'Your notes',
    value: v.notesDraft ?? (r.notes || ''), oninput: (e) => { v.notesDraft = e.target.value; },
    'data-keep': host ? 'shared-notes' : 'notes' });
  const notesBtn = h('button.btn.small', { onclick: () => mark({ notes: host ? notes.value.trim() : notes.value }, 'Notes saved') }, 'Save notes');
  const inFamily = inFamilyShare();
  const mayChange = !host || host.canChange;
  const mayRemove = !host || (host.canRemove ?? host.canChange);
  const hidden = hiddenFeatures();
  // Experience hiding Plan: no way onto a plan you can't see.
  const mayPlan = !hidden.has('plan') && (!host || (host.canPlan ?? inFamily));
  // Advanced features (Todd, 2026-12-02: "AI features should come to the website"): Simplify, Standardize, Adapt.
  const ai = aiParts(r, host, v);
  const page = {
    ticked: v.ticked, simplified: v.simplified, advanced: ai.advanced, simplifyOn: ai.simplifyOn, ingsExtra: ai.ings, stepsExtra: ai.steps,
    toggleSimplified: () => { v.simplified = !v.simplified; dispatchEvent(new HashChangeEvent('hashchange')); },
    // Optional ingredients' switches (2026-12-07): saved on the recipe, like its heart; a shared box recipe only by whoever
    // may edit it (the app's saveIngredients), shown here at once.
    canSwitch: !host || (!!host.canChange && typeof host.saveIngredients === 'function'),
    setOn: (k, on) => {
      const next = setOn(Array.isArray(r.ingredients) ? r.ingredients : [], k, on);
      if (!host) { save(r, { ingredients: next }, null); return; }
      v.localIngs = next;
      host.saveIngredients(next).then((m) => m && toast(m));
    },
  };
  // Todd (2026-11-30, app): "Your Avg 30 min" under the recipe's own times, nothing before the first timed cook.
  const avg = averageMakeMinutes(r);
  // Todd (2026-12-06): "edit the part where it tells how long": your own recipe's time is a button (the app's tap on
  // Your Avg); before any timed cook, "Set your time". On a family or group recipe it is your own time there, kept in
  // your marks (Todd's "yes", 2026-12-06; firestore.rules sharedMarkOk), as in the app.
  const timeHere = host ? { now: () => r, write: (f, done) => host.setMarks(f, done) }
    : state.recipes.has(r.id) ? { now: () => state.recipes.get(r.id) || r, write: (f, done) => save(state.recipes.get(r.id) || r, f, done) }
    : null;
  const ownTime = !!timeHere;
  const edit = mayChange ? (now = r) => (host ? host.edit() : editDialog(now)) : null;
  const sourceName = typeof r.sourceName === 'string' ? r.sourceName.trim() : '';
  const link = sourceLinkOf(r);
  // Security review (1.0.38): only an http(s) address becomes a link (a shared or family recipe's sourceUrl is someone
  // else's text), and a malformed one no longer throws and blanks the whole page.
  const sourceLine = sourceName
    ? h('p.muted', 'From ', link ? h('a', { href: link, target: '_blank', rel: 'noopener noreferrer' }, sourceName) : sourceName)
    : webLink(r.sourceUrl) ? h('p.muted', 'From ', h('a', { href: webLink(r.sourceUrl).href, target: '_blank',
      rel: 'noopener noreferrer' }, webLink(r.sourceUrl).hostname)) : null;

  // Your own recipe's Copy to… (the app's + menu, Todd 2026-12-01): the family box, friend groups and Cooking Classes.
  const copyBtn = !host && copyDestinations('mine').length
    ? h('button.btn.ghost', { type: 'button', onclick: () => copyOwn(r, copyBtn) }, 'Copy to…') : null;
  // The rest of the app's + menu, in its order: Share, Add tags (your own), a shared box's own rows (Report, Block), and
  // last Adapt to my preferences (your own, with Advanced features on and Adapt not switched off).
  const more = [
    ['Share', '↗', () => shareRecipe(r)],
    host ? null : ['Add tags', '🏷', () => tagsSheet(r.id)],
    ...(host?.menu || []),
    ...ai.more,
  ].filter(Boolean);
  const moreBtn = h('button.btn.ghost', {
    type: 'button', 'aria-haspopup': 'menu', title: 'More',
    onclick: () => { const b = moreBtn.getBoundingClientRect(); showMenu(more, r.title || 'Recipe', b.left, b.bottom + 4, moreBtn); },
  }, 'More…');

  add(main,
    h('p.crumb', h('a', { href: back[0] }, back[1])),
    cookInvite(),
    h('article.recipe',
      h('header.recipe-head',
        photo,
        h('div.recipe-title',
          h('h1', r.title || 'Untitled'),
          r.description ? h('p.lede', r.description) : null,
          h('p.meta', metaLine(r).join(' · ')),
          avg ? h('p.meta.avg-line', { 'aria-label': `Your average time to make it: ${minutesText(avg)}` },
            h('span', { 'aria-hidden': 'true' }, '⏱ '), 'Your Avg ', h('strong', minutesText(avg)),
            ownTime ? h('button.link.small', { type: 'button', 'aria-label': 'Change your time', onclick: () => makeTimeDialog(timeHere) }, 'Change') : null)
            : ownTime && !hidden.has('madeIt') ? h('p.meta.avg-line', h('span', { 'aria-hidden': 'true' }, '⏱ '),
              h('button.link.small.inline', { type: 'button', onclick: () => makeTimeDialog(timeHere) }, 'Set your time')) : null,
          (r.courses || []).length ? h('p.tags', r.courses.map((c) => h('span.tag', c[0] + c.slice(1).toLowerCase()))) : null,
          (r.tags || []).length ? h('p.tags', r.tags.map((t) => h('span.tag.soft', t))) : null,
          sourceLine,
          host?.byline ? h('p.muted', host.byline) : null,
          // Todd (2026-11-30): "Taste" stars and "Ease of Cooking" faces, as on the phone.
          h('div.marks',
            h('div.mark-row', h('span.mark-label', 'Taste'), starRow(r.rating, (n) => mark({ rating: n }))),
            host?.ratingNote ? h('p.muted.small', host.ratingNote) : null,
            EASE_FACES_ON ? h('div.mark-row', h('span.mark-label', 'Ease of Cooking'), easeRow(r.easeRating, (e) => mark({ easeRating: e }))) : null),
          h('div.row.wrap',
            h('button.btn', { class: r.favorite ? 'on' : 'ghost', 'aria-pressed': r.favorite ? 'true' : 'false',
              onclick: () => mark({ favorite: !r.favorite }) }, r.favorite ? '♥ Favorite' : '♡ Favorite'),
            SOUNDS_GOOD_ON && inFamily ? h('button.btn.ghost', { onclick: () => soundsGood(r) }, '👍 Sounds good') : null,
            // A family recipe isn't in your box, so it goes on the family's plan (with its snapshot), as in the app.
            mayPlan ? h('button.btn', { onclick: () => planRecipeDialog(r) }, 'Add to meal plan') : null,
            ...(host?.actions || []),
            copyBtn,
            host ? null : h('button.btn.ghost', { onclick: () => { location.hash = `#/cookbook?recipe=${encodeURIComponent(r.id)}`; } },
              'Save as PDF'),
            mayChange ? h('button.btn.ghost', { onclick: () => (host ? host.edit() : editDialog(r)) }, 'Edit') : null,
            moreBtn,
            mayRemove ? h('button.btn.ghost.danger-text', { onclick: () => (host ? host.remove() : remove(r)) },
              host ? host.removeLabel : 'Delete') : null))),
      recipeBody(r, factor, servingsControl, page),
      h('section.notes-box', h('h2', 'Notes'), notes, h('div.row.end', notesBtn)),
      host ? othersSection(host.others) : null,
      // The app's actions under the recipe: "I made this" (Experience can hide it), and how many times.
      h('section.made-it',
        hidden.has('madeIt') ? null : h('button.btn.ghost', { type: 'button', onclick: (e) => madeIt(r, e.currentTarget, edit, timeHere) }, 'I made this'),
        r.cookedCount ? h('p.muted', `Made ${r.cookedCount} time${r.cookedCount > 1 ? 's' : ''}.`) : null)));
}

/**
 * Open to the meal I'm about to cook (Todd, 2026-12-02; mealtime_live.js opened this page): "Start cooking" with a ladle
 * that wobbles a few times, then a still highlight (no wobble with prefers-reduced-motion). The app's is its Cook mode
 * button; the website has no Cook mode (Todd, 2026-12-01), so this one takes you to the ingredients.
 */
function cookInvite() {
  const inv = inviteFor(location.hash);
  if (!inv) return null;
  const btn = h('button.btn.cook-invite', {
    type: 'button', class: inv.wobbling ? 'wobble' : null, style: inv.wobbling ? { animationDelay: `${inv.delayMs}ms` } : null,
    'aria-describedby': 'cook-invite-text', title: inviteHint(inv.meal),
    onclick: () => {
      clearInvite();
      bar.remove();
      const ings = document.querySelector('article.recipe section.ings h2');
      if (!ings) return;
      ings.setAttribute('tabindex', '-1');
      ings.scrollIntoView({ block: 'start', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
      ings.focus({ preventScroll: true });
    },
  }, ladleIcon(), INVITE_BUTTON);
  const bar = h('div.cook-invite-bar', { role: 'status' }, btn, h('span#cook-invite-text', inviteText(inv.meal)));
  return bar;
}

/** A ladle, as the app's Cook mode button shows one. */
function ladleIcon() {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('width', '22');
  svg.setAttribute('height', '22');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('class', 'ladle');
  const bowl = document.createElementNS(ns, 'path');
  bowl.setAttribute('d', 'M2.5 12.5h11a5.5 5.5 0 0 1-11 0z');
  bowl.setAttribute('fill', 'currentColor');
  const handle = document.createElementNS(ns, 'path');
  handle.setAttribute('d', 'M13.5 12.5V5.5a2.5 2.5 0 0 1 5 0V7');
  handle.setAttribute('fill', 'none');
  handle.setAttribute('stroke', 'currentColor');
  handle.setAttribute('stroke-width', '2.2');
  handle.setAttribute('stroke-linecap', 'round');
  svg.append(bowl, handle);
  return svg;
}

/** Todd (2026-12-01): everyone else's stars, faces and hearts at the bottom of a family recipe (notes never shared). */
function othersSection(others) {
  const head = h('h2', 'Everyone else');
  if (others == null) return h('section.others', head, h('p.muted', 'Loading everyone’s votes…'));
  if (!others.length) return h('section.others', head, h('p.muted', 'Nobody else has rated it yet.'));
  return h('section.others', head,
    h('ul.plain.others-list', others.map((p) => h('li.mark-row',
      h('span.others-name', p.name),
      p.rating ? h('span.stars', { 'aria-label': `${p.rating} of 5 stars` }, '★'.repeat(p.rating), h('span.dim', '★'.repeat(5 - p.rating))) : null,
      EASE_FACES_ON && p.easeRating ? easeFace(p.easeRating) : null,
      p.favorite ? h('span.fav', { title: 'A favorite', 'aria-label': 'A favorite' }, '♥') : null))));
}

/** Servings chosen on this page, per recipe (display only; the recipe's own servings don't change). */
const scaleFor = new Map();
function setServings(r, n) {
  scaleFor.set(r.id, n);
  dispatchEvent(new HashChangeEvent('hashchange'));
}

// ------------------------------------------------------------------------------------------------ I made this

/**
 * The app's logCook: one more time made on your own recipe (cookedCount; the app keeps the cook itself only on the
 * phone, and a users/{uid}/cooks doc only for a cook with a photo), and the pantry the Pantry page shows (yours, or
 * the family's) drawn down by the core's PantryDraw. On a shared recipe only the pantry moves, as in the app.
 */
async function madeIt(r, btn, edit, time) {
  if (btn) btn.disabled = true;
  try {
    const own = state.recipes.get(r.id);
    const now = Date.now();
    if (own) await pushFields(uid(), 'recipes', r.id, { cookedCount: (Number(own.cookedCount) || 0) + 1, updatedAt: now });
    let drawn = 0;
    try {
      const { pantryUses } = await import('../made_it.js');
      const owner = pantryOwner();
      const uses = pantryUses(r, pantryDocs(), now);
      for (const u of uses) await pushFields(owner, 'pantry', u.after.id, drawFields(u.before, u.after));
      drawn = uses.length;
    } catch {
      // the pantry stays as it was; the cook is still logged
    }
    afterMadeIt(r, madeItMessage(drawn), time, edit);
  } catch (e) {
    if (!e?.handled) toast("Couldn't save. Check your connection and try again.");
  } finally {
    if (btn?.isConnected) btn.disabled = false;
  }
}

/**
 * Todd (2026-12-06): "prompts you to edit the recipe when you click ... I made it". The app's after-cook sheet: how long
 * it took (one more timed cook in Your Avg, MakeTime.add; on a family or group recipe, your own marks) and Edit recipe.
 * Esc or a click outside leaves it without saving a time. [time]: {now, write}, or null where no time is kept.
 */
async function afterMadeIt(r, message, time, edit) {
  const own = !!time;
  if (!own && !edit) return toast(message);
  const input = own ? h('input.min-input', { type: 'number', min: '1', max: '720', step: '1', inputmode: 'numeric',
    placeholder: '—', 'aria-label': 'How long it took, in minutes' }) : null;
  const res = await dialog(message, (close) => h('div',
    own ? h('div.row', h('label', { for: 'made-min' }, 'How long it took'), Object.assign(input, { id: 'made-min' }), h('span', 'min')) : null,
    edit ? h('p.muted', 'Anything to change in the recipe for next time?') : null,
    h('div.row.end',
      h('button.btn.ghost', { type: 'button', onclick: () => close('done') }, edit ? 'Not now' : 'Done'),
      edit ? h('button.btn', { type: 'button', onclick: () => close('edit') }, 'Edit recipe') : null)));
  if (!res) return;
  const minutes = own ? parseMakeMinutes(input.value) : null;
  if (minutes != null) await time.write(addMakeFields(time.now(), minutes), 'Time saved');
  if (res === 'edit') edit(state.recipes.get(r.id) || r);
}

/** Todd (2026-12-06): your time to make it, set by hand (the app's Your Avg sheet, MakeTime.setAverage). */
async function makeTimeDialog(time) {
  const avg = averageMakeMinutes(time.now());
  const input = h('input.min-input#make-min', { type: 'number', min: '1', max: '720', step: '1', inputmode: 'numeric',
    value: avg ?? '', placeholder: '—', 'aria-label': 'Your time, in minutes' });
  const res = await dialog('Your time to make it', (close) => h('div',
    h('div.row', h('label', { for: 'make-min' }, 'Your time'), input, h('span', 'min')),
    h('p.muted', 'Cooks you time in the app still count toward it.'),
    h('div.row.end',
      avg ? h('button.btn.ghost', { type: 'button', onclick: () => close({ minutes: null }) }, 'Clear') : null,
      h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'),
      h('button.btn', { type: 'button', onclick: () => close({ minutes: parseMakeMinutes(input.value) }) }, 'Save'))));
  if (!res) return;
  time.write(makeAverageFields(time.now(), res.minutes), res.minutes == null ? 'Time cleared' : 'Time saved');
}

// ------------------------------------------------------------------------------------------------ Share

/** The app's Share (+ menu): the system share sheet where the browser has one, else copied to paste anywhere. */
async function shareRecipe(r) {
  const text = shareTextOf(r);
  if (typeof navigator.share === 'function') {
    try {
      await navigator.share({ title: r.title || 'Recipe', text });
      return;
    } catch (e) {
      if (e?.name === 'AbortError') return; // closed without sharing
    }
  }
  try {
    await navigator.clipboard.writeText(text);
    toast('Copied. Paste it anywhere to share it.');
  } catch {
    // No clipboard either (an old browser, or not allowed): the text, selected, to copy by hand.
    dialog('Share', (close) => {
      const box = h('textarea', { rows: 10, readonly: true, value: text });
      setTimeout(() => { box.focus(); box.select(); });
      return h('div.form', h('p.muted.small', 'Copy this and paste it anywhere.'), box,
        h('div.row.end', h('button.btn', { type: 'button', onclick: () => close(null) }, 'Done')));
    });
  }
}

// ------------------------------------------------------------------------------------------------ Copy to…

/** Your own recipe's Copy to… (the app's copyRecipeTo with own = true): the family box and friend groups through Add
 *  (the owner approves a member's), a Cooking Class gets it shared under the same id. */
async function copyOwn(r, btn) {
  const key = await pickDestination('mine');
  if (!key) return;
  btn.disabled = true;
  btn.textContent = 'Copying…';
  try {
    if (key === 'family' || key.startsWith('friends:')) {
      toast(await addToFamily([r], null, key === 'family' ? null : key.slice('friends:'.length)));
    } else if (key.startsWith('group:')) {
      toast(await shareOwnToGroup(key.slice('group:'.length), r));
    }
  } catch (e) {
    if (!e?.handled) toast("That didn't work. Try again.");
  } finally {
    if (btn.isConnected) { btn.disabled = false; btn.textContent = 'Copy to…'; }
  }
}

// ------------------------------------------------------------------------------------------------ tags

/** Tag chips (tap one to take it off) and a box to type a new one, as the app's editor and Add tags sheet. */
function tagChips(tags, onChange) {
  return tags.length
    ? h('div.chips.small.tag-chips', tags.map((x) => h('button.chip.on', { type: 'button', 'aria-label': `Remove tag ${x}`,
      onclick: () => onChange(tags.filter((y) => y !== x)) }, `${x} ✕`)))
    : h('p.muted.small', 'No tags yet.');
}

function tagInput(onAdd, withButton) {
  const input = h('input', { placeholder: 'Add a tag', 'aria-label': 'Add a tag', enterkeyhint: 'done',
    onkeydown: (e) => { if (e.key === 'Enter') { e.preventDefault(); go(); } } });
  const go = () => { const v = input.value; input.value = ''; onAdd(v); input.focus(); };
  return h('div.row.tag-add', input, withButton ? h('button.btn.ghost.small', { type: 'button', onclick: go }, 'Add') : null);
}

/** The app's "Add tags" sheet (RecipeTags.tsx): the recipe's tags, a box for a new one and the box's other tags; each
 *  tap saves straight away. */
function tagsSheet(id) {
  const all = boxTagsOf(recipeList()); // read once when the sheet opens
  return dialog('Tags', (close) => {
    const body = h('div.form.tags-sheet');
    const current = () => state.recipes.get(id)?.tags || [];
    let tags = [...current()];
    const setTags = (next) => {
      tags = next;
      pushFields(uid(), 'recipes', id, { tags: [...next], updatedAt: Date.now() })
        .catch(() => toast("Couldn't save. Check your connection and try again."));
      draw();
    };
    const input = tagInput((v) => { const next = withTag(tags, v); if (next !== tags) setTags(next); }, true);
    const draw = () => {
      const others = all.filter((x) => !hasTag(tags, x));
      body.replaceChildren(
        h('p.muted.small', 'Use slashes for collections inside collections, like Italian/Pasta/Ravioli (My collection > Collections).'),
        tagChips(tags, setTags),
        input,
        others.length ? h('p.muted.small', 'Your other tags') : null,
        others.length ? h('div.chips.small.other-tags', others.map((x) => h('button.chip', { type: 'button',
          onclick: () => setTags(withTag(tags, x)) }, x))) : null,
        h('div.row.end', h('button.btn', { type: 'button', onclick: () => close(null) }, 'Done')));
    };
    draw();
    return body;
  });
}

// ------------------------------------------------------------------------------------------------ Edit

/** Everything the app lets you edit, in one form. Unchanged ingredient and step lines keep their original objects. */
async function editDialog(r) {
  const res = await editRecipeDialog(r, { own: true });
  if (!res) return;
  const { _photo, ...fields } = res;
  if (_photo instanceof Uint8Array) {
    try {
      fields.photoRef = await uploadRecipePhoto(uid(), r.id, _photo);
      fields.photo = null; // the phones show the backed-up copy (photoRef), as for a photo another phone took
    } catch {
      toast("Couldn't upload the photo. The rest is saved; try the photo again.");
    }
  } else if (_photo === 'remove') {
    fields.photo = null;
    fields.photoRef = null;
  }
  save(r, fields);
}

/**
 * The edit form, in the app's order (its Check screen): photo, Title, Source, About this recipe, Prep, Cook, Total,
 * Serves, meals, Ingredients, Steps, Notes, Tags. Resolves to the changed fields, or null. Also edits a family recipe
 * (family_box.js) and your own recipe shared to a group (group_recipe.js); like the app's family edit, those have no
 * photo and no notes (notes are each person's own). [own]: your own recipe (photo and notes too); a new photo comes
 * back as `_photo` (JPEG bytes) or 'remove', for the caller to upload.
 */
export function editRecipeDialog(r, { own = false } = {}) {
  return dialog('Edit recipe', (close) => {
    const title = h('input', { value: r.title || '', maxlength: 200, required: true });
    const source = h('input', { value: r.sourceName || '' });
    const desc = h('textarea', { rows: 2, value: r.description || '' });
    const num = (v) => h('input', { type: 'number', min: 0, max: 10000, inputmode: 'numeric', value: v ?? '' });
    const prep = num(r.prepMinutes);
    const cook = num(r.cookMinutes);
    const total = num(r.totalMinutes);
    const servings = num(r.servings);
    // Todd (2026-12-07): the Optional section has its own box; move a line between the boxes to change it.
    const split = splitIngredients(r.ingredients);
    const mainText = ingredientsToText(split.main.map((x) => x.ingredient));
    const optText = ingredientsToText(split.optional.map((x) => x.ingredient));
    const ings = h('textarea', { rows: 9, value: mainText });
    const opts = h('textarea', { rows: 3, value: optText });
    const steps = h('textarea', { rows: 9, value: stepsToText(r.steps) });
    const notes = own ? h('textarea', { rows: 3, value: r.notes || '' }) : null;
    const courses = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].map((c) =>
      h('label.check', h('input', { type: 'checkbox', value: c, checked: (r.courses || []).includes(c) }),
        c[0] + c.slice(1).toLowerCase()));
    const lines = (el) => el.value.split('\n').filter((l) => l.trim()).length;
    const ingsLabel = h('span', `Ingredients (${lines(ings)})`);
    const stepsLabel = h('span', `Steps (${lines(steps)})`);
    const optsLabel = h('span', `Optional ingredients (${lines(opts)})`);
    ings.addEventListener('input', () => { ingsLabel.textContent = `Ingredients (${lines(ings)})`; });
    opts.addEventListener('input', () => { optsLabel.textContent = `Optional ingredients (${lines(opts)})`; });
    steps.addEventListener('input', () => { stepsLabel.textContent = `Steps (${lines(steps)})`; });
    const error = h('p.error-text', { role: 'alert' });

    let tags = [...(r.tags || [])];
    const tagsHost = h('div');
    const drawTags = () => tagsHost.replaceChildren(tagChips(tags, (next) => { tags = next; drawTags(); }));
    drawTags();
    const tagBox = tagInput((v) => { tags = withTag(tags, v); drawTags(); }, false);

    // The photo (your own recipe; the app's Add a photo / Change photo / Remove photo).
    let photo; // undefined = unchanged, Uint8Array = new, 'remove'
    const photoSection = own && !state.browserSaving ? photoPicker(r, (p) => { photo = p; }) : null;

    const int = (el) => { const v = parseInt(el.value, 10); return Number.isInteger(v) && v > 0 ? v : null; };
    return h('form.form', {
      onsubmit: (e) => {
        e.preventDefault();
        const t = title.value.trim();
        if (!t) { error.textContent = 'Give it a title.'; return; }
        // A meal from memory (2026-12-24) never had any: it can be edited and stay just a name.
        const nameOnly = !(r.ingredients || []).length && !(r.steps || []).length;
        if (!nameOnly && !ings.value.trim() && !opts.value.trim() && !steps.value.trim()) { error.textContent = 'Add an ingredient or a step.'; return; }
        const src = source.value.trim();
        const out = {
          title: t,
          sourceName: src === '' ? null : src,
          description: desc.value.trim(),
          prepMinutes: int(prep), cookMinutes: int(cook), totalMinutes: int(total), servings: int(servings),
          tags: [...tags],
          courses: courses.map((l) => l.querySelector('input')).filter((i) => i.checked).map((i) => i.value),
        };
        if (notes) out.notes = notes.value.trim();
        // Only send the lists when their text really changed, so the app's own parsing is never disturbed.
        if (ings.value.trim() !== mainText.trim() || opts.value.trim() !== optText.trim()) {
          // Unchanged lines keep their objects (and an optional one its on/off); a moved line changes section.
          out.ingredients = [
            ...mergeIngredients(r.ingredients, ings.value).map((i) => withOptional(i, false)),
            ...mergeIngredients(r.ingredients, opts.value).map((i) => withOptional(i, true)),
          ];
        }
        if (steps.value.trim() !== stepsToText(r.steps).trim()) {
          out.steps = mergeSteps(r.steps, steps.value);
          out.simplifiedSteps = null; // a simplified version of the old steps would no longer match
        }
        if (photo !== undefined) out._photo = photo;
        close(out);
      },
    },
    photoSection,
    h('label', 'Title', title),
    h('label', 'Source', source),
    h('label', 'About this recipe', desc),
    h('div.row.wrap.edit-times', h('label', 'Prep', prep), h('label', 'Cook', cook), h('label', 'Total', total), h('label', 'Serves', servings)),
    h('p.muted.small', 'Times are in minutes.'),
    h('fieldset', h('legend', 'Meals'), h('div.row.wrap', courses)),
    h('label', ingsLabel, ings),
    h('label', optsLabel, opts),
    h('label', stepsLabel, steps),
    h('p.muted.small', 'A line ending in ":" starts an ingredient section; "## Name" starts a step section.'),
    notes ? h('label', 'Notes', notes) : null,
    h('fieldset', h('legend', 'Tags'), tagsHost, tagBox),
    error,
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'),
      h('button.btn', { type: 'submit' }, 'Save changes')));
  }, { wide: true });
}

/** Add a photo / Change photo / Remove photo, with a preview; [onPick] gets JPEG bytes, or 'remove'. */
function photoPicker(r, onPick) {
  const tile = h('div.edit-photo', letterTile(r.title));
  let has = !!(r.photo || r.photoRef);
  photoUrlOf(r).then((url) => { if (url) tile.replaceChildren(h('img', { src: url, alt: '', referrerpolicy: 'no-referrer' })); });
  const file = h('input', { type: 'file', accept: 'image/*', hidden: true, 'aria-hidden': 'true', tabindex: '-1' });
  const pickBtn = h('button.btn.ghost.small', { type: 'button', onclick: () => file.click() });
  const removeBtn = h('button.btn.ghost.small', { type: 'button', onclick: () => {
    onPick('remove');
    has = false;
    tile.replaceChildren(letterTile(r.title));
    labels();
  } }, 'Remove photo');
  const labels = () => {
    pickBtn.textContent = has ? 'Change photo' : 'Add a photo';
    removeBtn.hidden = !has;
  };
  file.addEventListener('change', async () => {
    const f = file.files?.[0];
    file.value = '';
    if (!f) return;
    pickBtn.disabled = true;
    pickBtn.textContent = 'Adding photo…';
    const { encodeRecipePhoto } = await import('../photo_encode.js');
    const bytes = await encodeRecipePhoto(f);
    pickBtn.disabled = false;
    if (!bytes) {
      labels();
      toast("That picture can't be used. Try a JPEG or PNG photo.");
      return;
    }
    onPick(bytes);
    has = true;
    const url = URL.createObjectURL(new Blob([bytes], { type: 'image/jpeg' }));
    const img = h('img', { src: url, alt: '' });
    img.onload = () => URL.revokeObjectURL(url);
    tile.replaceChildren(img);
    labels();
  });
  labels();
  return h('div.row.edit-photo-row', tile, h('div.edit-photo-buttons', pickBtn, removeBtn, file));
}

async function remove(r) {
  const ok = await confirmDialog('Delete this recipe?', `"${r.title}" goes from your recipe box on every device.`,
    'Delete', true);
  if (!ok) return;
  // A delete that failed stays on the recipe and says so: it used to go on to "Recipe deleted" as well.
  try {
    await deleteDoc(uid(), 'recipes', r.id);
  } catch {
    toast("Couldn't delete. Try again.");
    return;
  }
  location.hash = '#/box';
  toast('Recipe deleted', {
    action: 'Undo',
    onAction: () => pushFields(uid(), 'recipes', r.id, { isDeleted: false }),
  });
}
