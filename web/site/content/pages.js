// The public site's own pages (home, features, about, contact, affiliate disclosure, not found), written for Coquina
// (2026-12-02). Feature descriptions follow what the app and website actually do today; keep them that way.
import { SITE, AFFILIATES, PACKS, FREE_ACTIONS } from '../config.js';
import { esc } from '../layout.js';

const minutes = (m) => (m >= 60 ? `${Math.floor(m / 60)} hr${m % 60 ? ` ${m % 60} min` : ''}` : `${m} min`);
export const totalMinutes = (r) => (r.prep || 0) + (r.cook || 0) + (r.rest || 0);
export const recipeTime = (r) => minutes(totalMinutes(r));

/** A real screenshot of the Coquina website at phone width (made by the Playwright harness with sample data). */
const shot = (name, alt, { w = 390, h = 844, cls = '' } = {}) =>
  `<figure class="phone${cls ? ` ${cls}` : ''}"><img src="/site/shots/${name}.webp" width="${w}" height="${h}" alt="${esc(alt)}" loading="lazy" decoding="async"></figure>`;

/** A real screenshot of the phone app (the Android app with its sample recipes, 2026-12-18; Recipe/Outputs/store/launch-kit). */
const appShot = (name, alt, cls = '') => shot(`app-${name}`, alt, { w: 600, h: 1272, cls });

const DAY = { Monday: 'Mon', Tuesday: 'Tue', Wednesday: 'Wed', Thursday: 'Thu', Friday: 'Fri', Saturday: 'Sat', Sunday: 'Sun' };

/** The week of dinners: one slip per night on the rail, each a link to that recipe. */
export function weekRail(recipes) {
  const week = recipes.filter((r) => r.day);
  const slips = week.map((r) => `<li class="slip">
      <a href="/recipes/${r.slug}">
        <span class="slip-day"><abbr title="${esc(r.day)}">${DAY[r.day]}</abbr></span>
        <span class="slip-dish">${esc(r.short)}</span>
        <span class="slip-time">${esc(recipeTime(r))}</span>
      </a>
    </li>`).join('\n    ');
  return `<section class="rail-sec" aria-labelledby="week-h">
  <div class="wrap">
    <h2 id="week-h" class="rail-title">This week’s dinners</h2>
    <p class="rail-sub">Seven family dinners from our kitchen, planned the way Coquina plans them. Open any night for the full recipe.</p>
  </div>
  <div class="rail-scroll">
    <ol class="rail" aria-label="Dinners, Monday to Sunday">
    ${slips}
    </ol>
  </div>
</section>`;
}

const FEATURES = [
  {
    id: 'recipes',
    title: 'A recipe box that holds everything',
    shot: ['recipe', 'A recipe in Coquina on a phone: its ingredients to tick off, a servings control and the first step'],
    body: [
      'Save a recipe from almost any recipe website by sharing its link, type in your own, or bring your collection over from apps like Paprika, Recipe Keeper and Plan to Eat. On the phone, snap a page of a cookbook and Coquina reads it into a recipe.',
      'Search by title, tag or ingredient, mark favorites, rate what you make, keep notes, and scale servings up or down. A filter shows only the recipes you have everything for.',
    ],
  },
  {
    id: 'plan',
    title: 'A meal plan for the week ahead',
    shot: ['plan', 'The Coquina meal plan on a phone, with a dinner planned for each day of the week'],
    body: [
      'Put recipes on the days of the week or a month at a time, drag a meal to another day when plans change, and add a note or leftovers to any day.',
      'When the week is set, send all of its ingredients to the grocery list in one step.',
    ],
  },
  {
    id: 'pantry',
    title: 'A pantry that knows what you have',
    shot: ['pantry', 'The Coquina pantry on a phone, with items on the Spices shelf and how full each one is'],
    body: [
      'Keep what is in your cupboards on shelves you choose, with a brand and size for each item. When you cook a recipe and tap “I made this”, Coquina takes what you used out of the pantry.',
      'The pantry points out what is probably running low, and adds it to your grocery list when you say so.',
    ],
  },
  {
    id: 'grocery',
    title: 'A grocery list for every store',
    shot: ['grocery', 'The Coquina grocery list on a phone, grouped by aisle with items to tick off'],
    body: [
      'Write items the way you would on paper (“2 lemons”, “1/2 lb ham”) and Coquina understands the amount. The same item from two recipes is combined. Keep a list for each store you shop at, tick things off as you go, and scan a barcode on the phone to add it.',
      'Connect a Kroger account to send your list to your Kroger cart for pickup or delivery.',
    ],
  },
  {
    id: 'family',
    title: 'Shared with your family',
    body: [
      'A family shares one recipe box, one meal plan, one pantry and one grocery list, so whoever is at the store sees what was added at home a minute ago. Anyone can mark the recipes that sound good to them for the weeks ahead.',
      'Friend groups share recipes with people outside your home, and a Cooking Class lets a teacher share recipes with a class. Starting a family or a friend group comes with any Advanced features pack.',
    ],
  },
  {
    id: 'cook',
    title: 'Cook step by step',
    body: [
      'On the phone, cook mode shows one step at a time in large type, with timers, and can read the steps aloud. Hands-free mode listens for “next step” while your hands are covered in flour.',
      'On the website, print a cookbook of your recipes or of the meals you planned, with a cover you design.',
    ],
  },
  {
    id: 'tidy',
    title: 'Tidy-up tools when you want them',
    body: [
      'Advanced features use AI to clean up messy recipes, fill in missing details, simplify long steps, standardize measurements, adapt a copy of a recipe to a preference such as “no dairy”, and read a handwritten recipe card. You review the changes before they are saved, and you can undo them.',
      'Advanced features use actions, which come in packs bought in the app. Finding duplicate recipes and tidying your pantry are free.',
    ],
  },
];

