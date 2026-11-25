// Twins of the Kotlin SamplePhotosTest (app/src/test/.../SamplePhotosTest.kt): the bundled Pexels photos RecipeImage
// draws for the three first-run samples; detailShowsPhotoCredit (5b, the recipe page).
import 'dart:io';

import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../features/support/goldens.dart';
import '../features/support/harness.dart';

void main() {
  test('everyStarterHasABundledPhotoWithCredit', () {
    final List<Recipe> starters = SampleRecipes.starters();
    expect(starters.length, 3);
    for (final Recipe r in starters) {
      expect(r.photo!.startsWith(SamplePhotos.uriPrefix), isTrue, reason: '${r.title} photo: ${r.photo}');
      expect(SamplePhotos.assetFor(r.photo), isNotNull);
      expect(RegExp(r'^Photo: .+ on Pexels$').hasMatch(SamplePhotos.creditFor(r.photo)!.line), isTrue);
    }
    // The biscuits (not a starter) keep their letter tile.
    expect(SampleRecipes.all().firstWhere((Recipe r) => r.id == 'sample-biscuits').photo, isNull);
  });

  test('mapperLeavesOtherPhotosAloneAndIgnoresPackage', () {
    const String web = 'https://example.com/soup.jpg';
    expect(SamplePhotos.model(web), web);
    expect(SamplePhotos.model(null), isNull);
    expect(SamplePhotos.isSample('android.resource://digital.bluegrass.coquina/drawable/ic_launcher'), isFalse);
    expect(SamplePhotos.creditFor('content://media/external/images/1'), isNull);
    // Same stored value works in the .dev debug build.
    expect(
      SamplePhotos.assetFor(SamplePhotos.uri('sample_shakshuka')),
      SamplePhotos.assetFor('android.resource://digital.bluegrass.coquina.dev/drawable/sample_shakshuka'),
    );
  });

  test('bundledWebpsDecodeAtMost1200px', () {
    for (final Recipe r in SampleRecipes.starters()) {
      // Every asset is listed under assets/samples/ in pubspec.yaml, so the file here is the one bundled.
      final File f = File(SamplePhotos.assetFor(r.photo)!);
      final img.Image? decoded = img.decodeWebP(f.readAsBytesSync());
      expect(decoded != null && decoded.width > 0 && decoded.height > 0, isTrue, reason: '${r.title} did not decode');
      expect(decoded!.width > decoded.height ? decoded.width : decoded.height, lessThanOrEqualTo(1200));
    }
  });

  testScreen('detailShowsPhotoCredit', (WidgetTester tester) async {
    await loadAppFonts();
    phone(tester);
    final CloudServices c = await testCloud(tester, seed: true);
    await pumpApp(tester, c, start: Routes.detail('sample-shakshuka'));
    await waitForText(tester, 'Photo: Abdus Salam on Pexels');
    await shot(tester, '04b-detail-sample-photo', goldens: '../goldens');
  });
}
