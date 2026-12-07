// The cookbook as a real PDF file, made in the browser (pdfmake), so nothing leaves the device and there is no print
// dialog. Loaded only when someone presses "Save as PDF" (esbuild splits it into its own file with pdfmake).
//
// The cover is drawn to match the on-screen preview (cookbook.js coverPage + style.css .cv-*): sizes are in "cq",
// one hundredth of the page width, exactly as the CSS uses cqw. The contents page links to every recipe and shows the
// page each one starts on.
import pdfMake from 'pdfmake/build/pdfmake.js';
import { splitIngredients, OPTIONAL_HEADING } from './optional_ingredients.js';

const FONT_FILES = {
  'Anton-Regular.ttf': '/fonts/anton_regular.ttf',
  'NunitoSans-Regular.ttf': '/fonts/nunito_sans_regular.ttf',
  'NunitoSans-SemiBold.ttf': '/fonts/nunito_sans_semibold.ttf',
  'NunitoSans-Bold.ttf': '/fonts/nunito_sans_bold.ttf',
  'NunitoSans-ExtraBold.ttf': '/fonts/nunito_sans_extrabold.ttf',
  // Times-Italic is one of the PDF standard fonts (nothing embedded); the layout engine needs only its metrics, which
  // build.mjs copies from pdfkit to fonts\Times-Italic.afm.
  'data/Times-Italic.afm': '/fonts/Times-Italic.afm',
};

const FONTS = {
  Anton: { normal: 'Anton-Regular.ttf', bold: 'Anton-Regular.ttf', italics: 'Anton-Regular.ttf', bolditalics: 'Anton-Regular.ttf' },
  Nunito: { normal: 'NunitoSans-Regular.ttf', bold: 'NunitoSans-Bold.ttf', italics: 'NunitoSans-Regular.ttf', bolditalics: 'NunitoSans-Bold.ttf' },
  NunitoSemi: { normal: 'NunitoSans-SemiBold.ttf', bold: 'NunitoSans-SemiBold.ttf', italics: 'NunitoSans-SemiBold.ttf', bolditalics: 'NunitoSans-SemiBold.ttf' },
  NunitoXB: { normal: 'NunitoSans-ExtraBold.ttf', bold: 'NunitoSans-ExtraBold.ttf', italics: 'NunitoSans-ExtraBold.ttf', bolditalics: 'NunitoSans-ExtraBold.ttf' },
  // The "Elegant" serif: always italic, as on the preview (Georgia italic there).
  Times: { normal: 'Times-Italic', bold: 'Times-Italic', italics: 'Times-Italic', bolditalics: 'Times-Italic' },
};

let fontsReady = null;
function loadFonts() {
  fontsReady ??= Promise.all(Object.entries(FONT_FILES).map(async ([name, url]) => {
    const res = await fetch(url);
    if (!res.ok) throw new Error(`font ${url}`);
    const bytes = new Uint8Array(await res.arrayBuffer());
    // pdfmake's file system: font files as base64, metrics (read as text) as the text itself.
    if (name.endsWith('.afm')) return [name, new TextDecoder().decode(bytes)];
    let bin = '';
    for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return [name, btoa(bin)];
  })).then((pairs) => Object.fromEntries(pairs)).catch((e) => { fontsReady = null; throw e; });
  return fontsReady;
}

const PAGE = { letter: [612, 792], a4: [595.28, 841.89] };
const INK = '#1E1E1E';
const MUTED = '#575757';
const RULE = '#E3DED9';
const RED = '#D7382D';
const BRAND = '#F0493E';

/** a over b, a taking the given share: what CSS color-mix() and opacity give on a flat background. */
function mix(a, b, share) {
  const p = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  const [x, y] = [p(a), p(b)];
  return `#${x.map((v, i) => Math.round(v * share + y[i] * (1 - share)).toString(16).padStart(2, '0')).join('')}`;
}

