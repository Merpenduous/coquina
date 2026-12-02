// The note split of the brand / size / note fields (Todd 2026-12-01: "Store it properly", "have a field for quantity and
// another for note"), for firebase/tools/migrate-brand-field.js. A plain-JS port of the phone's rule, which is
// coquina-app packages/core/src/pantry/brand.ts detailsFromNote (with PantryPackage.inNote / noteWithout and
// UnitConverter.parseUnit's weight and volume names). Keep the two in step: test/migrateBrandField.test.js checks this
// file against the same cases as the app's test/pantry/brand.test.ts (NOTE_CASES), and against the app's KNOWN_BRANDS
// when a coquina-app checkout is found (COQUINA_CORE_DIR or web/.core).
'use strict';

/** Brands common on US shelves (brand.ts KNOWN_BRANDS, same order). */
const KNOWN_BRANDS = Object.freeze([
  "Lawry's", 'McCormick', 'Badia', 'Morton', 'Great Value', 'Kroger', 'Simple Truth', 'Private Selection', 'Meijer',
  'Kirkland Signature', 'Kirkland', "Member's Mark", 'Market Pantry', 'Good & Gather', 'Signature Select', 'Food Club',
  'Clover Valley', 'Essential Everyday', 'Happy Belly', "Trader Joe's", '365', 'Whole Foods Market', 'Spice Islands',
  'Simply Organic', 'Penzeys', "Tone's", 'Durkee', 'Weber', "Kinder's", "Hunt's", 'Heinz', 'Kraft', "Campbell's", 'Goya',
  'Del Monte', "Bush's", 'Hormel', 'Barilla', "Kellogg's", 'General Mills', 'Nabisco', "Frank's RedHot", 'Tabasco',
  'Old El Paso', "Hellmann's", 'Best Foods', 'Swanson', 'Domino', 'C&H', 'King Arthur', 'Gold Medal', 'Pillsbury',
  "Land O'Lakes", 'Better Than Bouillon', 'Knorr', 'Lipton', 'Ragu', 'Prego', 'Rao\'s', 'Bertolli', 'Pompeian',
  'Crisco', 'Mazola', 'Argo', 'Clabber Girl', 'Arm & Hammer', 'Rumford', 'Fleischmann\'s', 'Red Star', 'Nestle',
  'Toll House', "Hershey's", 'Ghirardelli', 'Baker\'s', 'Karo', 'Kikkoman', 'La Choy', 'Lea & Perrins', "French's",
  "Hidden Valley", 'Kewpie', 'Huy Fong', 'Old Bay', 'Tony Chachere\'s', 'Zatarain\'s', 'Slap Ya Mama',
  'Mrs. Dash', 'Diamond Crystal', 'Bragg', 'Maldon', 'Jell-O', 'Quaker', 'Uncle Ben\'s',
  "Ben's Original", 'Mahatma', 'Ronzoni', 'Mueller\'s', 'De Cecco', 'Annie\'s', 'Velveeta', 'Philadelphia',
  'Daisy', 'Tillamook', 'Cabot', 'Sargento', 'Borden', 'Horizon', 'Fairlife', 'Silk', 'Blue Diamond', 'Planters',
  'Jif', 'Skippy', 'Smucker\'s', 'Welch\'s', 'Libby\'s', 'Green Giant', 'Birds Eye', 'Ore-Ida', 'Tyson', 'Oscar Mayer',
  'Bob\'s Red Mill', 'Hodgson Mill', 'Stonemill', 'Carlini', 'Specially Selected', 'Simply Nature', 'Great Value Organic',
  // 2026-12-02 ("clean up my pantry and split out brand"): more US shelf brands, store brands first.
  'Whole Foods', '365 by Whole Foods Market', '365 Everyday Value', 'Simple Truth Organic', 'Heritage Farm', 'Marketside',
  "Sam's Choice", 'Freshness Guaranteed', 'O Organics', 'Open Nature', 'Lucerne', 'Favorite Day', "Baker's Corner",
  'Happy Farms', 'Friendly Farms', 'Millville', 'Hy-Vee', 'H-E-B', 'HEB', 'Publix', 'Wegmans', 'Food Lion', 'Hannaford',
  'Wild Harvest', "Nature's Promise", 'Full Circle', 'Best Choice',
  'McCormick Gourmet', 'Frontier', 'Frontier Co-op', 'The Spice House', 'Watkins', 'Burlap & Barrel', 'Spiceology',
  'Iberia', 'El Guapo', 'Progresso', 'Pacific Foods', 'Imagine', 'College Inn', 'Kitchen Basics', "Wyler's", 'Herb-Ox',
  'Muir Glen', 'Cento', 'Rotel', 'Ro-Tel', 'Dole', "Van Camp's", 'Ranch Style', 'StarKist', 'Bumble Bee',
  'Chicken of the Sea', 'Classico', "Newman's Own", 'Colavita', 'Filippo Berio', 'California Olive Ranch', 'Wesson',
  'LouAna', 'Spectrum', 'King Arthur Baking', 'White Lily', 'Martha White', 'Arrowhead Mills', 'Bisquick', 'Imperial',
  'Dixie Crystals', 'Sugar In The Raw', 'Splenda', 'Truvia', 'Calumet', 'SAF', 'Nielsen-Massey', 'Nestle Toll House',
  'Guittard', 'Log Cabin', "Mrs. Butterworth's", 'Pearl Milling Company', 'Eagle Brand', 'Carnation', 'Cool Whip',
  'Kool-Aid', 'Kerrygold', "Breakstone's", 'Knudsen', 'Organic Valley', 'Almond Breeze', 'Chobani', 'Fage', 'Yoplait',
  'Dannon', 'Jimmy Dean', 'Johnsonville', 'Hillshire Farm', 'Perdue', 'Smithfield', 'Peter Pan', 'Nutella', 'Sun-Maid',
  'Rice-A-Roni', 'Near East', 'Ortega', 'La Costeña', 'Herdez', 'Pace', 'Taco Bell', "Sweet Baby Ray's", "Stubb's",
  'Cholula', 'Valentina', 'Tapatio', 'Texas Pete', 'Grey Poupon', "Gulden's", "Duke's", 'Thai Kitchen', 'Lee Kum Kee',
  'San-J', 'Mizkan', 'Marukan', 'Maggi', "Patak's", "Amy's", 'Keebler',
]);

