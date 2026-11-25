// Phase 6: Share / Open with / invite-link intake (features/common/intake.dart). The twin of Kotlin's
// ImportFileScreenTest.fileIntentsAreRecognised_... runs in import_file_screen_test.dart; here: what AppIntake does with
// each intent (Kotlin MainActivity.onCreate / onNewIntent), the copy hand-off and the channel adapter.
import 'dart:io';

import 'package:coquina/app.dart';
import 'package:coquina/features/common/intake.dart';
import 'package:coquina/features/importfile/file_intake.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const String send = IntentFacts.actionSend;
const String view = IntentFacts.actionView;
const String pkg = 'digital.bluegrass.coquina.dev';

class FakeIntakePlatform implements IntakePlatform {
  FakeIntakePlatform({this.first, this.copyResult});

  IntentFacts? first;
  IntakeCopy? copyResult;
  void Function(IntentFacts facts)? receiver;
  final List<String> copied = <String>[];
  Directory? copiedInto;

  @override
  Future<IntentFacts?> initial() async {
    final IntentFacts? f = first;
    first = null;
    return f;
  }

  @override
  set onIntent(void Function(IntentFacts facts)? r) => receiver = r;

  @override
  Future<IntakeCopy> copy(String uri, Directory dir) async {
    copied.add(uri);
    copiedInto = dir;
    return copyResult ?? const IntakeCopyFailed();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late PendingShare share;
  late List<String?> joins;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('intake-');
    share = PendingShare();
    joins = <String?>[];
  });

  tearDown(() {
    share.dispose();
    tmp.deleteSync(recursive: true);
  });

  AppIntake intake(FakeIntakePlatform platform) => AppIntake(
        platform: platform,
        share: share,
        offerJoinLink: (String? link) {
          joins.add(link);
          return link?.startsWith('coquina://join/') ?? false;
        },
        cacheDir: tmp,
      );

  test('aSharedLink_opensTheImporter', () async {
    await intake(FakeIntakePlatform(
      first: const IntentFacts(action: send, type: 'text/plain', text: 'Look at this https://example.com/pie', packageName: pkg),
    )).start();
    expect(share.url, 'https://example.com/pie');
    expect(share.zip, isNull);
  });

  test('sharedTextWithoutALink_opensWriteMyOwn', () async {
    await intake(FakeIntakePlatform()).handle(const IntentFacts(action: send, type: 'text/plain', text: ' 2 eggs, flour ', packageName: pkg));
    expect(share.text, '2 eggs, flour');
    expect(share.url, isNull);
  });

  test('aSharedFile_isCopied_thenOpenedFromTheCopy_andKeptFromTheSweep', () async {
    final String copy = p.join(FileIntake.dir(tmp).path, 'abc.zip');
    final FakeIntakePlatform platform = FakeIntakePlatform(copyResult: IntakeCopied(copy));
    await intake(platform).handle(const IntentFacts(
        action: send, type: 'application/zip', stream: 'content://downloads/export', packageName: pkg));
    expect(platform.copied, <String>['content://downloads/export']);
    expect(platform.copiedInto!.path, FileIntake.dir(tmp).path);
    expect(share.zip, Uri.file(copy).toString());
    expect(FileIntake.inUse, containsAll(<String>['abc.zip', 'abc-work']));
    FileIntake.inUse.removeAll(<String>['abc.zip', 'abc-work']);
  });

  test('anUnreadableFile_givesTheScreenTheOriginalUri_whichExplains', () async {
    final FakeIntakePlatform platform = FakeIntakePlatform(copyResult: const IntakeCopyFailed(tooBig: true));
    await intake(platform).handle(
        const IntentFacts(action: view, type: 'application/zip', data: 'content://downloads/big.zip', packageName: pkg));
    expect(share.zip, 'content://downloads/big.zip');
    // The Import screen's copy cannot read a content:// uri, so it says it could not read the file.
    expect(FileIntake.copy(tmp, share.zip!), isA<CopiedFailed>());
  });

  test('aSharedWebPageWithAPicture_staysALink', () async {
    final FakeIntakePlatform platform = FakeIntakePlatform();
    await intake(platform).handle(const IntentFacts(
        action: send, type: 'text/plain', text: 'https://example.com/pie', stream: 'content://browser/shot.png', packageName: pkg));
    expect(platform.copied, isEmpty);
    expect(share.url, 'https://example.com/pie');
  });

  test('anInviteLink_isOfferedToGroups_andNothingElseHappens', () async {
    final FakeIntakePlatform platform = FakeIntakePlatform();
    await intake(platform).handle(const IntentFacts(action: view, data: 'coquina://join/ABCD2345', packageName: pkg));
    expect(joins, <String?>['coquina://join/ABCD2345']);
    expect(platform.copied, isEmpty);
    expect(share.url, isNull);
    expect(share.zip, isNull);
  });

  test('laterIntents_arriveThroughOnNewIntent', () async {
    final FakeIntakePlatform platform = FakeIntakePlatform();
    final AppIntake i = intake(platform);
    await i.start();
    platform.receiver!(const IntentFacts(action: send, type: 'text/plain', text: 'https://example.com/a', packageName: pkg));
    await pumpEventQueue();
    expect(share.url, 'https://example.com/a');
    i.stop();
    expect(platform.receiver, isNull);
  });

  test('theLauncherIntent_doesNothing', () async {
    final FakeIntakePlatform platform = FakeIntakePlatform(
        first: const IntentFacts(action: 'android.intent.action.MAIN', packageName: pkg));
    await intake(platform).start();
    expect(platform.copied, isEmpty);
    expect(share.url, isNull);
    expect(share.text, isNull);
    expect(joins, <String?>[null]);
  });

  group('ChannelIntakePlatform', () {
    const MethodChannel channel = MethodChannel(ChannelIntakePlatform.name);
    final List<MethodCall> calls = <MethodCall>[];
    Object? Function(MethodCall c)? answer;

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (MethodCall c) async {
        calls.add(c);
        return answer?.call(c);
      });
    });

    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    test('readsTheFactsTheNativeSideSends', () async {
      answer = (MethodCall c) => <String, Object?>{
            'action': send,
            'type': 'text/plain',
            'text': 'hi',
            'stream': null,
            'data': null,
            'packageName': pkg,
            'ownDirs': <Object?>['/data/user/0/$pkg'],
          };
      final IntentFacts f = (await ChannelIntakePlatform().initial())!;
      expect(f.action, send);
      expect(f.text, 'hi');
      expect(f.packageName, pkg);
      expect(f.ownDirs, <String>['/data/user/0/$pkg']);
    });

    test('copy_passesTheFolderAndImportCopysCap_andReadsTheAnswer', () async {
      answer = (MethodCall c) => <String, Object?>{'path': '/c/file-import/x.zip', 'name': 'a.zip'};
      final IntakeCopy ok = await ChannelIntakePlatform().copy('content://d/1', Directory('/c/file-import'));
      expect((ok as IntakeCopied).path, '/c/file-import/x.zip');
      expect(calls.single.arguments,
          <String, Object?>{'uri': 'content://d/1', 'dir': '/c/file-import', 'maxBytes': 250 << 20});
      answer = (MethodCall c) => <String, Object?>{'error': 'tooBig'};
      expect(((await ChannelIntakePlatform().copy('content://d/1', Directory('/c'))) as IntakeCopyFailed).tooBig, isTrue);
    });

    test('noNativeHalf_noIntent_andACopyThatFails', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      expect(await ChannelIntakePlatform().initial(), isNull);
      expect(await ChannelIntakePlatform().copy('content://d/1', Directory('/c')), isA<IntakeCopyFailed>());
    });

    test('theNativeHalf_answersTheChannelDartUses', () {
      String read(String path) => File(path).readAsStringSync().replaceAll('\r', '');
      const String kotlin = 'android/app/src/main/kotlin/digital/bluegrass/coquina';
      final String native = read('$kotlin/IntakeChannel.kt');
      expect(native, contains('const val NAME = "${ChannelIntakePlatform.name}"'));
      expect(native, contains('"initial" ->'));
      expect(native, contains('"copy" ->'));
      expect(native, contains('invokeMethod("intent"'));
      final String activity = read('$kotlin/MainActivity.kt');
      expect(activity, contains('IntakeChannel.register(flutterEngine, this)'));
      expect(activity, contains('IntakeChannel.onNewIntent(this, intent)'));
      expect(activity, contains('IntakeChannel.onCreate(this, savedInstanceState)'));
    });
  });
}
