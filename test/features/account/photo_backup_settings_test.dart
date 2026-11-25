// Twins of the Kotlin PhotoBackupSettingsTest (app/src/test/.../PhotoBackupSettingsTest.kt): the Settings section,
// its wording, the once-per-phone notice and the phone-delete text (8 of 10; the two recipeImage_* twins are in
// test/design/recipe_image_test.dart since 5a). Golden 24-account-photo-backup (Kotlin took it at w360dp-h800dp-xhdpi;
// the golden is the usual 1080 x 2340).
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_photo_store.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/features/account/delete_account.dart';
import 'package:coquina/features/account/photo_backup_section.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/goldens.dart';
import '../support/harness.dart';

const AuthUser _ann = AuthUser('ann', 'ann@example.com', 'Ann', null);

void main() {
  setUpAll(loadAppFonts);
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('coquina-photo-backup-'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on Object {
      // A file still open on Windows; the temp folder is cleaned later.
    }
  });

  Future<CloudServices> container(WidgetTester tester, FakePhotoStore? store, {AuthUser? user = _ann}) => testCloud(
        tester,
        auth: FakeAuthService(initialUser: user),
        photoStore: store,
        syncOwner: 'ann',
        cacheDir: dir,
      );

  Future<void> show(WidgetTester tester, CloudServices c) async {
    phone(tester);
    await pumpApp(tester, c, start: Routes.account, filesDir: dir, cacheDir: dir);
  }

  Future<void> wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true);

  File photoFile(String name) => File(p.join(dir.path, 'recipe-photos', name))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('x');

  bool switchOn(WidgetTester tester, String label) => tester
      .widget<Switch>(find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first, matching: find.byType(Switch)))
      .value;

  Future<void> scrollTap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pump();
    await tester.tap(find.text(text));
    await tester.pump();
  }

  testScreen('progressLineAndSwitches', (WidgetTester tester) async {
    final CloudServices c = await container(tester, FakePhotoStore());
    await tester.runAsync(() => c.data.recipes.saveAll(<Recipe>[
          Recipe('a', 'A', photoRef: PhotoRefs.of('ann', PhotoRefsKind.recipe, 'a', '0' * 32)),
          Recipe('b', 'B', photo: photoFile('b.jpg').absolute.path),
        ]));
    await show(tester, c);
    await wait(tester, '1 of 2 photos backed up. The rest wait for Wi-Fi.');
    await wait(tester, photoBackupWhat);
    await tester.ensureVisible(find.text(photoBackupSwitch));
    expect(switchOn(tester, photoBackupSwitch), isTrue);
    expect(switchOn(tester, photoBackupAnyNetwork), isFalse);
    await shot(tester, '24-account-photo-backup', goldens: '../../goldens');
    await scrollTap(tester, photoBackupAnyNetwork);
    await wait(tester, "The rest go when you're online.");
    await scrollTap(tester, photoBackupSwitch);
    await wait(tester, 'Photo backup is off. 1 of 2 photos backed up; new photos stay on this phone only.');
    expect(await tester.runAsync(() => c.data.settings.photoBackupOn.first), isFalse);
  });

  testScreen('notSetUp_isQuiet', (WidgetTester tester) async {
    final CloudServices c = await container(tester, null);
    await show(tester, c);
    await wait(tester, photoBackupNotOn);
    await wait(tester, photosOnThisPhone);
    expect(find.text(photoBackupSwitch), findsNothing);
  });

  testScreen('signedOut_saysSo', (WidgetTester tester) async {
    final CloudServices c = await container(tester, FakePhotoStore(), user: null);
    await show(tester, c);
    await wait(tester, photosOnThisPhone);
    await wait(tester, 'Sign in to back up your own photos.');
  });

  test('wording', () {
    List<String> s(PhotoBackupState state, int done, int total, [int bad = 0]) =>
        photoBackupLines(PhotoBackupStatus(state: state, done: done, total: total, unreadable: bad), false);
    expect(s(PhotoBackupState.running, 312, 873), <String>['312 of 873 photos backed up.']);
    expect(s(PhotoBackupState.done, 1, 1), <String>['1 of 1 photo backed up.']);
    expect(s(PhotoBackupState.done, 0, 0), <String>['No photos to back up yet.']);
    expect(s(PhotoBackupState.done, 2, 5, 3),
        <String>['2 of 5 photos backed up.', "3 photos can't be read, so they aren't backed up."]);
    expect(s(PhotoBackupState.notAvailable, 0, 9), <String>[photoBackupNotOn, photosOnThisPhone]);
  });

  Future<CloudServices> withAPhotoToUpload(WidgetTester tester) async {
    final CloudServices c = await container(tester, FakePhotoStore());
    final File f = photoFile('n.jpg');
    await tester.runAsync(() async {
      await c.data.recipes.save(Recipe('n', 'N', photo: f.absolute.path));
      await c.photoBackup.refresh();
    });
    return c;
  }

  Future<void> showLibrary(WidgetTester tester, CloudServices c) async {
    phone(tester);
    await pumpApp(tester, c, filesDir: dir, cacheDir: dir);
  }

  testScreen('beforeTheFirstUpload_itSaysSoOnce_notNowTurnsItOff', (WidgetTester tester) async {
    final CloudServices c = await withAPhotoToUpload(tester);
    await showLibrary(tester, c);
    await wait(tester, photoBackupNoticeTitle);
    await tester.tap(find.text('Not now'));
    await waitUntil(tester, () => textOnScreen(photoBackupNoticeTitle).evaluate().isEmpty, what: 'the notice to close');
    expect(
      await tester.runAsync(() async => (await c.data.settings.photoBackupOn.first, await c.data.settings.photoBackupTold.first)),
      (false, true),
    );
  });

  testScreen('beforeTheFirstUpload_backUpKeepsItOn', (WidgetTester tester) async {
    final CloudServices c = await withAPhotoToUpload(tester);
    await showLibrary(tester, c);
    await wait(tester, photoBackupNoticeTitle);
    await tester.tap(find.text('Back up'));
    await waitUntil(tester, () => textOnScreen(photoBackupNoticeTitle).evaluate().isEmpty, what: 'the notice to close');
    expect(
      await tester.runAsync(() async => (await c.data.settings.photoBackupOn.first, await c.data.settings.photoBackupTold.first)),
      (true, true),
    );
  });

  test('phoneDeleteNeverClaimsTheCloudIsEmpty', () {
    const String text = deleteLocalBody;
    expect(text.contains('Nothing is stored in the cloud'), isFalse);
    expect(text.contains('sign in and choose Delete account'), isTrue);
  });
}
