// Delta sync (1.0.36, Todd 2026-11-28: "Change sync to reread changes"): how far this phone has read each synced
// collection, so opening the app reads only the documents changed since then instead of every document again.
//
// Per collection path (`users/{uid}/recipes`, `families/{fid}/grocery`, ...):
//   m    = the greatest `_m` (server time of a sync write, microseconds) of a server snapshot whose documents were all
//          applied to the database. The next listener reads `_m >= m` ([overlapMicros]).
//   full = when (phone clock, millis) a FULL read of the collection was last applied. Documents written by something
//          that does not stamp `_m` (iPhone 1.0.11, Android before 1.0.36, the web app until it stamps, functions) never
//          match a delta query, so a full read still runs once a day ([fullEvery]); Settings > Sync now reads
//          everything too.
//
// The cursors describe what is in the LOCAL database, so they are forgotten whenever local synced rows are removed
// or swapped: a different account's data replacing this one's, a family join/leave or pack change (the plan and list
// tables switch copies), and "Delete data" (Settings.clearAll). Forgetting costs one full read; keeping a stale
// cursor would hide documents for up to a day, so every doubt resolves to forgetting.
//
// Stored as one JSON string in settings (SettingsKeys.syncCursors). A broken value reads as "no cursors".
import 'dart:convert';

import '../../data/settings/settings_store.dart';
import '../../domain/kotlin_compat.dart';

/// What the next listener on a collection should read.
final class SyncReadPlan {
  const SyncReadPlan._(this.sinceMicros);

  /// Every document (no cursor yet, or the daily full check is due).
  static const SyncReadPlan full = SyncReadPlan._(null);

  /// Only documents with `_m` greater than this; null = [full].
  final int? sinceMicros;

  bool get isFull => sinceMicros == null;

  @override
  String toString() => isFull ? 'SyncReadPlan.full' : 'SyncReadPlan.since($sinceMicros)';
}

/// One collection's cursor.
final class SyncCursor {
  const SyncCursor({this.m, this.full});

  final int? m;
  final int? full;

  Map<String, Object?> toJson() => <String, Object?>{if (m != null) 'm': m, if (full != null) 'full': full};

  static SyncCursor? fromJson(Object? j) {
    if (j is! Map) return null;
    final Object? m = j['m'];
    final Object? f = j['full'];
    return SyncCursor(m: m is int ? m : null, full: f is int ? f : null);
  }

  @override
  bool operator ==(Object other) => other is SyncCursor && other.m == m && other.full == full;

  @override
  int get hashCode => Object.hash(m, full);

  @override
  String toString() => 'SyncCursor(m=$m, full=$full)';
}

class SyncCursors {
  SyncCursors(this._settings);

  final SettingsStore _settings;
  final Mutex _lock = Mutex();
  Map<String, SyncCursor> _byPath = <String, SyncCursor>{};
  bool _loaded = false;

  /// A full read at least this often (phone clock): catches documents written without `_m`.
  static const int fullEvery = 24 * 60 * 60 * 1000;

  /// Reads `_m >= cursor` rather than `>`: a server snapshot holds every write committed up to its read time, so
  /// nothing at or before the cursor can still be missing, except (in theory) another write with the very same
  /// microsecond. Re-reading the document(s) at the cursor covers that for one read. A wider overlap would re-read
  /// every document of a bulk upload on every open (they all share the same minute), so it stays at one microsecond.
  static const int overlapMicros = 1;

  /// Reads the stored cursors once; until then (and when they can't be read) every [plan] is a full read.
  Future<void> load() => _lock.withLock(() async {
        if (_loaded) return;
        try {
          _byPath = decode(await _settings.syncCursors());
        } on Object {
          _byPath = <String, SyncCursor>{};
        }
        _loaded = true;
      });

  SyncCursor? of(String path) => _byPath[path];

  /// Full when there is no cursor, the last full read is older than [fullEvery] (or in the future: the phone's clock
  /// moved back), else the documents changed since the cursor (since 0 when the collection has no `_m` yet).
  SyncReadPlan plan(String path, int nowMillis) => planFor(_loaded ? _byPath[path] : null, nowMillis);

  static SyncReadPlan planFor(SyncCursor? c, int nowMillis) {
    final int? full = c?.full;
    if (c == null || full == null || nowMillis - full >= fullEvery || nowMillis < full) return SyncReadPlan.full;
    final int m = c.m ?? 0;
    return SyncReadPlan._(m > overlapMicros ? m - overlapMicros : 0);
  }

  /// After a server snapshot of [path] was applied: moves `m` forward to [maxMicros] (never back) and, for a full
  /// read, records [fullAtMillis].
  Future<void> advance(String path, int? maxMicros, {int? fullAtMillis}) => _lock.withLock(() async {
        final SyncCursor? old = _byPath[path];
        // A collection without a full read behind it has no trustworthy cursor: a delta read alone never starts one.
        if (old == null && fullAtMillis == null) return;
        final int? oldM = old?.m;
        final int? m = maxMicros == null ? oldM : (oldM == null || maxMicros > oldM ? maxMicros : oldM);
        final SyncCursor next = SyncCursor(m: m, full: fullAtMillis ?? old?.full);
        if (next == old) return;
        _byPath = <String, SyncCursor>{..._byPath, path: next};
        await _save();
      });

  /// Forgets every cursor (local synced rows were removed or swapped): the next listeners read everything.
  Future<void> forgetAll() => _lock.withLock(() async {
        _loaded = true;
        if (_byPath.isEmpty) {
          await _settings.setSyncCursors(null);
          return;
        }
        _byPath = <String, SyncCursor>{};
        await _save();
      });

  /// Forgets the cursors at once in memory (callers that can't wait), then in settings.
  void forgetAllNow() {
    _byPath = <String, SyncCursor>{};
    _loaded = true;
    forgetAll().ignore();
  }

  Future<void> _save() async {
    try {
      await _settings.setSyncCursors(_byPath.isEmpty ? null : encode(_byPath));
    } on Object {
      // Not saved: the next start reads everything again, which is only slower.
    }
  }

  static String encode(Map<String, SyncCursor> m) =>
      jsonEncode(<String, Object?>{for (final MapEntry<String, SyncCursor> e in m.entries) e.key: e.value.toJson()});

  static Map<String, SyncCursor> decode(String? s) {
    if (s == null || s.isEmpty) return <String, SyncCursor>{};
    try {
      final Object? j = jsonDecode(s);
      if (j is! Map) return <String, SyncCursor>{};
      return <String, SyncCursor>{
        for (final MapEntry<Object?, Object?> e in j.entries)
          if (e.key is String && SyncCursor.fromJson(e.value) != null) e.key! as String: SyncCursor.fromJson(e.value)!,
      };
    } on FormatException {
      return <String, SyncCursor>{};
    }
  }
}