/** Rough width of a string in a font, in ems, to wrap and centre the cover text (pdfmake measures nothing in advance). */
const EM = { Anton: 0.5, Times: 0.43, NunitoXB: 0.58, Nunito: 0.52, NunitoSemi: 0.54 };
function lineCount(text, font, size, width, spacing = 0) {
  const per = (EM[font] || 0.55) * size + spacing;
  let lines = 1;
  let used = 0;
  for (const w of String(text).split(/\s+/).filter(Boolean)) {
    const len = w.length * per;
    const need = used ? used + per + len : len;
    if (need <= width || !used) used = need;
    else { lines += Math.max(1, Math.ceil(len / width)); used = len % width || len; }
  }
  return lines;
}

/** The cover, drawn on page 1 only (as the page background, so it runs edge to edge). */
function coverNodes(c, W, H) {
  const cq = W / 100;
  const { theme: t, layout, pattern, font } = c;
  const nodes = [{ canvas: [{ type: 'rect', x: 0, y: 0, w: W, h: H, color: t.bg }], absolutePosition: { x: 0, y: 0 } }];

  // patterns (style.css .cv-pat-*)
  const shapes = [];
  if (pattern === 'dots') {
    const col = mix(t.accent, t.bg, 0.55);
    for (let y = 3.5 * cq; y < H; y += 7 * cq) for (let x = 3.5 * cq; x < W; x += 7 * cq) shapes.push({ type: 'ellipse', x, y, r1: 1.15 * cq, r2: 1.15 * cq, color: col });
  } else if (pattern === 'stripes') {
    const col = mix(t.accent, t.bg, 0.3);
    for (let x = 4 * cq; x < W; x += 8 * cq) shapes.push({ type: 'rect', x, y: 0, w: 4 * cq, h: H, color: col });
  } else if (pattern === 'gingham') {
    const one = mix(t.accent, t.bg, 0.28);
    const both = mix(t.accent, t.bg, 1 - 0.72 * 0.72);
    for (let x = 0; x < W; x += 8 * cq) shapes.push({ type: 'rect', x, y: 0, w: 4 * cq, h: H, color: one });
    for (let y = 0; y < H; y += 8 * cq) shapes.push({ type: 'rect', x: 0, y, w: W, h: 4 * cq, color: one });
    for (let x = 0; x < W; x += 8 * cq) for (let y = 0; y < H; y += 8 * cq) shapes.push({ type: 'rect', x, y, w: 4 * cq, h: 4 * cq, color: both });
  } else if (pattern === 'scallop') {
    const col = mix(t.accent, t.bg, 0.45);
    // Each 6 x 4 cq tile shows the lower half of a circle centred on its top edge (CSS clips the rest to the tile).
    const r = 2.65 * cq;
    const half = Array.from({ length: 13 }, (_, k) => [Math.cos((Math.PI * k) / 12) * r, Math.sin((Math.PI * k) / 12) * r]);
    for (let y = 0; y < H; y += 4 * cq) {
      for (let x = 3 * cq; x < W + 3 * cq; x += 6 * cq) {
        shapes.push({ type: 'polyline', closePath: true, color: col, lineWidth: 0, points: half.map(([dx, dy]) => ({ x: x + dx, y: y + dy })) });
      }
    }
  }
  if (shapes.length) nodes.push({ canvas: shapes, absolutePosition: { x: 0, y: 0 } });

  // the text block's box, per layout (style.css .cv-centered / .cv-framed / .cv-band)
  let box = { x: 0, y: 0, w: W, h: H };
  if (layout === 'framed') {
    const m = 6 * cq;
    box = { x: m, y: m, w: W - 2 * m, h: H - 2 * m };
    const b = 0.6 * cq;
    const o = 0.3 * cq;
    const off = 1.4 * cq;
    nodes.push({ canvas: [
      { type: 'rect', x: m - off - o, y: m - off - o, w: box.w + 2 * (off + o), h: box.h + 2 * (off + o), lineWidth: o, lineColor: t.accent },
      { type: 'rect', x: m, y: m, w: box.w, h: box.h, color: t.bg },
      { type: 'rect', x: m + b / 2, y: m + b / 2, w: box.w - b, h: box.h - b, lineWidth: b, lineColor: t.accent },
    ], absolutePosition: { x: 0, y: 0 } });
  } else if (layout === 'band') {
    nodes.push({ canvas: [{ type: 'rect', x: 0, y: 0, w: 9 * cq, h: H, color: t.accent }], absolutePosition: { x: 0, y: 0 } });
    box = { x: 9 * cq, y: 0, w: W - 9 * cq, h: H };
  }
  const padX = 9 * cq;
  const padY = 8 * cq;
  const inner = box.w - 2 * padX;
  const align = layout === 'band' ? 'left' : 'center';
  const gap = 1.6 * cq;

  const titleFont = font === 'elegant' ? 'Times' : font === 'friendly' ? 'NunitoXB' : 'Anton';
  const titleSize = (font === 'elegant' ? 10.5 : font === 'friendly' ? 10 : 11) * cq * c.titleScale;
  const titleText = font === 'bold' ? c.title.toUpperCase() : c.title;
  const titleSpacing = font === 'bold' ? 0.02 * titleSize : 0;

  const stack = [];
  let height = 0;
  const push = (node, h) => { if (stack.length) { height += gap; node.margin = [0, gap, 0, 0]; } stack.push(node); height += h; };
  if (c.ornamentSvg) {
    const s = 10 * cq;
    push({ svg: c.ornamentSvg.replace(/currentColor/g, t.accent), width: s, height: s, alignment: align }, s);
  }
  const tl = lineCount(titleText, titleFont, titleSize, inner, titleSpacing);
  push({ text: titleText, font: titleFont, italics: font === 'elegant', fontSize: titleSize, lineHeight: 0.98, characterSpacing: titleSpacing,
    color: t.ink, alignment: align }, tl * titleSize * 1.2);
  if (c.subtitle) {
    const s = 4.2 * cq;
    push({ text: c.subtitle, font: 'Nunito', bold: true, fontSize: s, color: mix(t.ink, t.bg, 0.95), alignment: align }, lineCount(c.subtitle, 'Nunito', s, inner) * s * 1.3);
  }
  if (c.range) {
    const s = 3 * cq;
    const text = c.range.toUpperCase();
    push({ text, font: 'Nunito', bold: true, fontSize: s, characterSpacing: 0.12 * s, color: mix(t.ink, t.bg, 0.85), alignment: align },
      lineCount(text, 'Nunito', s, inner, 0.12 * s) * s * 1.3);
  }
  const ruleW = 14 * cq;
  const ruleH = 0.7 * cq;
  const ruleX = align === 'left' ? 0 : (inner - ruleW) / 2;
  push({ canvas: [{ type: 'rect', x: ruleX, y: cq, w: ruleW, h: ruleH, r: cq, color: t.accent }], width: inner }, ruleH + 2 * cq);
  if (c.byline) {
    const s = 3.4 * cq;
    push({ text: c.byline, font: 'Times', italics: true, fontSize: s, color: t.ink, alignment: align }, lineCount(c.byline, 'Times', s, inner) * s * 1.3);
  }
  if (c.count) {
    const s = 2.6 * cq;
    push({ text: c.count, font: 'Nunito', fontSize: s, color: mix(t.ink, t.bg, 0.75), alignment: align }, s * 1.3);
  }

  let y;
  if (layout === 'band') y = box.y + box.h - 14 * cq - height; // .cv-band .cv-text: pinned to the bottom
  else y = box.y + Math.max(padY, (box.h - height) / 2); // centred in its box
  nodes.push({ columns: [{ width: inner, stack }], absolutePosition: { x: box.x + padX, y } });

  const bs = 2.2 * cq;
  nodes.push({ text: 'MADE WITH COQUINA', font: 'Nunito', fontSize: bs, characterSpacing: 0.2 * bs, color: mix(t.ink, t.bg, 0.6),
    alignment: 'center', absolutePosition: { x: 0, y: H - (layout === 'framed' ? 1.6 : 3.5) * cq - bs * 1.2 } });
  return nodes;
}

