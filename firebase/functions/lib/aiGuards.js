// Guards for the kinds whose answers the app writes into recipes: `organize`, `tidy` and (1.0.21) `adapt`.
// payloadProblem / answerProblem return null when fine, else a short fixed reason. Reasons never quote the payload or
// the answer. model.js throws on any reason and index.js gives the use back.
//
// They fail safe: when a rewrite cannot be shown to keep the recipe's numbers, it is refused and nothing changes.
'use strict';

const ORGANIZE_MAX_RECIPES = 20;

const isObj = (v) => Boolean(v) && typeof v === 'object' && !Array.isArray(v);
const isStrings = (v) => Array.isArray(v) && v.every((s) => typeof s === 'string');

// ---------------------------------------------------------------------------------------------- text and numbers

const NAMED = { amp: '&', nbsp: ' ', deg: '°', quot: '"', apos: "'", lt: '<', gt: '>', ndash: '–', mdash: '—',
  times: '×', frasl: '/', frac12: '½', frac14: '¼', frac34: '¾', frac13: '⅓', frac23: '⅔', frac18: '⅛', frac38: '⅜',
  frac58: '⅝', frac78: '⅞' };

function codePoint(n) {
  try { return String.fromCodePoint(n); } catch (e) { return ' '; }
}

/** Entities decoded, HTML tags dropped, so "&#189; cup" reads as "½ cup" and markup numbers are not recipe numbers. */
function plain(text) {
  return String(text)
    .replace(/<\/?[a-z][^>]*>/gi, ' ')
    .replace(/&#x([0-9a-f]{1,6});/gi, (_, h) => codePoint(parseInt(h, 16)))
    .replace(/&#(\d{1,7});/g, (_, d) => codePoint(Number(d)))
    .replace(/&([a-z]+\d*);/gi, (all, name) => NAMED[name.toLowerCase()] || all)
    .replace(/<\/?[a-z][^>]*>/gi, ' ')
    .replace(/⁄/g, '/')
    .replace(/−/g, '-')
    .replace(/[˚º]/g, '°')
    .replace(/ /g, ' ');
}

const GLYPHS = { '½': 1 / 2, '⅓': 1 / 3, '⅔': 2 / 3, '¼': 1 / 4, '¾': 3 / 4, '⅕': 1 / 5, '⅖': 2 / 5, '⅗': 3 / 5,
  '⅘': 4 / 5, '⅙': 1 / 6, '⅚': 5 / 6, '⅛': 1 / 8, '⅜': 3 / 8, '⅝': 5 / 8, '⅞': 7 / 8 };
const G = Object.keys(GLYPHS).join('');

const WORDS = { one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11,
  twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19,
  twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90, hundred: 100,
  dozen: 12, half: 0.5, quarter: 0.25, third: 1 / 3, fourth: 0.25, fifth: 0.2, sixth: 1 / 6, eighth: 1 / 8,
  halves: 0.5, quarters: 0.25, thirds: 1 / 3, fourths: 0.25, fifths: 0.2, sixths: 1 / 6, eighths: 1 / 8 };

/** "one third", "2 thirds": a counted fraction. */
const COUNTS = 'one|two|three|four|five|six|seven|eight|nine|ten';
const PARTS = 'hal(?:f|ves)|thirds?|quarters?|fourths?|fifths?|sixths?|eighths?';

// Order matters: mixed numbers, then fractions, glyphs, counted fractions, plain numbers, number words.
const NUMBER_RX = new RegExp(
  `(\\d+)(?:\\s+|-|\\s*(?:and|&)\\s*)(\\d+)\\s*/\\s*(\\d+)(?![\\d.])`
  + `|(\\d+)(?:\\s*|-|\\s*(?:and|&)\\s*)([${G}])`
  + `|(\\d+)\\s*/\\s*(\\d+)(?![\\d.])`
  + `|([${G}])`
  + `|\\b(\\d+|${COUNTS})[\\s-]+(${PARTS})\\b`
  + `|(\\d{1,3}(?:,\\d{3})+(?!\\d)(?:\\.\\d+)?|\\d+(?:\\.\\d+)?|\\.\\d+)`
  + `|\\b(${Object.keys(WORDS).join('|')})\\b`, 'gi');

const UNIT_ALIASES = {
  cup: ['cup', 'cups', 'c'], tbsp: ['tbsp', 'tbsps', 'tbs', 'tbl', 'tablespoon', 'tablespoons'],
  tsp: ['tsp', 'tsps', 'teaspoon', 'teaspoons'], oz: ['oz', 'ounce', 'ounces'],
  lb: ['lb', 'lbs', 'pound', 'pounds'], pint: ['pint', 'pints', 'pt'], quart: ['quart', 'quarts', 'qt', 'qts'],
  gallon: ['gallon', 'gallons', 'gal'], g: ['g', 'gram', 'grams', 'gr', 'gm'],
  kg: ['kg', 'kgs', 'kilo', 'kilos', 'kilogram', 'kilograms'], mg: ['mg'],
  ml: ['ml', 'milliliter', 'milliliters', 'millilitre', 'millilitres'],
  l: ['l', 'liter', 'liters', 'litre', 'litres'], min: ['min', 'mins', 'minute', 'minutes'],
  hour: ['h', 'hr', 'hrs', 'hour', 'hours'], sec: ['sec', 'secs', 'second', 'seconds'], day: ['day', 'days'],
  week: ['week', 'weeks'], month: ['month', 'months'],
  inch: ['inch', 'inches'], cm: ['cm', 'centimeter', 'centimeters', 'centimetre', 'centimetres'], mm: ['mm'],
  pct: ['percent'], degF: ['fahrenheit', 'farenheit', 'fahrenhiet', 'farenheight'],
  degC: ['celsius', 'celcius', 'centigrade'],
};
const UNIT_OF = new Map(Object.entries(UNIT_ALIASES).flatMap(([unit, names]) => names.map((n) => [n, unit])));

/** The word after a degree sign: "F", "celsius", "Farenheit"; plain 'deg' when it is neither. */
function degreeUnit(word) {
  const w = word.toLowerCase();
  if (w === 'f' || w === 'c') return `deg${w.toUpperCase()}`;
  const known = UNIT_OF.get(w);
  if (known === 'degF' || known === 'degC') return known;
  if (w.length >= 6) for (const u of ['degF', 'degC']) if (misspelledUnit(w, u)) return u;
  return 'deg';
}

/** The unit right after a number: {unit, word}. unit is null when the next word is not a unit we know. */
function unitAfter(rest, value) {
  let m = /^\s*(?:°|degrees?(?![a-z])|deg\b\.?)\s*([a-z]*)/i.exec(rest);
  if (m) return { unit: degreeUnit(m[1]), word: '' };
  if (/^\s*%/.test(rest)) return { unit: 'pct', word: '' };
  if (/^\s?(?:"|”|″)/.test(rest)) return { unit: 'inch', word: '' };
  m = /^[\s-]*(?:(?:an?|of)\s+)*([a-z]+)/i.exec(rest);
  if (!m) return { unit: null, word: '' };
  const raw = m[1];
  if (raw === 'T') return { unit: 'tbsp', word: raw };
  if (raw === 't') return { unit: 'tsp', word: raw };
  if (raw === 'F') return { unit: 'degF', word: raw };
  if (/^c$/i.test(raw) && (value < 0 || value >= 30)) return { unit: 'degC', word: raw };
  const word = raw.toLowerCase();
  return { unit: UNIT_OF.get(word) || null, word };
}

/** Every number in the text, in order, as {value, unit, word}. */
function numbersIn(text) {
  const s = plain(text);
  const out = [];
  NUMBER_RX.lastIndex = 0;
  let m;
  while ((m = NUMBER_RX.exec(s)) !== null) {
    let value;
    if (m[1] !== undefined) value = Number(m[1]) + Number(m[2]) / Number(m[3]);
    else if (m[4] !== undefined) value = Number(m[4]) + GLYPHS[m[5]];
    else if (m[6] !== undefined) value = Number(m[6]) / Number(m[7]);
    else if (m[8] !== undefined) value = GLYPHS[m[8]];
    else if (m[9] !== undefined) value = (WORDS[m[9].toLowerCase()] || Number(m[9])) * WORDS[m[10].toLowerCase()];
    else if (m[11] !== undefined) value = Number(m[11].replace(/,/g, ''));
    else value = WORDS[m[12].toLowerCase()];
    // "-18" inside a sentence is a negative; a leading "-" is a bullet and "10 -18" is a range.
    if (/[^\d\s]\s+-$/.test(s.slice(0, m.index))) value = -value;
    out.push({ value, end: NUMBER_RX.lastIndex, ...unitAfter(s.slice(NUMBER_RX.lastIndex), value) });
  }
  return out;
}

/**
 * Every unit, time and temperature word in the text, in order, wherever it stands ("1 heaping tablespoon",
 * "20 (minutes)"): {unit} for one we know, {word} for any other word. Inches are left to the per-number check.
 */
function unitsIn(text) {
  const s = plain(text);
  const numbers = numbersIn(text);
  const rx = /(?:°|(?<![a-z])(?:degrees?|deg\b\.?))\s*([a-z]*)|%|[a-z]+(?:['’][a-z]+)*/gi;
  const out = [];
  let m;
  while ((m = rx.exec(s)) !== null) {
    if (m[1] !== undefined) {
      const unit = degreeUnit(m[1]);
      out.push({ unit });
      if (unit === 'deg') rx.lastIndex -= m[1].length;
      continue;
    }
    const raw = m[0];
    const word = raw.toLowerCase();
    let unit = UNIT_OF.get(word) || null;
    if (raw === '%') unit = 'pct';
    else if (raw === 'T') unit = 'tbsp';
    else if (raw === 't') unit = 'tsp';
    else if (raw === 'F') unit = 'degF';
    else if (word === 'c') {
      const at = m.index;
      const before = numbers.filter((n) => n.end <= at).pop();
      if (before && (before.value < 0 || before.value >= 30)) unit = 'degC';
    }
    if (unit !== 'inch') out.push(unit ? { unit } : { word });
  }
  return out;
}

/** The same units in the same order; only a misspelled one ("tabelspoons") may turn into a unit. */
function sameUnits(original, rewritten) {
  const before = unitsIn(original);
  const after = unitsIn(rewritten).filter((u) => u.unit).map((u) => u.unit);
  let reach = new Set([0]);
  for (const b of before) {
    const next = new Set();
    for (const at of reach) {
      if (b.unit) {
        if (after[at] === b.unit) next.add(at + 1);
      } else {
        next.add(at);
        if (at < after.length && misspelledUnit(b.word, after[at])) next.add(at + 1);
      }
    }
    reach = next;
  }
  return reach.has(after.length);
}

function editDistance(a, b) {
  let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i += 1) {
    const row = [i];
    for (let j = 1; j <= b.length; j += 1) {
      row[j] = Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
    prev = row;
  }
  return prev[b.length];
}

/** A misspelled unit ("tabelspoons") may become the real one; a missing unit may not be invented. */
function misspelledUnit(word, unit) {
  if (word.length < 4) return false;
  const allowed = word.length < 7 ? 1 : 2;
  return (UNIT_ALIASES[unit] || []).some((name) => name.length >= 3 && editDistance(word, name) <= allowed);
}

function sameUnit(a, b) {
  if (a.unit === b.unit) return true;
  if (a.unit === null) return (b.unit === 'inch' && a.word === 'in') || misspelledUnit(a.word, b.unit);
  return a.unit === 'inch' && b.unit === null && b.word === 'in';
}

/** Equal in value: ½, 1/2 and 0.5 match, and so do ⅓ and 0.33. */
const sameValue = (a, b) => Number.isFinite(a) && Number.isFinite(b) && Math.abs(a - b) <= 0.006;

function sameNumbers(original, rewritten) {
  const a = numbersIn(original);
  const b = numbersIn(rewritten);
  return a.length === b.length && a.every((n, i) => sameValue(n.value, b[i].value) && sameUnit(n, b[i]))
    && sameUnits(original, rewritten);
}

/** "2. Mix" on the second line (or "Step 2: Mix") without its numbering; null when the line has none. */
function withoutNumbering(line, index) {
  const s = plain(line).trim();
  const m = /^(?:step\s*(\d{1,3})\s*[.):-]?|(\d{1,3})\s*[.):])(?:\s+|(?=[a-z]))/i.exec(s);
  if (!m || Number(m[1] || m[2]) !== index + 1) return null;
  return s.slice(m[0].length);
}

// ----------------------------------------------------------------------------------------- diet and allergy words

const CLAIM_RX = new RegExp('\\b(?:(?:gluten|dairy|lactose|nuts?|peanut|egg|soy|wheat|sugar|grain|shellfish|fish|milk'
  + '|allergen|fat|salt|sodium|carb) free|free of \\w+|vegan|vegetarian|pescatarian|keto\\w*|paleo|whole30|halal|kosher'
  + '|celiac|coeliac|diabetic|hypoallergenic|allerg\\w*|fodmap|low (?:carb|fat|sodium|sugar|calorie))\\b', 'g');

function claimsIn(text) {
  const s = plain(text).toLowerCase().replace(/[-‐‑–]/g, ' ').replace(/\s+/g, ' ');
  return [...new Set(s.match(CLAIM_RX) || [])].sort();
}

const addsClaim = (original, rewritten) => {
  const had = claimsIn(original);
  return claimsIn(rewritten).some((c) => !had.includes(c));
};

const sameClaims = (a, b) => claimsIn(a).join('|') === claimsIn(b).join('|');

// -------------------------------------------------------------------------------------------------------- organize

function organizePayloadProblem(p) {
  if (!isStrings(p.courses) || !p.courses.length) return 'organize payload has no courses';
  if (!Array.isArray(p.recipes) || !p.recipes.length) return 'organize payload has no recipes';
  if (p.recipes.length > ORGANIZE_MAX_RECIPES) return 'organize payload has too many recipes';
  const ids = p.recipes.map((r) => (isObj(r) ? r.id : null));
  if (!ids.every((id) => typeof id === 'string' && id.trim())) return 'organize payload has a recipe without an id';
  if (new Set(ids).size !== ids.length) return 'organize payload repeats a recipe id';
  return null;
}

function organizeProblem(p, answer) {
  const sent = new Map(p.recipes.map((r) => [r.id, r]));
  const seen = new Set();
  for (const r of answer.recipes) {
    if (!sent.has(r.id)) return 'organize returned an unknown id';
    if (seen.has(r.id)) return 'organize returned a duplicate id';
    seen.add(r.id);
    if (!r.courses.every((c) => p.courses.includes(c))) return 'organize returned an unknown course';
    // JSON.stringify keeps the fields apart, so words from two fields never join into one claim.
    if (addsClaim(JSON.stringify(sent.get(r.id)), JSON.stringify([r.tags, r.cuisine]))) {
      return 'organize added a diet or allergy claim';
    }
  }
  // Nothing is dropped silently: a recipe that was sent and not answered is a failed answer.
  if (seen.size !== sent.size) return 'organize left out a recipe';
  return null;
}

// ------------------------------------------------------------------------------------------------------------ tidy

function tidyPayloadProblem(p) {
  if (typeof p.title !== 'string' || !isStrings(p.ingredients) || !isStrings(p.steps)) return 'tidy payload is malformed';
  if (!p.ingredients.length && !p.steps.length) return 'tidy payload has nothing to tidy';
  return null;
}

const norm = (s) => plain(s).toLowerCase().replace(/[^\p{L}\p{N}½⅓⅔¼¾⅛⅜⅝⅞]+/gu, ' ').trim();

function linesProblem(name, before, after) {
  if (before.length !== after.length) return `tidy changed the number of ${name}`;
  // An ingredient's leading "1." could be an amount, so it counts as numbering only when every line is numbered.
  const allNumbered = before.length > 1 && before.every((line, i) => withoutNumbering(line, i) !== null);
  const originals = before.map(norm);
  for (let i = 0; i < before.length; i += 1) {
    if (Boolean(before[i].trim()) !== Boolean(after[i].trim())) return `tidy emptied or filled one of the ${name}`;
    const bare = name === 'steps' || allNumbered ? withoutNumbering(before[i], i) : null;
    if (!sameNumbers(before[i], after[i]) && !(bare !== null && sameNumbers(bare, after[i]))) {
      return `tidy changed a number in the ${name}`;
    }
    if (!sameClaims(before[i], after[i])) return `tidy changed a diet or allergy word in the ${name}`;
    const now = norm(after[i]);
    if (now && now !== originals[i] && originals.some((o, j) => j !== i && o === now)) {
      return `tidy moved one of the ${name}`;
    }
  }
  return null;
}

function tidyProblem(p, answer) {
  if (Boolean(p.title.trim()) !== Boolean(answer.title.trim())) return 'tidy emptied or filled the title';
  if (!sameNumbers(p.title, answer.title)) return 'tidy changed a number in the title';
  if (!sameClaims(p.title, answer.title)) return 'tidy changed a diet or allergy word in the title';
  const lines = linesProblem('ingredients', p.ingredients, answer.ingredients)
    || linesProblem('steps', p.steps, answer.steps);
  if (lines) return lines;
  if (addsClaim(JSON.stringify(p), JSON.stringify(answer.changes))) return 'tidy added a diet or allergy claim';
  return null;
}

// ------------------------------------------------------------------------------------ repair (Todd's change, 1.0.25)
// Before 1.0.25 one bad line (a number written differently, a tag that read as a diet claim) refused the WHOLE answer:
// the cook saw "Can't reach advanced features", and two refusals in a row stopped the run. Now the answer is repaired
// first and only what cannot be repaired is refused: a line that fails a check gets its original text back, a trivial
// edit (case, spacing, punctuation, the same amount written another way) is undone, a diet or allergy tag or a junk
// tag ("If", "a", "12") is dropped. The checks themselves are unchanged and still run on the repaired answer.

/** A line's identity for "is this edit trivial?": case, spacing, punctuation and number / unit spelling ignored. */
function trivialKey(text) {
  NUMBER_RX.lastIndex = 0;
  const s = String(text).replace(/⁄/g, '/').replace(/(?<=\d\s*)T\b\.?/g, ' tbsp ').replace(/(?<=\d\s*)t\b\.?/g, ' tsp ')
    .replace(NUMBER_RX, (...m) => {
    let value;
    if (m[1] !== undefined) value = Number(m[1]) + Number(m[2]) / Number(m[3]);
    else if (m[4] !== undefined) value = Number(m[4]) + GLYPHS[m[5]];
    else if (m[6] !== undefined) value = Number(m[6]) / Number(m[7]);
    else if (m[8] !== undefined) value = GLYPHS[m[8]];
    else if (m[9] !== undefined) value = (WORDS[m[9].toLowerCase()] || Number(m[9])) * WORDS[m[10].toLowerCase()];
    else if (m[11] !== undefined) value = Number(m[11].replace(/,/g, ''));
    else value = WORDS[m[12].toLowerCase()];
    return ` n${Math.round(value * 1000)} `;
  });
  return s.toLowerCase()
    .replace(/(n\d+)\s*(?:to|-|–|—)\s*(?=n\d)/g, '$1 ') // "2 to 3" = "2-3" = "2–3"
    .replace(/[a-z]+/g, (w) => UNIT_OF.get(w) || w)
    .replace(/[^\p{L}\p{N}<>&]+/gu, '');
}

const isTrivialEdit = (before, after) => before !== after && trivialKey(before) === trivialKey(after);

/** One line of a tidy answer: the rewrite when it passes every check and says something new, else the original. */
function repairedLine(before, after, index, steps, allNumbered, originals) {
  if (Boolean(before.trim()) !== Boolean(after.trim())) return after; // left for tidyProblem to refuse
  const bare = steps || allNumbered ? withoutNumbering(before, index) : null;
  const numbersOk = sameNumbers(before, after) || (bare !== null && sameNumbers(bare, after));
  if (!numbersOk || !sameClaims(before, after)) return before;
  const now = norm(after);
  if (now && now !== originals[index] && originals.some((o, j) => j !== index && o === now)) return before;
  if (isTrivialEdit(before, after)) return before;
  return after;
}

function repairTidy(p, answer) {
  if (!isObj(p) || typeof p.title !== 'string' || !isStrings(p.ingredients) || !isStrings(p.steps)) return null;
  const fix = (name, before, after, steps) => {
    if (before.length !== after.length) return after;
    const allNumbered = before.length > 1 && before.every((line, i) => withoutNumbering(line, i) !== null);
    const originals = before.map(norm);
    return after.map((line, i) => repairedLine(before[i], line, i, steps, allNumbered, originals));
  };
  const title = Boolean(p.title.trim()) !== Boolean(answer.title.trim()) ? answer.title
    : sameNumbers(p.title, answer.title) && sameClaims(p.title, answer.title) && !isTrivialEdit(p.title, answer.title)
      ? answer.title : p.title;
  const ingredients = fix('ingredients', p.ingredients, answer.ingredients, false);
  const steps = fix('steps', p.steps, answer.steps, true);
  const undone = (title !== answer.title) || ingredients.some((l, i) => l !== answer.ingredients[i])
    || steps.some((l, i) => l !== answer.steps[i]);
  const same = (a, b) => a.length === b.length && a.every((l, i) => l === b[i]);
  const unchanged = title === p.title && same(ingredients, p.ingredients) && same(steps, p.steps);
  // The model's own list of changes may describe a line that was undone, so it is passed on only when nothing was.
  const changes = unchanged ? [] : undone ? [] : answer.changes;
  return { ...answer, title, ingredients, steps, changes, ...(unchanged ? { unchanged: true } : {}) };
}

/** Words that are never a tag on their own: "If", "and", "a", "12", "--". */
const STOP_WORDS = new Set(('a an and are as at be but by can for from has have how i if in into is it its no not of '
  + 'on or so than that the then this to too us we what when with you your yours our very '
  + 'just only also more most some any all each per via etc misc other others none recipe recipes').split(' '));

function isJunkTag(tag) {
  const t = String(tag).trim();
  if (!t) return true;
  const letters = t.replace(/[^\p{L}]/gu, '');
  if (letters.length < 2) return true; // "A", "12", "1/2", "--", "3 C"
  const words = t.toLowerCase().split(/[^\p{L}\p{N}']+/u).filter(Boolean);
  return words.length > 0 && words.every((w) => STOP_WORDS.has(w) || !/\p{L}/u.test(w));
}

function repairOrganize(p, answer) {
  if (!isObj(p) || !Array.isArray(p.recipes) || !isStrings(p.courses)) return null;
  const sent = new Map(p.recipes.filter(isObj).map((r) => [r.id, r]));
  const recipes = answer.recipes.map((r) => {
    const original = sent.get(r.id);
    if (!original) return r; // left for organizeProblem to refuse
    const was = JSON.stringify(original);
    const seen = new Set();
    const tags = r.tags.map((t) => t.trim()).filter((t) => {
      const key = t.toLowerCase();
      if (isJunkTag(t) || seen.has(key) || addsClaim(was, JSON.stringify([t]))) return false;
      seen.add(key);
      return true;
    });
    const cuisine = isJunkTag(r.cuisine) || addsClaim(was, JSON.stringify([r.cuisine])) ? '' : r.cuisine.trim();
    const courses = r.courses.filter((c) => p.courses.includes(c));
    return { ...r, tags, cuisine, courses: courses.length ? courses : r.courses };
  });
  return { ...answer, recipes };
}

// ------------------------------------------------------------------------- tidybatch (Todd's change, app 1.0.38)
// Batch Clean up: several recipes per call. The model returns only the changed lines; each recipe is rebuilt and goes
// through repairTidy + tidyProblem exactly like a single `tidy`. A recipe whose answer is missing or still fails a
// check comes back as its original text with `refused: true` (and `unchanged: true`), so one bad recipe never costs
// the others their clean up. The answer always has one entry per recipe sent, in the same order.
const TIDY_BATCH_MAX = 6;

function tidyBatchPayloadProblem(p) {
  if (!Array.isArray(p.recipes) || !p.recipes.length) return 'tidybatch payload has no recipes';
  if (p.recipes.length > TIDY_BATCH_MAX) return 'tidybatch payload has too many recipes';
  const ids = p.recipes.map((r) => (isObj(r) ? r.id : null));
  if (!ids.every((id) => typeof id === 'string' && id.trim())) return 'tidybatch payload has a recipe without an id';
  if (new Set(ids).size !== ids.length) return 'tidybatch payload repeats a recipe id';
  for (const r of p.recipes) {
    const bad = tidyPayloadProblem(r);
    if (bad) return bad.replace(/^tidy/, 'tidybatch');
  }
  return null;
}

/** [lines] with the model's {index, text} edits applied; an edit outside the lines or of the wrong shape is ignored. */
function applyEdits(lines, edits) {
  const out = lines.slice();
  for (const e of Array.isArray(edits) ? edits : []) {
    if (isObj(e) && Number.isInteger(e.index) && e.index >= 0 && e.index < out.length && typeof e.text === 'string') {
      out[e.index] = e.text;
    }
  }
  return out;
}

function repairTidyBatch(p, answer) {
  if (!isObj(p) || !Array.isArray(p.recipes) || !isObj(answer)) return null;
  const got = new Map();
  for (const r of Array.isArray(answer.recipes) ? answer.recipes : []) {
    if (isObj(r) && typeof r.id === 'string' && !got.has(r.id)) got.set(r.id, r);
  }
  const recipes = p.recipes.map((sent) => {
    const keep = { id: sent.id, title: sent.title, ingredients: sent.ingredients, steps: sent.steps, changes: [],
      unchanged: true };
    const r = got.get(sent.id);
    if (!r) return { ...keep, refused: true };
    const full = {
      title: typeof r.title === 'string' ? r.title : sent.title,
      ingredients: applyEdits(sent.ingredients, r.ingredientEdits),
      steps: applyEdits(sent.steps, r.stepEdits),
      changes: isStrings(r.changes) ? r.changes.slice(0, 6) : [],
    };
    const fixed = repairTidy(sent, full);
    if (!fixed || tidyProblem(sent, fixed)) return { ...keep, refused: true };
    return { id: sent.id, title: fixed.title, ingredients: fixed.ingredients, steps: fixed.steps,
      changes: fixed.changes, ...(fixed.unchanged ? { unchanged: true } : {}) };
  });
  return { recipes };
}

function tidyBatchProblem(p, answer) {
  if (!isObj(answer) || !Array.isArray(answer.recipes) || answer.recipes.length !== p.recipes.length) {
    return 'tidybatch answer does not match the recipes sent';
  }
  for (let i = 0; i < p.recipes.length; i++) {
    const r = answer.recipes[i];
    if (!isObj(r) || r.id !== p.recipes[i].id) return 'tidybatch answer does not match the recipes sent';
    if (!r.refused && tidyProblem(p.recipes[i], r)) return 'tidybatch answer failed a check';
  }
  return null;
}

const REPAIRS = Object.freeze({ organize: repairOrganize, tidy: repairTidy, tidybatch: repairTidyBatch,
  standardize: (p, answer) => repairStandardize(p, answer) });

/** The answer with what can be repaired repaired (see above); the schema-valid answer as it was for other kinds. */
function repairAnswer(kind, payload, answer) {
  const fix = REPAIRS[kind];
  if (!fix) return answer;
  try {
    return fix(parse(payload), answer) || answer;
  } catch (e) {
    return answer; // the checks after this still refuse anything unsafe
  }
}

// ----------------------------------------------------------------------------------------------------------- adapt
// Todd's change (1.0.21): "Adapt to my preferences". Unlike tidy, swaps ARE the point: ingredients, amounts and steps
// may all change, so no line or number check. What is still refused: an empty rewrite, and ANY diet or allergy word
// the original recipe did not have (title, ingredients, steps or changes). The cook's preferences ("No dairy",
// "Vegetarian swap") are deliberately NOT part of the baseline: asking for a swap never licenses a claim.

function adaptPayloadProblem(p) {
  if (typeof p.title !== 'string' || !isStrings(p.ingredients) || !isStrings(p.steps) || !isStrings(p.preferences)) {
    return 'adapt payload is malformed';
  }
  if (!p.ingredients.length && !p.steps.length) return 'adapt payload has nothing to adapt';
  if (!p.preferences.some((s) => s.trim())) return 'adapt payload has no preferences';
  return null;
}

// Todd's change (1.0.22): the answer starts with a verdict. "not" carries only a reason (nothing is rewritten, nothing
// is saved); "partly" must name what it could not meet. The reason and the unmet list may repeat the cook's own words
// ("Vegetarian swap") but add no other diet or allergy word; the rewrite is checked exactly as before.
const ADAPT_VERDICTS = Object.freeze(['adaptable', 'partly', 'not']);

function adaptProblem(p, answer) {
  const filled = (lines) => lines.some((s) => s.trim());
  if (!ADAPT_VERDICTS.includes(answer.verdict)) return 'adapt gave no verdict';
  const asked = JSON.stringify([p.title, p.ingredients, p.steps, p.preferences]);
  if (addsClaim(asked, JSON.stringify([answer.reason, answer.unmetPreferences]))) {
    return 'adapt added a diet or allergy claim to its reason';
  }
  if (answer.verdict === 'not') return answer.reason.trim() ? null : 'adapt said not without a reason';
  if (answer.verdict === 'partly' && !filled(answer.unmetPreferences)) return 'adapt said partly but named nothing unmet';
  if (!answer.title.trim()) return 'adapt emptied the title';
  if (p.ingredients.length && !filled(answer.ingredients)) return 'adapt emptied the ingredients';
  if (p.steps.length && !filled(answer.steps)) return 'adapt emptied the steps';
  // JSON.stringify keeps the lines apart, so words from two lines never join into one claim.
  const original = JSON.stringify([p.title, p.ingredients, p.steps]);
  if (addsClaim(original, JSON.stringify([answer.title, answer.ingredients, answer.steps, answer.changes]))) {
    return 'adapt added a diet or allergy claim';
  }
  return null;
}

// ---------------------------------------------------------------------------------------------------------- entry

// ----------------------------------------------------------------------------------------------------- standardize
// Todd 2026-12-01 (item 8): "Standardize ingredients". Each answer line says which payload line it is ("from"), so
// the list may be reordered (within its section only) but never shortened, merged or padded. A rewritten line keeps
// its text only when every number, unit and diet or allergy word survived (the same checks as Clean up); otherwise
// the original line goes back. An answer whose order is unusable keeps the original order.

function standardizePayloadProblem(p) {
  if (typeof p.title !== 'string' || !isStrings(p.ingredients)) return 'standardize payload is malformed';
  if (!p.ingredients.length) return 'standardize payload has no ingredients';
  if (p.steps !== undefined && !isStrings(p.steps)) return 'standardize payload is malformed';
  if (p.sections !== undefined && !(isStrings(p.sections) && p.sections.length === p.ingredients.length)) {
    return 'standardize payload sections do not match its ingredients';
  }
  return null;
}

const sectionOf = (p, i) => (Array.isArray(p.sections) ? String(p.sections[i] || '').trim() : '');

/** Payload line indexes in the answer's order, or null unless every line appears exactly once, each in its section. */
function standardizeOrder(p, answer) {
  const n = p.ingredients.length;
  const items = Array.isArray(answer.ingredients) ? answer.ingredients : [];
  if (items.length !== n) return null;
  const order = items.map((it) => (isObj(it) ? it.from : null));
  if (!order.every((i) => Number.isInteger(i) && i >= 0 && i < n) || new Set(order).size !== n) return null;
  return order.every((from, at) => sectionOf(p, from) === sectionOf(p, at)) ? order : null;
}

const NUMBER_WORDS = Object.freeze({ one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9,
  ten: 10, eleven: 11, twelve: 12 });
/** "two eggs" read as "2 eggs": the house style writes small number words as digits, which is not a change. */
const withDigits = (s) => s.replace(/\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b/gi,
  (w) => String(NUMBER_WORDS[w.toLowerCase()]));

function goodStandardLine(before, after) {
  return typeof after === 'string' && Boolean(after.trim()) === Boolean(before.trim())
    && (sameNumbers(before, after) || sameNumbers(withDigits(before), after)) && sameClaims(before, after);
}

function repairStandardize(p, answer) {
  if (!isObj(p) || !isStrings(p.ingredients) || !isObj(answer)) return null;
  const items = Array.isArray(answer.ingredients) ? answer.ingredients : [];
  const byFrom = new Map();
  for (const it of items) {
    if (isObj(it) && Number.isInteger(it.from) && !byFrom.has(it.from)) byFrom.set(it.from, it.line);
  }
  const usable = standardizeOrder(p, answer);
  const order = usable || p.ingredients.map((_, i) => i);
  let undone = !usable;
  const ingredients = order.map((from) => {
    const before = p.ingredients[from];
    const after = byFrom.get(from);
    if (goodStandardLine(before, after)) return { from, line: after };
    undone = true;
    return { from, line: before };
  });
  const unchanged = ingredients.every((it, at) => it.from === at && it.line === p.ingredients[at]);
  const changes = unchanged || undone || !isStrings(answer.changes) ? [] : answer.changes.slice(0, 4);
  return { ...answer, ingredients, changes, ...(unchanged ? { unchanged: true } : {}) };
}

function standardizeProblem(p, answer) {
  if (!standardizeOrder(p, answer)) return 'standardize lost, repeated or moved a line out of its section';
  for (const it of answer.ingredients) {
    if (!goodStandardLine(p.ingredients[it.from], it.line)) return 'standardize changed a number, unit or diet word';
  }
  return null;
}

// -------------------------------------------------------------------------------------------- filecollections, compare

const MAX_PATH_PARTS = 3;
const MAX_PATH_CHARS = 120;

function fileCollectionsPayloadProblem(p) {
  if (!Array.isArray(p.recipes) || !p.recipes.length) return 'filecollections payload has no recipes';
  if (p.recipes.length > ORGANIZE_MAX_RECIPES) return 'filecollections payload has too many recipes';
  if (p.collections !== undefined && !isStrings(p.collections)) return 'filecollections payload collections are not strings';
  const ids = p.recipes.map((r) => (isObj(r) ? r.id : null));
  if (!ids.every((id) => typeof id === 'string' && id.trim())) return 'filecollections payload has a recipe without an id';
  if (new Set(ids).size !== ids.length) return 'filecollections payload repeats a recipe id';
  return null;
}

/** "" (nothing fits) or 1 to 3 non-empty names joined by "/", not too long. */
function goodPath(path) {
  if (path === '') return true;
  if (path.length > MAX_PATH_CHARS) return false;
  const parts = path.split('/').map((s) => s.trim());
  return parts.length <= MAX_PATH_PARTS && parts.every((s) => s !== '');
}

function fileCollectionsProblem(p, answer) {
  const sent = new Map(p.recipes.map((r) => [r.id, r]));
  const seen = new Set();
  for (const r of answer.recipes) {
    if (!sent.has(r.id)) return 'filecollections returned an unknown id';
    if (seen.has(r.id)) return 'filecollections returned a duplicate id';
    seen.add(r.id);
    if (!goodPath(r.path)) return 'filecollections returned a bad path';
    if (addsClaim(JSON.stringify(sent.get(r.id)), JSON.stringify(r.path))) return 'filecollections added a diet or allergy claim';
  }
  if (seen.size !== sent.size) return 'filecollections left out a recipe';
  return null;
}

function comparePayloadProblem(p) {
  if (!Array.isArray(p.recipes) || p.recipes.length < 2) return 'compare payload needs at least two recipes';
  if (p.recipes.length > 5) return 'compare payload has more than five recipes';
  if (!p.recipes.every((r) => isObj(r) && typeof r.title === 'string' && isStrings(r.ingredients || []) && isStrings(r.steps || []))) {
    return 'compare payload has a recipe without a title, ingredients or steps';
  }
  return null;
}

function compareProblem(p, answer) {
  if (!answer.summary.trim()) return 'compare gave no summary';
  if (answer.differences.length > 8) return 'compare listed too many differences';
  if (addsClaim(JSON.stringify(p.recipes), JSON.stringify(answer))) return 'compare added a diet or allergy claim';
  return null;
}

const GUARDS = Object.freeze({
  organize: { payload: organizePayloadProblem, answer: organizeProblem },
  tidy: { payload: tidyPayloadProblem, answer: tidyProblem },
  tidybatch: { payload: tidyBatchPayloadProblem, answer: tidyBatchProblem },
  adapt: { payload: adaptPayloadProblem, answer: adaptProblem },
  standardize: { payload: standardizePayloadProblem, answer: standardizeProblem },
  filecollections: { payload: fileCollectionsPayloadProblem, answer: fileCollectionsProblem },
  compare: { payload: comparePayloadProblem, answer: compareProblem },
});

function parse(payload) {
  try { return JSON.parse(payload); } catch (e) { return null; }
}

/** Why this payload cannot be sent to the model (its answer could not be checked), or null. */
function payloadProblem(kind, payload) {
  if (!GUARDS[kind]) return null;
  const p = parse(payload);
  return isObj(p) ? GUARDS[kind].payload(p) : `${kind} payload is malformed`;
}

/** Why this (schema-valid) answer must be refused, or null. */
function answerProblem(kind, payload, answer) {
  return GUARDS[kind] ? GUARDS[kind].answer(parse(payload), answer) : null;
}

module.exports = { ORGANIZE_MAX_RECIPES, TIDY_BATCH_MAX, ADAPT_VERDICTS, payloadProblem, answerProblem, repairAnswer, isJunkTag,
  trivialKey, numbersIn, sameNumbers, claimsIn };