/** The home page's three screens. Each links to that part of the features page. */
const SCREENS = [
  ['recipes', 'recipe', 'Your recipes, kept clean', 'Save them from a website, a photo or your own typing. Scale the servings, rate them, and cook one step at a time.',
    'A banana nut bread recipe in the Coquina app, with its photo, star rating, times, servings and ingredients'],
  ['pantry', 'pantry', 'A pantry that keeps count', 'See what you have and how much is left. Cooking a meal takes what it used out of the pantry.',
    'The pantry in the Coquina app: spices and baking items, each with bars showing how much is left'],
  ['grocery', 'list', 'A grocery list that writes itself', 'Add a week of meals in one tap. It is sorted by aisle and leaves out what you already have.',
    'The grocery list in the Coquina app, grouped by aisle, with 17 things skipped because they are already at home'],
];

/** What is free and what is paid, with the packs' prices. */
function priceSection() {
  const packs = PACKS.map((p) => `<tr><th scope="row">${esc(p.name)}</th><td>${p.actions} actions</td><td>${esc(p.price)}</td></tr>`).join('');
  return `<section class="wrap band price" id="price" aria-labelledby="price-h">
  <h2 id="price-h">Free to cook with</h2>
  <p class="band-sub">No subscription and no ads. You pay only for the extras that cost us money to run.</p>
  <div class="price-in">
    <div class="price-col">
      <h3>Free</h3>
      <ul>
        <li>Your recipe box, with saving from websites and moving in from other recipe apps</li>
        <li>Meal plan, pantry and grocery list</li>
        <li>Cook mode with timers, and serving sizes that scale</li>
        <li>Barcode scanning</li>
        <li>Finding duplicate recipes and tidying your pantry</li>
        <li>${FREE_ACTIONS} free actions to try the advanced features, once, after you sign in</li>
      </ul>
    </div>
    <div class="price-col">
      <h3>Advanced features</h3>
      <p>Any pack turns on:</p>
      <ul>
        <li>Backup, and keeping your phone and the web in step</li>
        <li>Starting a family that shares one plan, pantry and grocery list, or a friend group</li>
        <li>AI help: read a handwritten card, simplify steps, tidy messy recipes, adapt one to how you eat</li>
      </ul>
      <table>
        <caption>One-time packs, bought in the phone app. Actions never expire.</caption>
        <thead><tr><th scope="col">Pack</th><th scope="col">What you get</th><th scope="col">Price</th></tr></thead>
        <tbody>${packs}</tbody>
      </table>
      <p class="price-note">Most AI help uses 1 action per recipe; a photo uses 2 or more. Family sharing lasts 12 months from the family’s latest pack. US prices; your app store shows the price where you live.</p>
    </div>
  </div>
</section>`;
}

