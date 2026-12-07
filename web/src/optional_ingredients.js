// Optional ingredients (Todd, 2026-12-07): the website's twin of the app's core model/optionalIngredients.ts
// (coquina-app), kept here until coquina-core.ref moves past it. An ingredient with `optional: true` is in the
// recipe's Optional section; `off: true` (only with optional) means "leave it out this time". Both are written only
// when true, inside the recipe's own `ingredients`, so a recipe without them is unchanged.
//
// The stored list keeps its order (steps point at ingredients by index); the section is how the page SHOWS it.
// Off ones stay off the grocery list a planned meal adds and the pantry "I made this" draws down; "what can I make"
// never counts an optional one as missing; print and share list them under "Optional".

export const OPTIONAL_HEADING = 'Optional';

/** The app's LINE_RX / SECTION_RX: "to taste" and "for serving" are deliberately not optional. */
const LINE_RX = /\b(?:optional(?:ly)?|if desired|if you like|if you'd like|if using|if preferred|for garnish(?:ing)?|to garnish|garnish(?:es)?|for decorat(?:ion|ing))\b/i;
const SECTION_RX = /\b(?:optional|garnish(?:es)?|for garnish(?:ing)?|to garnish)\b/i;

export const isOptional = (i) => i?.optional === true;
/** False only for an optional ingredient switched off. */
export const isOn = (i) => i?.optional !== true || i?.off !== true;
/** The ingredients in use this time (not index-aligned: never use with step references). */
export const usedIngredients = (list) => (Array.isArray(list) ? list.filter(isOn) : []);

/** True when the line, its note or its section heading says it is optional. */
export function looksOptional(i) {
  if (!i) return false;
  if (typeof i.section === 'string' && SECTION_RX.test(i.section)) return true;
  return LINE_RX.test(String(i.raw ?? '')) || (typeof i.note === 'string' && LINE_RX.test(i.note));
}

/** [i] in the Optional section or not; leaving it turns it back on. */
export function withOptional(i, optional) {
  if (optional === (i.optional === true) && (optional || i.off === undefined)) return i;
  const { optional: _o, off: _x, ...rest } = i;
  return optional ? { ...rest, optional: true, ...(i.off === true ? { off: true } : {}) } : rest;
}

/** [i] switched on or off (only an optional one can be off). */
export function withOn(i, on) {
  if (i.optional !== true || on === (i.off !== true)) return i;
  const { off: _x, ...rest } = i;
  return on ? rest : { ...rest, off: true };
}

export const setOn = (list, index, on) => list.map((i, k) => (k === index ? withOn(i, on) : i));

/** An import's list with the lines that say they are optional in the Optional section (on). */
export const markFound = (list) =>
  (list || []).map((i) => (i && i.optional === undefined && looksOptional(i) ? { ...i, optional: true } : i));

/** The list as shown: main ingredients, then optional ones, each with its stored index. */
export function splitIngredients(list) {
  const main = [];
  const optional = [];
  (list || []).forEach((ingredient, index) => (isOptional(ingredient) ? optional : main).push({ ingredient, index }));
  return { main, optional };
}

/**
 * The Add form's prefill: imported text lines (with "Section:" heading lines, as ingredientsToText writes them) split
 * into the main box's lines and the Optional box's lines. A heading that itself says optional is dropped.
 */
export function splitLines(lines) {
  const main = [];
  const optional = [];
  let section = null;
  for (const raw of lines || []) {
    const t = String(raw).trim();
    const head = /^(?:#+\s*)?(.+?):$/.exec(t) || /^#+\s*(.+)$/.exec(t);
    if (head && !/\d/.test(head[1].slice(0, 2))) {
      section = head[1].trim();
      if (!SECTION_RX.test(section)) main.push(raw);
      continue;
    }
    (t !== '' && looksOptional({ raw: t, section }) ? optional : main).push(raw);
  }
  return { main, optional };
}
