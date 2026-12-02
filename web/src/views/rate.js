// Rate (#/rate), the app's FoodCourtScreen on the website (Todd, 2026-12-01/02). Opened from Rate beside the sort on
// Recipes, for the box showing there; one card at a time, thumbs down "Not for me" or thumbs up "Sounds good", about
// 15 a round, then "Rate a few more". One screen, no scrolling: the card's photo takes the room the rest leaves.
// The logic (the app's core) is in ../rate.js; the writes are in ../rate_writes.js. Keyboard: ← Not for me,
// → Sounds good.
import { h, add } from '../dom.js';
import { state, uid, inFamilySpace, hiddenFeatures, recipeList } from '../store.js';
import { watchFoodCourt, putFoodCourtVote, photoUrlOf, call, pushFields } from '../firebase.js';
import { familyPhotoUrl } from '../family_photos.js';
import { sendSoundsGood } from './recipe_menu.js';
import { finderState, finderResults } from './recipe_filters.js';
import { boxHome } from './box_pills.js';
import {
  FoodCourt, FoodCourtCards, MutableStateFlow, RateSession, rateBox, rateCards, hrefOf, webFoodCourtRemote, RATE_NAME, RATE_LINE,
  rateMore, rateBoxKind,
} from '../rate.js';
import { newWishFields } from '../model.js';
import { wishIdOf } from '../sounds_good.js';

const uidFlow = new MutableStateFlow(null);
let court = null;
/** The visit: {s: RateSession, box, origin, back, photos: key -> Promise<url | null>}. */
let visit = null;
let host = null; // the page's <main> while Rate is on screen

function courtNow() {
  uidFlow.value = uid() ?? null;
  court ??= new FoodCourt(webFoodCourtRemote(watchFoodCourt, putFoodCourtVote), uidFlow);
  return court;
}

function boxFor(boxKey) {
  const fid = boxKey?.startsWith('friends:') ? boxKey.slice('friends:'.length) : null;
  return rateBox(boxKey, {
    familyId: state.familyId,
    friendName: fid ? state.friendGroups?.get(fid)?.name : null,
    groupName: state.groups?.get(boxKey)?.name,
  });
}

/** The full recipe a thumbs up sends as the family's Sounds good (a family box card carries only the titles list). */
async function fullRecipe(card, origin, box) {
  const s = card.source;
  if (s.kind === 'family') {
    const d = await call('familyBoxRecipe', { familyId: box.id, id: s.item.key, photo: false });
    if (!d?.recipe) throw new Error('not available');
    return { ...d.recipe, id: s.item.key };
  }
  return origin.get(card.key) || card.recipe;
}

/**
 * A friend group's or a Cooking Class's Sounds good on [card] (Todd, 2026-12-02: "sounds good filter by people in
 * family or group"): a friend group's mealWishes (one per person per recipe, the app's FamilyService.wishIn), or the
 * callable groupSoundsGood for a class. Throws when it didn't reach.
 */
async function shareSoundsGood(card, box) {
  const s = card.source;
  const me = uid();
  if (box.kind === 'group' && s.kind === 'group') {
    await call('groupSoundsGood', { groupId: box.id, recipeId: card.recipe.id, on: true });
    return;
  }
  if (box.friends && s.kind === 'family') {
    const key = s.item.key;
    const name = state.friendGroups?.get(box.id)?.members?.[me]?.name || state.user?.displayName?.split(' ')[0] || 'Someone';
    await pushFields(`families/${box.id}`, 'mealWishes', wishIdOf(me, key),
      newWishFields({ recipeId: key, title: card.recipe.title, uid: me, name, now: Date.now() }));
  }
}

function startVisit(boxKey, list, back) {
  visit?.s.close();
  const box = boxFor(boxKey);
  const { cards, origin } = rateCards(box, list);
  const v = { box, origin, back, photos: new Map(), boxKey, s: null };
  v.s = new RateSession({
    court: courtNow(), cards, boxName: box.name,
    inFamily: () => inFamilySpace(),
    wish: async (card) => { await sendSoundsGood(await fullRecipe(card, origin, box)); },
    kind: rateBoxKind(box),
    share: (card) => shareSoundsGood(card, box),
    onChange: () => { if (visit === v) redraw(); },
  });
  visit = v;
  return v;
}

/** Rate, beside the sort on Recipes ([current]: the box's recipes as shown, filters and order applied). */
export function rateButton(boxKey, current) {
  if (hiddenFeatures().has('rate')) return null;
  return h('button.link.rate-open', {
    type: 'button', 'aria-label': `Rate recipes in ${boxFor(boxKey).name} that have no stars yet`,
    onclick: () => {
      startVisit(boxKey, current(), location.hash || boxHome());
      location.hash = '#/rate';
    },
  }, RATE_NAME);
}

