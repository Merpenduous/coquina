// Phase 6: Share / Open with intake on Android. Port of the Kotlin app's MainActivity intake (onCreate / onNewIntent:
// receiveFile, sharedLink, groups.offerJoinLink) and FileIntake.fileUriOf + isAllowed.
//
// The native half (android/app/src/main/kotlin/.../IntakeChannel.kt) only reads the intent's facts and copies a
// shared file into the cache (a content:// grant belongs to the activity); every DECISION is here, so it is unit-tested
// (test/features/common/intake_test.dart, the twin of ImportFileScreenTest.fileIntentsAreRecognised_...):
//  - a file shared (ACTION_SEND EXTRA_STREAM) or opened (ACTION_VIEW data) -> copied, then PendingShare.zip;
//    never a web address, never one of the app's own files, and a shared web page (text/* with a link) stays a link;
//  - otherwise text shared in (ACTION_SEND text/*) -> PendingShare.receiveText (link -> importer, text -> Write my own);
//  - the data of any intent -> GroupsRepository.offerJoinLink (coquina://join/<code>).
// The manifest's filters decide which intents reach the app at all (copied from the Kotlin manifest; checked by
// test/architecture/android_intake_manifest_test.dart).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../app.dart';
import '../../importer/recipe_importer.dart';
import '../importfile/file_intake.dart';

/// What the native side read from one intent (IntakeChannel.facts).
@immutable
final class IntentFacts {
  const IntentFacts({
    this.action,
    this.type,
    this.text,
    this.stream,
    this.data,
    this.packageName = '',
    this.ownDirs = const <String>[],
  });

  factory IntentFacts.fromMap(Map<Object?, Object?> m) {
    String? s(String k) => m[k] is String ? m[k]! as String : null;
    final Object? own = m['ownDirs'];
    return IntentFacts(
      action: s('action'),
      type: s('type'),
      text: s('text'),
      stream: s('stream'),
      data: s('data'),
      packageName: s('packageName') ?? '',
      ownDirs: own is List<Object?> ? <String>[for (final Object? d in own) if (d is String) d] : const <String>[],
    );
  }

  static const String actionSend = 'android.intent.action.SEND';
  static const String actionView = 'android.intent.action.VIEW';

  final String? action;
  final String? type;

  /// EXTRA_TEXT.
  final String? text;

  /// EXTRA_STREAM, as a uri string.
  final String? stream;

  /// getData(), as a uri string.
  final String? data;

  final String packageName;

  /// The app's own storage roots, canonical (dataDir, the device-protected dataDir, filesDir's parent).
  final List<String> ownDirs;
}

/// Kotlin FileIntake.fileUriOf / isAllowed and MainActivity.sharedLink, without Android.
abstract final class IntakePolicy {
  /// The file a Share (EXTRA_STREAM) or Open with (data) intent carries, or null when it carries none we should take.
  /// [canonicalFile] answers a local path's canonical form when it is an existing ordinary file, else null (tests pass
  /// their own; the default reads the file system).
  static String? fileUriOf(IntentFacts? intent, {String? Function(String path)? canonicalFile}) {
    if (intent == null) return null;
    final String? uri = switch (intent.action) {
      // A shared web page is a link, even when the browser adds a picture of it.
      IntentFacts.actionSend => _hasLink(intent) ? null : intent.stream,
      IntentFacts.actionView => intent.data,
      _ => null,
    };
    if (uri == null) return null;
    return isAllowed(uri, intent, canonicalFile: canonicalFile) ? uri : null;
  }

  static bool _hasLink(IntentFacts intent) =>
      (intent.type?.startsWith('text/') ?? false) && SharedText.firstUrl(intent.text) != null;

  /// Never a file in this app's own storage: another app could name it and have us open our own database or settings.
  static bool isAllowed(String uriText, IntentFacts intent, {String? Function(String path)? canonicalFile}) {
    final Uri uri;
    try {
      uri = Uri.parse(uriText);
    } on FormatException {
      return false;
    }
    switch (uri.scheme) {
      case 'content':
        final String authority = uri.authority;
        final String host = authority.contains('@') ? authority.substring(authority.lastIndexOf('@') + 1) : authority;
        return intent.packageName.isEmpty || !host.startsWith(intent.packageName);
      case 'file':
        final String? path = (canonicalFile ?? _canonicalFile)(_filePath(uri));
        if (path == null) return false;
        // An own file reached through /proc/self would look foreign: only ordinary storage counts.
        if (_within('/proc', path)) return false;
        return !intent.ownDirs.any((String own) => _within(own, path));
      default:
        return false;
    }
  }

  static String _filePath(Uri uri) {
    try {
      return uri.toFilePath(windows: !kIsWeb && Platform.isWindows);
    } on Object {
      return uri.path;
    }
  }

  static String? _canonicalFile(String path) {
    try {
      final File f = File(path);
      if (!f.existsSync()) return null;
      final String real = f.resolveSymbolicLinksSync();
      return FileSystemEntity.isFileSync(real) ? real : null;
    } on Object {
      return null;
    }
  }

