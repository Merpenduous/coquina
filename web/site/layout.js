// The public pages' frame: <head> (title, description, canonical, Open Graph), the header, the footer. Plain HTML,
// readable without JavaScript; the Worker's Content-Security-Policy applies unchanged (no inline script: the only
// <script> elements are JSON-LD data blocks, which browsers never run).
import { SITE } from './config.js';

/** HTML-escapes text for element content and attribute values. */
export const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/** The absolute address of a site path ("/features" -> "https://coquina.classical.coffee/features"). */
export const abs = (path) => `${SITE.origin}${path}`;

const NAV = [
  ['/features', 'Features'],
  ['/recipes/', 'Recipes'],
  ['/kitchen-notes/', 'Kitchen notes'],
  ['/about', 'About'],
];

const FOOT = [
  ['Coquina', [['/', 'Home'], ['/features', 'Features'], ['/recipes/', 'Recipes'], ['/kitchen-notes/', 'Kitchen notes']]],
  ['Help', [['/about', 'About Coquina'], ['/contact', 'Contact and support'], ['/delete-account', 'Delete your account']]],
  ['Legal', [['/privacy', 'Privacy policy'], ['/terms', 'Terms of use'], ['/disclosure', 'Affiliate disclosure']]],
];

/** True when [href] is the section [path] belongs to (for aria-current in the header). */
const inSection = (href, path) => (href.endsWith('/') ? path.startsWith(href) : path === href);

export function header(path) {
  const nav = NAV.map(([href, label]) => `<a href="${href}"${inSection(href, path) ? ' aria-current="page"' : ''}>${esc(label)}</a>`).join('');
  return `<a class="skip" href="#content">Skip to content</a>
<header class="bar">
  <div class="bar-in">
    <a class="brand" href="/" aria-label="Coquina home"><img src="/site/coquina-icon-96.png" width="40" height="40" alt=""><span>Coquina</span></a>
    <nav class="nav" aria-label="Site">${nav}</nav>
    <a class="btn btn-open" href="${SITE.appHref}">Open Coquina</a>
  </div>
</header>`;
}

export function footer() {
  const cols = FOOT.map(([title, links]) => `<div class="foot-col"><h2>${esc(title)}</h2><ul>${links.map(([href, label]) => `<li><a href="${href}">${esc(label)}</a></li>`).join('')}</ul></div>`).join('');
  return `<footer class="foot">
  <div class="foot-in">
    <div class="foot-brand">
      <a class="brand" href="/"><img src="/site/coquina-icon-96.png" width="40" height="40" alt=""><span>Coquina</span></a>
      <p>Coquina is made by ${esc(SITE.maker)} in ${esc(SITE.makerPlace)}.</p>
    </div>
    ${cols}
  </div>
  <p class="foot-note">Some pages on this site may contain affiliate links. If you buy something through one, Coquina may earn a commission at no extra cost to you. <a href="/disclosure">How that works</a>.</p>
  <p class="foot-note">&copy; ${new Date().getUTCFullYear()} ${esc(SITE.maker)}</p>
</footer>`;
}

/**
 * One whole page. [path] is its canonical path ("/features", "/recipes/", "/"). [indexable] false (staging, emulator
 * builds) adds noindex so only production is ever in a search index. [ld]: JSON-LD objects for the page.
 */
export function page({ path, title, description, body, ogType = 'website', image = '/site/og-coquina.png', ld = [], indexable = true, extraHead = '', bodyClass = '', tail = '' }) {
  const fullTitle = path === '/' ? title : `${title} | Coquina`;
  const ldTags = ld.map((o) => `<script type="application/ld+json">${JSON.stringify(o).replace(/</g, '\\u003c')}</script>`).join('\n');
  // Impact's verification tag goes first in <head>, as Impact asks (see SITE.impactSiteVerification); the charset tag
  // that follows stays well inside the first 1024 bytes.
  const impact = SITE.impactSiteVerification ? `<meta name="impact-site-verification" value="${esc(SITE.impactSiteVerification)}">\n` : '';
  return `<!DOCTYPE html>
<html lang="en">
<head>
${impact}<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(fullTitle)}</title>
<meta name="description" content="${esc(description)}">
<link rel="canonical" href="${abs(path)}">
${indexable ? '' : '<meta name="robots" content="noindex">\n'}<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#F0493E">
<meta property="og:site_name" content="Coquina">
<meta property="og:type" content="${esc(ogType)}">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="${abs(path)}">
<meta property="og:image" content="${abs(image)}">
<meta property="og:image:alt" content="The Coquina chef hat icon on tomato red, with the words: What's for dinner this week?">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/site/coquina-icon-96.png" type="image/png">
<link rel="apple-touch-icon" href="/site/coquina-icon-180.png">
<link rel="manifest" href="/manifest.webmanifest">
<link rel="preload" href="/fonts/anton_regular.ttf" as="font" type="font/ttf" crossorigin>
<link rel="stylesheet" href="/site.css" id="site-css">
${extraHead}${ldTags}
</head>
<body class="site${bodyClass ? ` ${bodyClass}` : ''}">
<div id="site">
${header(path)}
<main id="content" tabindex="-1">
${body}
</main>
${footer()}
</div>
${tail}</body>
</html>
`;
}