const h2 = (text) => ({ text, font: 'Anton', fontSize: 15, color: RED, margin: [0, 0, 0, 6] });
const sectionHead = (text) => ({ text: text.toUpperCase(), font: 'Anton', fontSize: 10.5, color: MUTED, margin: [0, 8, 0, 3] });

function recipeNodes(b, i, single, opts, photo) {
  const r = b.recipe;
  const id = `recipe-${i + 1}`;
  const head = [
    single ? null : { text: String(i + 1), font: 'Anton', fontSize: 14, color: BRAND },
    { text: r.title || 'Untitled', id, font: 'Anton', fontSize: 26, lineHeight: 1.05, color: INK, margin: [0, 0, 0, 6] },
    r.description ? { text: r.description, margin: [0, 0, 0, 6] } : null,
    b.meta.length ? { text: b.meta.join(' · '), font: 'NunitoSemi', color: MUTED, margin: [0, 0, 0, 3] } : null,
    opts.days && b.daysLong ? { text: `Planned: ${b.daysLong}`, fontSize: 10, color: MUTED } : null,
  ].filter(Boolean);
  const top = photo
    ? { columns: [{ width: '*', stack: head }, { width: 170, image: photo, fit: [170, 128], alignment: 'right' }], columnGap: 18, margin: [0, 0, 0, 16] }
    : { stack: head, margin: [0, 0, 0, 16] };

  const ings = [];
  let sec;
  // Todd (2026-12-07): optional ingredients print under their own heading, on or off.
  const { main: mainIngs, optional: optIngs } = splitIngredients(r.ingredients);
  for (const [k, { ingredient: ing }] of [...mainIngs, ...optIngs].entries()) {
    if (k === mainIngs.length) { sec = OPTIONAL_HEADING; ings.push(sectionHead(OPTIONAL_HEADING)); }
    else if (k < mainIngs.length && ing.section && ing.section !== sec) { sec = ing.section; ings.push(sectionHead(sec)); }
    ings.push({ table: { widths: ['*'], body: [[{ text: b.ingredientLine(ing), margin: [0, 3, 0, 3] }]] },
      layout: { hLineWidth: (k) => (k === 1 ? 0.6 : 0), vLineWidth: () => 0, hLineColor: () => RULE, paddingLeft: () => 0, paddingRight: () => 0 },
      unbreakable: true });
  }
  const steps = [];
  sec = undefined;
  let n = 0;
  for (const s of r.steps || []) {
    if (s.section && s.section !== sec) { sec = s.section; steps.push(sectionHead(sec)); }
    n++;
    steps.push({ columns: [
      { width: 22, text: String(n), font: 'NunitoXB', color: RED },
      { width: '*', stack: [{ text: s.text || '' }, s.detail ? { text: s.detail, color: MUTED, fontSize: 10 } : null].filter(Boolean) },
    ], columnGap: 4, margin: [0, 0, 0, 8], unbreakable: true });
  }

  return [
    top,
    { columns: [
      { width: '36%', stack: [h2('Ingredients'), ...(ings.length ? ings : [{ text: 'No ingredients.', color: MUTED }])] },
      { width: '*', stack: [h2('Steps'), ...(steps.length ? steps : [{ text: 'No steps.', color: MUTED }])] },
    ], columnGap: 26 },
    opts.notes && r.notes ? { stack: [{ text: 'Notes', font: 'Anton', fontSize: 13, color: RED, margin: [0, 16, 0, 4] }, { text: r.notes }] } : null,
    opts.sources && r.sourceUrl && /^https?:\/\//i.test(r.sourceUrl)
      ? { text: [`Source: ${r.sourceName ? `${r.sourceName} · ` : ''}`, { text: r.sourceUrl, link: r.sourceUrl, color: MUTED }], fontSize: 8.5, color: MUTED, margin: [0, 16, 0, 0] }
      : null,
  ].filter(Boolean);
}

