// The website's sync clock (SY-1 of the 2026-12 database review): the same rules as the phone app's
// coquina-app packages/core/src/sync/syncClock.ts, written out in plain JS so node --test can check them, against the
// SAME golden answers (test/fixtures/sync_clock_golden.json, a byte-identical copy of the core's
// test/fixtures/sync/sync_clock_golden.json; test/sync_clock.test.js also compares the two files when the core is
// checked out). Keep the two in step, or import the core's once coquina-core.ref includes it.
//
// Stamps stay plain integers of epoch millis in `_ts`, compared the same way, so old and new apps and this site keep
// merging each other's documents as before. What changes is only how good the numbers are:
// 1. Server time estimate = this computer's clock + an offset learned from evidence: every server `_m` seen at local
//    time R says offset >= _m - R; this site's own write, sent at S and seen back with `_m`, also says
//    offset <= _m - S. The estimate is the value closest to 0 within those bounds (a good clock is never "corrected").
// 2. tick(): max(estimate, last tick + 1), strictly increasing; starts again from the estimate if that moved far back.
// 3. observe(stamp): a server stamp moves the clock forward only when it is at most two minutes ahead.
// 4. stampAfter(now, floor): max(now, floor + 1), the rule stampedWrite has always used per field.

export const SyncClockLimits = Object.freeze({
  MAX_FUTURE_MS: 24 * 60 * 60 * 1000,
  ADOPT_AHEAD_MS: 2 * 60 * 1000,
  SKEW_WARN_MS: 2 * 60 * 1000,
  SAMPLE_TTL_MS: 30 * 60 * 1000,
  WALL_JUMP_MS: 2000,
  ECHO_WINDOW_MS: 2 * 60 * 1000,
  FRESH_MS: 60 * 1000,
});

const finite = (n) => typeof n === 'number' && Number.isFinite(n);

/** Rule 4: the stamp for an edit at now of a field (or document) whose newest known stamp is floor (null = none). */
export function stampAfter(now, floor) {
  if (!finite(floor)) return now;
  return Math.max(now, Math.floor(floor) + 1);
}

/** Rule 1: the offset closest to 0 within [lower, upper] (null = no bound); conflicting bounds give their midpoint. */
export function offsetWithin(lower, upper) {
  if (lower !== null && upper !== null && lower > upper) return Math.round((lower + upper) / 2);
  if (lower !== null && lower > 0) return Math.ceil(lower);
  if (upper !== null && upper < 0) return Math.floor(upper);
  return 0;
}

export class SyncClock {
  /** wall: () => epoch millis (Date.now); mono: () => millis (performance.now) to notice clock changes, or null. */
  constructor({ wall = () => Date.now(), mono = null } = {}) {
    this.wall = wall;
    this.mono = mono;
    this.last = Number.NEGATIVE_INFINITY;
    this.lows = [];
    this.highs = [];
    this.wallMinusMono = null;
  }

  static device() {
    const perf = globalThis.performance;
    return new SyncClock({ mono: typeof perf?.now === 'function' ? () => perf.now() : null });
  }

  wallNow() {
    const w = this.wall();
    this.checkJump(w);
    return w;
  }

  offsetMs() {
    const now = this.wallNow();
    this.expire(now);
    const lower = this.lows.length === 0 ? null : Math.max(...this.lows.map((s) => s.value));
    const upper = this.highs.length === 0 ? null : Math.min(...this.highs.map((s) => s.value));
    return offsetWithin(lower, upper);
  }

  serverNow() {
    return Math.round(this.wall() + this.offsetMs());
  }

  tick() {
    const now = this.serverNow();
    if (this.last > now + SyncClockLimits.ADOPT_AHEAD_MS) this.last = now - 1;
    this.last = Math.max(now, this.last + 1);
    return this.last;
  }

  observe(stamp) {
    if (!finite(stamp) || stamp <= this.last) return;
    if (stamp <= this.serverNow() + SyncClockLimits.ADOPT_AHEAD_MS) this.last = Math.floor(stamp);
  }

  stampFor(at, floor) {
    if (!finite(floor) || floor < at) return at;
    if (at < this.serverNow() - SyncClockLimits.FRESH_MS) return at;
    return stampAfter(at, floor);
  }

  plausible(stamp) {
    return finite(stamp) && stamp <= this.serverNow() + SyncClockLimits.MAX_FUTURE_MS;
  }

  sawServerTime(serverMillis, receivedAt) {
    if (!finite(serverMillis) || !finite(receivedAt)) return;
    this.wallNow();
    this.lows.push({ value: serverMillis - receivedAt, at: receivedAt });
    this.trim();
  }

  sawOwnWrite(serverMillis, sentAt, receivedAt) {
    if (!finite(serverMillis) || !finite(sentAt) || !finite(receivedAt)) return;
    this.sawServerTime(serverMillis, receivedAt);
    if (receivedAt < sentAt || receivedAt - sentAt > SyncClockLimits.ECHO_WINDOW_MS) return;
    this.highs.push({ value: serverMillis - sentAt, at: receivedAt });
    this.trim();
  }

  skewToReport() {
    const off = this.offsetMs();
    return Math.abs(off) > SyncClockLimits.SKEW_WARN_MS ? off : null;
  }

  forgetEvidence() {
    this.lows = [];
    this.highs = [];
  }

  expire(now) {
    const keep = (s) => now - s.at <= SyncClockLimits.SAMPLE_TTL_MS && s.at <= now + SyncClockLimits.WALL_JUMP_MS;
    if (this.lows.some((s) => !keep(s))) this.lows = this.lows.filter(keep);
    if (this.highs.some((s) => !keep(s))) this.highs = this.highs.filter(keep);
  }

  trim() {
    if (this.lows.length > 64) this.lows = this.lows.slice(-64);
    if (this.highs.length > 64) this.highs = this.highs.slice(-64);
  }

  checkJump(wall) {
    if (this.mono === null) return;
    const d = wall - this.mono();
    if (this.wallMinusMono !== null && Math.abs(d - this.wallMinusMono) > SyncClockLimits.WALL_JUMP_MS) this.forgetEvidence();
    this.wallMinusMono = d;
  }
}

/** `_m` (a Firestore Timestamp, or {seconds, nanoseconds}) as epoch millis, or null. */
export function modifiedMillis(m) {
  if (!m || typeof m !== 'object') return null;
  if (typeof m.toMillis === 'function') return m.toMillis();
  const s = m.seconds ?? m._seconds;
  const ns = m.nanoseconds ?? m._nanoseconds ?? 0;
  return finite(s) ? s * 1000 + Math.floor(ns / 1e6) : null;
}

/**
 * Feeds the clock from documents read from the server: data._m of each, seen now. A document this site wrote itself
 * a moment ago (ownWrites: full doc path -> {sent: wall time the write was sent, ts: the stamps it carried}) also
 * bounds the offset from above, but only a copy holding those stamps or newer is that write's echo (an older copy
 * delivered late is not). Callers pass only snapshots from the server, not the browser cache.
 */
export function feedClock(clock, path, docs, ownWrites) {
  const received = clock.wallNow();
  for (const { id, data } of docs) {
    const m = modifiedMillis(data?._m);
    if (m === null) continue;
    const key = `${path}/${id}`;
    const own = ownWrites?.get(key);
    const ts = data?._ts || {};
    if (own !== undefined && Object.entries(own.ts || {}).every(([f, t]) => Number(ts[f] ?? 0) >= t)) {
      ownWrites.delete(key);
      clock.sawOwnWrite(m, own.sent, received);
    } else {
      clock.sawServerTime(m, received);
    }
  }
}
