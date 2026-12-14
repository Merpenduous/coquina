// Meal plan: a month calendar. Drag a meal to another day to move it, drag a recipe from the side list onto a day
// to plan it, or use a day's + and a meal's menu (which also work by touch and keyboard).
import { h, add, clear, toast, dialog, confirmDialog, letterTile } from '../dom.js';
import { SOUNDS_GOOD_ON } from '../features.js';
import { state, uid, recipeList, space, inFamilySpace, familySpaceId, familyShare, hiddenFeatures } from '../store.js';
import { pushFields, createDoc, deleteDoc, photoUrlOf, shareRecipe, watchFoodCourt, readLastCooked } from '../firebase.js';
import {
  SLOTS, epochDayOf, dateOfEpochDay, todayEpochDay, weekdayOf, isoOfEpochDay, epochDayOfIso, newPlanFields, slotOf,
  recipeSnapshot, recipeFromSnapshot,
} from '../model.js';
import { addPlanToGrocery } from './grocery.js';
import { placePills, placeNote } from './box_pills.js';
import { familyBoxTitles, familyBoxTiles, familyBoxRecipe, inFamilyBox } from './family_box.js';
import { planSideRecipes, isBoxTile, quickAddPool } from '../plan_recipes.js';
import { copiedFields } from '../family_box.js';
import { recipeBody, metaLine } from './recipe.js';
import { QUICK_ADD_SLOTS, quickAddRows, quickAddSlot, quickAddLabel, nameEntryBase } from '../quick_add.js';
import { finderState, finderControls, finderResults } from './recipe_filters.js';
import { withRecipeMenu, recipeMoreButton, showMenu } from './recipe_menu.js';
import { onHold } from '../hold.js';
import { holdChoices, holdTitle, movedText, removedText } from '../plan_hold.js';
import {
  FILL_SLOTS, FILL_STEPS, draftWeek, mixLabel, swapPick, removePick, pickKey, whereFree,
} from '../weekfill.js';
import { fromRate, fromWishes, mergeMarks, order, byPeople, people as soundsGoodPeople, marksToRecipes, RATE_ALL, ANYONE } from '../sounds_good.js';

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December'];
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const SLOT_ORDER = Object.fromEntries(SLOTS.map((s, i) => [s.wire, i]));
const SLOT_BY = Object.fromEntries(SLOTS.map((s) => [s.wire, s]));

const t = dateOfEpochDay(todayEpochDay());
// The side list's search, filters and sort: the phone's Recipes screen ones (Todd, 2026-11-30).
const finder = finderState('coquina.planSort');
// The "Week starts on" picker was dropped (Todd, 2026-11-30); a choice already saved in this
// browser is still honoured, otherwise weeks start Sunday.
const ui = { y: t.y, m: t.m, weekStart: Number(localStorage.getItem('coquina.weekStart') || 0), view: null, weekAnchor: null };

export function dayLabel(day, long = false) {
  const { y, m, d } = dateOfEpochDay(day);
  const wd = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'][weekdayOf(day)];
  return long ? `${wd}, ${MONTHS[m - 1]} ${d}, ${y}` : `${wd.slice(0, 3)} ${MONTHS[m - 1].slice(0, 3)} ${d}`;
}

export function entriesByDay() {
  const by = new Map();
  for (const e of state.plan.values()) {
    if (!Number.isInteger(e.epochDay)) continue;
    if (!by.has(e.epochDay)) by.set(e.epochDay, []);
    by.get(e.epochDay).push(e);
  }
  for (const list of by.values()) {
    list.sort((a, b) => SLOT_ORDER[slotOf(a, entryRecipe(a))]
      - SLOT_ORDER[slotOf(b, entryRecipe(b))] || (a.title || '').localeCompare(b.title || ''));
  }
  return by;
}

/** The recipe behind a plan entry: the person's own copy, else the snapshot a family entry carries. */
export function entryRecipe(e) {
  if (!e.recipeId) return null;
  if (state.recipes.has(e.recipeId)) return state.recipes.get(e.recipeId);
  const snap = state.familyRecipes.get(e.recipeId);
  return snap ? recipeFromSnapshot(snap, e.recipeId) : null;
}

/**
 * Fields for a new plan entry: always the personal PlanEntry shape. In a family, the recipe is also shared as a snapshot
 * at families/{fid}/recipes/{recipeId} so everyone can open it (REVISED model, 16:40Z).
 */
export async function planFields(base, recipe) {
  const fid = familySpaceId();
  if (fid && recipe && !recipe.snapshot) {
    const snap = recipeSnapshot(recipe, await photoUrlOf(recipe).catch(() => null));
    await shareRecipe(fid, recipe.id, snap, uid()).catch(() => {});
  }
  return newPlanFields(base);
}
/** Moves a plan entry to another day (and slot): only epochDay / course change, as the phone's swap does. [text]: what
 *  the Undo line says (the hold menu's "Moved to Thursday lunch"; a drag says the day). */
export function moveEntry(e, toDay, toSlot, text = null) {
  const fields = { epochDay: toDay };
  if (toSlot && toSlot !== e.course) fields.course = toSlot;
  if (toDay === e.epochDay && !fields.course) return Promise.resolve();
  return pushFields(space(), 'plan', e.id, fields).then(() => {
    toast(text || `Moved to ${dayLabel(toDay)}`, {
      action: 'Undo',
      onAction: () => pushFields(space(), 'plan', e.id, { epochDay: e.epochDay, ...(fields.course ? { course: e.course ?? null } : {}) }),
    });
  }).catch(() => toast("Couldn't move it. Check your connection."));
}

/** A copy of a planned meal on another day (Ctrl / Option-drag). */
export async function copyEntry(e, day) {
  const base = {
    epochDay: day, kind: e.kind || 'RECIPE', title: e.title || 'Untitled', recipeId: e.recipeId ?? null, servings: e.servings ?? null,
    note: e.note ?? null, makesExtra: !!e.makesExtra, course: e.course ?? null,
  };
  const f = newPlanFields(base);
  return createDoc(space(), 'plan', f).then(() => toast(`Copied to ${dayLabel(day)}`)).catch(() => toast("Couldn't copy it. Check your connection."));
}

export async function planRecipe(r, day, slot) {
  const f = await planFields({ epochDay: day, kind: 'RECIPE', title: r.title || 'Untitled', recipeId: r.id, course: slot }, r);
  return createDoc(space(), 'plan', f).then(() => toast(`${r.title} planned for ${dayLabel(day)}`))
    .catch(() => toast("Couldn't add it. Check your connection."));
}

