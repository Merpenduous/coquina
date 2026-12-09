// Which recipes the meal plan page offers (Todd, 2026-12-08: "meal plan search didn't know I was in family recipes").
// The family's plan offers the family box's recipes as well as My box's, in both places a recipe is picked on the plan:
// the Recipes list beside the calendar (search, filters, drag onto a day, +) and quick add (double-click a day). Your own
// plan offers My box only. Until 2026-12-08 the Recipes list offered My box only, whichever plan showed, so a family
// recipe could not be found there; and quick add took the family box's titles once, when it opened, so a box still
// loading then offered none of them.

/** The plan's Recipes list: My box's recipes, then (on the family's plan) the family box's tiles (family_box.js
 *  tileRecipe: they carry `_item`), leaving out any whose id My box already has. */
export function planSideRecipes(mine, familyTiles, familyPlan) {
  if (!familyPlan || !familyTiles.length) return mine;
  const own = new Set(mine.map((r) => r.id));
  return [...mine, ...familyTiles.filter((r) => !own.has(r.id))];
}

/** A family box tile (not a recipe of My box): planned through the family box, with no recipe menu of its own here. */
export const isBoxTile = (r) => !!r && !!r._item;

/** Quick add's recipes ({id, title, from}, quick_add.js quickAddRows): My box's, then (on the family's plan) the
 *  family box's titles. Asked for again on every keystroke, so titles that arrive after the dialog opened are found. */
export function quickAddPool(mine, familyTitles, familyPlan) {
  return [
    ...mine.map((r) => ({ id: r.id, title: r.title || '', from: 'mine' })),
    ...(familyPlan ? familyTitles.map((x) => ({ id: x.id, title: x.title || '', from: 'family' })) : []),
  ];
}
