// Rate on the website (Todd, 2026-12-01/02): the logic half, on the app's own core (coquina-app packages/core
// foodcourt/foodCourt.ts, at the commit in coquina-core.ref) so the website deals, keeps and writes exactly what the
// phone does. The page is views/rate.js; this file has no DOM and no Firebase, so its tests can load it.
//
// As the app's FoodCourtScreen.tsx: the cards are the box showing on Recipes (My box, the family box, a friend group's
// or a Cooking Class's), in the order shown with the search and filters applied, as handed over by the Rate button.
// The deck is the ones with no star rating and no answer in the last 90 days (FoodCourt.deck). A round of about 15 is
// dealt once when it starts (FoodCourtRound.deal: recipes with photos in the box's order, now and then one without,
// at most one a round), then "Rate a few more". Thumbs down = Not for me; thumbs up = Sounds good, and in a family the
// family's Sounds good too. A vote never sets stars or changes the recipe.
import * as foodCourt from '@coquina/core-src/foodcourt/foodCourt';
import { recipeFromJson } from '@coquina/core-src/model/models';
import { FamilyBoxLists } from '@coquina/core-src/family/familyBox';
import { MutableStateFlow } from '@coquina/core-src/kotlin/stateFlow';

const { FoodCourt, FoodCourtCards, FoodCourtRound, CourtDays, FOOD_COURT_ROUND_SIZE, FOOD_COURT_ROUND_TAIL } = foodCourt;
export { FoodCourt, FoodCourtCards, FoodCourtRound, CourtDays, MutableStateFlow };

/** The app's name for it (FOOD_COURT_NAME): Todd (2026-12-01), "just call it 'Rate'". */
export const RATE_NAME = 'Rate';

// ------------------------------------------------------------------ the cards

const int = (v) => (Number.isInteger(v) ? v : null);
const text = (v) => (typeof v === 'string' ? v : null);

/**
 * A recipe as the app's core reads it (recipeFromJson), from a website recipe (a Firestore doc, a family box tile or
 * a group's recipe): only what a card shows and the deck reads (stars, photo, time, servings, tags, ingredient names).
 */
export function courtRecipe(r, over = {}) {
  const src = { ...(r || {}), ...over };
  const j = {
    id: String(src.id ?? ''), title: typeof src.title === 'string' ? src.title : '',
    photo: text(src.photo), photoRef: text(src.photoRef),
    prepMinutes: int(src.prepMinutes), cookMinutes: int(src.cookMinutes), totalMinutes: int(src.totalMinutes),
    servings: int(src.servings), rating: int(src.rating), favorite: src.favorite === true,
    tags: Array.isArray(src.tags) ? src.tags.filter((t) => typeof t === 'string') : [],
    ingredients: (Array.isArray(src.ingredients) ? src.ingredients : []).flatMap((i) => {
      const raw = typeof i === 'string' ? i : text(i?.raw) ?? text(i?.name);
      if (raw === null) return [];
      return [{ raw, name: typeof i === 'object' && typeof i?.name === 'string' ? i.name : raw }];
    }),
  };
  try {
    return recipeFromJson(j);
  } catch {
    return recipeFromJson({ id: j.id, title: j.title, rating: j.rating });
  }
}

/**
 * The box a Rate button stands in, from the Recipes screen's box key ('me', 'family', 'friends:<fid>' or a Cooking
 * Class's id): {kind: 'own' | 'family' | 'group', id, name, friends}. [name] is the app's rateBoxName.
 */
export function rateBox(boxKey, { familyId = null, friendName = null, groupName = null } = {}) {
  if (boxKey === 'me' || !boxKey) return { kind: 'own', id: null, name: 'My box', friends: false };
  if (boxKey === 'family') return { kind: 'family', id: familyId, name: 'the family box', friends: false };
  if (boxKey.startsWith('friends:')) return { kind: 'family', id: boxKey.slice('friends:'.length), name: friendName || 'the group box', friends: true };
  return { kind: 'group', id: boxKey, name: groupName || 'the group', friends: false };
}

/**
 * The app's LibraryScreen.openRate: the box's recipes in the order shown, as cards (FoodCourtCards), each carrying the
 * person's own stars; [origin] maps a card's key to the website's recipe it came from.
 */