function contentsNodes(book, opts) {
  const body = book.map((b, i) => {
    const id = `recipe-${i + 1}`;
    return [
      { stack: [
        { text: b.recipe.title || 'Untitled', font: 'NunitoXB', linkToDestination: id },
        opts.days && b.daysShort ? { text: b.daysShort, fontSize: 9.5, color: MUTED, linkToDestination: id } : null,
      ].filter(Boolean) },
      { text: '00', pageReference: id, linkToDestination: id, font: 'NunitoXB', alignment: 'right' },
    ];
  });
  return [
    { text: 'CONTENTS', font: 'Anton', fontSize: 26, color: INK, alignment: 'center', margin: [0, 24, 0, 24] },
    { table: { widths: ['*', 'auto'], body, dontBreakRows: true },
      layout: { hLineWidth: (k, node) => (k > 0 && k < node.table.body.length ? 0.6 : 0), vLineWidth: () => 0, hLineColor: () => RULE,
        paddingTop: () => 6, paddingBottom: () => 6, paddingLeft: () => 0, paddingRight: () => 0 },
      margin: [36, 0, 36, 0] },
  ];
}

/**
 * Builds the PDF and starts the download.
 * @param {object} p
 *   cover: null for a single recipe, else {theme, layout, pattern, font, title, titleScale, subtitle, range, byline,
 *          count, ornamentSvg}
 *   dedication: text or '', contents: boolean, pageSize: 'letter'|'a4', fileName
 *   inside: {photos, notes, sources, days}
 *   book: [{recipe, meta: string[], daysLong, daysShort, ingredientLine(ing)}]
 *   photo(recipe) -> Promise<dataURL|null>  (only called when inside.photos)
 *   progress(text)
 */