/** A meal wish onto a day: a family plan entry pointing at the wish's recipe. The wish stays a Sounds good (Todd,
 *  2026-12-02 round 4: planning never takes one off), so nothing is written to it. */
export async function planWish(w, day) {
  const r = state.recipes.get(w.recipeId) || (state.familyRecipes.has(w.recipeId) ? recipeFromSnapshot(state.familyRecipes.get(w.recipeId), w.recipeId) : null);
  const id = await createDoc(space(), 'plan', newPlanFields({
    epochDay: day, kind: 'RECIPE', title: w.title || r?.title || 'Untitled', recipeId: w.recipeId ?? null, course: slotOf({}, r),
  })).catch(() => null);
  if (!id) { toast("Couldn't plan it. Check your connection."); return; }
  toast(`${w.title} planned for ${dayLabel(day)}`);
}

function wishPanel() {
  // Planned ones too (round 4: Sounds good stays until the person changes it; an older build's plannedFor is ignored).
  const open = [...state.wishes.values()].sort((a, b) => (b.wishedAt || 0) - (a.wishedAt || 0));
  return h('section.wishes',
    h('h2', 'Meal wishes'),
    h('p.muted.small', open.length ? 'Drag a wish onto a day to plan it.' : 'Nothing wished for yet. Tap "Sounds good" on a recipe to add one.'),
    h('div.side-list', open.map((w) => h('div.side-item.wish', {
      draggable: 'true', title: 'Drag onto a day',
      ondragstart: (ev) => { ev.dataTransfer.setData('application/x-coquina-wish', w.id); ev.dataTransfer.effectAllowed = 'copy'; },
    }, h('span.grip', '⋮⋮'), h('span', w.title, h('span.wish-by', `  ${w.wishedByName || 'Someone'}`)),
    h('button.icon.small', {
      'aria-label': `Remove the wish for ${w.title}`,
      onclick: () => deleteDoc(familyShare() || space(), 'mealWishes', w.id).catch(() => toast("Couldn't remove it.")),
    }, '×')))));
}

function defaultSlot(r) {
  return slotOf({}, r);
}

function slotSelect(value) {
  return h('select', { 'aria-label': 'Meal' }, SLOTS.map((s) =>
    h('option', { value: s.wire, selected: s.wire === value ? true : null }, s.label)));
}

/** A held recipe card (Todd, 2026-12-02: the app's long press on a Recipes tile): Add to day for the recipe
 *  [load] gives (it may have to be read first, as a family box recipe), unless Experience hides the plan. [touchOnly]:
 *  a card whose right-click already opens the recipe menu (Add to day is its first row). */
export function planOnHold(el, load, { touchOnly = false } = {}) {
  return onHold(el, async () => {
    if (hiddenFeatures().has('plan')) return;
    const r = await Promise.resolve(load()).catch(() => null);
    if (r) planRecipeDialog(r);
    else toast("Couldn't open that recipe. Check your connection.");
  }, { touchOnly });
}

/**
 * A family-box recipe onto the family's plan, by its box id: its snapshot goes up too (planFields), so every member and
 * older apps can open it; if it can't be read now, the entry names it by its box id (the plan opens it in the family box).
 */
async function planBoxRecipe(id, title, day, slot) {
  const whole = await familyBoxRecipe(id).catch(() => null);
  if (whole) return planRecipe(whole, day, slot);
  return createDoc(space(), 'plan', newPlanFields({ epochDay: day, kind: 'RECIPE', title, recipeId: id, course: slot }))
    .then(() => toast(`${title} planned for ${dayLabel(day)}`))
    .catch(() => toast("Couldn't add it. Check your connection."));
}

/** Plans recipe [r] from the plan's Recipes list: one of My box, or (on the family's plan) a family box tile. */
function planListed(r, day, slot) {
  return isBoxTile(r) ? planBoxRecipe(r.id, r.title, day, slot) : planRecipe(r, day, slot);
}

/** "Add to meal plan" from a recipe page (and the + beside a recipe in the plan's Recipes list: [plan] plans it). */
export async function planRecipeDialog(r, plan = planRecipe) {
  const res = await dialog(`Plan ${r.title}`, (close) => {
    const date = h('input', { type: 'date', value: isoOfEpochDay(todayEpochDay()), required: true });
    const slot = slotSelect(defaultSlot(r));
    return h('form.form', {
      onsubmit: (e) => { e.preventDefault(); close({ day: epochDayOfIso(date.value), slot: slot.value }); },
    }, h('label', 'Day', date), h('label', 'Meal', slot),
    h('div.row.end', h('button.btn', { type: 'submit' }, 'Add')));
  });
  if (res && res.day != null) plan(r, res.day, res.slot);
}

/**
 * Quick add (Todd, 2026-12-02; the app's double-tap a day): double-click a day, or its "+ Add". A search box: typing
 * searches recipe names; the FIRST row is always `Add "<typed text>" to <day>` (a meal with no recipe, just its name);
 * Breakfast / Lunch / Dinner / Snack pick the meal (the one double-clicked, else Dinner). Your own plan searches My box; the
 * family's searches the family box and My box (quick_add.js). Leftovers stays at the bottom, as the old day's + had it.
 */