export function rateCards(box, list) {
  const cards = [];
  const origin = new Map();
  for (const r of list || []) {
    let c;
    if (box.kind === 'family') {
      const item = r?._item;
      if (!item) continue;
      // The app's tile: a family box photo is a stored one (FamilyBoxLists.tileRecipe).
      const shown = courtRecipe(r, { photoRef: item.entry?.ph ? FamilyBoxLists.photoRefOf(item.key) : null });
      c = FoodCourtCards.family(box.id, item, shown);
    } else if (box.kind === 'group') {
      const d = r?._doc || r;
      const g = { groupId: box.id, recipe: courtRecipe(d), ownerUid: text(d?.ownerUid) ?? '', ownerName: text(d?.ownerName), sharedAt: int(d?.sharedAt) ?? 0, votes: {} };
      c = FoodCourtCards.group(box.id, box.name, g, courtRecipe(r));
    } else {
      c = FoodCourtCards.own(courtRecipe(r));
    }
    cards.push(c);
    origin.set(c.key, box.kind === 'group' ? (r?._doc || r) : r);
  }
  return { cards, origin };
}

/** Where "See recipe" goes on the website. */
export function hrefOf(box, card) {
  const id = encodeURIComponent(card.source.kind === 'family' ? card.source.item.key : card.recipe.id);
  if (card.source.kind === 'family') return box.friends ? `#/friends/${encodeURIComponent(box.id)}/${id}` : `#/familybox/${id}`;
  if (card.source.kind === 'group') return `#/groups/${encodeURIComponent(card.source.groupId)}/recipe/${id}`;
  return `#/recipe/${id}`;
}

// ------------------------------------------------------------------ dealing

/** Whether the core in this build deals the odd photo-less card (coquina-app #161, FoodCourtRound.deal). */
export const dealsPhotoless = typeof FoodCourtRound.deal === 'function';

/** How many cards a round takes from a deck this big: 15, or all of them when only up to 3 more would be left. */
export function roundSize(n) {
  if (typeof FoodCourtRound.size === 'function') return FoodCourtRound.size(n);
  return n <= FOOD_COURT_ROUND_SIZE + FOOD_COURT_ROUND_TAIL ? Math.max(0, n) : FOOD_COURT_ROUND_SIZE;
}

/**
 * One round's cards. The core's FoodCourtRound.deal when it has one (app #161); before that, the app's dealing on
 * main: the deck's order, ending where FoodCourtRound.over ends it (15, or up to 18 to finish the last few).
 */
export function dealRound(deck, random = Math.random) {
  if (dealsPhotoless) return FoodCourtRound.deal(deck, random);
  return deck.slice(0, roundSize(deck.length));
}

// ------------------------------------------------------------------ the words (FoodCourtScreen.tsx)

export const RATE_LINE = 'Just for you. It won’t change the recipe.';

/** Which kind of box Rate is rating (the app's RateBoxKind): 'own' | 'family' | 'friends' | 'group'. */
export function rateBoxKind(box) {
  return box.kind === 'own' ? 'own' : box.kind === 'group' ? 'group' : box.friends ? 'friends' : 'family';
}

/** What the chevron opens (the app's FoodCourtWords.more): what a thumbs up does and who sees it. Round 4 (Todd,
 *  2026-12-02): it stays until you change your answer, and a friend group or a Cooking Class sees who said it. */
export function rateMore(inFamily, kind = 'own', boxName = '') {
  const head = 'Thumbs up adds a recipe to your Sounds good list: ones you’d be interested in making sometime. It doesn’t plan it for this week, and it doesn’t change or rate the recipe. It stays on your list until you change your answer. ';
  const plan = 'Plan my meals can include Sounds good recipes when you plan a week or month.';
  if (kind === 'friends' || kind === 'group') {
    return `${head}Everyone in ${boxName} can see your Sounds good (the Sounds good filter on Recipes). Thumbs down stays private. ${plan}`;
  }
  return inFamily
    ? `${head}Your family sees your Sounds good on the Plan tab and in the Sounds good filter. Thumbs down stays private. ${plan}`
    : `${head}Nobody else sees your answers. ${plan}`;
}

export const NOTE = {
  failed: "That didn't work. Try again.",
  unsaved: "Your answer didn't save. Check your connection; it will try again.",
  family: "Your answer counted, but Sounds good didn't reach your family. Try it from the recipe page.",
  group: (name) => `Your answer counted, but Sounds good didn't reach ${name}. Try again later.`,
};

// ------------------------------------------------------------------ the core's FoodCourt on Firestore

