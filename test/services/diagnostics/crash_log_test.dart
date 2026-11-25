// Port of core/src/test/.../diagnostics/CrashLogTest.kt (9 tests). Kotlin built real Throwables (with their real stack
// frames) under Robolectric; the crash log reads class, message, cause and frames, so the inputs here are the same
// values as ThrowableInfo (Java class names and frames as Kotlin had them). Where a Kotlin test relied on its own stack
// frames, the Dart test uses a real Dart error and StackTrace.current. Android's exit records come from a fake reader
// standing in for ShadowActivityManager.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/services/diagnostics/crash_log.dart';
import 'package:coquina/services/diagnostics/throwable_info.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const String _androidFrame = 'androidx.room.Some.work(Some.kt:1)';
const String _testFrame =
    'digital.bluegrass.coquina.core.diagnostics.CrashLogTest.messagesFromOurCodeAndLibrariesAreLeftOut(CrashLogTest.kt:60)';

/// Kotlin `fromAndroid`: the error claims to be thrown from androidx code.
ThrowableInfo fromAndroid(String className, [String? message, ThrowableInfo? cause]) =>
    ThrowableInfo(className, message, cause, const <String>[_androidFrame]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late File file;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('coquina_crash');
    file = File('${tmp.path}/last.json');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('recordsThenHandsOver', () {
    final CrashLogStore store = CrashLogStore(file);
    Object? passed;
    final CrashHandler handler =
        CrashHandler(store, '0.2.11 (13)', previous: (Object e, StackTrace? _) => passed = e, now: () => 1763930000000);
    final ThrowableInfo error =
        fromAndroid('java.lang.IllegalStateException', 'Broken', fromAndroid('java.lang.RuntimeException', 'inner'));
    handler.uncaughtException(error);
    expect(identical(passed, error), isTrue);
    final CrashRecord r = store.load()!;
    expect(r.version, '0.2.11 (13)');
    expect(r.error.className, 'java.lang.IllegalStateException');
    expect(r.error.message, 'Broken');
    expect(r.causes.single.message, 'inner');
    expect(r.error.stack.first.contains('androidx.room.Some'), isTrue);
    final String text = CrashLog.section(r, null);
    expect(text.startsWith('Last crash\n2025-11-23T'), isTrue, reason: text);
    expect(text.contains('in 0.2.11 (13)'), isTrue, reason: text);
  });

  test('aFailingRecordStillHandsOver', () {
    bool passed = false;
    final File notAFolder = File('${tmp.path}/not-a-folder')..writeAsStringSync('');
    final File blocked = File('${notAFolder.path}/x.json');
    CrashHandler(CrashLogStore(blocked), 'v', previous: (Object _, StackTrace? _) => passed = true)
        .uncaughtException(const ThrowableInfo('java.lang.Exception', 'x'));
    expect(passed, isTrue);
    expect(CrashLogStore(blocked).load(), isNull);
  });

  test('noRecipeTextEmailsOrTokens', () {
    final String token = 'eyJ${'abcDEF123456' * 6}';
    String msg(String className, String message) => CrashLog.recordOf(fromAndroid(className, message), 'v', 1).error.message;
    expect(msg('kotlinx.serialization.SerializationException', 'Unexpected token\nJSON input: {"title":"Grandma\'s Rolls"}'), '');
    expect(msg('java.lang.NumberFormatException', 'For input string: "Grandma"'), '');
    expect(msg('java.lang.IllegalArgumentException', 'Key "Grandma\'s Rolls" was already used').contains('Grandma'), isFalse);
    final String sauce = msg('java.lang.IllegalArgumentException', "bad 'secret sauce' at https://example.com/a?b=c");
    expect(sauce.contains('sauce') || sauce.contains('example.com'), isFalse);
    final String m = msg('java.lang.IllegalStateException', 'for bob@example.com token $token');
    expect(m.contains('bob@') || m.contains(token), isFalse, reason: m);
    expect(msg('java.lang.IllegalStateException', 'first\nsecond line with words') == 'first', isTrue);
    // A stack trace's own text would repeat the raw message: only frames are kept.
    final CrashRecord r = CrashLog.recordOf(
      const ThrowableInfo('java.lang.IllegalStateException', 'x',
          ThrowableInfo('kotlinx.serialization.SerializationException', 'JSON input: Grandma', null, <String>[_testFrame]),
          <String>[_testFrame]),
      'v',
      1,
    );
    expect(CrashLog.section(r, null).contains('Grandma'), isFalse);
  });

  /// Unquoted text can't be told from a code word, so only the runtime's and Android's messages are kept.
  test('messagesFromOurCodeAndLibrariesAreLeftOut', () {
    final CrashRecord ours = CrashLog.recordOf(StateError('Cannot scale Grandma Rolls'), 'v', 1, StackTrace.current);
    final CrashRecord missing = CrashLog.recordOf(
      const ThrowableInfo('java.util.NoSuchElementException', 'Key saffron is missing in the map.', null,
          <String>['kotlin.collections.MapsKt__MapWithDefaultKt.getOrImplicitDefaultNullable(MapWithDefault.kt:24)']),
      'v',
      1,
    );
    expect(ours.error.message, '');
    expect(missing.error.message, '');
    // Wrappers repeat the message of what they wrap.
    final CrashRecord wrapped = CrashLog.recordOf(
      fromAndroid('java.lang.RuntimeException', 'Unable to start: java.lang.X: Grandma Rolls',
          const ThrowableInfo('java.lang.IllegalStateException', 'Grandma Rolls', null, <String>[_testFrame])),
      'v',
      1,
    );
    expect(CrashLog.section(wrapped, null).contains('Grandma'), isFalse);
    final CrashRecord npe = CrashLog.recordOf(
        const ThrowableInfo('java.lang.NullPointerException', 'Attempt to invoke X on a null object', null, <String>[_testFrame]),
        'v',
        1);
    expect(npe.error.message, 'Attempt to invoke X on a null object');
    // Class and position always stay: that is what finds the bug.
    expect(ours.error.stack.first.contains('crash_log_test'), isTrue, reason: ours.error.stack.first);
  });

  test('sizeIsCapped', () {
    ThrowableInfo e = ThrowableInfo('java.lang.IllegalStateException', 'y ' * 50000, null, <String>[
      for (int i = 0; i <= 500; i++) 'digital.bluegrass.coquina.core.diagnostics.CrashLogTest.deep(CrashLogTest.kt:${100 + i})',
    ]);
    for (int i = 0; i < 20; i++) {
      e = ThrowableInfo('java.lang.OutOfMemoryError', 'z ' * 20000, e, const <String>[_testFrame]);
    }
    for (int i = 0; i < 20; i++) {
      e = ThrowableInfo('java.lang.RuntimeException', 'z ' * 20000, e, const <String>[_testFrame]);
    }
    CrashLogStore(file).save(CrashLog.recordOf(e, 'v', 1));
    expect(file.lengthSync(), lessThanOrEqualTo(CrashLog.maxFile), reason: '${file.lengthSync()}');
    expect(CrashLogStore(file).load(), isNotNull);
    file.writeAsStringSync('x' * 100000);
    expect(CrashLogStore(file).load(), isNull);
  });

  test('mainThreadOfAnAnrTrace', () {
    const String trace = '----- pid 1 -----\n'
        '"Signal Catcher" daemon prio=10\n'
        '  at not.this.One(X.kt:1)\n'
        '\n'
        '"main" prio=5 tid=1 Runnable\n'
        '  | group="main" sCount=0\n'
        '  native: #00 pc 0001 libicuuc.so\n'
        '  at digital.bluegrass.coquina.domain.grocery.GroceryMerger.keyOf(Grocery.kt:150)\n'
        '  at digital.bluegrass.coquina.domain.pantry.PantryLogic.matches(Pantry.kt:64)\n'
        '\n'
        '"other" prio=5\n'
        '  at nor.this.One(Y.kt:1)';
    final List<String> frames = CrashLog.mainThreadOf(trace);
    expect(frames.length, 3);
    expect(frames[1].contains('GroceryMerger.keyOf'), isTrue);
  });

  test('androidsRecordIsShown_andAPlainCloseIsNot', () async {
    expect(await CrashLog.lastBadExit(read: () async => (35, const <RawExitInfo>[])), isNull);
    RawExitInfo exit(int reason, int at) =>
        RawExitInfo(reason: reason, timestamp: at, description: 'Input dispatching timed out for bob@example.com');
    final List<RawExitInfo> exits = <RawExitInfo>[
      exit(CrashLog.reasonUserRequested, 1763930100000),
      exit(CrashLog.reasonAnr, 1763930000000),
    ];
    final CrashExit found = (await CrashLog.lastBadExit(read: () async => (35, exits)))!;
    expect(found.reason, 'not responding (ANR)');
    final String text = CrashLog.section(null, found);
    expect(text.contains('No crash recorded on this phone.'), isTrue, reason: text);
    expect(text.contains('not responding (ANR) at 2025-11-23T'), isTrue, reason: text);
    expect(text.contains('bob@'), isFalse, reason: text);
  });

  test('beforeAndroid11_thereIsNoSystemRecord', () async {
    final List<RawExitInfo> exits = <RawExitInfo>[const RawExitInfo(reason: CrashLog.reasonAnr, timestamp: 1)];
    expect(await CrashLog.lastBadExit(read: () async => (29, exits)), isNull);
  });

  test('keptOutOfBackups_andInstalledOnce', () {
    final AppPaths paths = AppPaths(filesDir: Directory('${tmp.path}/files'), cacheDir: Directory('${tmp.path}/cache'));
    CrashLogStore(paths.crashLogFile).save(CrashLog.recordOf(const ThrowableInfo('java.lang.Exception', 'x'), 'v', 1));
    expect(File('${paths.noBackupDir.path}/${CrashLog.fileName}').existsSync(), isTrue);
    CrashLogStore(paths.crashLogFile).clear();
    expect(CrashLogStore(paths.crashLogFile).load(), isNull);
    final FlutterExceptionHandler? before = FlutterError.onError;
    final ui.ErrorCallback? beforePlatform = ui.PlatformDispatcher.instance.onError;
    try {
      CrashLog.install(paths.crashLogFile, 'v');
      final FlutterExceptionHandler? mine = FlutterError.onError;
      expect(CrashLog.installed, isTrue);
      expect(identical(mine, before), isFalse);
      CrashLog.install(paths.crashLogFile, 'v');
      expect(identical(mine, FlutterError.onError), isTrue);
    } finally {
      FlutterError.onError = before;
      ui.PlatformDispatcher.instance.onError = beforePlatform;
    }
  });
}
