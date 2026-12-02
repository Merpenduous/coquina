// The website's sync clock (src/sync_clock.js) against the golden answers it shares with the phone app's core
// (coquina-app packages/core/test/fixtures/sync/sync_clock_golden.json), plus skewed clocks and old/new writers.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SyncClock, SyncClockLimits, feedClock, modifiedMillis, offsetWithin, stampAfter } from '../src/sync_clock.js';
import { stampedWrite } from '../src/model.js';

const here = dirname(fileURLToPath(import.meta.url));
const fixtureText = readFileSync(join(here, 'fixtures', 'sync_clock_golden.json'), 'utf8');
const golden = JSON.parse(fixtureText);
const DAY = 86_400_000;
const W = 1_800_000_000_000;

test('the golden file is the core\'s, byte for byte, wherever the core is checked out with it', (t) => {
  const candidates = [
    process.env.COQUINA_CORE_DIR,
    join(here, '..', '.core', 'packages', 'core'),
    join(here, '..', '..', '..', 'coquina-app', 'packages', 'core'),
  ].filter(Boolean).map((d) => join(d, 'test', 'fixtures', 'sync', 'sync_clock_golden.json'));
  const found = candidates.find((p) => existsSync(p));
  if (!found) {
    t.skip('no core checkout with the golden file (coquina-core.ref predates it)');
    return;
  }
  assert.equal(readFileSync(found, 'utf8'), fixtureText);
});

test('golden: stampAfter', () => {
  for (const c of golden.stampAfter) assert.equal(stampAfter(c.now, c.floor), c.expect, JSON.stringify(c));
});

test('golden: offsetWithin', () => {
  for (const c of golden.offsetWithin) assert.equal(offsetWithin(c.lower, c.upper), c.expect, JSON.stringify(c));
});

test('golden: clock scenarios', () => {
  for (const sc of golden.scenarios) {
    let wall = 0;
    const clock = new SyncClock({ wall: () => wall });
    for (const [i, s] of sc.steps.entries()) {
      const where = `${sc.name} #${i} ${s.op}`;
      switch (s.op) {
        case 'wall': wall = s.value; break;
        case 'tick': assert.equal(clock.tick(), s.expect, where); break;
        case 'offset': assert.equal(clock.offsetMs(), s.expect, where); break;
        case 'skew': assert.equal(clock.skewToReport(), s.expect, where); break;
        case 'ownWrite': clock.sawOwnWrite(s.server, s.sent, s.received); break;
        case 'serverTime': clock.sawServerTime(s.server, s.received); break;
        case 'observe': clock.observe(s.stamp); break;
        case 'stampFor': assert.equal(clock.stampFor(s.at, s.floor), s.expect, where); break;
        case 'plausible': assert.equal(clock.plausible(s.stamp), s.expect, where); break;
        default: throw new Error(`unknown op ${s.op}`);
      }
    }
  }
});

/** The app's per-field merge (FieldMerge.merge) for plain values: the newer stamp wins (ties do not occur below). */
function serverApply(server, write) {
  const out = { ...server, _ts: { ...(server?._ts || {}) } };
  for (const [k, v] of Object.entries(write)) {
    if (k === '_ts') continue;
    const t = write._ts[k];
    if (t > (out._ts[k] ?? 0)) { out[k] = v; out._ts[k] = t; }
  }
  return out;
}

test('a computer a day behind still wins over the edit it saw (stamp after the server copy)', () => {
  let wall = W - DAY;
  const clock = new SyncClock({ wall: () => wall });
  const server = { checked: true, _ts: { checked: W - 1000 } }; // a phone checked it a second ago
  const w = stampedWrite(server, { checked: false }, clock.tick());
  assert.equal(w._ts.checked, W - 999);
  assert.equal(serverApply(server, w).checked, false);
});

test('a computer a day behind learns the time from its own write and stops stamping in the past', () => {
  let wall = W - DAY;
  const clock = new SyncClock({ wall: () => wall });
  const sent = clock.wallNow();
  wall += 80;
  clock.sawOwnWrite(W + 40, sent, clock.wallNow()); // the server stamped _m at its time, W + 40
  const t = clock.tick();
  assert.ok(Math.abs(t - (W + 80)) <= 80, `${t} vs ${W + 80}`);
  assert.ok(clock.skewToReport() > DAY - 1000);
});

test('a computer a day ahead is pulled back, so it no longer pins fields for a day', () => {
  let wall = W + DAY;
  const clock = new SyncClock({ wall: () => wall });
  const sent = clock.wallNow();
  wall += 80;
  clock.sawOwnWrite(W + 40, sent, clock.wallNow());
  const t = clock.tick();
  assert.ok(Math.abs(t - (W + 80)) <= 80, `${t} vs ${W + 80}`); // off by at most the round trip
  // A phone with a good clock edits a minute later and wins.
  const server = { checked: true, _ts: { checked: t } };
  assert.equal(serverApply(server, stampedWrite(server, { checked: false }, W + 60_000)).checked, false);
});

test('mixed writers: an old app a day ahead pins a field; this site still wins the edit after seeing it', () => {
  const clock = new SyncClock({ wall: () => W });
  const oldApp = { checked: true, _ts: { checked: W + DAY } }; // Date.now() of a phone a day fast
  const w = stampedWrite(oldApp, { checked: false }, clock.tick());
  assert.equal(w._ts.checked, W + DAY + 1);
  assert.equal(serverApply(oldApp, w).checked, false);
  assert.equal(clock.plausible(W + DAY + 1), false); // and the clock knows that stamp is not believable
  clock.observe(W + DAY);
  assert.equal(clock.tick() < W + SyncClockLimits.ADOPT_AHEAD_MS, true); // nor does it drag the clock ahead
});

test('stamps stay plain integers in _ts and never repeat', () => {
  const clock = new SyncClock({ wall: () => W });
  const a = stampedWrite(null, { title: 'a' }, clock.tick());
  const b = stampedWrite({ title: 'a', _ts: a._ts }, { title: 'b' }, clock.tick());
  assert.equal(Number.isInteger(a._ts.title), true);
  assert.equal(b._ts.title, a._ts.title + 1);
});

test('feedClock: own writes bound from above, other documents from below, cache-only docs carry no _m', () => {
  let wall = W + DAY;
  const clock = new SyncClock({ wall: () => wall });
  const own = new Map([['users/u/grocery/a', { sent: W + DAY - 50, ts: { checked: W + DAY - 40 } }]]);
  const ts = (ms) => ({ toMillis: () => ms });
  // A copy from before this site's write (an older stamp) came late: only a lower bound, the write stays pending.
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(W - 5000), _ts: { checked: 1 } } }], own);
  assert.equal(own.size, 1);
  assert.equal(clock.offsetMs(), 0);
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(W), _ts: { checked: W + DAY - 40 } } }, { id: 'b', data: { x: 1 } }], own);
  assert.equal(own.size, 0);
  assert.equal(clock.offsetMs(), -DAY + 50);
  assert.equal(modifiedMillis({ seconds: 2, nanoseconds: 5_000_000 }), 2005);
  assert.equal(modifiedMillis(null), null);
});

test('a changed wall clock drops the evidence', () => {
  let wall = W;
  let mono = 0;
  const clock = new SyncClock({ wall: () => wall, mono: () => mono });
  clock.wallNow();
  clock.sawServerTime(W + 600_000, W);
  assert.equal(clock.offsetMs(), 600_000);
  wall += 600_000; // the person set the clock right; the monotonic clock did not move
  assert.equal(clock.offsetMs(), 0);
});