async function quickAdd(day, clicked = null) {
  const familyPlan = inFamilySpace();
  // Asked for on every keystroke, so family box titles that arrive after the dialog opened are found (plan_recipes.js).
  const recipes = () => quickAddPool(recipeList(), familyPlan ? familyBoxTitles() : [], familyPlan);
  const dayName = dayLabel(day, true).split(',')[0];
  const res = await dialog(`Add to ${dayLabel(day, true)}`, (close) => {
    let slot = quickAddSlot(clicked);
    const slots = h('div.chips.small.quick-slots', { role: 'radiogroup', 'aria-label': 'Meal' });
    const drawSlots = () => slots.replaceChildren(...QUICK_ADD_SLOTS.map((w) => h('button.chip', {
      type: 'button', role: 'radio', class: w === slot ? 'on' : '', 'aria-checked': w === slot ? 'true' : 'false',
      onclick: () => { slot = w; drawSlots(); q.focus(); },
    }, SLOT_BY[w].label)));
    const q = h('input.search', { type: 'search', placeholder: 'Search recipes, or type a meal', 'aria-label': 'Search recipes, or type a meal', autofocus: true });
    const list = h('div.pick-list.quick-list', { role: 'listbox', 'aria-label': 'Add to the day' });
    const draw = () => {
      const rows = quickAddRows(q.value, recipes());
      list.replaceChildren(...rows.map((row) => (row.kind === 'name'
        ? h('button.pick.quick-name', { type: 'button', onclick: () => close({ kind: 'NOTE', title: row.title, slot }) }, quickAddLabel(row.title, dayName))
        : h('button.pick', { type: 'button', onclick: () => close({ kind: 'RECIPE', recipe: row.recipe, slot }) },
          row.recipe.title, row.recipe.from === 'family' ? h('span.muted.small.quick-from', ' Family') : null))));
      if (!rows.length) list.append(h('p.muted', 'Type a meal, or the name of a recipe.'));
    };
    q.addEventListener('input', draw);
    q.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && q.value.trim()) { e.preventDefault(); close({ kind: 'NOTE', title: q.value, slot }); }
    });
    drawSlots();
    draw();
    return h('div.form.quick-add', q, slots, list,
      h('div.row.between',
        h('button.btn.ghost.small', { type: 'button', onclick: () => close({ kind: 'LEFTOVERS', title: 'Leftovers', slot }) }, 'Leftovers'),
        h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel')));
  });
  if (!res) return;
  if (res.kind === 'RECIPE') {
    if (res.recipe.from === 'mine') {
      const r = state.recipes.get(res.recipe.id);
      if (r) return planRecipe(r, day, res.slot);
    }
    return planBoxRecipe(res.recipe.id, res.recipe.title, day, res.slot);
  }
  const base = res.kind === 'NOTE' ? nameEntryBase(day, res.title, res.slot) : { epochDay: day, kind: res.kind, title: res.title, course: res.slot };
  createDoc(space(), 'plan', await planFields(base, null))
    .then(() => toast(`${base.title} planned for ${dayLabel(day)}`))
    .catch(() => toast("Couldn't add it. Check your connection."));
}

/** Where a plan entry's recipe opens (Todd, 2026-12-02: the app opens it; the website could not): your own recipe's
 *  page, the family box's page for a recipe in the family box, or the family's snapshot (another member's recipe on
 *  the family's plan). Null when there is none. */
export function entryRecipeHref(e) {
  const id = e?.recipeId;
  if (!id) return null;
  if (state.recipes.has(id)) return `#/recipe/${encodeURIComponent(id)}`;
  if (state.familyId && inFamilyBox(id)) return `#/familybox/${encodeURIComponent(id)}`;
  if (state.familyRecipes.has(id)) return `#/planned/${encodeURIComponent(id)}`;
  return null;
}

/** A recipe someone else put on the family's plan (its snapshot, families/{fid}/recipes): look at it, and Save a copy
 *  to My box, as the app's family recipe page. */
export function renderPlanned(main, id) {
  const snap = state.familyRecipes.get(id);
  const back = h('p.crumb', h('a', { href: '#/plan' }, '← Meal plan'));
  if (!snap) {
    add(main, back, h('div.empty', state.loaded.plan ? 'That recipe is not on the family plan any more.' : 'Loading…'));
    return;
  }
  const r = recipeFromSnapshot(snap, id);
  const save = h('button.btn', { type: 'button', onclick: async () => {
    save.disabled = true;
    try {
      const newId = await createDoc(uid(), 'recipes', copiedFields(r, Date.now(), { tidy: r.tidy || null }));
      toast(`Copied "${r.title}" to My box`, { action: 'Open', onAction: () => { location.hash = `#/recipe/${encodeURIComponent(newId)}`; } });
    } catch {
      save.disabled = false;
      toast("Couldn't save it. Check your connection.");
    }
  } }, 'Save a copy to My box');
  add(main, back,
    h('article.recipe.planned-recipe',
      h('header.recipe-head', h('div.hero-photo', letterTile(r.title)),
        h('div.recipe-title',
          h('h1', r.title || 'Untitled'),
          h('p.meta', metaLine(r).join(' · ')),
          h('p.muted', 'On the family plan. Save a copy to keep it in your own box.'),
          h('div.row', save))),
      recipeBody(r)));
}

/** The plan entries of the days from..to, as the store has them now. */
function rangeEntries(from, to) {
  return [...state.plan.values()].filter((e) => Number.isInteger(e.epochDay) && e.epochDay >= from && e.epochDay <= to);
}

const fillPrefs = () => ({
  percent: FILL_STEPS.includes(Number(localStorage.getItem('coquina.fillPercent'))) && localStorage.getItem('coquina.fillPercent') !== null
    ? Number(localStorage.getItem('coquina.fillPercent')) : 50,
  slots: (localStorage.getItem('coquina.fillSlots') || 'DINNER').split(',').filter((s) => FILL_SLOTS.some(([w]) => w === s)),
  mixed: localStorage.getItem('coquina.fillMixed') === '1',
  // Todd (2026-12-02): "Include Sounds good recipes", on unless turned off in this browser (the app's default too).
  // Simplify #4 (2026-12-07): with Sounds good hidden, the planner picks as if it were off.
  soundsGood: SOUNDS_GOOD_ON && localStorage.getItem('coquina.fillSoundsGood') !== '0',
});

/**
 * Everyone's Sounds good marks (sounds_good.js), each saying who: on the family's plan, the family's meal wishes (most
 * votes first); and the person's own thumbs up in Rate. Family wishes are only loaded on the family's plan here, so on
 * your own plan it is your Rate thumbs up.
 */
function soundsGoodMarks(rateDays) {
  return mergeMarks(inFamilySpace() ? fromWishes([...state.wishes.values()]) : [], fromRate(rateDays, uid() ?? null));
}

/** The people the planner's "Whose Sounds good" offers (You first, then the family by name; never "Anyone"). */
function plannerPeople(marks) {
  const names = new Map();
  for (const w of state.wishes.values()) if (w?.wishedByName) names.set(w.wishedBy, w.wishedByName);
  for (const [id, m] of Object.entries(state.family?.members || {})) if (m?.name) names.set(id, m.name);
  const who = new Map(marks.map((m) => [m.recipeId, new Set(m.by || [])]));
  return soundsGoodPeople(who, uid() ?? null, names).filter((p) => p.uid !== ANYONE);
}

