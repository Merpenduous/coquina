// Phase 7 (iPhone): Share / Open in / invite-link intake on iOS, feeding the same AppIntake (and so the same
// PendingShare and groups.offerJoinLink) as Android. iOS has no intents, so the facts are built here:
//
//  - coquina://join/<code> and any other URL the app is opened with (Info.plist CFBundleURLTypes): the native half
//    (ios/Runner/CoquinaNative.swift, CoquinaIntake) reports it as a VIEW intent with that data, so offerJoinLink sees
//    exactly what Android's IntakeChannel gives it. Documents opened with Coquina ("Open in", Files, Mail; Info.plist
//    CFBundleDocumentTypes) arrive the same way as a file: URL that iOS has already copied into Documents/Inbox
//    (LSSupportsOpeningDocumentsInPlace = NO, so there is never a security-scoped URL to hold).
//  - The Share Extension (ios/ShareExtension/ShareViewController.swift) cannot hand anything to the app directly. It
//    writes one folder per share into the App Group container (group.digital.bluegrass.coquina/ShareInbox/<entry>/,
//    written as `.tmp-*` and renamed, so a half-written share is never read) holding `share.json` and the shared
//    files, then tries to open coquina://share/<entry>. [IosShareInbox.drain] reads the inbox when that link arrives,
//    at start and on every resume (iOS may not let the extension open the app; the next open picks the share up),
//    turns each entry into the SEND intent Android would have sent ([IosShareInbox.factsFor]) and deletes it.
//
// Copies: [IosIntakePlatform.copy] copies a file into the import copy folder in Dart (FileIntake.copy, the same code
// the Import screen uses for a picked file, same 250 MB cap), then deletes the original when it is a consumable copy
// (Documents/Inbox or the share inbox), so neither fills up.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../app.dart';
import '../importfile/file_intake.dart';
import 'intake.dart';

/// Where the native half says things are (CoquinaIntake `paths`). All canonical (realpath).
@immutable
final class IosIntakePaths {
  const IosIntakePaths({this.shareInbox, this.documentsInbox, this.ownDirs = const <String>[], this.packageName = ''});

  factory IosIntakePaths.fromMap(Map<Object?, Object?>? m) {
    String? s(String k) => m?[k] is String ? m![k]! as String : null;
    final Object? own = m?['ownDirs'];
    return IosIntakePaths(
      shareInbox: s('shareInbox'),
      documentsInbox: s('documentsInbox'),
      ownDirs: own is List<Object?> ? <String>[for (final Object? d in own) if (d is String) d] : const <String>[],
      packageName: s('packageName') ?? '',
    );
  }

  /// `<App Group container>/ShareInbox`, or null when the App Group is not in this build's entitlements.
  final String? shareInbox;

  /// `<Documents>/Inbox`, where iOS copies a document opened with the app.
  final String? documentsInbox;

  /// The app's own data (`<container>/Library`: databases, settings, photos). Never imported from.
  final List<String> ownDirs;

  final String packageName;

  /// Copies made for us that are deleted once imported.
  bool isConsumable(String path) {
    for (final String? dir in <String?>[shareInbox, documentsInbox]) {
      if (dir != null && _within(dir, path)) return true;
    }
    return false;
  }

  static bool _within(String dir, String path) {
    final String d = p.canonicalize(dir);
    final String f = p.canonicalize(path);
    return p.equals(d, f) || p.isWithin(d, f);
  }
}

/// The native half on iOS (CoquinaIntake in ios/Runner/CoquinaNative.swift), on the same channel name as Android's.
class IosIntakePlatform implements IntakePlatform {
  IosIntakePlatform([MethodChannel? channel]) : _channel = channel ?? const MethodChannel(ChannelIntakePlatform.name);

  final MethodChannel _channel;
  IosIntakePaths? _paths;

  /// Asked once (the container paths never change while the app runs).
  Future<IosIntakePaths> paths() async {
    final IosIntakePaths? known = _paths;
    if (known != null) return known;
    try {
      return _paths = IosIntakePaths.fromMap(await _channel.invokeMethod<Map<Object?, Object?>>('paths'));
    } on Object {
      return const IosIntakePaths(); // no native half (tests)
    }
  }

