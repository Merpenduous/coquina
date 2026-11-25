// Phase 7 (iPhone): the iOS intake (features/common/ios_intake.dart). The Share Extension's App Group inbox becomes the
// SEND intents Android would have sent, URLs become VIEW intents, and both reach the same AppIntake / PendingShare /
// offerJoinLink as on Android. The native half is a mocked channel; the inbox is real files in a temp folder.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/features/common/intake.dart';
import 'package:coquina/features/common/ios_intake.dart';
import 'package:coquina/features/importfile/file_intake.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const String pkg = 'digital.bluegrass.coquina';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late Directory inbox;
  late Directory documentsInbox;
  late Directory library;
  late Directory cache;
  late PendingShare share;
  late List<String?> joins;
  late List<MethodCall> calls;
  Map<String, Object?>? launch;

  const MethodChannel channel = MethodChannel(ChannelIntakePlatform.name);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ios-intake-');
    inbox = Directory(p.join(tmp.path, 'group', 'ShareInbox'))
      ..createSync(recursive: true);
    documentsInbox = Directory(p.join(tmp.path, 'Documents', 'Inbox'))..createSync(recursive: true);
    library = Directory(p.join(tmp.path, 'Library'))..createSync(recursive: true);
    cache = Directory(p.join(library.path, 'Caches'))..createSync(recursive: true);
    share = PendingShare();
    joins = <String?>[];
    calls = <MethodCall>[];
    launch = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (MethodCall call) async {
      calls.add(call);
      switch (call.method) {
        case 'paths':
          return <String, Object?>{
            'shareInbox': inbox.path,
            'documentsInbox': documentsInbox.path,
            'ownDirs': <String>[library.path],
            'packageName': pkg,
          };
        case 'initial':
          final Map<String, Object?>? l = launch;
          launch = null;
          return l;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    share.dispose();
    tmp.deleteSync(recursive: true);
  });

  /// What ShareViewController.swift writes: `<millis>-<uuid>/share.json` (+ files).
  Directory entry(String name, Map<String, Object?> manifest, {Map<String, String> files = const <String, String>{}}) {
    final Directory d = Directory(p.join(inbox.path, name))..createSync();
    File(p.join(d.path, IosShareInbox.manifestName)).writeAsStringSync(jsonEncode(manifest));
    files.forEach((String n, String body) => File(p.join(d.path, n)).writeAsStringSync(body));
    return d;
  }

  IosIntake ios() => IosIntake(
        share: share,
        offerJoinLink: (String? link) {
          joins.add(link);
          return link?.startsWith('coquina://join/') ?? false;
        },
        cacheDir: cache,
      );

  const IosIntakePaths paths = IosIntakePaths(packageName: pkg, ownDirs: <String>['/own']);

  group('IosShareInbox.factsFor (the intent Android would have sent)', () {
    ShareInboxEntry e({String? text, String? url, List<String> files = const <String>[]}) =>
        ShareInboxEntry(dir: Directory('/inbox/x'), text: text, url: url, files: files);

    test('aLink_isASendOfTextPlain', () {
      final IntentFacts f = IosShareInbox.factsFor(e(url: 'https://example.com/pie', text: 'Pie'), paths)!;
      expect(f.action, IntentFacts.actionSend);
      expect(f.type, 'text/plain');
      expect(f.text, 'https://example.com/pie');
      expect(f.stream, isNull);
      expect(f.packageName, pkg);
      expect(f.ownDirs, <String>['/own']);
    });

    test('textAlone_isASendOfThatText', () {
      final IntentFacts f = IosShareInbox.factsFor(e(text: '2 eggs, flour'), paths)!;
      expect(f.type, 'text/plain');
      expect(f.text, '2 eggs, flour');
    });

    test('aFile_isASendWithAStream_theFirstOnly', () {
      final IntentFacts f = IosShareInbox.factsFor(e(files: <String>['/inbox/x/a.zip', '/inbox/x/b.zip']), paths)!;
      expect(f.type, 'application/octet-stream');
      expect(f.stream, Uri.file('/inbox/x/a.zip').toString());
      expect(f.text, isNull);
    });

    test('aLinkBesideAFile_staysALink_asOnAndroid', () {
      final IntentFacts f =
          IosShareInbox.factsFor(e(url: 'https://example.com/pie', files: <String>['/inbox/x/a.png']), paths)!;
      expect(IntakePolicy.fileUriOf(f, canonicalFile: (String s) => s), isNull);
      expect(IntakePolicy.sharedText(f), 'https://example.com/pie');
    });

    test('nothingUsable_isNull', () => expect(IosShareInbox.factsFor(e(), paths), isNull));
  });

  group('IosShareInbox.read', () {
    test('readsTheManifest_andKeepsOnlyFileNamesInsideTheEntry', () {
      final Directory d = entry('0001-a', <String, Object?>{
        'url': 'https://example.com/pie',
        'text': '   ',
        'files': <Object?>['recipes.paprikarecipes', '../escape.zip', 'sub/x.zip', '..', 7],
      });
      final ShareInboxEntry got = IosShareInbox.read(d)!;
      expect(got.url, 'https://example.com/pie');
      expect(got.text, isNull, reason: 'blank text is no text');
      expect(got.files, <String>[p.join(d.path, 'recipes.paprikarecipes')]);
    });

    test('aMissingOrBrokenManifest_isNull', () {
      final Directory d = Directory(p.join(inbox.path, '0002-b'))..createSync();
      expect(IosShareInbox.read(d), isNull);
      File(p.join(d.path, IosShareInbox.manifestName)).writeAsStringSync('{not json');
      expect(IosShareInbox.read(d), isNull);
      File(p.join(d.path, IosShareInbox.manifestName)).writeAsStringSync('[1,2]');
      expect(IosShareInbox.read(d), isNull);
    });

    test('entries_oldestFirst_neverAHalfWrittenOne', () {
      entry('0000000000300-c', <String, Object?>{});
      entry('0000000000100-a', <String, Object?>{});
      entry('.tmp-0000000000200-b', <String, Object?>{});
      File(p.join(inbox.path, 'stray.txt')).writeAsStringSync('x');
      expect(IosShareInbox.entriesIn(inbox).map((Directory d) => p.basename(d.path)),
          <String>['0000000000100-a', '0000000000300-c']);
      expect(IosShareInbox.entriesIn(Directory(p.join(tmp.path, 'none'))), isEmpty);
    });
  });

  group('IosIntake (drain at start, on the share link, AppIntake behind it)', () {
    test('atStart_aSharedLinkOpensTheImporter_andTheEntryGoes', () async {
      final Directory d = entry('0000000000100-a', <String, Object?>{'url': 'https://example.com/pie'});
      final IosIntake intake = ios();
      await intake.start();
      expect(share.url, 'https://example.com/pie');
      expect(d.existsSync(), isFalse);
      intake.stop();
    });

    test('aSharedFile_isCopiedForTheImportScreen_andTheInboxCopyGoes', () async {
      final Directory d = entry('0000000000100-a', <String, Object?>{
        'files': <String>['family.paprikarecipes'],
      }, files: <String, String>{'family.paprikarecipes': 'zip bytes'});
      final IosIntake intake = ios();
      await intake.start();
      final String? zip = share.zip;
      expect(zip, isNotNull);
      final File copied = File(Uri.parse(zip!).toFilePath());
      expect(copied.readAsStringSync(), 'zip bytes');
      expect(p.isWithin(FileIntake.dir(cache).path, copied.path), isTrue);
      expect(p.extension(copied.path), '.paprikarecipes');
      expect(d.existsSync(), isFalse);
      intake.stop();
    });

    test('severalShares_areReadOldestFirst_soTheNewestEndsUpOnScreen', () async {
      entry('0000000000200-b', <String, Object?>{'url': 'https://example.com/newer'});
      entry('0000000000100-a', <String, Object?>{'url': 'https://example.com/older'});
      final List<String?> seen = <String?>[];
      share.addListener(() => seen.add(share.url));
      final IosIntake intake = ios();
      await intake.start();
      expect(seen.whereType<String>(), <String>['https://example.com/older', 'https://example.com/newer']);
      expect(IosShareInbox.entriesIn(inbox), isEmpty);
      intake.stop();
    });

    test('theExtensionsLink_drainsAgain_andIsNotAJoinLink', () async {
      final IosIntake intake = ios();
      await intake.start();
      entry('0000000000300-c', <String, Object?>{'text': 'Grandma\'s pie: 2 eggs'});
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        ChannelIntakePlatform.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('intent', <String, Object?>{
          'action': IntentFacts.actionView,
          'data': 'coquina://share/0000000000300-c',
          'packageName': pkg,
        })),
        (ByteData? _) {},
      );
      await intake.inbox.drain();
      expect(share.text, "Grandma's pie: 2 eggs");
      expect(joins.whereType<String>(), <String>['coquina://share/0000000000300-c']);
      expect(IosShareInbox.isShareLink('coquina://share/x'), isTrue);
      expect(IosShareInbox.isShareLink('coquina://join/ABCD'), isFalse);
      intake.stop();
    });

    test('anInviteLinkAtLaunch_isOfferedToGroups', () async {
      launch = <String, Object?>{'action': IntentFacts.actionView, 'data': 'coquina://join/ABC-DEF', 'packageName': pkg};
      final IosIntake intake = ios();
      await intake.start();
      expect(joins, <String?>['coquina://join/ABC-DEF']);
      expect(share.url, isNull);
      expect(share.zip, isNull);
      intake.stop();
    });

    test('aDocumentOpenedWithCoquina_isImported_andItsInboxCopyGoes', () async {
      final File doc = File(p.join(documentsInbox.path, 'export.mxp'))..writeAsStringSync('mastercook');
      launch = <String, Object?>{
        'action': IntentFacts.actionView,
        'data': Uri.file(doc.path).toString(),
        'packageName': pkg,
        'ownDirs': <String>[library.path],
      };
      final IosIntake intake = ios();
      await intake.start();
      final File copied = File(Uri.parse(share.zip!).toFilePath());
      expect(copied.readAsStringSync(), 'mastercook');
      expect(doc.existsSync(), isFalse, reason: 'Documents/Inbox is not left to fill up');
      intake.stop();
    });

    test('aFileInTheAppsOwnLibrary_isNeverImported', () async {
      final File own = File(p.join(library.path, 'databases', 'recipe.db'))
        ..createSync(recursive: true)
        ..writeAsStringSync('db');
      launch = <String, Object?>{
        'action': IntentFacts.actionView,
        'data': Uri.file(own.path).toString(),
        'packageName': pkg,
        'ownDirs': <String>[library.resolveSymbolicLinksSync()],
      };
      final IosIntake intake = ios();
      await intake.start();
      expect(share.zip, isNull);
      expect(own.existsSync(), isTrue);
      intake.stop();
    });
  });

  group('IosIntakePlatform', () {
    test('copyLocal_keepsAFileThatIsNotACopyMadeForUs', () {
      final File elsewhere = File(p.join(tmp.path, 'Downloads', 'a.zip'))
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');
      final IntakeCopy c = IosIntakePlatform.copyLocal(Uri.file(elsewhere.path).toString(), FileIntake.dir(cache),
          IosIntakePaths(shareInbox: inbox.path, documentsInbox: documentsInbox.path));
      expect(c, isA<IntakeCopied>());
      expect(elsewhere.existsSync(), isTrue);
    });

    test('copyLocal_aMissingFileFails', () {
      final IntakeCopy c = IosIntakePlatform.copyLocal(
          Uri.file(p.join(inbox.path, 'gone.zip')).toString(), FileIntake.dir(cache), const IosIntakePaths());
      expect(c, isA<IntakeCopyFailed>());
      expect((c as IntakeCopyFailed).tooBig, isFalse);
    });

    test('paths_readOnce_andNoNativeHalfMeansNoInbox', () async {
      final IosIntakePlatform platform = IosIntakePlatform();
      expect((await platform.paths()).shareInbox, inbox.path);
      await platform.paths();
      expect(calls.where((MethodCall c) => c.method == 'paths'), hasLength(1));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      final IosIntakePaths none = await IosIntakePlatform().paths();
      expect(none.shareInbox, isNull);
      expect(none.ownDirs, isEmpty);
    });

    test('pathsFromMap_ignoresWrongTypes', () {
      final IosIntakePaths x = IosIntakePaths.fromMap(<Object?, Object?>{
        'shareInbox': 3,
        'documentsInbox': '/d/Inbox',
        'ownDirs': <Object?>['/lib', 4],
      });
      expect(x.shareInbox, isNull);
      expect(x.documentsInbox, '/d/Inbox');
      expect(x.ownDirs, <String>['/lib']);
      expect(x.isConsumable('/d/Inbox/a.zip'), isTrue);
      expect(x.isConsumable('/d/other.zip'), isFalse);
    });
  });
}