/** The Sounds good recipes in the planner's order (round 4: it rotates), from the people picked (null = everyone's). */
function soundsGoodRecipes(marks, whose, lastCooked = new Map()) {
  const resolve = (id) => state.recipes.get(id) || (state.familyRecipes.has(id) ? recipeFromSnapshot(state.familyRecipes.get(id), id) : null);
  return marksToRecipes(order(byPeople(marks, whose), [...state.plan.values()], lastCooked), resolve);
}

/**
 * Plan my meals (was Fill my week; Todd, 2026-11-30: "like the app", then "make fill my week 'Plan my meals' and then
 * in the pop up give dates you want it to fill"): the phone's own rule, no AI. The dates to fill (default today to
 * the end of the week in view, quick picks This week / Next week / 2 weeks), the favorites/new mix, the meals it
 * fills and Mixed; a preview with Swap and Remove each; Add saves only into slots still empty, and Undo takes them back.
 * Over a range longer than a week a recipe is still never used twice.
 * Todd (2026-12-02): "When you do 'plan my week/month' give an option for including sounds goods": the "Include Sounds
 * good recipes" box (on by default) puts the Sounds good recipes still to try in first, as the app does; off, the
 * planner picks exactly as before. Planning one doesn't take it off the Sounds good list (a general list).
 * Round 4 (Todd, 2026-12-02): it rotates (the ones not planned or cooked since first), and "Whose Sounds good" picks the
 * people ("sounds good filter by people in family or group"): everyone's on the family's plan, yours on your own.
 */
const MAX_RANGE_DAYS = 31;
async function planMeals(weekEnd) {
  const today = todayEpochDay();
  const weekOf = (d) => d - ((weekdayOf(d) - ui.weekStart + 7) % 7);
  const range = { from: today, to: Math.max(today, weekEnd) };
  const prefs = fillPrefs();
  if (!prefs.slots.length) prefs.slots = ['DINNER'];
  const recipes = recipeList();
  let draft = null;
  let rateDays = [];
  // The app's cook log (users/{uid}/cooks): as the app's WeekFill, a recipe cooked in the last 60 days counts as a
  // favorite, and a Sounds good recipe stops being one once cooked. Read once when this opens.
  let lastCooked = new Map();
  let marks = soundsGoodMarks(rateDays);
  // Whose Sounds good, for this plan only: null = the default (everyone's on the family's plan, yours on your own).
  let picked = null;
  const whose = () => picked ?? (inFamilySpace() || !uid() ? null : new Set([uid()]));
  let soundsGood = soundsGoodRecipes(marks, whose(), lastCooked);
  let sgIds = new Set(soundsGood.map((r) => r.id));
  const recount = () => {
    soundsGood = soundsGoodRecipes(marks, whose(), lastCooked);
    sgIds = new Set(soundsGood.map((r) => r.id));
  };
  const fresh = () => {
    draft = draftWeek(prefs.percent, prefs.slots, range.from, today, recipes, rangeEntries(range.from, range.to), lastCooked, Date.now(),
      { mixed: prefs.mixed, to: range.to, soundsGood: prefs.soundsGood ? soundsGood : [] });
  };
  fresh();
  let redraw = null;
  // The app's Rate answers, while this is open (the person's own users/{uid}/foodCourt; read only).
  // Every answer, however old (round 4: Sounds good never expires).
  const stopRate = uid() ? watchFoodCourt(uid(), RATE_ALL, (days) => {
    rateDays = days;
    marks = soundsGoodMarks(rateDays);
    recount();
    fresh();
    redraw?.();
  }) : null;
  if (uid()) {
    readLastCooked(uid()).then((cooked) => {
      if (!cooked.size) return;
      lastCooked = cooked;
      recount();
      fresh();
      redraw?.();
    });
  }
  const res = await dialog('Plan my meals', (close) => {
    const body = h('div.form.fill');
    const draw = () => {
      const chip = (label, on, onclick) => h('button.chip', { type: 'button', class: on ? 'on' : '', 'aria-pressed': on ? 'true' : 'false', onclick }, label);
      const setRange = (from, to) => {
        range.from = Math.max(today, from);
        range.to = Math.min(Math.max(range.from, to), range.from + MAX_RANGE_DAYS - 1);
        fresh(); draw();
      };
      const thisWeek = [today, weekOf(today) + 6];
      const nextWeek = [weekOf(today) + 7, weekOf(today) + 13];
      const twoWeeks = [today, weekOf(today) + 13];
      const isRange = ([a, b]) => range.from === a && range.to === b;
      clear(body,
        h('div.row.wrap.fill-dates',
          h('label', 'From', h('input', {
            type: 'date', value: isoOfEpochDay(range.from), min: isoOfEpochDay(today), 'aria-label': 'From',
            onchange: (e) => { const d = epochDayOfIso(e.target.value); if (d != null) setRange(d, Math.max(d, range.to)); },
          })),
          h('label', 'To', h('input', {
            type: 'date', value: isoOfEpochDay(range.to), min: isoOfEpochDay(range.from), 'aria-label': 'To',
            onchange: (e) => { const d = epochDayOfIso(e.target.value); if (d != null) setRange(range.from, d); },
          }))),
        h('div.chips.small',
          chip('This week', isRange(thisWeek), () => setRange(...thisWeek)),
          chip('Next week', isRange(nextWeek), () => setRange(...nextWeek)),
          chip('2 weeks', isRange(twoWeeks), () => setRange(...twoWeeks))),
        h('p.muted', `${dayLabel(range.from)} to ${dayLabel(range.to)}: ${mixLabel(draft.openNights, prefs.percent, draft.soundsGood)}`),
        h('div.chips.small', FILL_STEPS.map((p) => chip(p === 0 ? 'All new' : p === 100 ? 'All favorites' : `${p}%`, prefs.percent === p, () => {
          prefs.percent = p; localStorage.setItem('coquina.fillPercent', String(p)); fresh(); draw();
        }))),
        h('div.chips.small', FILL_SLOTS.map(([s, label]) => chip(label, prefs.slots.includes(s), () => {
          const next = prefs.slots.includes(s) ? prefs.slots.filter((x) => x !== s) : [...prefs.slots, s];
          prefs.slots = next.length ? next : ['DINNER'];
          localStorage.setItem('coquina.fillSlots', prefs.slots.join(','));
          fresh(); draw();
        }))),
        h('label.check.fill-mixed', h('input', {
          type: 'checkbox', checked: prefs.mixed,
          onchange: (e) => { prefs.mixed = e.target.checked; localStorage.setItem('coquina.fillMixed', prefs.mixed ? '1' : '0'); fresh(); draw(); },
        }), 'Mixed (spread cuisines and proteins)'),
        !SOUNDS_GOOD_ON ? null : h('label.check.fill-sounds-good', h('input', {
          type: 'checkbox', checked: prefs.soundsGood,
          onchange: (e) => { prefs.soundsGood = e.target.checked; localStorage.setItem('coquina.fillSoundsGood', prefs.soundsGood ? '1' : '0'); fresh(); draw(); },
        }), 'Include Sounds good recipes'),
        !SOUNDS_GOOD_ON ? null : h('p.muted.small', soundsGood.length === 0
          ? (marks.length === 0 ? 'Nothing on your Sounds good list yet. Give recipes a thumbs up in Rate (Recipes tab).'
            : 'Nothing on the Sounds good list from the people picked.')
          : prefs.soundsGood ? `${soundsGood.length} on the Sounds good list. They go in first, the ones not planned lately before the rest.`
            : `${soundsGood.length} on the Sounds good list. Off: they're picked like any other recipe.`),
        whoseChips(chip),
        draft.picks.length
          ? h('div.fill-picks', draft.picks.map((p) => h('div.fill-pick',
            h('div', h('div.muted.small', `${dayLabel(p.epochDay)} · ${FILL_SLOTS.find(([w]) => w === p.slot)[1]}${prefs.soundsGood && sgIds.has(p.recipe.id) ? ' · Sounds good' : ''}`), h('div', p.recipe.title)),
            draft.spare.length ? h('button.link.small', { type: 'button', onclick: () => { draft = swapPick(draft, pickKey(p)); draw(); } }, 'Swap') : null,
            h('button.link.small.muted', { type: 'button', onclick: () => { draft = removePick(draft, pickKey(p)); draw(); } }, 'Remove'))))
          : h('p.muted', draft.openNights === 0 ? 'Every meal on those dates is planned already.' : 'No recipes fit those meals yet.'),
        draft.short > 0 && draft.picks.length ? h('p.muted.small', `Not enough recipes for ${draft.short} more.`) : null,
        h('div.row.end',
          h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'),
          draft.picks.length ? h('button.btn', { type: 'button', onclick: () => close({ picks: draft.picks, from: range.from, to: range.to }) }, `Add ${draft.picks.length}`) : null));
    };
    // Todd (2026-12-02): "sounds good filter by people in family or group", in Plan my week/month too.
    function whoseChips(chip) {
      const ppl = plannerPeople(marks);
      if (!prefs.soundsGood || ppl.length < 2) return null;
      const now = whose();
      const all = now === null || ppl.every((p) => now.has(p.uid));
      const setPicked = (next) => { picked = next; recount(); fresh(); draw(); };
      return h('div.fill-whose', h('div.muted.small', 'Whose Sounds good'),
        h('div.chips.small',
          chip('Everyone', all, () => setPicked(all ? new Set(uid() ? [uid()] : []) : new Set(ppl.map((p) => p.uid)))),
          ...ppl.map((p) => chip(p.name, now === null || now.has(p.uid), () => {
            const next = new Set(now ?? ppl.map((x) => x.uid));
            if (next.has(p.uid)) next.delete(p.uid); else next.add(p.uid);
            setPicked(next);
          }))));
    }
    draw();
    redraw = draw;
    return body;
  });
  stopRate?.();
  if (!res) return;
  const free = whereFree(res.picks, rangeEntries(res.from, res.to));
  const ids = [];
  for (const p of free) {
    const f = await planFields({ epochDay: p.epochDay, kind: 'RECIPE', title: p.recipe.title || 'Untitled', recipeId: p.recipe.id, course: p.slot }, p.recipe);
    const id = await createDoc(space(), 'plan', f).catch(() => null);
    if (id) ids.push({ id, epochDay: p.epochDay, course: p.slot });
  }
  if (!ids.length) { toast(free.length ? "Couldn't add them. Check your connection." : 'Those meals were planned in the meantime.'); return; }
  toast(`Added ${ids.length} meal${ids.length === 1 ? '' : 's'}`, {
    action: 'Undo',
    // Like the app's removeIfUnchanged: leave any that were moved since.
    onAction: () => Promise.all(ids.filter(({ id, epochDay, course }) => {
      const e = state.plan.get(id);
      return e && e.epochDay === epochDay && (e.course || 'DINNER') === course;
    }).map(({ id }) => deleteDoc(space(), 'plan', id))).catch(() => toast("Couldn't undo it.")),
  });
}

