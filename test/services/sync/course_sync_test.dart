// Port of core/src/test/.../sync/CourseSyncTest.kt (3 tests): Recipe.courses is an ordinary synced field: queued as
// its own field, pushed, merged, and old docs still decode.
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late int now;
  late SyncRig rig;
  const String recipes = 'users/u1/recipes';

  JsonArray names(List<String> n) => JsonArray(<JsonElement>[for (final String s in n) JsonPrimitive(s)]);

  setUp(() {
    now = 1000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now);
  });
  tearDown(() => rig.close());

  Future<void> signIn() => rig.signIn(user);

  test('coursesAreStoredInRoomAndPushedAsAField', () async {
    await signIn();
    final Recipe saved = await rig.c.recipes.save(const Recipe('', 'Frittata', courses: <Course>[Course.lunch, Course.breakfast]));
    expect((await rig.c.recipes.get(saved.id))!.courses, <Course>[Course.breakfast, Course.lunch]);
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(recipes, saved.id)!.fields['courses'], names(<String>['BREAKFAST', 'LUNCH']));

    now = 2000;
    await rig.c.recipes.update(saved.id, (Recipe it) => it.copyWith(courses: <Course>[Course.dinner]));
    final queued = (await rig.c.db.syncOutboxDao().next(10)).last;
    expect(LocalSyncStore.parseFields(queued.fieldsJson).keys.toSet(), <String>{'courses', 'updatedAt'});
    expect(await rig.sync.drainOnce(), isTrue);
    expect(rig.fake.doc(recipes, saved.id)!.fields['courses'], names(<String>['DINNER']));
    expect(rig.fake.doc(recipes, saved.id)!.tsOf('courses'), 2000);
  });

  test('oldDocumentWithoutCoursesDecodes_andARemoteCourseChangeMerges', () async {
    await signIn();
    // Written by 0.2.0: no courses field at all.
    await rig.sync.applyRemote(
      recipes,
      'old',
      StampedDoc.stamped(<String, JsonElement>{
        'title': JsonPrimitive('Chili'),
        'tags': names(<String>['Comfort Food']),
        'updatedAt': JsonPrimitive(5000),
      }, 5000),
    );
    final Recipe old = (await rig.c.recipes.get('old'))!;
    expect(old.title, 'Chili');
    expect(old.courses, isEmpty);

    // Another phone sets the meals later (one name this version doesn't know); the title is untouched.
    await rig.sync.applyRemote(
        recipes, 'old', StampedDoc.stamped(<String, JsonElement>{'courses': names(<String>['DINNER', 'LUNCH', 'SOMETHING_NEW'])}, 6000));
    final Recipe merged = (await rig.c.recipes.get('old'))!;
    expect(merged.courses, <Course>[Course.lunch, Course.dinner]);
    expect(merged.title, 'Chili');
  });

  test('syncFieldMapAlwaysCarriesCourses', () {
    final Map<String, JsonElement> fields = SyncMappers.recipeFields(const Recipe('x', 'Toast'));
    expect(fields['courses'], JsonArray(const <JsonElement>[]));
    final Map<String, JsonElement> normalized =
        SyncMappers.normalize(SyncCollection.recipes, 'x', <String, JsonElement>{'title': JsonPrimitive('Toast')})!;
    expect(normalized['courses'], JsonArray(const <JsonElement>[]));
  });
}
