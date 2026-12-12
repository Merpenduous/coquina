// Builds the public website into dist\ (called by build.mjs after public\ is copied): plain HTML pages that need no
// JavaScript and no sign-in, for visitors, search engines and reviewers.
//
// The address scheme (2026-12-02):
//   /                      the home page for visitors; the SAME document is the web app's shell. public/boot.js starts
//                          the app instead (and hides the home page) for any "#/..." address (every app link: /#/plan,
//                          /#/digest, the manifest's start_url), when the site runs installed (standalone), and for a
//                          browser that has signed in to Coquina before. Without JavaScript it is always the home page.
//   /share, /family/CODE,  the app (the Worker answers them with "/"; boot.js starts the app on these paths).
//   /join/CODE
//   /features, /about, /contact, /privacy, /terms, /delete-account, /disclosure, /recipes/..., /kitchen-notes/...
//                          public pages, files in dist\ (<name>.html, served without the extension).
//   /404.html              anything else (wrangler.toml not_found_handling = "404-page").
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { SITE, AFFILIATES } from './config.js';
import { page, esc, abs } from './layout.js';
import { RECIPES } from './content/recipes.js';
import { NOTES } from './content/notes.js';
import { LEGAL_PAGES, readLegal } from './content/legal.js';
import { homeBody, featuresBody, aboutBody, contactBody, disclosureBody, notFoundBody, recipeTime, totalMinutes } from './content/pages.js';

/** The date the site's own pages were last revised (sitemap lastmod for pages that carry no date of their own). */
export const SITE_UPDATED = '2026-12-02';

const SLOT = /\{\{slot:([a-z0-9-]+)\|([^}]+)\}\}/g;

/** An affiliate spot as HTML: a sponsored link once the program is approved and on (config.js), else the plain words. */
export function slotHtml(text, links = AFFILIATES.links) {
  return text.replace(SLOT, (_, name, words) => (links[name]
    ? `<a href="${esc(links[name])}" rel="sponsored noopener" target="_blank">${esc(words)}</a>`
    : `<span data-affiliate-slot="${name}">${esc(words)}</span>`));
}
/** The same text with every spot reduced to its words (for JSON-LD and meta). */
export const slotText = (text) => text.replace(SLOT, (_, __, words) => words);
/** Escapes [text] for HTML, keeping affiliate spots as their HTML. */
const richText = (text) => {
  let out = '';
  let at = 0;
  for (const m of text.matchAll(SLOT)) { out += esc(text.slice(at, m.index)) + slotHtml(m[0]); at = m.index + m[0].length; }
  return out + esc(text.slice(at));
};

