// What Rate writes, as the app writes it (Todd, 2026-12-01/02). Plain JS so node --test loads it.
// - Every vote: users/{uid}/foodCourt/{yyyy-mm-dd} {votes: {<card key>: 'up' | 'down'}, at}, merged, exactly the
//   app's FoodCourtRemote.put (coquina-app apps/mobile/src/services/foodCourtRemote.ts). Plan my meals reads these
//   (sounds_good.js fromRate), on the website and on the phone.
// - Thumbs up in a family: also the family's Sounds good, the same write as Sounds good on a recipe page (the app's
//   FamilyService.wish): the recipe's snapshot at families/{fid}/recipes/{recipeId}, then a waiting meal wish at
//   families/{fid}/mealWishes/{new id}; nothing when the person already has one for that recipe (planned or not:
//   round 4, planning never takes a Sounds good off).
// - Thumbs up on a friend group's recipe (Todd, 2026-12-02: "sounds good filter by people in family or group"): that
//   group's Sounds good, families/{friendFid}/mealWishes/{sg-<uid>-<key>} (one per person per recipe, no snapshot), as
//   the app's FamilyService.wishIn; on a Cooking Class recipe, the callable groupSoundsGood.
import { recipeSnapshot, newWishFields } from './model.js';

/** One vote (null = taken back, written as [remove], Firestore's deleteField()). */
export function foodCourtWrite(uid, dayId, key, verdict, now, remove = null) {
  return {
    path: `users/${uid}/foodCourt/${dayId}`,
    data: { votes: { [key]: verdict === null ? remove : verdict }, at: now },
    merge: true,
  };
}

/** Whether [me] already has a Sounds good for [recipeId] (planned or not): the app's wish adds nothing then. */
export function wishWaiting(wishes, recipeId, me) {
  for (const w of wishes) if (w && w.recipeId === recipeId && w.wishedBy === me) return true;
  return false;
}

/** The family's Sounds good on [recipe]: its snapshot and the new wish's fields (minus the id, as every web write). */
export function familyWish({ recipe, me, name, now, photoUrl = null }) {
  return {
    recipeId: recipe.id,
    snapshot: recipeSnapshot(recipe, photoUrl),
    wish: newWishFields({ recipeId: recipe.id, title: recipe.title, uid: me, name, now }),
  };
}
