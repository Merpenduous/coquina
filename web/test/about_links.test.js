// Account > About has the app's Settings > About links (launch audit S2): Privacy policy, Terms of Use, the delete
// page and Contact support, and Contact support mails the address the legal pages give.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { supportMailto } from '../src/about_links.js';
import { SITE } from '../site/config.js';

const src = join(dirname(fileURLToPath(import.meta.url)), '..', 'src');

test('Contact support: the site\'s support address, the app\'s subject, the build at the foot', () => {
  assert.equal(supportMailto(''), `mailto:${SITE.supportEmail}?subject=Coquina%20support`);
  assert.equal(supportMailto(null), `mailto:${SITE.supportEmail}?subject=Coquina%20support`);
  const m = supportMailto('Coquina website, build 12.03.26.1');
  assert.ok(m.startsWith(`mailto:${SITE.supportEmail}?subject=Coquina%20support&body=`));
  assert.ok(decodeURIComponent(m.split('&body=')[1]).endsWith('---\nCoquina website, build 12.03.26.1'));
  assert.ok(!m.includes(' '));
});

test('Account > About lists the same four links as the app', () => {
  const account = readFileSync(join(src, 'views/account.js'), 'utf8');
  const about = account.slice(account.indexOf("h('h2', 'About')"));
  assert.ok(about.length > 0 && account.includes("h('h2', 'About')"));
  const order = ["'Privacy policy'", "'Terms of Use'", "'What deleting your account removes'", "'Contact support'"].map((w) => about.indexOf(w));
  assert.ok(order.every((i) => i > 0), 'every link is there');
  assert.deepEqual([...order].sort((a, b) => a - b), order, 'in the app\'s order');
  assert.ok(about.includes('supportMailto('));
  // The delete button stays on the page (the in-page delete, as the app's in-app one).
  assert.ok(account.includes("'Delete my account…'"));
});