export async function makeCookbookPdf(p) {
  const [W, H] = PAGE[p.pageSize] || PAGE.letter;
  p.progress?.('Getting the fonts…');
  pdfMake.vfs = await loadFonts();
  pdfMake.fonts = FONTS;

  const photos = new Array(p.book.length).fill(null);
  if (p.inside.photos) {
    let done = 0;
    let next = 0;
    const worker = async () => {
      while (next < p.book.length) {
        const k = next++;
        try { photos[k] = await p.photo(p.book[k].recipe); } catch { photos[k] = null; }
        done++;
        p.progress?.(`Getting photos (${done} of ${p.book.length})…`);
      }
    };
    await Promise.all(Array.from({ length: Math.min(4, p.book.length) }, worker));
  }
  p.progress?.('Making the PDF…');

  const blocks = []; // each starts on a new page
  if (p.cover) blocks.push([{ text: ' ', fontSize: 1 }]);
  if (p.cover && p.dedication) {
    blocks.push([{ text: p.dedication, font: 'Times', italics: true, fontSize: 22, alignment: 'center', margin: [40, H * 0.28, 40, 0] }]);
  }
  if (p.cover && p.contents) blocks.push(contentsNodes(p.book, p.inside));
  p.book.forEach((b, i) => blocks.push(recipeNodes(b, i, !p.cover, p.inside, photos[i])));
  const content = blocks.map((nodes, i) => ({ stack: nodes, pageBreak: i ? 'before' : undefined }));

  const coverPages = p.cover ? 1 : 0;
  const plainPages = coverPages + (p.cover && p.dedication ? 1 : 0);
  const doc = {
    pageSize: { width: W, height: H },
    pageMargins: [50, 50, 50, 56],
    info: { title: p.cover ? p.cover.title : (p.book[0]?.recipe.title || 'Recipe'), creator: 'Coquina', producer: 'Coquina' },
    defaultStyle: { font: 'Nunito', fontSize: 11, lineHeight: 1.25, color: INK },
    background: p.cover ? (page) => (page === 1 ? coverNodes(p.cover, W, H) : null) : undefined,
    footer: (page) => (page <= plainPages ? null
      : { text: String(page), alignment: 'center', fontSize: 8.5, color: MUTED, margin: [0, 22, 0, 0] }),
    content,
  };
  const pdf = pdfMake.createPdf(doc);
  if (p.returnBlob) return new Promise((resolve) => pdf.getBlob(resolve));
  await new Promise((resolve) => pdf.download(p.fileName, resolve));
  return null;
}
