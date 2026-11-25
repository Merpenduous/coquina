// Todd's change (1.0.2): "Give ability to remove star rating". A cleared rating is stored as no rating and syncs as
// `rating: null` (a field change like any other), so another phone clears it too.
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late int now;
  late SyncRig rig;
  const String recipes = 'users/u1/recipes';

  setUp(() {
    now = 1000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now);
  });
  tearDown(() => rig.close());

  test('clearingARatingQueuesRatingNull_andPushesIt', () async {
    await rig.signIn(user);
    final Recipe saved = await rig.c.recipes.save(const Recipe('', 'Frittata'));
    now = 2000;
    await rig.c.recipes.setRating(saved.id, 4);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(recipes, saved.id)!.fields['rating'], JsonPrimitive(4));

    now = 3000;
    await rig.c.recipes.setRating(saved.id, null);
    expect((await rig.c.recipes.get(saved.id))!.rating, isNull);
    final queued = (await rig.c.db.syncOutboxDao().next(10)).last;
    final Map<String, JsonElement> fields = LocalSyncStore.parseFields(queued.fieldsJson);
    expect(fields.keys.toSet(), <String>{'rating', 'updatedAt'});
    expect(fields['rating'], JsonNull.instance);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(recipes, saved.id)!.fields['rating'], JsonNull.instance);
    expect(rig.fake.doc(recipes, saved.id)!.tsOf('rating'), 3000);
  });

  test('aRemoteClearedRatingClearsItHere', () async {
    await rig.signIn(user);
    await rig.sync.applyRemote(
      recipes,
      'r1',
      StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Chili'), 'rating': JsonPrimitive(5)}, 5000),
    );
    expect((await rig.c.recipes.get('r1'))!.rating, 5);
    await rig.sync.applyRemote(
      recipes,
      'r1',
      StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Chili'), 'rating': JsonNull.instance}, 6000),
    );
    expect((await rig.c.recipes.get('r1'))!.rating, isNull);
  });
}
