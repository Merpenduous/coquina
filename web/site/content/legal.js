// The privacy policy, terms of use and delete-account page, published on this site from the SAME files the app links to
// (hosting/public/<page>/index.html, served at recipe-14bb2.web.app/<page>): one text, two addresses, never two
// versions. This reads each file's header (title, effective date) and its <main> content, without its own footer.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

export const LEGAL_PAGES = [
  { slug: 'privacy', title: 'Privacy policy', description: 'What Coquina collects, why, who it is shared with, and how to delete your data. Plain words, no ads, no selling your information.' },
  { slug: 'terms', title: 'Terms of use', description: 'The terms for using Coquina, its website and its online features, including content rules, advanced features and purchases.' },
  { slug: 'delete-account', title: 'Delete your account', description: 'How to delete your Coquina account and its data, in the app or by email without the app, and what is deleted and kept.' },
];

/** { heading, meta, html } from one hosting page. Throws if the file is not shaped as expected (the build stops). */
export function readLegal(hostingPublic, slug) {
  const raw = readFileSync(join(hostingPublic, slug, 'index.html'), 'utf8');
  const head = /<header>\s*<div class="wrap">([\s\S]*?)<\/div>\s*<\/header>/.exec(raw);
  const main = /<main>([\s\S]*?)<\/main>/.exec(raw);
  if (!head || !main) throw new Error(`hosting/public/${slug}/index.html: no <header> or <main> found`);
  const heading = (/<h1>([\s\S]*?)<\/h1>/.exec(head[1]) || [])[1]?.trim();
  const meta = (/<p>([\s\S]*?)<\/p>/.exec(head[1]) || [])[1]?.trim() || '';
  if (!heading) throw new Error(`hosting/public/${slug}/index.html: no <h1>`);
  const html = main[1].replace(/<footer>[\s\S]*?<\/footer>/, '').trim();
  if (/<script/i.test(html)) throw new Error(`hosting/public/${slug}/index.html: a script inside <main>`);
  return { heading, meta, html };
}