/**
 * The app's FoodCourtRemote over the website's Firestore calls: [watch](uid, sinceId, onDays([[id, data]])) returns an
 * unsubscribe; [put](uid, dayId, key, verdict) writes one vote (rate_writes.js foodCourtWrite).
 */
export function webFoodCourtRemote(watch, put) {
  return {
    listen(uid, sinceId, onDays) {
      const stop = watch(uid, sinceId, (pairs) => onDays(pairs.map(([id, data]) => CourtDays.from(id, data)).filter((d) => d !== null)));
      return { close: () => stop?.() };
    },
    put: (uid, dayId, key, verdict) => put(uid, dayId, key, verdict),
  };
}

// ------------------------------------------------------------------ one visit to Rate

/**
 * The screen's state, as FoodCourtScreen.tsx (#161) keeps it: the round's keys (dealt once the answers are in, so a
 * vote never reshuffles it), how many were answered this round, and the note under the buttons.
 * deps: {court (core FoodCourt), cards, boxName, inFamily(), wish(card) -> Promise (throws when it didn't reach),
 * kind ('own' | 'family' | 'friends' | 'group'), share(card) -> Promise (a friend group's or Cooking Class's Sounds
 * good, throws when it didn't reach), onChange(), random}. A thumbs up on a friend group's card is only that group's
 * Sounds good; on a Cooking Class's card the class's, and the family's too in a family; otherwise the family's in one.
 */
export class RateSession {
  constructor({ court, cards, boxName, inFamily = () => false, wish = async () => {}, kind = 'own', share = async () => {}, onChange = () => {}, random = Math.random }) {
    Object.assign(this, { court, cards, boxName, inFamily, wish, kind, share, onChange, random });
    this.round = null;
    this.done = 0;
    this.note = null;
    this.why = false;
    this.handle = court.open();
    this.subs = [court.days.subscribe(() => this.onChange()), court.loaded.subscribe(() => this.onChange())];
  }

  deck() {
    return this.court.deck(this.cards);
  }

  /** What the screen shows: {kind: 'loading'} | {kind: 'empty', title, body} | {kind: 'round', done} |
   *  {kind: 'card', card, at, of, next}. */
  view() {
    if (!this.court.loaded.value) {
      this.round = null;
      return { kind: 'loading' };
    }
    const deck = this.deck();
    if (this.round === null) this.round = dealRound(deck, this.random).map((c) => c.key);
    const byKey = new Map(deck.map((c) => [c.key, c]));
    const left = this.round.filter((k) => byKey.has(k));
    if (left.length === 0) {
      if (deck.length > 0) return { kind: 'round', done: this.done };
      const name = this.boxName;
      return {
        kind: 'empty',
        title: this.cards.length === 0 ? `Nothing in ${name} yet` : this.done > 0 ? 'That’s the lot for now' : 'All caught up',
        body: `Every recipe in ${name} has a star rating, or you've answered on it lately. New ones show up here as they're added.`,
      };
    }
    const total = this.round.length;
    return { kind: 'card', card: byKey.get(left[0]), at: total - left.length + 1, of: total, next: left.length > 1 ? byKey.get(left[1]) : null };
  }

  /** Thumbs up ('up') or down ('down') on the card showing; returns the card, or null when there was none. */
  vote(verdict) {
    const v = this.view();
    if (v.kind !== 'card') return null;
    const card = v.card;
    this.note = null;
    let cast;
    try {
      cast = this.court.vote(card.key, verdict);
    } catch (e) {
      this.note = e instanceof Error && e.message ? e.message : NOTE.failed;
      this.onChange();
      return null;
    }
    this.done++;
    cast.saved.catch(() => { this.note = NOTE.unsaved; this.onChange(); });
    if (verdict === 'up' && (this.kind === 'friends' || this.kind === 'group')) {
      Promise.resolve().then(() => this.share(card)).catch(() => { this.note = NOTE.group(this.boxName); this.onChange(); });
    }
    if (verdict === 'up' && this.kind !== 'friends' && this.inFamily()) {
      Promise.resolve().then(() => this.wish(card)).catch(() => { this.note = NOTE.family; this.onChange(); });
    }
    this.onChange();
    return card;
  }

  /** Rate a few more: the next round, dealt now. */
  nextRound() {
    this.done = 0;
    this.round = dealRound(this.deck(), this.random).map((c) => c.key);
    this.onChange();
  }

  close() {
    for (const s of this.subs) s.close();
    this.subs = [];
    this.handle.close();
  }
}