/**
 * Clicking a meal (Todd, 2026-11-27): just the four meal buttons; a tap changes the meal at once. Moving to another
 * day is by dragging. A small × removes it (with Undo).
 */
let openPop = null;
function closePop() {
  if (!openPop) return;
  openPop.remove();
  document.removeEventListener('pointerdown', onOutside, true);
  document.removeEventListener('keydown', onKey, true);
  openPop = null;
}
function onOutside(ev) { if (openPop && !openPop.contains(ev.target)) closePop(); }
function onKey(ev) { if (ev.key === 'Escape') closePop(); }

function coursePopover(e, anchor) {
  closePop();
  const r = entryRecipe(e);
  const current = slotOf(e, r);
  const open = entryRecipeHref(e);
  const pop = h('div.course-pop', { role: 'dialog', 'aria-label': `Meal for ${e.title}` },
    // Open the recipe from the plan, as the app does (2026-12-02).
    open ? h('a.btn.small.pop-open', { href: open, onclick: () => closePop() }, 'Open recipe') : null,
    SLOTS.map((s) => h('button.course-btn', {
      class: `slot-${s.wire.toLowerCase()} ${s.wire === current ? 'on' : ''}`, 'aria-pressed': s.wire === current ? 'true' : 'false',
      onclick: () => {
        closePop();
        if (s.wire === current) return;
        pushFields(space(), 'plan', e.id, { course: s.wire }).catch(() => toast("Couldn't change it. Check your connection."));
      },
    }, s.label)),
    h('button.icon.small.pop-remove', {
      'aria-label': `Remove ${e.title} from the plan`, title: 'Remove',
      onclick: () => {
        closePop();
        removeEntry(e);
      },
    }, '×'));
  document.body.append(pop);
  const a = anchor.getBoundingClientRect();
  const w = pop.offsetWidth;
  pop.style.left = `${Math.max(8, Math.min(a.left + scrollX, scrollX + innerWidth - w - 8))}px`;
  pop.style.top = `${a.bottom + scrollY + 4}px`;
  openPop = pop;
  pop.querySelector('.course-btn.on, .course-btn')?.focus();
  setTimeout(() => {
    document.addEventListener('pointerdown', onOutside, true);
    document.addEventListener('keydown', onKey, true);
  });
}
/** Takes a meal off the plan, with "Removed Tuesday dinner · Undo" (Undo brings back the same entry: the document
 *  keeps its fields, only isDeleted goes back, so the family's plan gets it back too). */
