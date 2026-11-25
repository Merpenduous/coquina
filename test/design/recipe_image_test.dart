// Twins of the RecipeImage tests in the Kotlin PhotoBackupSettingsTest (app/src/test/.../PhotoBackupSettingsTest.kt):
// recipeImage_showsTheLetterTile_thenTheBackedUpPhoto_fetchedOnce, recipeImage_neverFetchesWhenThePhotoIsOnThePhone.
// The settings / notice tests belong to the account chunk.
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/design/components.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_photo_store.dart';
import 'package:coquina/domain/photo_backup.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../features/support/harness.dart';

void main() {
  const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('coquina-recipe-image-'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on Object {
      // A file still open on Windows; the temp folder is cleaned later.
    }
  });

  Future<CloudServices> container(WidgetTester tester, FakePhotoStore store) => testCloud(
        tester,
        auth: FakeAuthService(initialUser: ann),
        photoStore: store,
        syncOwner: 'ann',
        cacheDir: dir,
      );

  Widget image(CloudServices c, String? photo, String? ref) => CloudPhotosScope(
        photos: c.cloudPhotos,
        child: Center(child: SizedBox(width: 120, height: 120, child: RecipeImage(photo: photo, title: 'Soup', photoRef: ref))),
      );

  testScreen('recipeImage_showsTheLetterTile_thenTheBackedUpPhoto_fetchedOnce', (WidgetTester tester) async {
    final FakePhotoStore store = FakePhotoStore();
    final String ref = PhotoRefs.of('ann', PhotoRefsKind.recipe, 'a', '1' * 32)!;
    store.objects[ref] = Uint8List.fromList(img.encodeJpg(img.Image(width: 20, height: 20), quality: 80));
    final CloudServices c = await container(tester, store);
    await pumpScreen(tester, c, Material(child: image(c, null, ref)));
    expect(find.bySemanticsLabel('Soup, no photo'), findsOneWidget);
    await waitUntil(tester, () => store.gets.length == 1, what: 'one fetch');
    await waitUntil(tester, () => find.bySemanticsLabel('Soup').evaluate().isNotEmpty, what: 'the photo');
    expect(store.gets.length, 1);
  });

  testScreen('recipeImage_neverFetchesWhenThePhotoIsOnThePhone', (WidgetTester tester) async {
    final FakePhotoStore store = FakePhotoStore();
    final CloudServices c = await container(tester, store);
    final File local = File(p.join(dir.path, 'here.jpg'))..writeAsStringSync('x');
    await pumpScreen(
      tester,
      c,
      Material(child: image(c, local.path, PhotoRefs.of('ann', PhotoRefsKind.recipe, 'a', '1' * 32))),
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(store.gets.length, 0);
  });
}