const iso = (m) => (m > 0 ? `PT${Math.floor(m / 60) ? `${Math.floor(m / 60)}H` : ''}${m % 60 ? `${m % 60}M` : ''}` : 'PT0M');
const longDate = (d) => new Date(`${d}T12:00:00Z`).toLocaleDateString('en-US', { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' });

const ORG = { '@type': 'Organization', name: SITE.maker };

function recipeLd(r) {
  return {
    '@context': 'https://schema.org',
    '@type': 'Recipe',
    name: r.title,
    description: r.description,
    image: [abs('/site/og-coquina.png')],
    author: { '@type': 'Organization', name: 'Coquina' },
    publisher: ORG,
    datePublished: SITE_UPDATED,
    recipeCategory: r.category,
    recipeCuisine: r.cuisine,
    keywords: r.keywords.join(', '),
    recipeYield: r.serves,
    prepTime: iso(r.prep),
    cookTime: iso(r.cook),
    totalTime: iso(totalMinutes(r)),
    recipeIngredient: r.ingredients.map(slotText),
    recipeInstructions: r.steps.map((s, i) => ({ '@type': 'HowToStep', position: i + 1, text: slotText(s) })),
    url: abs(`/recipes/${r.slug}`),
  };
}

function recipeBody(r, i, list) {
  const facts = [['Serves', r.serves], ['Prep', recipeTime({ prep: r.prep })], [r.rest ? 'Cook and rise' : 'Cook', recipeTime({ cook: r.cook + (r.rest || 0) })], ['Total', recipeTime(r)]];
  const prev = list[i - 1];
  const next = list[i + 1];
  return `<article class="recipe">
  <header class="wrap recipe-head">
    <p class="crumb"><a href="/recipes/">Recipes</a>${r.day ? ` <span class="crumb-day">for ${esc(r.day)}</span>` : ''}</p>
    <h1>${esc(r.title)}</h1>
    <p class="lede">${esc(r.description)}</p>
    <dl class="facts">${facts.map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>
  </header>
  <div class="wrap prose recipe-intro">
    ${r.intro.map((p) => `<p>${richText(p)}</p>`).join('\n    ')}
  </div>
  <div class="wrap recipe-body">
    <section class="ingredients" aria-labelledby="ing-h">
      <h2 id="ing-h">Ingredients</h2>
      <ul>${r.ingredients.map((x) => `<li>${richText(x)}</li>`).join('')}</ul>
    </section>
    <section class="method" aria-labelledby="method-h">
      <h2 id="method-h">Method</h2>
      <ol class="steps">${r.steps.map((s) => `<li><span>${richText(s)}</span></li>`).join('')}</ol>
    </section>
  </div>
  <section class="wrap prose tips" aria-labelledby="tips-h">
    <h2 id="tips-h">Good to know</h2>
    <ul>${r.tips.map((t) => `<li>${richText(t)}</li>`).join('')}</ul>
  </section>
  <aside class="wrap save-it" aria-labelledby="save-h">
    <h2 id="save-h">Keep it in Coquina</h2>
    <p>In Coquina, choose <strong>Add a recipe</strong> and paste this page’s address. Coquina reads the recipe straight from the page into your recipe box, ready to plan and shop for.</p>
  </aside>
  <nav class="wrap pager" aria-label="More recipes">
    ${prev ? `<a rel="prev" href="/recipes/${prev.slug}"><span>Previous</span>${esc(prev.title)}</a>` : '<span></span>'}
    ${next ? `<a rel="next" href="/recipes/${next.slug}"><span>Next</span>${esc(next.title)}</a>` : '<span></span>'}
  </nav>
</article>`;
}

function noteLd(n) {
  return {
    '@context': 'https://schema.org',
    '@type': 'Article',
    headline: n.title,
    description: n.description,
    datePublished: n.published,
    dateModified: n.updated || n.published,
    author: { '@type': 'Organization', name: 'Coquina' },
    publisher: ORG,
    image: [abs('/site/og-coquina.png')],
    mainEntityOfPage: abs(`/kitchen-notes/${n.slug}`),
  };
}

function noteBody(n, i, list) {
  const next = list[(i + 1) % list.length];
  return `<article class="note">
  <header class="wrap page-head">
    <p class="crumb"><a href="/kitchen-notes/">Kitchen notes</a></p>
    <h1>${esc(n.title)}</h1>
    <p class="lede">${esc(n.description)}</p>
    <p class="byline">By the Coquina kitchen, <time datetime="${n.published}">${longDate(n.published)}</time></p>
  </header>
  <div class="wrap prose">
${slotHtml(n.body.trim())}
  </div>
  <nav class="wrap pager" aria-label="More kitchen notes">
    <span></span>
    <a rel="next" href="/kitchen-notes/${next.slug}"><span>Next note</span>${esc(next.title)}</a>
  </nav>
</article>`;
}

function listBody({ title, lede, items }) {
  return `<div class="wrap page-head">
  <h1>${esc(title)}</h1>
  <p class="lede">${esc(lede)}</p>
</div>
<div class="wrap">
  <ul class="cards cards-wide">${items.map((x) => `<li><a href="${x.href}"><span class="card-title">${esc(x.title)}</span><span class="card-text">${esc(x.text)}</span>${x.meta ? `<span class="card-meta">${esc(x.meta)}</span>` : ''}</a></li>`).join('')}</ul>
</div>`;
}

function legalBody({ heading, meta, html }) {
  return `<div class="wrap page-head">
  <h1>${heading}</h1>
  ${meta ? `<p class="lede">${meta}</p>` : ''}
</div>
<div class="wrap prose legal">
${html}
</div>`;
}

/**
 * The app's shell from public/index.html, split for the home page: its stylesheets, font preloads and scripts go into a
 * <template> that boot.js turns on only when the app starts (visitors download none of it), and its body (#app,
 * #toasts) follows the home page. Anything added to public/index.html's head later is carried along the same way.
 */
export function appShell(indexHtml) {
  const headM = /<head>([\s\S]*?)<\/head>/i.exec(indexHtml);
  const bodyM = /<body[^>]*>([\s\S]*?)<\/body>/i.exec(indexHtml);
  if (!headM || !bodyM) throw new Error('public/index.html: no <head> or <body>');
  const assets = [...headM[1].matchAll(/<link\b[^>]*\brel="(?:stylesheet|preload|modulepreload)"[^>]*>|<script\b[^>]*\bsrc="[^"]+"[^>]*>\s*<\/script>/gi)].map((m) => m[0]);
  if (!assets.some((t) => /<script\b[^>]*src="\/app\.js"/.test(t))) throw new Error('public/index.html: the app script (/app.js) was not found');
  const body = bodyM[1].replace(/<noscript>[\s\S]*?<\/noscript>/gi, '').trim();
  return {
    head: `<template id="app-head">\n${assets.join('\n')}\n</template>\n<script src="/boot.js"></script>\n`,
    body: `${body}\n`,
  };
}

const write = (out, rel, html) => {
  const file = join(out, rel);
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, html);
};

/**
 * Writes every public page into [out]. [indexable] false for staging / emulator builds (noindex, robots Disallow: /).
 * [hostingPublic]: hosting/public (the legal pages' source). [appIndex]: public/index.html's text (the app's shell).
 * Answers the list of page paths (for tests).
 */
export function buildSite({ out, hostingPublic, appIndex, indexable = true }) {
  const pages = [];
  const emit = (rel, path, opts, { inSitemap = true, lastmod = SITE_UPDATED } = {}) => {
    write(out, rel, page({ path, indexable, ...opts }));
    if (inSitemap) pages.push({ path, lastmod });
  };

  // Home: the landing page, which is also the app's shell.
  const shell = appShell(appIndex);
  emit('index.html', '/', {
    title: 'Coquina: recipe box, meal planner, pantry and grocery list',
    description: 'Coquina keeps your family’s recipes, the week’s meal plan, the pantry and the grocery list in one place, on your phone and on the web.',
    body: homeBody(RECIPES, NOTES),
    extraHead: '<style>html.app-mode #site{display:none!important}html:not(.app-mode) #app,html:not(.app-mode) #toasts{display:none}</style>\n' + shell.head,
    tail: shell.body,
    ld: [{ '@context': 'https://schema.org', '@type': 'WebSite', name: 'Coquina', url: abs('/') },
      { '@context': 'https://schema.org', '@type': 'SoftwareApplication', name: 'Coquina', applicationCategory: 'LifestyleApplication', operatingSystem: 'Web, Android', installUrl: SITE.playHref, url: abs('/'), publisher: ORG }],
  });

  emit('features.html', '/features', { title: 'Features', description: 'Recipe box, meal planner, pantry, grocery lists for every store, family sharing, step-by-step cook mode and optional AI tidy-up tools.', body: featuresBody() });
  emit('about.html', '/about', { title: 'About Coquina', description: `Coquina is a recipe box, meal planner, pantry and grocery list for families who cook at home, made by ${SITE.maker} in ${SITE.makerPlace}.`, body: aboutBody() });
  emit('contact.html', '/contact', { title: 'Contact and support', description: 'How to reach Coquina for help, feedback, privacy requests and account deletion.', body: contactBody() });
  emit('disclosure.html', '/disclosure', { title: 'Affiliate disclosure', description: 'How Coquina may earn a commission from some links, at no extra cost to you.', body: disclosureBody() });

  for (const L of LEGAL_PAGES) {
    emit(`${L.slug}.html`, `/${L.slug}`, { title: L.title, description: L.description, body: legalBody(readLegal(hostingPublic, L.slug)), bodyClass: 'is-legal' });
  }

  emit('recipes/index.html', '/recipes/', {
    title: 'Recipes',
    description: 'Simple, original family recipes from the Coquina kitchen: a week of dinners plus a few favorites, with ingredients, steps and tips.',
    body: listBody({ title: 'Recipes', lede: 'Simple family cooking from the Coquina kitchen: a week of dinners, Monday to Sunday, and a few favorites.', items: RECIPES.map((r) => ({ href: `/recipes/${r.slug}`, title: r.title, text: r.description, meta: [r.day, recipeTime(r), r.serves].filter(Boolean).join(', ') })) }),
  });
  RECIPES.forEach((r, i) => emit(`recipes/${r.slug}.html`, `/recipes/${r.slug}`, { title: r.title, description: r.description, ogType: 'article', body: recipeBody(r, i, RECIPES), ld: [recipeLd(r)] }));

  emit('kitchen-notes/index.html', '/kitchen-notes/', {
    title: 'Kitchen notes',
    description: 'Practical guides to home cooking: planning a week of dinners, keeping a pantry, meal prep, safe cooking temperatures, grocery lists and more.',
    body: listBody({ title: 'Kitchen notes', lede: 'Short, practical guides to planning, shopping and cooking at home.', items: NOTES.map((n) => ({ href: `/kitchen-notes/${n.slug}`, title: n.title, text: n.description })) }),
  });
  NOTES.forEach((n, i) => emit(`kitchen-notes/${n.slug}.html`, `/kitchen-notes/${n.slug}`, { title: n.title, description: n.description, ogType: 'article', body: noteBody(n, i, NOTES), ld: [noteLd(n)] }, { lastmod: n.updated || n.published }));

  write(out, '404.html', page({ path: '/404', title: 'Page not found', description: 'This page could not be found on Coquina.', body: notFoundBody(), indexable: false }));

  write(out, 'sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${pages.map((p) => `  <url><loc>${abs(p.path)}</loc><lastmod>${p.lastmod}</lastmod></url>`).join('\n')}
</urlset>
`);
  write(out, 'robots.txt', indexable
    ? `User-agent: *
Allow: /
Disallow: /api/
Disallow: /__/
Disallow: /share
Disallow: /family/
Disallow: /join/
Disallow: /kroger/

Sitemap: ${abs('/sitemap.xml')}
`
    : 'User-agent: *\nDisallow: /\n');
  return pages.map((p) => p.path);
}

/** For build.mjs: reads the inputs from their usual places. */
export function buildSiteFromRepo({ web, out, indexable }) {
  return buildSite({ out, indexable, hostingPublic: join(web, '..', 'hosting', 'public'), appIndex: readFileSync(join(web, 'public', 'index.html'), 'utf8') });
}
