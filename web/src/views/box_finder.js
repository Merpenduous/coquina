// One Recipes screen for every box (Todd, 2026-12-01: "can we make Me, Family and Group views the exact same and
// you're literally just switching boxes? they should all behave the same way"). My box, the family's box, a friend
// group's box and a Cooking Class group's box all draw through here: the pills to switch box, the finder (search, Filters
// with Course, Ease, Time, Under 30, Protein, Lifestyle, Ingredient and Tags, Favorites, sort), Have everything, the
// count and the grid. A box brings only its recipes (the same shape as My box's, see family_box.js tileRecipe), how a
// card looks, and what only it can do (select and delete in My box, the approval list in the family box).
import { boxPills } from './box_pills.js';
import { h, add } from '../dom.js';
import { RATE_ON, SOUNDS_GOOD_ON } from '../features.js';
import { pantryDocs, hiddenFeatures, uid, refreshSpace } from '../store.js';
import { rememberPick } from '../places.js';
import { finderState, finderControls, finderResults } from './recipe_filters.js';
import { haveEverythingOffered, onlyReady, readyRunner } from '../have_everything.js';
import { rateButton } from './rate.js';
import { tidyLink } from './tidy.js';
import { noteShownBox } from '../box_choice.js';
import { addFab } from './box_add.js';
import { follow, whoFor, peopleFor, loadingNow } from '../sounds_good_live.js';

const fs = finderState('coquina.boxSort');
const readyWork = readyRunner(() => import('../pantry_core.js'));
let lastBox = null;
let ready = false;

/**
 * @param main     the page
 * @param o.boxKey the box on screen ('me', 'family', 'friends:<fid>' or a group id): switching box clears the filters
 * @param o.recipes the box's recipes as finder recipes
 * @param o.loaded false while the box is still arriving
 * @param o.card   (recipe) => node
 * @param o.empty, o.loading  the words for an empty or loading box
 * @param o.tools  nodes on the pill bar's right (Add a recipe, Make a cookbook)
 * @param o.above  nodes between the pill bar and the finder (the approval list)
 * @param o.below  nodes under the grid
 * @param o.bar    a node kept under the count (My box's selection bar); [o.onDraw(list, all)] fills it
 * @param o.waiting the family owner's count waiting for approval (the + menu offers it); [o.onWaiting] shows them
 * @param o.first  (searchText) => nodes put first in the grid whatever the sort and filters (the family box's recipes
 *                 waiting for approval, Todd 2026-12-02: "it should come up in the top left of the family box")
 * @returns {{redraw: Function}}
 */
export function renderBoxFinder(main, o) {
  // Every way of adding a recipe goes to the box showing (Todd, 2026-12-02), through the + below.
  noteShownBox(o.boxKey);
  // The place picked for Recipes, Plan and Pantry (places.js): the box on screen; the plan and list follow it.
  rememberPick(o.boxKey);
  refreshSpace();
  if (lastBox !== o.boxKey) {
    lastBox = o.boxKey;
    fs.q = finderState('x').q; // a fresh query: filters belong to the box they were set in
    fs.find = '';
    fs.open = false;
    ready = false;
  }
  const all = o.recipes;
  const grid = h('div.grid');
  // Family pantry (2026-12-01): the pantry the Pantry page's Me | Family switch shows is the kitchen you cook in.
  const pantryNow = pantryDocs();
  const offered = haveEverythingOffered(pantryNow, hiddenFeatures());
  let readyIds = null;
  const readyOn = () => ready && offered;
  const startReady = () => {
    readyIds = null;
    readyWork.start(all, pantryNow, (ids) => { readyIds = ids; wrap.redraw(); draw(); });
  };
  const narrow = (list) => (readyOn() ? (readyIds ? onlyReady(list, readyIds) : []) : list);

  const readyChip = !offered ? null : h('button.chip.have-everything', {
    type: 'button', title: 'Only recipes you have every ingredient for', class: readyOn() ? 'on' : '',
    'aria-pressed': readyOn() ? 'true' : 'false',
    onclick: () => {
      ready = !ready;
      if (ready) startReady(); else readyWork.stop();
      readyChip.classList.toggle('on', readyOn());
      readyChip.setAttribute('aria-pressed', readyOn() ? 'true' : 'false');
      wrap.redraw();
      draw();
    },
  }, '✓ Have everything');
  if (readyOn()) startReady(); else readyWork.stop();

  // Todd (2026-12-02): "sounds good filter by people in family or group". The Filters panel's Sounds good section: who
  // said it in this box (sounds_good_live.js), listened to only while the panel is open or someone is picked. Switching
  // box starts a fresh query above, so the people picked belong to the box they were picked in.
  const sg = uid() ? {
    touch: (open, picked) => follow(o.boxKey, open || picked),
    who: () => whoFor(o.boxKey),
    people: () => peopleFor(o.boxKey),
    loading: loadingNow,
  } : null;
  sg?.touch(fs.open, fs.q.people?.size > 0);
  const whoNow = () => (sg ? sg.who() : null);
  // Rate (the app's, beside the sort): the recipes as shown, in their order.
  const rate = RATE_ON ? rateButton(o.boxKey, () => narrow(finderResults(fs, all, whoNow()))) : null;
  const wrap = finderControls(fs, all, () => draw(), { extra: readyChip ? [readyChip] : [], narrow, afterSort: rate ? [rate] : [], soundsGood: SOUNDS_GOOD_ON ? sg : null, recent: true });

  function draw() {
    const list = narrow(finderResults(fs, all, whoNow()));
    const first = o.first ? o.first(fs.q.text || '') : [];
    grid.replaceChildren(...first, ...list.map(o.card));
    o.onDraw?.(list, all);
    if (!list.length && !(readyOn() && !readyIds) && !(first.length && !all.length)) {
      grid.append(h('div.empty', all.length
        ? (readyOn() ? 'Nothing you have everything for yet. Turn off Have everything to see them all.' : 'Nothing matches. Try another word or filter.')
        : o.empty));
    }
  }

  add(main,
    h('div.pillbar.ms-keep', boxPills(o.boxKey), h('div.tools', ...(o.tools || []).filter(Boolean), tidyLink(o.boxKey))),
    ...(o.above || []).filter(Boolean),
    wrap, o.bar || null, grid, ...(o.below || []).filter(Boolean),
    addFab(o.boxKey, { waiting: o.waiting || 0, onWaiting: o.onWaiting }));
  if (!o.loaded) grid.append(h('div.empty', o.loading || 'Loading…'));
  else draw();
  return { redraw: draw };
}
