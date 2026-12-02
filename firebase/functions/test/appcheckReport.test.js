// tools/appcheck-report.js (read-only App Check readiness report): options, filters, counting and the printout. Never
// touches a real project: the reader is tested with a fake fetch.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../../tools/appcheck-report');

const line = (p) => ({ jsonPayload: { message: 'coquina.appcheck', ...p } });

test('options: defaults, ranges, and the projects it refuses', () => {
  assert.deepEqual(R.parseArgs([]), { hours: 24, project: 'recipe-14bb2', limit: 100000, totals: false, json: false });
  assert.deepEqual(R.parseArgs(['--hours', '72', '--totals', '--json', '--limit', '500']),
    { hours: 72, project: 'recipe-14bb2', limit: 500, totals: true, json: true });
  for (const bad of [['--hours', '0'], ['--hours', '721'], ['--hours'], ['--hours', 'x'], ['--limit', '0'], ['--nope'],
    ['--project', 'life-ring-sos-89408'], ['--project']]) {
    assert.ok(R.parseArgs(bad).error, bad.join(' '));
  }
  assert.equal(R.parseArgs(['--project', 'coquina-staging-1']).project, 'coquina-staging-1');
});

test('filters: the two markers since N hours ago; totals are Cloud Run POSTs', () => {
  const now = new Date('2026-12-02T12:00:00Z');
  assert.equal(R.since(24, now), '2026-12-01T12:00:00.000Z');
  const f = R.markerFilter(3, now);
  assert.match(f, /jsonPayload\.message=\("coquina\.appcheck" OR "coquina\.appversion"\)/);
  assert.match(f, /timestamp>="2026-12-02T09:00:00\.000Z"/);
  assert.match(R.totalsFilter(3, now), /log_id\("run\.googleapis\.com\/requests"\) AND httpRequest\.requestMethod="POST"/);
});

test('aggregate: counts by callable x client x platform x build x status x action; first callables first', () => {
  const rows = R.aggregate([
    line({ fn: 'familyRecipe', appcheck: 'missing', client: 'app', platform: 'android', build: '1012', action: 'allowed' }),
    line({ fn: 'aiRequest', appcheck: 'missing', client: 'app', action: 'allowed' }), // before platform/build were logged
    line({ fn: 'aiRequest', appcheck: 'missing', client: 'app', platform: 'android', build: '1012', action: 'allowed' }),
    line({ fn: 'aiRequest', appcheck: 'missing', client: 'app', platform: 'android', build: '1012', action: 'allowed' }),
    line({ fn: 'getQuota', appcheck: 'invalid', client: 'web', platform: 'web', build: '202612021530', action: 'rejected' }),
    { jsonPayload: { message: 'coquina.appversion', fn: 'getQuota', client: 'app', platform: 'ios', build: '1011', action: 'rejected' } },
    { jsonPayload: { message: 'something else' } },
    null,
  ]);
  assert.deepEqual(rows, [
    { fn: 'aiRequest', client: 'app', platform: 'android', build: '1012', status: 'missing', action: 'allowed', count: 2 },
    { fn: 'aiRequest', client: 'app', platform: 'unknown', build: 'unknown', status: 'missing', action: 'allowed', count: 1 },
    { fn: 'getQuota', client: 'app', platform: 'ios', build: '1011', status: 'below-min', action: 'rejected', count: 1 },
    { fn: 'getQuota', client: 'web', platform: 'web', build: '202612021530', status: 'invalid', action: 'rejected', count: 1 },
    { fn: 'familyRecipe', client: 'app', platform: 'android', build: '1012', status: 'missing', action: 'allowed', count: 1 },
  ]);
});

test('render: the table, by build, and the share with --totals', () => {
  const rows = R.aggregate([
    line({ fn: 'aiRequest', appcheck: 'missing', client: 'app', platform: 'android', build: '1012', action: 'allowed' }),
    line({ fn: 'aiRequest', appcheck: 'missing', client: 'app', platform: 'android', build: '1012', action: 'allowed' }),
  ]);
  const totals = R.aggregateTotals([
    ...Array.from({ length: 8 }, () => ({ resource: { labels: { service_name: 'airequest' } } })),
    { resource: { labels: { service_name: 'getquota' } } },
    {},
  ]);
  assert.deepEqual([...totals], [['airequest', 8], ['getquota', 1]]);
  const out = R.render(rows, { hours: 24, project: 'recipe-14bb2', totals, capped: ['marker lines'] });
  assert.match(out, /aiRequest\s+app\s+android\s+1012\s+missing\s+allowed\s+2/);
  assert.match(out, /android 1012\s+2/);
  assert.match(out, /aiRequest\s+8\s+2\s+25\.0%/);
  assert.match(out, /getquota\s+1\s+0\s+0\.0%/);
  assert.match(out, /Stopped at --limit for: marker lines/);
  assert.match(R.render([], { hours: 1, project: 'recipe-14bb2' }), /No marker lines in this window/);
});

test('readEntries pages through entries.list, waits out 429, stops at the limit', async () => {
  const calls = [];
  const pages = [
    { status: 429 },
    { status: 200, body: { entries: [{ n: 1 }, { n: 2 }], nextPageToken: 'p2' } },
    { status: 200, body: { entries: [{ n: 3 }] } },
  ];
  const fakeFetch = async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body), auth: init.headers.Authorization });
    const p = pages.shift();
    return { status: p.status, ok: p.status === 200, json: async () => p.body, text: async () => '' };
  };
  const realSetTimeout = global.setTimeout;
  global.setTimeout = (fn) => realSetTimeout(fn, 0); // no real 10 s wait in the test
  try {
    const got = await R.readEntries('F', 'recipe-14bb2', 10, 'tok', fakeFetch);
    assert.deepEqual(got, { entries: [{ n: 1 }, { n: 2 }, { n: 3 }], capped: false });
  } finally {
    global.setTimeout = realSetTimeout;
  }
  assert.equal(calls[0].url, 'https://logging.googleapis.com/v2/entries:list');
  assert.deepEqual(calls[0].body, { resourceNames: ['projects/recipe-14bb2'], filter: 'F', orderBy: 'timestamp desc', pageSize: 10 });
  assert.equal(calls[2].body.pageToken, 'p2');
  assert.equal(calls[0].auth, 'Bearer tok');

  const many = async () => ({ status: 200, ok: true, json: async () => ({ entries: [{}, {}, {}], nextPageToken: 'more' }) });
  const capped = await R.readEntries('F', 'recipe-14bb2', 5, 'tok', many);
  assert.equal(capped.capped, true);
  assert.ok(capped.entries.length >= 5);
});