function removeEntry(e) {
  const text = removedText(e.epochDay, slotOf(e, entryRecipe(e)));
  return deleteDoc(space(), 'plan', e.id).then(() => toast(text, {
    action: 'Undo', onAction: () => pushFields(space(), 'plan', e.id, { isDeleted: false }).catch(() => toast("Couldn't put it back.")),
  })).catch(() => toast("Couldn't remove it."));
}

/** The hold menu's Move to another day: Add to day's picker for this meal; only its day and meal change. */
async function moveEntryDialog(e) {
  const current = slotOf(e, entryRecipe(e));
  const res = await dialog('Move to another day', (close) => {
    const date = h('input', { type: 'date', value: isoOfEpochDay(e.epochDay), required: true });
    const slot = slotSelect(current);
    return h('form.form', {
      onsubmit: (ev) => { ev.preventDefault(); close({ day: epochDayOfIso(date.value), slot: slot.value }); },
    }, h('p.muted', e.title || 'Untitled'), h('label', 'Day', date), h('label', 'Meal', slot),
    h('div.row.end', h('button.btn', { type: 'submit' }, 'Move')));
  });
  if (!res || res.day == null || (res.day === e.epochDay && res.slot === current)) return;
  moveEntry({ ...e, course: current }, res.day, res.slot, movedText(res.day, res.slot));
}

/**
 * The hold menu (Todd, 2026-12-02, the app's long press on a planned meal): a long press on a touch screen, a
 * right-click, the menu key or Shift+F10 on a meal. Open recipe (not for a meal planned by name only), Move to another
 * day, Remove (with Undo). A click still opens the meal buttons, as before.
 */