  @override
  Future<IntentFacts?> initial() async {
    try {
      final Map<Object?, Object?>? m = await _channel.invokeMethod<Map<Object?, Object?>>('initial');
      return m == null ? null : IntentFacts.fromMap(m);
    } on Object {
      return null;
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
  Future<IntakeCopy> copy(String uri, Directory dir) async => copyLocal(uri, dir, await paths());

  /// FileIntake.copy into [dir]'s cache root, then the original goes when it was a copy made for us.
  @visibleForTesting
  static IntakeCopy copyLocal(String uri, Directory dir, IosIntakePaths paths) {
    final Copied copied = FileIntake.copy(dir.parent, uri);
    final File? source = FileIntake.fileOf(uri);
    if (copied is CopiedOk && source != null && paths.isConsumable(source.path)) {
      try {
        source.deleteSync();
      } on Object {
        // left for the next drain / the system to clear
      }
    }
    return switch (copied) {
      CopiedOk(:final ImportFileCopy copy) => IntakeCopied(copy.file.path),
      CopiedTooBig() => const IntakeCopyFailed(tooBig: true),
      _ => const IntakeCopyFailed(),
    };
  }
}

/// One share the extension left in the App Group inbox.
@immutable
final class ShareInboxEntry {
  const ShareInboxEntry({required this.dir, this.text, this.url, this.files = const <String>[]});

  final Directory dir;
  final String? text;
  final String? url;

  /// Absolute paths, inside [dir].
  final List<String> files;
}

/// The Share Extension's inbox (see the header).
class IosShareInbox {
  IosShareInbox({required this.intake, required this.paths});

  /// The share's file name and folder names, shared with ShareViewController.swift.
  static const String manifestName = 'share.json';
  static const String linkHost = 'share';

  final AppIntake intake;
  final Future<IosIntakePaths> Function() paths;
  Future<void> _running = Future<void>.value();

  /// Reads every waiting share, oldest first (so the newest ends up on screen), one drain at a time.
  Future<void> drain() => _running = _running.then((_) => _drainOnce()).catchError((Object _) {});

  Future<void> _drainOnce() async {
    final IosIntakePaths where = await paths();
    final String? inbox = where.shareInbox;
    if (inbox == null) return;
    for (final Directory entryDir in entriesIn(Directory(inbox))) {
      final ShareInboxEntry? entry = read(entryDir);
      final IntentFacts? facts = entry == null ? null : factsFor(entry, where);
      try {
        if (facts != null) await intake.handle(facts);
      } finally {
        try {
          entryDir.deleteSync(recursive: true);
        } on Object {
          // tried again on the next drain
        }
      }
    }
  }

  /// Finished entries (never `.tmp-*`, which the extension is still writing), oldest first by name (the extension
  /// names them `<millis>-<uuid>`).
  static List<Directory> entriesIn(Directory inbox) {
    try {
      if (!inbox.existsSync()) return const <Directory>[];
      final List<Directory> dirs = <Directory>[
        for (final FileSystemEntity e in inbox.listSync())
          if (e is Directory && !p.basename(e.path).startsWith('.')) e,
      ]..sort((Directory a, Directory b) => p.basename(a.path).compareTo(p.basename(b.path)));
      return dirs;
    } on Object {
      return const <Directory>[];
    }
  }

  /// `share.json` = {"text": String?, "url": String?, "files": [file names in the entry folder]}. Null when missing
  /// or not readable (the entry is deleted all the same). A file name that leaves the folder is ignored.
  static ShareInboxEntry? read(Directory dir) {
    final Object? decoded;
    try {
      decoded = jsonDecode(File(p.join(dir.path, manifestName)).readAsStringSync());
    } on Object {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final Map<String, Object?> json = decoded;
    String? s(String k) => json[k] is String && (json[k]! as String).trim().isNotEmpty ? json[k]! as String : null;
    final Object? names = json['files'];
    final List<String> files = <String>[
      if (names is List<Object?>)
        for (final Object? n in names)
          if (n is String && n.isNotEmpty && p.basename(n) == n && n != '.' && n != '..') p.join(dir.path, n),
    ];
    return ShareInboxEntry(dir: dir, text: s('text'), url: s('url'), files: files);
  }

  /// The SEND intent Android would have sent for the same share: the link or text as EXTRA_TEXT (type text/plain) and
  /// the first file as EXTRA_STREAM (Android's SEND carries one). AppIntake then decides exactly as on Android: a
  /// shared web page is a link even with a file beside it, a file wins over text with no link in it. Null when the
  /// share carried nothing usable.
  static IntentFacts? factsFor(ShareInboxEntry entry, IosIntakePaths paths) {
    final String? shared = entry.url ?? entry.text;
    final String? file = entry.files.isEmpty ? null : Uri.file(entry.files.first).toString();
    if (shared == null && file == null) return null;
    return IntentFacts(
      action: IntentFacts.actionSend,
      type: shared != null ? 'text/plain' : 'application/octet-stream',
      text: shared,
      stream: file,
      packageName: paths.packageName,
      ownDirs: paths.ownDirs,
    );
  }

  /// `coquina://share/<entry>`: the extension asking the app to look now.
  static bool isShareLink(String? data) {
    final Uri? u = data == null ? null : Uri.tryParse(data);
    return u != null && u.scheme == 'coquina' && u.host == linkHost;
  }
}

/// main.dart on iOS: AppIntake over [IosIntakePlatform], plus the share inbox at start, on resume and when the
/// extension's coquina://share link arrives.
class IosIntake {
  IosIntake({
    required PendingShare share,
    required bool Function(String? link) offerJoinLink,
    required Directory cacheDir,
    IosIntakePlatform? platform,
  }) : platform = platform ?? IosIntakePlatform() {
    intake = AppIntake(
      platform: _LinkWatchingPlatform(this.platform, onShareLink: () => unawaited(inbox.drain())),
      share: share,
      offerJoinLink: offerJoinLink,
      cacheDir: cacheDir,
    );
    inbox = IosShareInbox(intake: intake, paths: this.platform.paths);
  }

  final IosIntakePlatform platform;
  late final AppIntake intake;
  late final IosShareInbox inbox;
  AppLifecycleListener? _lifecycle;

  Future<void> start() async {
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(inbox.drain()));
    await intake.start();
    await inbox.drain();
  }

  void stop() {
    _lifecycle?.dispose();
    _lifecycle = null;
    intake.stop();
  }
}

/// Passes intents through and notices the extension's coquina://share link (which offerJoinLink ignores).
class _LinkWatchingPlatform implements IntakePlatform {
  _LinkWatchingPlatform(this._inner, {required this.onShareLink});

  final IntakePlatform _inner;
  final VoidCallback onShareLink;

  @override
  Future<IntentFacts?> initial() async {
    final IntentFacts? f = await _inner.initial();
    if (f != null && IosShareInbox.isShareLink(f.data)) onShareLink();
    return f;
  }

  @override
  set onIntent(void Function(IntentFacts facts)? receiver) {
    _inner.onIntent = receiver == null
        ? null
        : (IntentFacts f) {
            if (IosShareInbox.isShareLink(f.data)) onShareLink();
            receiver(f);
          };
  }

  @override
  Future<IntakeCopy> copy(String uri, Directory dir) => _inner.copy(uri, dir);
}