// ---- the package size (PantryPackage.inNote / noteWithout; parseUnit's weight and volume names) ----

const NOTE_RX = /^\s*(\d+(?:\.\d+)?)\s*([a-zA-Z][a-zA-Z .]*?)\s+pack\b/i;
const LEAD_RX = /^\s*[·,;-]?\s*/;
const WEIGHT_VOLUME = new Set([
  'tsp', 'tsps', 'teaspoon', 'teaspoons', 'tspn',
  'tbsp', 'tbsps', 'tbs', 'tbl', 'tbls', 'tblsp', 'tablespoon', 'tablespoons',
  'cup', 'cups', 'c',
  'fl oz', 'floz', 'fl ozs', 'fluid ounce', 'fluid ounces', 'fl ounce', 'fl ounces',
  'pt', 'pts', 'pint', 'pints',
  'qt', 'qts', 'quart', 'quarts',
  'gal', 'gals', 'gallon', 'gallons',
  'ml', 'mls', 'milliliter', 'milliliters', 'millilitre', 'millilitres',
  'l', 'liter', 'liters', 'litre', 'litres', 'lt',
  'oz', 'ozs', 'ounce', 'ounces',
  'lb', 'lbs', 'pound', 'pounds',
  'g', 'gr', 'gram', 'grams', 'gramme', 'grammes',
  'kg', 'kgs', 'kilogram', 'kilograms', 'kilo', 'kilos',
]);

/** UnitConverter.parseUnit, then PantryPackage.of: a weight or volume unit name (tablespoon shorthands included). */
function isWeightOrVolume(token) {
  const t = String(token).trim();
  if (!t) return false;
  const stripped = t.replace(/\.+$/, '');
  if (['T', 'Tb', 'TB', 'Tbs', 'TBS', 't'].includes(stripped)) return true;
  const key = stripped.toLowerCase().replaceAll('.', ' ').replace(/\s+/g, ' ').trim();
  return WEIGHT_VOLUME.has(key);
}

/** PantryPackage.inNote(note) !== null. */
function sizeAtStart(note) {
  if (note === null || note === undefined) return false;
  const m = NOTE_RX.exec(note);
  if (!m) return false;
  const amount = Number(m[1]);
  return Number.isFinite(amount) && amount > 0 && isWeightOrVolume(m[2]);
}

/** PantryPackage.noteWithout(note). */
function noteWithout(note) {
  if (note === null || note === undefined) return null;
  if (!sizeAtStart(note)) return note;
  const rest = note.replace(NOTE_RX, '').replace(LEAD_RX, '').trim();
  return rest === '' ? null : rest;
}

// ---- the brand ----

const JOINERS = new Set(['&', 'and', 'of', 'the', 'de', 'la', 'n', "'n'", 'o']);

/** brand.ts looksLikeBrand. */
function looksLikeBrand(text) {
  const t = String(text).replace(/\s+/g, ' ').trim();
  if (t === '' || t.length > 30 || /\d/.test(t) || /[.!?:;,()/\\"]/.test(t)) return false;
  const words = t.split(' ');
  if (words.length > 4) return false;
  return words.every((w, i) => (i > 0 && JOINERS.has(w.toLowerCase())) || /^\p{Lu}/u.test(w));
}

const brandKey = (b) => String(b).replace(/\s+/g, ' ').trim().toLowerCase();

/** brand.ts knownBrandSet: KNOWN_BRANDS plus more lists of brands (nulls and blanks skipped), lower-cased. */
function knownBrandSet(...more) {
  const out = new Set(KNOWN_BRANDS.map(brandKey));
  for (const list of more) for (const b of list) if (b !== null && b !== undefined && String(b).trim() !== '') out.add(brandKey(b));
  return out;
}

/** brand.ts detailsFromNote: {brand, quantity, note} split out of a note, or null when it stays as it is. */
function detailsFromNote(note, known) {
  if (note === null || note === undefined) return null;
  let rest = note;
  let quantity = null;
  const m = NOTE_RX.exec(note);
  if (m !== null && sizeAtStart(note)) {
    quantity = `${m[1]} ${m[2].trim()}`;
    rest = noteWithout(note) ?? '';
  }
  let brand = null;
  const at = rest.lastIndexOf('·');
  const candidate = (at < 0 ? rest : rest.slice(at + 1)).replace(/\s+/g, ' ').trim();
  const before = at < 0 ? '' : rest.slice(0, at).trim();
  if (candidate !== '' && !sizeAtStart(candidate)) {
    const isKnown = known.has(brandKey(candidate));
    const scannerShape = quantity !== null && at < 0 && looksLikeBrand(candidate);
    if (isKnown || scannerShape) {
      brand = candidate;
      rest = before;
    }
  }
  if (brand === null && quantity === null) return null;
  const left = rest.trim();
  return { brand, quantity, note: left === '' ? null : left };
}

module.exports = { KNOWN_BRANDS, looksLikeBrand, knownBrandSet, detailsFromNote, sizeAtStart, noteWithout };