function entryMenu(e, { x, y }, from) {
  closePop();
  const href = entryRecipeHref(e);
  const run = {
    open: () => { if (href) location.hash = href.replace(/^#/, ''); },
    move: () => moveEntryDialog(e),
    remove: () => removeEntry(e),
  };
  const icons = { open: '📖', move: '📅', remove: '✕' };
  const rows = holdChoices({ recipeId: href ? e.recipeId : null }).map(([a, label]) => [label, icons[a], run[a]]);
  const title = holdTitle(e.epochDay, slotOf(e, entryRecipe(e)), e.title || 'Untitled');
  showMenu(rows, title, x, y, from, from, title);
}

/**
 * Ctrl-click (Cmd on a Mac) selection (Todd, 2026-11-30): Ctrl-click a day to select all its meals, more days to add
 * them; Ctrl-click a meal to select just it, or to take it out when its day is selected. Then "Add to grocery list".
 * A plain click does what it always did. Esc or Clear empties the selection.
 */
const sel = { days: new Set(), meals: new Set(), off: new Set() };
let selMain = null;
const multiKey = (ev) => ev.ctrlKey || ev.metaKey;
const isSelected = (e) => !sel.off.has(e.id) && (sel.meals.has(e.id) || sel.days.has(e.epochDay));
export function selectedEntries() {
  return [...state.plan.values()].filter((e) => Number.isInteger(e.epochDay) && isSelected(e))
    .sort((a, b) => a.epochDay - b.epochDay || SLOT_ORDER[slotOf(a, entryRecipe(a))] - SLOT_ORDER[slotOf(b, entryRecipe(b))]);
}
function clearSelection() {
  sel.days.clear(); sel.meals.clear(); sel.off.clear();
  if (selMain && document.contains(selMain)) rerender(selMain);
}
function toggleDay(day) {
  if (sel.days.has(day)) {
    sel.days.delete(day);
    for (const e of state.plan.values()) if (e.epochDay === day) { sel.meals.delete(e.id); sel.off.delete(e.id); }
  } else {
    sel.days.add(day);
    for (const e of state.plan.values()) if (e.epochDay === day) sel.off.delete(e.id);
  }
}
function toggleMeal(e) {
  if (isSelected(e)) {
    sel.meals.delete(e.id);
    if (sel.days.has(e.epochDay)) sel.off.add(e.id);
  } else {
    sel.off.delete(e.id);
    if (!sel.days.has(e.epochDay)) sel.meals.add(e.id);
  }
}
document.addEventListener('keydown', (ev) => {
  if (ev.key !== 'Escape' || document.querySelector('dialog[open]') || openPop) return;
  if (sel.days.size || sel.meals.size) clearSelection();
}, true); // capture, ahead of the meal menu's own Esc, so one Esc closes only that menu

function chip(e) {
  const r = entryRecipe(e);
  const s = SLOT_BY[slotOf(e, r)];
  const el = h('button.meal', {
    class: `slot-${s.wire.toLowerCase()} kind-${(e.kind || 'RECIPE').toLowerCase()}${isSelected(e) ? ' selected' : ''}`,
    'aria-pressed': isSelected(e) ? 'true' : null,
    draggable: 'true', title: `${s.label}: ${e.title}`,
    ondragstart: (ev) => {
      ev.dataTransfer.setData('application/x-coquina-plan', e.id);
      ev.dataTransfer.effectAllowed = 'move';
      ev.currentTarget.classList.add('dragging');
    },
    ondragend: (ev) => ev.currentTarget.classList.remove('dragging'),
    onclick: (ev) => {
      if (multiKey(ev)) {
        ev.preventDefault();
        ev.stopPropagation();
        toggleMeal(e);
        if (selMain) rerender(selMain);
        return;
      }
      coursePopover(e, ev.currentTarget);
    },
    'aria-haspopup': 'menu',
    'aria-description': 'Menu key or Shift+F10 for Open recipe, Move to another day and Remove',
  }, h('span.slot', s.short), h('span.meal-title', e.title || 'Untitled'));
  return onHold(el, (at) => entryMenu(e, at, el));
}

function dropTarget(cell, day) {
  cell.addEventListener('dragover', (ev) => {
    const types = ev.dataTransfer.types;
    if (types.includes('application/x-coquina-plan') || types.includes('application/x-coquina-recipe') || types.includes('application/x-coquina-wish')) {
      ev.preventDefault();
      ev.dataTransfer.dropEffect = types.includes('application/x-coquina-plan') && !(ev.ctrlKey || ev.altKey || ev.metaKey) ? 'move' : 'copy';
      cell.classList.add('over');
    }
  });
  cell.addEventListener('dragleave', () => cell.classList.remove('over'));
  cell.addEventListener('drop', (ev) => {
    ev.preventDefault();
    cell.classList.remove('over');
    const pid = ev.dataTransfer.getData('application/x-coquina-plan');
    const rid = ev.dataTransfer.getData('application/x-coquina-recipe');
    const wid = ev.dataTransfer.getData('application/x-coquina-wish');
    if (wid) {
      const w = state.wishes.get(wid);
      if (w) planWish(w, day);
    } else if (pid) {
      const e = state.plan.get(pid);
      if (e && (ev.ctrlKey || ev.altKey || ev.metaKey)) copyEntry(e, day);
      else if (e) moveEntry(e, day, null);
    } else if (rid) {
      // My box's recipe, else (on the family's plan) a family box tile from the Recipes list.
      const r = state.recipes.get(rid) || (inFamilySpace() ? familyBoxTiles().find((x) => x.id === rid) : null);
      if (r) planListed(r, day, defaultSlot(r));
    }
  });
}

/** With a Ctrl-click selection: how many meals and days, Add to grocery list, Clear. Without one: a one-line hint. */
function selectionBar(main) {
  const picked = selectedEntries();
  if (!sel.days.size && !sel.meals.size) {
    return h('p.muted.small.select-hint', 'Tip: Ctrl-click days or meals (Cmd-click on a Mac) to pick several, then add them to the grocery list or remove them from the plan.');
  }
  const recipes = picked.filter((e) => (e.kind || 'RECIPE') === 'RECIPE' && entryRecipe(e));
  const days = new Set(picked.map((e) => e.epochDay)).size;
  const words = `${recipes.length} meal${recipes.length === 1 ? '' : 's'} selected`
    + (days ? ` on ${days} day${days === 1 ? '' : 's'}` : '');
  return h('div.select-bar', { role: 'status' },
    h('strong', words),
    h('span.spacer'),
    h('button.btn.small', {
      disabled: recipes.length ? null : true,
      onclick: async () => { await addPlanToGrocery(recipes); clearSelection(); },
    }, 'Add to grocery list'),
    h('button.btn.ghost.small.danger-text', {
      disabled: picked.length ? null : true,
      title: 'Takes the selected meals (and any notes or leftovers on selected days) off the plan, with Undo',
      onclick: () => removeFromPlan(picked),
    }, 'Remove from plan'),
    h('button.btn.ghost.small', { onclick: () => clearSelection(), title: 'Esc' }, 'Clear'));
}

/** Todd, 2026-11-30: "if I have multi-selected on the web, give me the ability to remove those from the plan". */
async function removeFromPlan(picked) {
  const ids = picked.map((e) => e.id);
  clearSelection();
  const results = await Promise.allSettled(ids.map((id) => deleteDoc(space(), 'plan', id)));
  const gone = ids.filter((_, i) => results[i].status === 'fulfilled');
  if (!gone.length) { toast("Couldn't remove them. Check your connection."); return; }
  toast(`Removed ${gone.length} from the plan${gone.length < ids.length ? ` (${ids.length - gone.length} couldn't be removed)` : ''}`, {
    action: 'Undo',
    onAction: () => Promise.all(gone.map((id) => pushFields(space(), 'plan', id, { isDeleted: false })))
      .catch(() => toast("Couldn't put them all back.")),
  });
}

/** Open to the meal I'm about to cook (mealtime_live.js), for a meal planned by name: the plan shows today. */
export function planShowToday() {
  const d = dateOfEpochDay(todayEpochDay());
  ui.y = d.y;
  ui.m = d.m;
  ui.weekAnchor = null;
}

export function renderPlan(main) {
  selMain = main;
  // The family box's titles, for quick add and Open recipe on the family's plan (read while the plan shows).
  if (inFamilySpace()) familyBoxTitles();
  const by = entriesByDay();
  const today = todayEpochDay();
  if (ui.view == null) ui.view = localStorage.getItem('coquina.planView') || (innerWidth < 700 ? 'week' : 'month');
  if (ui.weekAnchor == null) ui.weekAnchor = today - ((weekdayOf(today) - ui.weekStart + 7) % 7);

  let start;
  let count;
  let title;
  if (ui.view === 'week') {
    ui.weekAnchor -= (weekdayOf(ui.weekAnchor) - ui.weekStart + 7) % 7;
    start = ui.weekAnchor;
    count = 7;
    const a = dateOfEpochDay(start);
    const b = dateOfEpochDay(start + 6);
    title = a.m === b.m ? `${MONTHS[a.m - 1]} ${a.d}–${b.d}, ${b.y}` : `${MONTHS[a.m - 1].slice(0, 3)} ${a.d} – ${MONTHS[b.m - 1].slice(0, 3)} ${b.d}, ${b.y}`;
  } else {
    const first = epochDayOf(ui.y, ui.m, 1);
    const lead = (weekdayOf(first) - ui.weekStart + 7) % 7;
    start = first - lead;
    const daysInMonth = new Date(Date.UTC(ui.y, ui.m, 0)).getUTCDate();
    count = Math.ceil((lead + daysInMonth) / 7) * 7;
    title = `${MONTHS[ui.m - 1]} ${ui.y}`;
  }

  const go = (dir) => {
    if (ui.view === 'week') {
      ui.weekAnchor += dir * 7;
    } else {
      let m = ui.m + dir;
      let y = ui.y;
      if (m < 1) { m = 12; y--; } else if (m > 12) { m = 1; y++; }
      ui.y = y; ui.m = m;
    }
    rerender(main);
  };
  const toToday = () => {
    const now = dateOfEpochDay(today); // today's month, not the month the page was opened in
    ui.y = now.y; ui.m = now.m;
    ui.weekAnchor = today - ((weekdayOf(today) - ui.weekStart + 7) % 7);
    rerender(main);
  };
  const setView = (v) => {
    ui.view = v;
    localStorage.setItem('coquina.planView', v);
    // Keep the same stretch of time in view.
    if (v === 'week') {
      const now = dateOfEpochDay(today);
      const inMonth = now.y === ui.y && now.m === ui.m; // the year too: the same month of another year is not this month
      ui.weekAnchor = inMonth ? today : epochDayOf(ui.y, ui.m, 1);
    } else {
      const d = dateOfEpochDay(ui.weekAnchor + 3);
      ui.y = d.y; ui.m = d.m;
    }
    rerender(main);
  };

  const grid = h('div.month', { class: ui.view === 'week' ? 'week' : '', role: 'grid', 'aria-label': title },
    Array.from({ length: 7 }, (_, i) => h('div.dow', { role: 'columnheader' }, DAYS[(i + ui.weekStart) % 7])));
  const shown = [];
  for (let i = 0; i < count; i++) {
    const day = start + i;
    const { m, d } = dateOfEpochDay(day);
    const list = by.get(day) || [];
    shown.push(...list);
    const cell = h('div.day', {
      role: 'gridcell',
      class: [ui.view === 'month' && m !== ui.m ? 'other' : '', day === today ? 'today' : '', day < today ? 'past' : '',
        sel.days.has(day) ? 'selected' : ''].join(' '),
      'aria-label': dayLabel(day, true),
      'aria-selected': sel.days.has(day) ? 'true' : null,
      onclick: (ev) => {
        if (!multiKey(ev) || ev.target.closest('button')) return;
        ev.preventDefault();
        toggleDay(day);
        rerender(main);
      },
    },
    h('div.day-head', h('span.num', ui.view === 'week' ? `${DAYS[weekdayOf(day)]} ${d}` : String(d)),
      h('button.add', { 'aria-label': `Add to ${dayLabel(day, true)}`, title: 'Add a meal (or double-click the day)', onclick: () => quickAdd(day) }, '+ Add')),
    h('div.meals', list.map(chip), ui.view === 'week' && !list.length ? h('span.muted.small.empty-day', 'Nothing planned') : null));
    // Todd (2026-12-02): double-click a day to add a meal; on a meal, that meal's slot is picked.
    cell.addEventListener('dblclick', (ev) => {
      if (multiKey(ev) || ev.target.closest('button.add')) return;
      ev.preventDefault();
      closePop();
      const meal = ev.target.closest('.meal');
      const slotClass = meal ? [...meal.classList].find((c) => c.startsWith('slot-')) : null;
      quickAdd(day, slotClass ? slotClass.slice('slot-'.length).toUpperCase() : null);
    });
    dropTarget(cell, day);
    grid.append(cell);
  }
  const upcoming = shown.filter((e) => e.epochDay >= today);
  // Plan my meals offers today to the end of the week in view (in the month view, the week holding today).
  const fillStart = ui.view === 'week' ? start : today - ((weekdayOf(today) - ui.weekStart + 7) % 7);

  const side = h('aside.side');
  const list = h('div.side-list');
  // The family's plan lists the family box's recipes too (Todd, 2026-12-08: "meal plan search didn't know I was in family
  // recipes"); they come with the box's titles, and the page redraws when those arrive.
  const familyPlan = inFamilySpace();
  const all = planSideRecipes(recipeList(), familyPlan ? familyBoxTiles() : [], familyPlan);
  const drawSide = () => {
    const rs = finderResults(finder, all);
    list.replaceChildren(...rs.map((r) => {
      const tile = isBoxTile(r);
      const item = h('div.side-item', {
        draggable: 'true', title: 'Drag onto a day',
        ondragstart: (ev) => { ev.dataTransfer.setData('application/x-coquina-recipe', r.id); ev.dataTransfer.effectAllowed = 'copy'; },
      }, h('span.grip', '⋮⋮'), h('span', r.title, tile ? h('span.muted.small.quick-from', ' Family') : null),
      h('span.side-btns', h('button.icon.small', {
        'aria-label': `Plan ${r.title}`, onclick: () => planRecipeDialog(r, planListed),
      }, '+'), tile ? null : recipeMoreButton(r)));
      // The recipe menu (edit, delete, copy) is My box's; a family box recipe has its own page in the family box.
      return tile ? item : withRecipeMenu(item, r);
    }));
    if (!rs.length) list.append(h('p.muted', all.length ? 'No recipes match. Try another word or filter.' : 'No recipes yet.'));
  };
  const controls = finderControls(finder, all, drawSide);
  drawSide();
  if (SOUNDS_GOOD_ON && inFamilySpace()) side.append(wishPanel());
  side.append(h('h2', 'Recipes'), h('p.muted.small', 'Drag one onto a day. Hold Ctrl (Option on a Mac) while dragging a meal to copy it.'), controls, list);

  add(main,
    // Todd (2026-12-01): no page title; the Me | family toggle takes its place on the left. Since 2026-12-02 it is the
    // place switcher Recipes and Pantry have (box_pills.js placePills): one choice for the three pages.
    h('div.page-head',
      placePills('plan'),
      h('div.tools',
        h('div.seg', { role: 'group', 'aria-label': 'View' },
          h('button', { class: ui.view === 'week' ? 'on' : '', 'aria-pressed': ui.view === 'week' ? 'true' : 'false', onclick: () => setView('week') }, 'Week'),
          h('button', { class: ui.view === 'month' ? 'on' : '', 'aria-pressed': ui.view === 'month' ? 'true' : 'false', onclick: () => setView('month') }, 'Month')),
        h('button.btn.ghost', { 'aria-label': ui.view === 'week' ? 'Previous week' : 'Previous month', onclick: () => go(-1) }, '‹'),
        h('strong.month-name', title),
        h('button.btn.ghost', { 'aria-label': ui.view === 'week' ? 'Next week' : 'Next month', onclick: () => go(1) }, '›'),
        h('button.btn.ghost', { onclick: toToday }, 'Today'))),
    placeNote('plan'),
    h('div.row.wrap.plan-actions',
      h('div.legend', SLOTS.map((s) => h('span', { class: `meal slot-${s.wire.toLowerCase()}` }, h('span.slot', s.short), s.label))),
      h('span.spacer'),
      h('button.btn.small', {
        title: 'Fills open meals on the dates you pick',
        onclick: () => planMeals(fillStart + 6),
      }, 'Plan my meals'),
      h('button.btn.ghost.small', {
        disabled: upcoming.length ? null : true,
        title: 'Puts the ingredients of the meals still to come in this view on your grocery list',
        onclick: () => addPlanToGrocery(upcoming),
      }, `Add ${ui.view === 'week' ? "this week's" : "this month's"} meals to the grocery list`)),
    selectionBar(main),
    h('div.plan-layout', grid, side));
}
function rerender(main) {
  main.replaceChildren();
  renderPlan(main);
}
