// Reads a recipe out of a web page's schema.org Recipe data (JSON-LD), the same structured data the app's importer
// reads first. Runs in the Worker (no CORS there) and is pure, so node --test can check it. No AI involved.

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', '#39': "'", deg: '°', frac12: '½', frac14: '¼', frac34: '¾' };

export function decodeEntities(s) {
  return String(s).replace(/&(#x[0-9a-f]+|#\d+|[a-z0-9]+);/gi, (m, e) => {
    if (e[0] === '#') {
      const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(n) && n > 0 && n < 0x110000 ? String.fromCodePoint(n) : m;
    }
    return ENTITIES[e.toLowerCase()] ?? m;
  });
}

export function clean(s) {
  return decodeEntities(String(s ?? '').replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ').trim();
}

/** ISO 8601 duration (PT1H30M) -> minutes, or null. */
export function isoMinutes(v) {
  const m = /^P(?:(\d+)D)?(?:T(?:(\d+(?:\.\d+)?)H)?(?:(\d+(?:\.\d+)?)M)?(?:(\d+(?:\.\d+)?)S)?)?$/i.exec(String(v || '').trim());
  if (!m) return null;
  const mins = (+m[1] || 0) * 1440 + (+m[2] || 0) * 60 + (+m[3] || 0) + Math.round((+m[4] || 0) / 60);
  return mins > 0 ? Math.round(mins) : null;
}

function isRecipe(node) {
  const t = node && node['@type'];
  return t === 'Recipe' || (Array.isArray(t) && t.includes('Recipe'));
}

function findRecipe(node, depth = 0) {
  if (!node || typeof node !== 'object' || depth > 8) return null;
  if (Array.isArray(node)) {
    for (const n of node) { const r = findRecipe(n, depth + 1); if (r) return r; }
    return null;
  }
  if (isRecipe(node)) return node;
  for (const k of ['@graph', 'mainEntity', 'mainEntityOfPage', 'itemListElement', 'item']) {
    const r = findRecipe(node[k], depth + 1);
    if (r) return r;
  }
  return null;
}

function steps(instr) {
  const out = [];
  const walk = (x, section) => {
    if (!x) return;
    if (typeof x === 'string') {
      // One long string: split on line breaks or numbered sentences.
      for (const line of x.split(/\n+|(?<=\.)\s+(?=\d+[.)]\s)/)) { const t = clean(line).replace(/^\d+[.)]\s*/, ''); if (t) out.push({ text: t, section }); }
      return;
    }
    if (Array.isArray(x)) { x.forEach((y) => walk(y, section)); return; }
    if (x['@type'] === 'HowToSection' || x.itemListElement) {
      walk(x.itemListElement, clean(x.name) || section);
      return;
    }
    const t = clean(x.text || x.name || '');
    if (t) out.push({ text: t, section });
  };
  walk(instr, null);
  return out.slice(0, 200);
}

function image(img) {
  if (!img) return null;
  if (typeof img === 'string') return img;
  if (Array.isArray(img)) return image(img[0]);
  return img.url || img.contentUrl || null;
}

function yieldOf(y) {
  const s = clean(Array.isArray(y) ? y.find((v) => /\D/.test(String(v))) ?? y[0] : y);
  const n = /^(\d{1,3})\b/.exec(s);
  return { servings: n ? Math.min(+n[1], 1000) : null, yieldText: s && !/^\d+$/.test(s) ? s.slice(0, 80) : null };
}

/** All JSON-LD blocks in the HTML, parsed (broken ones skipped). */
export function jsonLdBlocks(html) {
  const out = [];
  const re = /<script[^>]*type\s*=\s*["']?application\/ld\+json["']?[^>]*>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(html))) {
    try { out.push(JSON.parse(m[1].trim())); } catch { /* skip */ }
  }
  return out;
}

/** The page's recipe, in a small neutral shape the browser turns into Coquina fields; null when there is none. */
export function extractRecipe(html, pageUrl) {
  let r = null;
  for (const b of jsonLdBlocks(html)) { r = findRecipe(b); if (r) break; }
  if (!r) return null;
  const title = clean(r.name).slice(0, 200);
  if (!title) return null;
  const ingredients = (Array.isArray(r.recipeIngredient) ? r.recipeIngredient : r.recipeIngredient ? [r.recipeIngredient] : [])
    .concat(Array.isArray(r.ingredients) ? r.ingredients : [])
    .map(clean).filter(Boolean).slice(0, 150);
  const y = yieldOf(r.recipeYield);
  let site = null;
  try { site = new URL(pageUrl).hostname.replace(/^www\./, ''); } catch { /* keep null */ }
  const photo = image(r.image);
  const course = [].concat(r.recipeCategory || []).map((c) => clean(c).toLowerCase()).join(' ');
  const courses = [];
  if (/breakfast|brunch/.test(course)) courses.push('BREAKFAST');
  if (/lunch|salad|sandwich|soup/.test(course)) courses.push('LUNCH');
  if (/dinner|main|entree|entrée|supper/.test(course)) courses.push('DINNER');
  if (/snack|appetizer|dessert|treat/.test(course)) courses.push('SNACKS');
  return {
    title,
    description: clean(r.description).slice(0, 1000),
    photo: photo && /^https?:\/\//i.test(photo) ? photo : null,
    prepMinutes: isoMinutes(r.prepTime), cookMinutes: isoMinutes(r.cookTime), totalMinutes: isoMinutes(r.totalTime),
    servings: y.servings, yieldText: y.yieldText,
    sourceUrl: pageUrl, sourceName: clean(r.publisher?.name || r.author?.name || (Array.isArray(r.author) ? r.author[0]?.name : '') || site || '').slice(0, 100) || null,
    ingredients, steps: steps(r.recipeInstructions),
    tags: [].concat(r.keywords ? String(r.keywords).split(',') : []).map(clean).filter(Boolean).slice(0, 12),
    courses,
  };
}