export function homeBody(recipes, notes) {
  const latest = notes.slice(0, 3).map((n) => `<li><a href="/kitchen-notes/${n.slug}"><span class="card-title">${esc(n.title)}</span><span class="card-text">${esc(n.description)}</span></a></li>`).join('');
  const screens = SCREENS.map(([id, img, title, text, alt]) => `<li>${appShot(img, alt)}<h3><a href="/features#${id}">${esc(title)}</a></h3><p>${esc(text)}</p></li>`).join('');
  return `<section class="hero">
  <div class="wrap hero-in">
    <div class="hero-copy">
      <h1>What’s for dinner this week?</h1>
      <p class="lede">Coquina keeps your family’s recipes, the week’s meal plan, the pantry and the grocery list in one place, on your phone and on the web.</p>
      <p class="cta-row"><a class="btn btn-cream" href="${SITE.appHref}">Open Coquina on the web</a> <a class="btn btn-line" href="/features">See what it does</a></p>
      <p class="soon">Free to use, with optional packs from ${esc(PACKS[0].price)} and no subscription. <a href="#price">What’s free, what’s paid</a></p>
      <p class="soon"><a href="${SITE.playHref}">Get Coquina for Android on Google Play</a>. Coming soon to iPhone.</p>
    </div>
    ${appShot('plan', 'The meal plan in the Coquina app: a week of meals, day by day', 'hero-phone')}
  </div>
</section>
${weekRail(recipes)}
<section class="wrap band" aria-labelledby="what-h">
  <h2 id="what-h">From recipe to table</h2>
  <ul class="screens">${screens}</ul>
  <p><a class="more" href="/features">All of Coquina’s features</a></p>
</section>
${priceSection()}
<section class="wrap band" aria-labelledby="notes-h">
  <h2 id="notes-h">Kitchen notes</h2>
  <p class="band-sub">Short, practical guides to planning and cooking at home.</p>
  <ul class="cards">${latest}</ul>
  <p><a class="more" href="/kitchen-notes/">Every kitchen note</a></p>
</section>
<section class="maker">
  <div class="wrap maker-in">
    <div>
      <h2>Made in Kentucky</h2>
      <p>Coquina is made by ${esc(SITE.maker)} in ${esc(SITE.makerPlace)}. It is built for families who cook at home: no ads, and we never sell your information.</p>
    </div>
    <p class="maker-links"><a class="btn btn-solid" href="${SITE.appHref}">Open Coquina on the web</a> <a class="more" href="/about">About Coquina</a></p>
  </div>
</section>`;
}

export function featuresBody() {
  const blocks = FEATURES.map((f) => `<section class="feature${f.shot ? ' has-shot' : ''}" id="${f.id}" aria-labelledby="${f.id}-h">
    <div class="feature-text">
      <h2 id="${f.id}-h">${esc(f.title)}</h2>
      ${f.body.map((p) => `<p>${esc(p)}</p>`).join('\n      ')}
    </div>
    ${f.shot ? shot(f.shot[0], f.shot[1]) : ''}
  </section>`).join('\n  ');
  return `<div class="wrap page-head">
  <h1>What Coquina does</h1>
  <p class="lede">Everything between “what should we eat?” and a clean kitchen: recipes, the week’s plan, the pantry and the shopping, shared with the people you cook for.</p>
</div>
<div class="wrap features">
  ${blocks}
</div>
<section class="wrap band" aria-labelledby="where-h">
  <h2 id="where-h">Where to use it</h2>
  <p>Coquina works in any modern web browser at <a href="${SITE.appHref}">${SITE.host}</a>: sign in with Google or Apple to start. The Android app is on <a href="${SITE.playHref}">Google Play</a>, and the iPhone app is coming soon to the App Store. You sign in with the same account on each. Keeping your recipes, plans, pantry and grocery list in step between your phone and the web needs an Advanced features pack; without one, each phone or browser keeps its own.</p>
  <p class="cta-row"><a class="btn btn-solid" href="${SITE.appHref}">Open Coquina on the web</a></p>
</section>`;
}

export function aboutBody() {
  return `<div class="wrap page-head">
  <h1>About Coquina</h1>
  <p class="lede">Coquina is a recipe box, meal planner, pantry and grocery list for families who cook at home.</p>
</div>
<div class="wrap prose">
  <h2>Why it exists</h2>
  <p>Family recipes end up scattered: a card in a drawer, a screenshot on a phone, a bookmark on a laptop, a cookbook with a sticky note. The meal plan lives on the fridge, the grocery list on the back of an envelope, and nobody can remember what is in the pantry. Coquina puts those things in one place and keeps them in step, so planning dinner takes minutes and shopping takes one trip.</p>

  <h2>Who makes it</h2>
  <p>Coquina is made by ${esc(SITE.maker)} in ${esc(SITE.makerPlace)}. Feedback sent from the app goes straight to the people who build it.</p>

  <h2>What we believe</h2>
  <ul>
    <li><strong>Your recipes are yours.</strong> You can export them, print them as a cookbook, or delete your account and everything with it at any time.</li>
    <li><strong>No ads, no selling data.</strong> Coquina does not show ads and does not sell your personal information. Our <a href="/privacy">privacy policy</a> explains what we keep and why, in plain words.</li>
    <li><strong>Built for real kitchens.</strong> Step-by-step cook mode, hands-free steps, lists that read the way you write. Features come from what families who use Coquina ask for.</li>
  </ul>

  <h2>Recipes and kitchen notes</h2>
  <p>The <a href="/recipes/">recipes</a> and <a href="/kitchen-notes/">kitchen notes</a> on this site are written by the Coquina team for home cooks. Food-safety temperatures and storage times follow guidance from the U.S. Department of Agriculture.</p>

  <h2>Where to find Coquina</h2>
  <p>Use Coquina on the web today at <a href="${SITE.appHref}">${SITE.host}</a>. The Android app is on <a href="${SITE.playHref}">Google Play</a>, and the iPhone app is coming soon to the App Store.</p>

  <h2>Get in touch</h2>
  <p>Questions, ideas or problems: see <a href="/contact">contact and support</a>.</p>
</div>`;
}

