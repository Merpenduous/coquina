// Todd's change (1.0.5): "How easy was this to make ... Ask about rating the meal but 30 minutes later." Saving a cook
// asks how easy it was there and then; the meal itself is asked about [RateLater.delay] later, once it has been eaten:
// a local notification at that time (the same native reminder the meal trains use: WorkManager on Android, a
// scheduled local notification on iOS), and a "How was it?" prompt the next time the app is open after it.
//
// What is still to be asked lives in one small JSON file in the app's files folder ({recipeId: dueAtMillis}), so a
// prompt survives the app being closed. Without a files folder (tests) it is kept in memory.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../domain/model/models.dart';
import '../common/notifications.dart';

/// Posts the "rate it" notification at a time (the native half) or only remembers it (tests, no native half).
abstract class RateLaterNotifier {
  void schedule(String id, int atMillis, String title, String text);
  void cancel(String id);
}

class InProcessRateLaterNotifier implements RateLaterNotifier {
  final Map<String, (int, String, String)> scheduled = <String, (int, String, String)>{};

  @override
  void schedule(String id, int atMillis, String title, String text) => scheduled[id] = (atMillis, title, text);

  @override
  void cancel(String id) => scheduled.remove(id);
}

class ChannelRateLaterNotifier implements RateLaterNotifier {
  ChannelRateLaterNotifier(this.bridge);

  final NotificationsBridge bridge;

  @override
  void schedule(String id, int atMillis, String title, String text) =>
      bridge.call('scheduleReminder', <String, Object?>{'id': id, 'atMillis': atMillis, 'title': title, 'text': text});

  @override
  void cancel(String id) => bridge.call('cancelReminder', <String, Object?>{'id': id});
}

/// One meal waiting to be rated.
@immutable
final class RateLaterDue {
  const RateLaterDue(this.recipeId, this.dueAt);

  final String recipeId;
  final int dueAt;
}

class RateLater {
  RateLater({this.file, RateLaterNotifier? notifier, int Function()? now})
      : notifier = notifier ?? InProcessRateLaterNotifier(),
        _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// How long after the cook the meal is asked about.
  static const Duration delay = Duration(minutes: 30);

  /// The reminder's id (one per recipe: cooking it again moves the reminder).
  static String reminderId(String recipeId) => 'rate-$recipeId';

  static const String fileName = 'rate-later.json';

  /// Where the list is kept (null = memory only).
  final File? file;
  final RateLaterNotifier notifier;
  final int Function() _now;
  Map<String, int>? _memory;

  /// Changes whenever something is asked for or answered (the prompt listens).
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  Future<Map<String, int>> _read() async {
    final Map<String, int>? mem = _memory;
    if (mem != null) return mem;
    final Map<String, int> out = <String, int>{};
    final File? f = file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? json = jsonDecode(await f.readAsString());
          if (json is Map<String, Object?>) {
            for (final MapEntry<String, Object?> e in json.entries) {
              final Object? v = e.value;
              if (v is int) out[e.key] = v;
            }
          }
        }
      } on Object {
        // A broken file just means nothing is waiting.
      }
    }
    return _memory = out;
  }

  Future<void> _write(Map<String, int> m) async {
    _memory = m;
    changes.value++;
    final File? f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(m));
    } on Object {
      // Kept in memory for this run.
    }
  }

  /// After a saved cook of [recipe]: notify in [delay], and ask when the app is next open after that.
  Future<void> ask(Recipe recipe) async {
    final int due = _now() + delay.inMilliseconds;
    final Map<String, int> m = Map<String, int>.of(await _read());
    m[recipe.id] = due;
    await _write(m);
    notifier.schedule(reminderId(recipe.id), due, 'How was ${recipe.title}?', 'Tap to give it stars.');
  }

  /// The oldest meal whose time has come, or null.
  Future<RateLaterDue?> due() async {
    final int now = _now();
    RateLaterDue? best;
    for (final MapEntry<String, int> e in (await _read()).entries) {
      if (e.value > now) continue;
      if (best == null || e.value < best.dueAt) best = RateLaterDue(e.key, e.value);
    }
    return best;
  }

  /// When the next meal comes due (past or future), or null when nothing waits.
  Future<int?> next() async {
    int? n;
    for (final int v in (await _read()).values) {
      if (n == null || v < n) n = v;
    }
    return n;
  }

  /// Rated, dismissed, or the recipe is gone: never asked again (and its notification, if still to come, cancelled).
  Future<void> done(String recipeId) async {
    final Map<String, int> m = Map<String, int>.of(await _read());
    notifier.cancel(reminderId(recipeId));
    if (m.remove(recipeId) == null) return;
    await _write(m);
  }

  @visibleForTesting
  Future<Map<String, int>> pending() async => Map<String, int>.unmodifiable(await _read());

  void dispose() => changes.dispose();
}

/// Where the list lives in the app's files folder.
File? rateLaterFile(Directory? filesDir) =>
    filesDir == null ? null : File('${filesDir.path}${Platform.pathSeparator}${RateLater.fileName}');

/// Keeps [RateLater.ask] from being awaited by a screen that is closing.
void askLater(RateLater r, Recipe recipe) => unawaited(r.ask(recipe).then((_) {}, onError: (Object _) {}));
