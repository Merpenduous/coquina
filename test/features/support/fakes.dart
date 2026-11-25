// Phase 5b test doubles: Kotlin TestSupport.kt's FakeImporter / FAKE_PAGE, and recorders for the platform seams
// (share, links, photos, screen-on, clipboard) and the timer alarms (Robolectric's ShadowAlarmManager and
// ShadowNotificationManager, TimerRinger.rings).
import 'dart:io';

import 'package:coquina/features/common/platform_actions.dart';
import 'package:coquina/features/cooking/timers.dart';
import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/recipe_importer.dart';

/// Synthetic page served by [FakeImporter] (written for the Kotlin test; not a real site). Byte for byte Kotlin's
/// FAKE_PAGE.
const String fakePage = '''
<html><head><title>Oatmeal Chocolate Chip Cookies</title>
<meta property="og:site_name" content="Sunday Supper Notes">
<script type="application/ld+json">
{"@context":"https://schema.org","@type":"Recipe","name":"Oatmeal Chocolate Chip Cookies",
 "recipeYield":"24 cookies","prepTime":"PT15M","cookTime":"PT12M",
 "recipeIngredient":["1 cup butter, softened","1 cup brown sugar","2 eggs","1 tsp vanilla extract","2 cups all-purpose flour","3 cups rolled oats","1 tsp baking soda","1 tsp cinnamon","1/2 tsp salt","2 cups chocolate chips"],
 "recipeInstructions":[{"@type":"HowToStep","text":"Heat the oven to 350°F and line two baking sheets."},
  {"@type":"HowToStep","text":"Cream the butter and brown sugar."},
  {"@type":"HowToStep","text":"Beat in the eggs and vanilla."},
  {"@type":"HowToStep","text":"Whisk the flour, baking soda, cinnamon and salt in a bowl."},
  {"@type":"HowToStep","text":"Stir in the oats."},
  {"@type":"HowToStep","text":"Stir the flour mixture into the butter mixture."},
  {"@type":"HowToStep","text":"Fold in the chocolate chips."},
  {"@type":"HowToStep","text":"Scoop onto the sheets."},
  {"@type":"HowToStep","text":"Bake 10 to 12 min, until golden at the edges."}]}
</script></head><body><h1>Oatmeal Chocolate Chip Cookies</h1></body></html>
''';

/// Kotlin `object FakeImporter`: parses [fakePage] for any http(s) link, never touching the network.
class FakeImporter implements RecipeImporter {
  const FakeImporter();

  @override
  Future<ImportResult> import(String url) async {
    if (!url.startsWith('http')) return const ImportResultFailure(ImportError.invalidUrl);
    final ParsedRecipe? parsed = const JsoupRecipeParser().parse(fakePage, url);
    if (parsed == null) return const ImportResultFailure(ImportError.noRecipe);
    return ImportResultSuccess(parsed.copyWith(draft: parsed.draft.copyWith(sourceUrl: url)), url);
  }
}

/// Records what the screens asked the phone to do (Robolectric's `shadowOf(activity).nextStartedActivity`).
class FakePlatformActions extends PlatformActions {
  FakePlatformActions({this.clipboard, this.photo, this.file});

  final List<String> opened = <String>[];
  final List<(String, String)> shared = <(String, String)>[];
  final List<bool> screenOn = <bool>[];
  int clipboardReads = 0;
  int photoPicks = 0;

  /// What the clipboard holds.
  String? clipboard;

  /// The photo file the picker answers (null = cancelled).
  String? photo;

  /// Phase 5c: the file the document picker answers (null = cancelled), and the mime types each pick asked for
  /// (Robolectric's `nextStartedActivityForResult` + EXTRA_MIME_TYPES).
  String? file;
  final List<List<String>> filePicks = <List<String>>[];

  @override
  Future<void> openUrl(String url) async => opened.add(url);

  /// Phase 5d: false = nothing on the phone can open a link (Kotlin ActivityNotFoundException).
  bool canOpen = true;

  @override
  Future<bool> openLink(String url) async {
    if (!canOpen) return false;
    opened.add(url);
    return true;
  }

  @override
  Future<void> shareText({required String subject, required String text}) async => shared.add((subject, text));

  @override
  Future<void> keepScreenOn(bool on) async => screenOn.add(on);

  @override
  Future<String?> clipboardText() async {
    clipboardReads++;
    return clipboard;
  }

  /// Phase 5e: what was put on the clipboard (Robolectric's ClipboardManager.primaryClip).
  final List<String> copied = <String>[];

  @override
  Future<bool> copyText(String label, String text) async {
    copied.add(text);
    clipboard = text;
    return true;
  }

  @override
  Future<String?> pickFile(List<String> mimeTypes) async {
    filePicks.add(mimeTypes);
    return file;
  }

  @override
  Future<String?> pickPhoto() async {
    photoPicks++;
    return photo;
  }
}

/// Robolectric's ShadowAlarmManager + ShadowNotificationManager in one: the alarms set (id -> trigger time) and the
/// notifications showing.
class RecordingTimerAlarms implements TimerAlarms {
  RecordingTimerAlarms({this.notificationsAllowed = true, this.exact = true});

  /// Notifications allowed (Robolectric: POST_NOTIFICATIONS granted).
  bool notificationsAllowed;
  bool exact;
  final Map<String, int> scheduled = <String, int>{};
  final Map<String, String> notifications = <String, String>{};

  @override
  bool canNotify() => notificationsAllowed;

  @override
  bool canScheduleExact() => exact;

  @override
  void schedule(String id, String label, int endsAtMillis) => scheduled[id] = endsAtMillis;

  @override
  void cancel(String id) {
    scheduled.remove(id);
    notifications.remove(id);
  }

  @override
  void clearNotification(String id) => notifications.remove(id);

  @override
  void notify(String id, String label) => notifications[id] = '$label timer is done';

  @override
  Future<void> openExactAlarmSettings() async {}

  @override
  Future<void> openNotificationSettings() async {}
}

/// Kotlin `TimerRinger.rings`.
class CountingRinger implements TimerRinger {
  int rings = 0;

  @override
  void ring() => rings++;
}

/// A fresh process-wide timer set on recording alarms (Kotlin tests call TimerManager.cancelAll first).
TimerManager testTimers({RecordingTimerAlarms? alarms, int Function()? now}) =>
    TimerManager(alarms: alarms ?? RecordingTimerAlarms(), ringer: CountingRinger(), now: now);

/// A small real JPEG-ish file for the photo picker.
File writeTestPhoto(Directory dir, String name) {
  final File f = File('${dir.path}${Platform.pathSeparator}$name')
    ..writeAsBytesSync(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1, 0xFF, 0xD9]);
  return f;
}
