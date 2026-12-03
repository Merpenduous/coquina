// The website's sync clock (src/sync_clock.js) against the golden answers it shares with the phone app's core
// (coquina-app packages/core/test/fixtures/sync/sync_clock_golden.json), plus skewed clocks and old/new writers.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SyncClock, SyncClockLimits, confirmedLowerBound, confirmedUpperBound, feedClock, modifiedMillis, offsetWithin, stampAfter } from '../src/sync_clock.js';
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

test('golden: confirmedLowerBound / confirmedUpperBound (rule 5: readings must agree)', () => {
  for (const c of golden.confirmedLowerBound) assert.equal(confirmedLowerBound(c.values, c.single), c.expect, JSON.stringify(c));
  for (const c of golden.confirmedUpperBound) assert.equal(confirmedUpperBound(c.values), c.expect, JSON.stringify(c));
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

/** n readings of this computer's own writes coming back, 80 ms each; the server stamps _m 40 ms after the send, at
 * its own time (this computer's minus at.ahead). */
function echoes(clock, at, n) {
  for (let k = 0; k < n; k++) {
    const sent = clock.wallNow();
    at.wall += 80;
    clock.sawOwnWrite(sent - at.ahead + 40, sent, clock.wallNow());
  }
}

test('a computer a day behind learns the time from its own writes (five that agree) and stops stamping in the past', () => {
  const at = { wall: W - DAY, ahead: -DAY };
  const clock = new SyncClock({ wall: () => at.wall });
  echoes(clock, at, 1);
  assert.equal(clock.offsetMs(), 0); // rule 5: a day off on one reading is not believed
  echoes(clock, at, SyncClockLimits.IMPLAUSIBLE_CONFIRM_SAMPLES - 1);
  const wall = at.wall;
  const t = clock.tick();
  assert.ok(Math.abs(t - (wall + DAY)) <= 80, `${t} vs ${wall + DAY}`);
  assert.ok(clock.skewToReport() > DAY - 1000);
});

test('a computer a day ahead is pulled back (five echoes that agree), so it no longer pins fields for a day', () => {
  const at = { wall: W + DAY, ahead: DAY };
  const clock = new SyncClock({ wall: () => at.wall });
  echoes(clock, at, 1);
  assert.equal(clock.offsetMs(), 0); // rule 5: one echo never moves the clock back
  echoes(clock, at, SyncClockLimits.IMPLAUSIBLE_CONFIRM_SAMPLES - 1);
  const t = clock.tick();
  assert.ok(Math.abs(t - (at.wall - DAY)) <= 80, `${t} vs ${at.wall - DAY}`); // off by at most the round trip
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
  const own = new Map([['users/u/grocery/a', { sent: W + DAY - 50, ts: { checked: W + DAY - 40 }, prior: W - 5000 }]]);
  const ts = (ms) => ({ toMillis: () => ms });
  // A copy from before this site's write (an older stamp) came late: only a lower bound, the write stays pending.
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(W - 5000), _ts: { checked: 1 } } }], own);
  assert.equal(own.size, 1);
  assert.equal(clock.offsetMs(), 0);
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(W), _ts: { checked: W + DAY - 40 } } }, { id: 'b', data: { x: 1 } }], own);
  assert.equal(own.size, 0);
  assert.equal(clock.offsetMs(), 0); // rule 5: one echo alone never moves the clock back
  // A day is implausible: four more writes' echoes (separate readings) agree, and now it is pulled back.
  for (const id of ['c', 'd', 'e', 'f']) {
    wall += 100;
    own.set(`users/u/grocery/${id}`, { sent: wall - 50, ts: { checked: wall - 40 }, prior: null });
    feedClock(clock, 'users/u/grocery', [{ id, data: { _m: ts(wall - DAY), _ts: { checked: wall - 40 } } }], own);
  }
  assert.equal(clock.offsetMs(), -DAY + 50);
  assert.equal(modifiedMillis({ seconds: 2, nanoseconds: 5_000_000 }), 2005);
  assert.equal(modifiedMillis(null), null);
});

test('bug hunt p4: the copy from before a write, holding the same (old) stamps, is not its echo', () => {
  const wall = W;
  const clock = new SyncClock({ wall: () => wall });
  const ts = (ms) => ({ toMillis: () => ms });
  const OLD = W - 29 * 3_600_000;
  // A write that carried stamps the server already had (a re-upload at their old time); it replaced the copy of OLD.
  const own = new Map([['users/u/grocery/a', { sent: W - 100, ts: { note: OLD }, prior: OLD }]]);
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(OLD), _ts: { note: OLD } } }], own);
  assert.equal(own.size, 1); // still waiting for the real echo
  assert.equal(clock.offsetMs(), 0);
  assert.equal(clock.skewToReport(), null);
  // The real echo (a later _m) counts.
  feedClock(clock, 'users/u/grocery', [{ id: 'a', data: { _m: ts(W + 20), _ts: { note: OLD } } }], own);
  assert.equal(own.size, 0);
  assert.equal(clock.offsetMs(), 20);
  // A write with no token (an older caller) is never taken for an echo.
  const noToken = new Map([['users/u/grocery/b', { sent: W - 100, ts: { note: OLD } }]]);
  feedClock(clock, 'users/u/grocery', [{ id: 'b', data: { _m: ts(OLD), _ts: { note: OLD } } }], noToken);
  assert.equal(noToken.size, 1);
});

test('a changed wall clock drops the evidence', () => {
  let wall = W;
  let mono = 0;
  const clock = new SyncClock({ wall: () => wall, mono: () => mono });
  clock.wallNow();
  clock.sawServerTime(W + 60_000, W);
  assert.equal(clock.offsetMs(), 60_000);
  wall += 600_000; // the person set the clock right; the monotonic clock did not move
  assert.equal(clock.offsetMs(), 0);
});
