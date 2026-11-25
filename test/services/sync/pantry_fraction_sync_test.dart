// Port of core/src/test/.../sync/PantryFractionSyncTest.kt (10 tests): 0.2.4 pantry fraction vs phones on 0.2.2/0.2.3,
// which read and write only `level`. Repository tap/draw/undo and per-field sync through FakeSyncRemote.
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

/// The 0.2.3 model, as an old phone decodes a synced pantry doc (kotlinx, ignoreUnknownKeys: `fraction` is ignored).
PantryLevel _oldPhoneLevel(Map<String, JsonElement> fields) {
  final JsonElement? l = fields['level'];
  return l == null ? PantryLevel.full : PantryLevel.fromWire((l as JsonPrimitive).content)!;
}

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late int now;
  late SyncRig rig;
  const String pantry = 'users/u1/pantry';
  const double eps = 1e-9;

  setUp(() {
    now = 1000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now);
  });
  tearDown(() => rig.close());

  Future<void> signIn() => rig.signIn(user);
  PantryItem cumin([double fraction = 1.0]) =>
      PantryItem('starter-cumin', 'Cumin', category: PantryCategory.spices).withFraction(fraction);
  Future<PantryItem> local([String id = 'starter-cumin']) async =>
      (await rig.c.pantry.all()).singleWhere((PantryItem it) => it.id == id);
  double numOf(StampedDoc? doc, String field) => double.parse((doc!.fields[field]! as JsonPrimitive).content);
  String str(StampedDoc? doc, String field) => (doc!.fields[field]! as JsonPrimitive).content;

  // ------------------------------------------------------------------ mapping

  test('writesBothTheLevelNameAndTheFraction', () {
    final Map<String, JsonElement> fields = SyncMappers.pantryFields(cumin(0.5));
    expect((fields['level']! as JsonPrimitive).content, 'HALF');
    expect(double.parse((fields['fraction']! as JsonPrimitive).content), closeTo(0.5, eps));
    // An old phone ignores the new field and reads the bucket.
    expect(_oldPhoneLevel(<String, JsonElement>{...fields, 'id': JsonPrimitive('starter-cumin')}), PantryLevel.half);
  });

  test('readsOldLevelOnlyDocsAndStaleFractions', () {
    PantryItem read(List<(String, Object)> f) => SyncMappers.decodePantry('p', <String, JsonElement>{
          'name': JsonPrimitive('Cumin'),
          for (final (String k, Object v) in f) k: v is num ? JsonPrimitive(v) : JsonPrimitive(v.toString()),
        })!;
    expect(read(<(String, Object)>[('level', 'LOW')]).fraction, closeTo(0.33, eps)); // 0.2.2/0.2.3 doc, no fraction
    expect(read(<(String, Object)>[('level', 'FULL')]).fraction, closeTo(1.0, eps));
    expect(read(<(String, Object)>[('level', 'HALF')]).fraction, closeTo(0.66, eps));
    expect(read(<(String, Object)>[('level', 'OUT')]).fraction, closeTo(0.0, eps));
    expect(read(<(String, Object)>[('level', 'HALF'), ('fraction', 0.5)]).fraction, closeTo(0.5, eps)); // agree
    expect(read(<(String, Object)>[('level', 'LOW'), ('fraction', 0.9)]).fraction, closeTo(0.33, eps)); // old phone lowered it
    expect(read(<(String, Object)>[('level', 'FULL'), ('fraction', 0.1)]).fraction, closeTo(1.0, eps)); // wrapped to full
    expect(read(<(String, Object)>[('level', 'LOW'), ('fraction', 0.9)]).level, PantryLevel.low);
    expect(read(<(String, Object)>[('level', 'FULL'), ('fraction', 1)]).fraction, closeTo(1.0, eps)); // Firestore long
  });

  // ------------------------------------------------------------------ repository

  test('manualTapCycle', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    final List<double> seen = <double>[];
    for (int i = 0; i < 4; i++) {
      await rig.c.pantry.tap(await local());
      seen.add((await local()).fraction);
    }
    expect(seen, <double>[0.66, 0.33, 0.0, 1.0]);
    await rig.c.pantry.upsert(<PantryItem>[cumin(0.5)]);
    expect(await rig.c.pantry.tap(await local()), PantryLevel.low);
    expect((await local()).fraction, closeTo(0.33, eps));
  });

  test('copyLevelFromOlderCodeIsReconciledOnSave', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin(0.9).copyWith(level: PantryLevel.low)]);
    expect((await local()).fraction, closeTo(0.33, eps));
    expect((await local()).level, PantryLevel.low);
  });

  test('drawDownScalesAndUndoRestoresExactly', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin(0.81), PantryItem('f', 'Flour', category: PantryCategory.baking)]);
    final Map<String, PantryItem> before = <String, PantryItem>{for (final PantryItem p in await rig.c.pantry.all()) p.id: p};
    final Recipe recipe = Recipe('r', 'Chili',
        ingredients: <Ingredient>[for (final String s in <String>['1 tsp ground cumin', '2 cups flour']) IngredientParser.parse(s)]);
    final List<PantryUse> uses = await rig.c.pantry.drawDown(recipe, factor: 2.0);
    expect((await local()).fraction, closeTo(0.65, eps)); // 0.81 - 2 x 0.08
    expect((await local()).level, PantryLevel.half);
    expect((await local()).usesSinceRestock, 1);
    expect((await local('f')).fraction, closeTo(1.0, eps));
    expect((await local('f')).usesSinceRestock, 1);
    await rig.c.pantry.undoDraw(uses);
    expect((await local()).copyWith(updatedAt: 0), before['starter-cumin']!.copyWith(updatedAt: 0));
    expect((await local('f')).copyWith(updatedAt: 0), before['f']!.copyWith(updatedAt: 0));
  });

  test('undoLeavesAnItemChangedSinceAlone', () async {
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    final List<PantryUse> uses =
        await rig.c.pantry.drawDown(Recipe('r', 'R', ingredients: <Ingredient>[IngredientParser.parse('1 tsp cumin')]));
    await rig.c.pantry.setLevel(await local(), PantryLevel.out); // the cook tapped it out meanwhile
    await rig.c.pantry.undoDraw(uses);
    expect((await local()).fraction, closeTo(0.0, eps));
  });

  // ------------------------------------------------------------------ sync

  test('drawAndUndoSyncAsNewWritesWithBothFields', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin()]);
    expect(await rig.sync.drainOnce(), isTrue);
    now = 2000;
    final List<PantryUse> uses =
        await rig.c.pantry.drawDown(Recipe('r', 'R', ingredients: <Ingredient>[IngredientParser.parse('1 tbsp cumin')]));
    expect(await rig.sync.drainOnce(), isTrue);
    final StampedDoc? drawn = rig.fake.doc(pantry, 'starter-cumin');
    expect(numOf(drawn, 'fraction'), closeTo(0.76, eps));
    expect(str(drawn, 'level'), 'FULL');
    expect(drawn!.tsOf('fraction'), 2000);
    now = 3000;
    await rig.c.pantry.undoDraw(uses);
    expect(await rig.sync.drainOnce(), isTrue);
    final StampedDoc? undone = rig.fake.doc(pantry, 'starter-cumin');
    expect(numOf(undone, 'fraction'), closeTo(1.0, eps));
    expect(numOf(undone, 'usesSinceRestock'), closeTo(0.0, eps));
    expect(undone!.tsOf('fraction'), 3000);
  });

  test('anOldPhoneChangingTheLevelWinsOverAStaleFraction', () async {
    await signIn();
    await rig.c.pantry.upsert(<PantryItem>[cumin(0.9)]);
    expect(await rig.sync.drainOnce(), isTrue);
    // A 0.2.3 phone taps the gauge to LOW: it writes `level` only, so the server's fraction is stale (0.9).
    rig.fake.remoteWrite(pantry, 'starter-cumin',
        StampedDoc.stamped(<String, JsonElement>{'level': JsonPrimitive('LOW'), 'updatedAt': JsonPrimitive(5000)}, 5000));
    await rig.sync.applyRemote(pantry, 'starter-cumin', rig.fake.doc(pantry, 'starter-cumin')!);
    expect((await local()).level, PantryLevel.low);
    expect((await local()).fraction, closeTo(0.33, eps));
    expect((await LocalSyncStore(rig.c.db).row(SyncCollection.pantry, 'starter-cumin'))!.pendingSync, isFalse);
    // Our next draw writes a consistent pair again.
    now = 6000;
    await rig.c.pantry.drawDown(Recipe('r', 'R', ingredients: <Ingredient>[IngredientParser.parse('1 tsp cumin')]));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(numOf(rig.fake.doc(pantry, 'starter-cumin'), 'fraction'), closeTo(0.25, eps));
    expect(str(rig.fake.doc(pantry, 'starter-cumin'), 'level'), 'LOW');
  });

  test('anOldDocWithNoFractionReadsAsItsBucket', () async {
    await signIn();
    rig.fake.remoteWrite(
      pantry,
      'old',
      StampedDoc.stamped(<String, JsonElement>{
        'name': JsonPrimitive('Oregano'),
        'category': JsonPrimitive('HERBS'),
        'level': JsonPrimitive('HALF'),
        'usesSinceRestock': JsonPrimitive(2),
        'updatedAt': JsonPrimitive(1),
      }, 1),
    );
    await rig.sync.applyRemote(pantry, 'old', rig.fake.doc(pantry, 'old')!);
    expect((await local('old')).fraction, closeTo(0.66, eps));
    expect((await local('old')).level, PantryLevel.half);
  });

  test('aNewPhonesPartialFractionSurvivesTheRoundTrip', () async {
    await signIn();
    rig.fake.remoteWrite(
      pantry,
      'starter-cumin',
      StampedDoc.stamped(<String, JsonElement>{
        'name': JsonPrimitive('Cumin'),
        'category': JsonPrimitive('SPICES'),
        'level': JsonPrimitive('HALF'),
        'fraction': JsonPrimitive(0.42),
      }, 1),
    );
    await rig.sync.applyRemote(pantry, 'starter-cumin', rig.fake.doc(pantry, 'starter-cumin')!);
    expect((await local()).fraction, closeTo(0.42, eps));
    // Applying the same doc again is a no-op (no re-upload loop).
    await rig.sync.applyRemote(pantry, 'starter-cumin', rig.fake.doc(pantry, 'starter-cumin')!);
    expect(await rig.c.db.syncOutboxDao().count(), 0);
  });
}
