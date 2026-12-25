// The public website's facts in one place (coquina.cooking: home, features, recipes, kitchen notes, legal).
// Everything here is public already (the privacy policy and terms on recipe-14bb2.web.app name the same maker and
// email). Change a fact here and every page that shows it follows.

export const SITE = Object.freeze({
  // The site's address (Todd, 2026-12-03: coquina.cooking; the app's core misc/siteHosts.ts SITE_ORIGIN): canonical,
  // og:url, sitemap, robots, structured data. The earlier address, coquina.classical.coffee, answers its pages with a
  // 301 to the same path here (legacy/worker.js, src/legacy_host.js SITE_HOST).
  origin: 'https://coquina.cooking',
  // The address as the pages write it in sentences ("Coquina works in any modern web browser at coquina.cooking").
  host: 'coquina.cooking',
  name: 'Coquina',
  tagline: 'Recipe box, meal planner, pantry and grocery list',
  // The maker, as the privacy policy, terms and store listings name it.
  maker: 'Bluegrass Digital Strategies',
  // Where the maker is (Todd's brief for the site, 2026-12-02). Only the city and state; no street address is published.
  makerPlace: 'Bowling Green, Kentucky',
  // The address the privacy policy, terms and delete-account page already give for questions and requests.
  supportEmail: 'app.support@coquina.cooking',
  // The Android app is live on Google Play (2026-12-11). The iPhone app is still in Apple's review: no App Store
  // link until it is listed; the pages say "coming soon" for iPhone.
  playHref: 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina',
  // Open the web app at its home (its own router picks the box; the boot script starts it for any "#/" address).
  appHref: '/#/',
  // Impact.com (affiliate network) site verification, 2026-12-02: a public token, not a secret. Impact asks for its meta
  // tag in the home page's <head>, at the top, before any other <meta> tag, in exactly the form its dashboard gives
  // (attribute "value", not "content"). layout.js puts it first in every page's <head>, so it is in the raw HTML a
  // crawler gets without JavaScript. Empty = no tag.
  impactSiteVerification: 'e4f7bf3f-2882-4676-9ec5-56aff5219215',
});

// The Advanced features packs, as the app sells them: US list prices, the same on Google Play and the App Store
// (firebase/functions/config.js ACTION_PACKS and PACK_REVENUE.listPriceUsd; test/site.test.js fails if they differ).
export const PACKS = Object.freeze([
  Object.freeze({ id: 'coquina_pack_75', name: 'Small pack', actions: 75, price: '$4.99' }),
  Object.freeze({ id: 'coquina_pack_175', name: 'Medium pack', actions: 175, price: '$9.99' }),
  Object.freeze({ id: 'coquina_pack_400', name: 'Large pack', actions: 400, price: '$19.99' }),
]);
// Free actions each person gets once, after signing in (functions/config.js STARTER.actions).
export const FREE_ACTIONS = 10;

// Affiliate programs (none live yet). A program's links appear only once Todd has been approved AND turned it on here;
// until then every affiliate spot in an article renders as plain text with no link.
//   amazon: true also shows Amazon's required sentence on /disclosure ("As an Amazon Associate I earn from qualifying
//   purchases."), which Amazon asks for only once the account is approved.
export const AFFILIATES = Object.freeze({
  amazon: false,
  // Where each affiliate spot would point, by slot name, once a program is approved; empty = plain text.
  links: Object.freeze({}),
});