// Leaving Rate for anything but the recipe it links to ends the visit (the app's Rate closes with its screen).
addEventListener('hashchange', () => {
  if (!visit) return;
  const now = location.hash;
  if (now === '#/rate' || now.startsWith('#/recipe/') || now.startsWith('#/familybox/') || /^#\/friends\/[^/]+\/./.test(now) || /^#\/groups\/[^/]+\/recipe\//.test(now)) return;
  visit.s.close();
  visit = null;
});

// ← Not for me, → Sounds good (not while typing or with a dialog open).
addEventListener('keydown', (e) => {
  if (!visit || !host?.isConnected || e.altKey || e.ctrlKey || e.metaKey || e.shiftKey) return;
  if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
  if (/input|textarea|select/i.test(document.activeElement?.tagName || '') || document.querySelector('dialog[open]')) return;
  if (visit.s.view().kind !== 'card') return;
  e.preventDefault();
  vote(e.key === 'ArrowLeft' ? 'down' : 'up');
});

function vote(verdict) {
  const card = visit?.s.vote(verdict);
  if (card) host?.querySelector(`.thumb.${verdict}`)?.focus({ preventScroll: true });
}

export function renderRate(main) {
  host = main;
  main.classList.add('rate-page');
  if (hiddenFeatures().has('rate')) {
    add(main, h('div.rate-body', bar(boxHome()), h('div.empty', 'Rate is turned off in Experience (Account).')));
    return;
  }
  if (!visit || visit.s.court !== courtNow()) {
    // Opened by its address: My box, in its saved order.
    if (!state.loaded.recipes) { add(main, h('div.rate-body', bar(boxHome()), spinner())); return; }
    startVisit('me', finderResults(finderState('coquina.boxSort'), recipeList()), boxHome());
  }
  courtNow();
  draw();
}

function redraw() {
  if (!host?.isConnected || !visit) return;
  const keep = host.contains(document.activeElement) ? document.activeElement?.dataset?.keep : null;
  draw();
  if (keep) host.querySelector(`[data-keep="${keep}"]`)?.focus({ preventScroll: true });
}

function draw() {
  const { s, back } = visit;
  const v = s.view();
  host.replaceChildren(h('div.rate-body', bar(back), ...body(v), s.note ? h('p.rate-note', { role: 'alert' }, s.note) : null));
}

function bar(back) {
  return h('div.rate-bar',
    h('a.rate-back', { href: back, 'aria-label': 'Back to Recipes' }, svg(ICON.back, 22)),
    h('h1', RATE_NAME));
}

const spinner = () => h('div.rate-wait', h('span.spin', { role: 'status', 'aria-label': 'Loading' }));

function body(v) {
  const { s } = visit;
  if (v.kind === 'loading') return [spinner()];
  const why = h('button.rate-why', {
    type: 'button', 'aria-expanded': s.why ? 'true' : 'false', 'data-keep': 'rate-why',
    'aria-label': "Just for you. It won't change the recipe.", title: s.why ? 'Hide the details' : 'What your answers do',
    onclick: () => { s.why = !s.why; redraw(); },
  }, h('span', RATE_LINE), svg(s.why ? ICON.less : ICON.more, 20));
  const more = s.why ? h('p.rate-more', rateMore(inFamilySpace(), rateBoxKind(visit.box), visit.box.name)) : null;
  if (v.kind === 'empty') return [why, more, h('div.rate-end', h('h2', v.title), h('p.muted', v.body))];
  if (v.kind === 'round') {
    return [why, more, h('div.rate-end',
      h('h2', 'Nice, that’s a round'),
      h('p.muted', `You’ve answered ${v.done}. There are more waiting if you’d like.`),
      h('button.btn', { type: 'button', 'data-keep': 'rate-more', onclick: () => s.nextRound() }, 'Rate a few more'))];
  }
  if (v.next) warm(v.next);
  const n = Math.min(Math.max(v.at, 1), Math.max(v.of, 1));
  return [
    why, more,
    rateCard(v.card),
    h('div.rate-progress', { role: 'img', 'aria-label': `Recipe ${n} of ${v.of}` },
      h('span', `${n} of ${v.of}`),
      h('span.rate-track', h('span.rate-fill', { style: { width: `${(n / Math.max(v.of, 1)) * 100}%` } }))),
    h('div.rate-buttons',
      thumb('down', 'Not for me', ICON.down, '←'),
      thumb('up', 'Sounds good', ICON.up, '→')),
  ];
}

function thumb(verdict, label, icon, key) {
  return h(`button.thumb.${verdict}`, {
    type: 'button', 'aria-label': label, 'aria-keyshortcuts': key === '←' ? 'ArrowLeft' : 'ArrowRight',
    title: `${label} (${key})`, 'data-keep': `rate-${verdict}`, onclick: () => vote(verdict),
  }, svg(icon, 30), h('span', label));
}

/** The card: the photo (or a tinted panel of the same size) takes the height the words under it leave. */
function rateCard(card) {
  const r = card.recipe;
  // The card's words, from the app's core.
  const facts = FoodCourtCards.facts(r);
  const ingredients = FoodCourtCards.ingredientLine(r);
  const by = card.by !== null && card.by !== undefined ? ` · added by ${card.by}` : '';
  const photo = h('div.rate-photo.waiting');
  photoOf(card).then((url) => {
    photo.classList.remove('waiting');
    if (url) {
      const img = h('img', { src: url, alt: '', referrerpolicy: 'no-referrer', decoding: 'async' });
      img.onerror = () => { img.remove(); photo.prepend(placeholder()); };
      photo.prepend(img);
    } else photo.prepend(placeholder());
  });
  photo.append(h('span.rate-see', 'See recipe', svg(ICON.chevron, 16)));
  return h('a.rate-card', {
    href: hrefOf(visit.box, card), 'data-keep': 'rate-card',
    'aria-label': `${r.title}, from ${card.from}${by ? `, added by ${card.by}` : ''}. ${facts.join(', ')}${ingredients !== null ? `. ${ingredients}` : ''}. Opens the recipe.`,
  },
  photo,
  h('div.rate-text',
    h('div.rate-title', r.title || 'Untitled'),
    h('div.rate-from', `${card.from}${by}`),
    facts.length ? h('div.rate-facts', facts.join('  ·  ')) : null,
    ingredients !== null ? h('div.rate-ings', ingredients) : null));
}

const placeholder = () => h('div.rate-none', svg(ICON.kitchen, 56), h('span', 'No photo yet'));

/** The card's photo address, once per card per visit (own: backed-up or web photo; family box: its stored photo). */
function photoOf(card) {
  const got = visit.photos.get(card.key);
  if (got) return got;
  const s = card.source;
  let p;
  if (s.kind === 'family') p = s.item.entry?.ph ? familyPhotoUrl(visit.box.id, s.item.key) : Promise.resolve(null);
  else p = photoUrlOf(visit.origin.get(card.key) || card.recipe);
  p = Promise.resolve(p).catch(() => null);
  visit.photos.set(card.key, p);
  return p;
}

/** The next card's photo, fetched ahead so it is there when the card is. */
function warm(card) {
  photoOf(card).then((url) => { if (url) { const i = new Image(); i.referrerPolicy = 'no-referrer'; i.src = url; } });
}

// Material icons (Apache 2.0), as the app's: thumb_down_alt / thumb_up_alt outlined, expand, chevron, soup kitchen.
const ICON = {
  up: 'M21 8h-6.31l.95-4.57.03-.32c0-.41-.17-.79-.44-1.06L14.17 1 7.59 7.59C7.22 7.95 7 8.45 7 9v10c0 1.1.9 2 2 2h9c.83 0 1.54-.5 1.84-1.22l3.02-7.05c.09-.23.14-.47.14-.73v-2c0-1.1-.9-2-2-2zm0 4l-3 7H9V9l4.34-4.34L12.23 10H21v2zM1 9h4v12H1z',
  down: 'M15 3H6c-.83 0-1.54.5-1.84 1.22l-3.02 7.05c-.09.23-.14.47-.14.73v2c0 1.1.9 2 2 2h6.31l-.95 4.57-.03.32c0 .41.17.79.44 1.06L9.83 23l6.59-6.59c.36-.36.58-.86.58-1.41V5c0-1.1-.9-2-2-2zm0 12l-4.34 4.34L11.77 14H3v-2l3-7h9v10zm4-12h4v12h-4z',
  more: 'M16.59 8.59L12 13.17 7.41 8.59 6 10l6 6 6-6z',
  less: 'M12 8l-6 6 1.41 1.41L12 10.83l4.59 4.58L18 14z',
  chevron: 'M10 6L8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z',
  back: 'M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z',
  kitchen: 'M19 2v20h-2v-8h-3V7c0-2.76 2.24-5 5-5zM9 9V2H7v7H5V2H3v7c0 2.21 1.79 4 4 4v9h2v-9c2.21 0 4-1.79 4-4V2h-2v7H9z',
};

function svg(path, size) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('width', String(size));
  s.setAttribute('height', String(size));
  s.setAttribute('aria-hidden', 'true');
  s.setAttribute('focusable', 'false');
  const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  p.setAttribute('d', path);
  p.setAttribute('fill', 'currentColor');
  s.append(p);
  return s;
}