  /// java.io.File.startsWith: [path] is [dir] or inside it (whole path elements).
  static bool _within(String dir, String path) {
    final String d = p.canonicalize(dir);
    final String f = p.canonicalize(path);
    return p.equals(d, f) || p.isWithin(d, f);
  }

  /// Kotlin MainActivity `Intent.sharedLink()`: text shared in (ACTION_SEND text/*), handed to PendingShare.receiveText
  /// (which picks the link out, or keeps text without one for Write my own).
  static String? sharedText(IntentFacts? intent) {
    if (intent == null || intent.action != IntentFacts.actionSend) return null;
    if (!(intent.type?.startsWith('text/') ?? false)) return null;
    return intent.text;
  }
}

/// How the native copy went.
sealed class IntakeCopy {
  const IntakeCopy();
}

final class IntakeCopied extends IntakeCopy {
  const IntakeCopied(this.path);

  final String path;
}

final class IntakeCopyFailed extends IntakeCopy {
  const IntakeCopyFailed({this.tooBig = false});

  final bool tooBig;
}

/// The native half (IntakeChannel.kt), behind a seam for tests.
abstract class IntakePlatform {
  /// The launch intent's facts, once (null after, or when the task was reopened from Recents).
  Future<IntentFacts?> initial();

  /// Every later intent (onNewIntent).
  set onIntent(void Function(IntentFacts facts)? receiver);

  /// Copies [uri] into [dir] (ImportCopy's cap).
  Future<IntakeCopy> copy(String uri, Directory dir);
}

class ChannelIntakePlatform implements IntakePlatform {
  ChannelIntakePlatform([MethodChannel? channel]) : _channel = channel ?? const MethodChannel(name);

  static const String name = 'digital.bluegrass.coquina/intake';

  /// ImportCopy.copy's default `maxBytes` (Kotlin ImportCopy: 250 MB).
  static const int maxBytes = 250 << 20;

  final MethodChannel _channel;

  @override
  Future<IntentFacts?> initial() async {
    try {
      final Map<Object?, Object?>? m = await _channel.invokeMethod<Map<Object?, Object?>>('initial');
      return m == null ? null : IntentFacts.fromMap(m);
    } on Object {
      return null; // no native half (tests; iOS uses IosIntakePlatform)
    }
  }

  @override
  set onIntent(void Function(IntentFacts facts)? receiver) {
    _channel.setMethodCallHandler(receiver == null
        ? null
        : (MethodCall call) async {
            final Object? args = call.arguments;
            if (call.method == 'intent' && args is Map<Object?, Object?>) receiver(IntentFacts.fromMap(args));
            return null;
          });
  }

  @override
  Future<IntakeCopy> copy(String uri, Directory dir) async {
    try {
      final Map<Object?, Object?>? m = await _channel
          .invokeMethod<Map<Object?, Object?>>('copy', <String, Object?>{'uri': uri, 'dir': dir.path, 'maxBytes': maxBytes});
      final Object? path = m?['path'];
      if (path is String) return IntakeCopied(path);
      return IntakeCopyFailed(tooBig: m?['error'] == 'tooBig');
    } on Object {
      return const IntakeCopyFailed();
    }
  }
}

/// Kotlin MainActivity's intake: wires the platform's intents to [share] and [offerJoinLink].
class AppIntake {
  AppIntake({
    required this.platform,
    required this.share,
    required this.offerJoinLink,
    required this.cacheDir,
    this.canonicalFile,
  });

  final IntakePlatform platform;
  final PendingShare share;
  final bool Function(String? link) offerJoinLink;
  final Directory cacheDir;
  final String? Function(String path)? canonicalFile;

  /// Reads the launch intent, then listens for new ones.
  Future<void> start() async {
    platform.onIntent = (IntentFacts f) => unawaited(handle(f));
    final IntentFacts? first = await platform.initial();
    if (first != null) await handle(first);
  }

  void stop() => platform.onIntent = null;

  /// Kotlin: `if (!receiveFile(intent)) sharedUrl = intent.sharedLink()`, then `groups.offerJoinLink(dataString)`.
  Future<void> handle(IntentFacts intent) async {
    offerJoinLink(intent.data);
    final String? file = IntakePolicy.fileUriOf(intent, canonicalFile: canonicalFile);
    if (file == null) {
      final String? text = IntakePolicy.sharedText(intent);
      if (text != null) share.receiveText(text);
      return;
    }
    final IntakeCopy copied = await platform.copy(file, FileIntake.dir(cacheDir));
    if (copied is IntakeCopied) {
      // Kept from FileIntake.sweep until the Import screen adopts it (Kotlin's `inUse` during the copy).
      final ImportFileCopy c = ImportFileCopy(File(copied.path), p.basename(copied.path));
      FileIntake.inUse.addAll(<String>{p.basename(c.file.path), p.basename(c.workDir.path)});
      share.zip = Uri.file(copied.path).toString();
    } else {
      // Unreadable or too large: give the screen the original uri; it explains what went wrong (Kotlin).
      share.zip = file;
    }
  }
}