export function contactBody() {
  return `<div class="wrap page-head">
  <h1>Contact and support</h1>
  <p class="lede">Questions, problems and ideas are all welcome.</p>
</div>
<div class="wrap prose">
  <h2>From the app</h2>
  <p>The quickest way to reach us is the <strong>Feedback</strong> button: at the top right of every screen in the phone app, or at the top right of the website once you are signed in. It tells us which screen you were on and which version you use, so we can help faster. When you are signed in, what you send may also be posted on the public Ideas board after we review it; tick <strong>Keep this private</strong> for anything that should stay between you and us.</p>

  <h2>By email</h2>
  <p>Write to <a href="mailto:${SITE.supportEmail}">${SITE.supportEmail}</a> for questions, privacy requests, or to report something on Coquina. Please never send a password.</p>

  <h2>Deleting your account</h2>
  <p>You can delete your account in the app at any time (Settings, then Delete account), or ask by email without the app. See <a href="/delete-account">how to delete your Coquina account</a>.</p>

  <h2>Business and partnership enquiries</h2>
  <p>Coquina is made by ${esc(SITE.maker)}, ${esc(SITE.makerPlace)}. Email <a href="mailto:${SITE.supportEmail}">${SITE.supportEmail}</a>.</p>
</div>`;
}

export function disclosureBody() {
  // Amazon's required sentence appears only once Todd is approved and switches AFFILIATES.amazon on (site/config.js).
  const amazon = AFFILIATES.amazon
    ? '\n  <p><strong>As an Amazon Associate I earn from qualifying purchases.</strong></p>'
    : '';
  return `<div class="wrap page-head">
  <h1>Affiliate disclosure</h1>
  <p class="lede">How Coquina may earn money from links, in plain words.</p>
</div>
<div class="wrap prose">
  <p>Some pages on this website, such as our recipes and kitchen notes, may contain links to products or stores, and some of those may be affiliate links. If you click an affiliate link and buy something, Coquina may earn a commission from the seller. It never costs you anything extra, and you never have to use our links.</p>${amazon}
  <h2>How we choose what to mention</h2>
  <ul>
    <li>We only mention tools and ingredients we would use in our own kitchen, and only where they help with the recipe or guide.</li>
    <li>No one pays us to write a recipe or a kitchen note, and a commission never changes what we write.</li>
    <li>An affiliate link is marked in the page as a sponsored link, and this page and the note at the bottom of every page say that such links may be present.</li>
  </ul>
  <h2>Prices and availability</h2>
  <p>We do not show other companies’ prices on this website. Prices and availability are set by each store and can change; check the store’s own site before you buy.</p>
  <h2>Your privacy</h2>
  <p>When you follow a link to a store, that store’s own privacy policy applies there, and it may use cookies to know that you came from Coquina. Our <a href="/privacy">privacy policy</a> explains what Coquina itself keeps.</p>
  <h2>Questions</h2>
  <p>Email <a href="mailto:${SITE.supportEmail}">${SITE.supportEmail}</a>.</p>
</div>`;
}

export function notFoundBody() {
  return `<div class="wrap page-head">
  <h1>That page isn’t on the menu</h1>
  <p class="lede">The address may be old or mistyped.</p>
</div>
<div class="wrap prose">
  <ul>
    <li><a href="/">Coquina home</a></li>
    <li><a href="/recipes/">Recipes</a> and <a href="/kitchen-notes/">kitchen notes</a></li>
    <li><a href="${SITE.appHref}">Open Coquina</a> to get to your recipes</li>
  </ul>
</div>`;
}
