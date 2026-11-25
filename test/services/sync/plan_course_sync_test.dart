// Port of core/src/test/.../sync/PlanCourseSyncTest.kt (6 tests): 0.2.5 plan courses vs phones on 0.2.4 and older,
// which neither read nor write `course`. Per-field sync through FakeSyncRemote.
import 'package:coquina/data/local_sync_store.dart';
import 'package:coquina/data/sync_outbox_writer.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_test_support.dart';

void main() {
  const AuthUser user = AuthUser('u1', 'cook@example.com', 'Cook', null);
  late int now;
  late SyncRig rig;
  const String plan = 'users/u1/plan';

  setUp(() {
    now = 1000;
    rig = SyncRig(containerClock: () => now, syncClock: () => now);
  });
  tearDown(() => rig.close());

  Future<void> signIn() => rig.signIn(user);

  /// Exactly the fields a 0.2.4 phone writes for a plan entry (FullJson, defaults included, no `course`).
  Map<String, JsonElement> oldPhoneFields(String title, String? recipeId) => <String, JsonElement>{
        'epochDay': JsonPrimitive(20000),
        'kind': JsonPrimitive('RECIPE'),
        'title': JsonPrimitive(title),
        'recipeId': recipeId == null ? JsonNull.instance : JsonPrimitive(recipeId),
        'servings': JsonNull.instance,
        'note': JsonNull.instance,
        'makesExtra': JsonPrimitive(false),
      };

  Future<PlanEntry> entry(String id) async =>
      (await rig.c.plan.range(-0x8000000000000000, 0x7FFFFFFFFFFFFFFF)).singleWhere((PlanEntry it) => it.id == id);
  String content(StampedDoc? d, String f) => (d!.fields[f]! as JsonPrimitive).content;

  test('newEntryUploadsItsCourse', () async {
    await signIn();
    await rig.c.plan.upsert(const PlanEntry('pl1', 20000, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.lunch));
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(plan, 'pl1'), 'course'), 'LUNCH');
  });

  test('anOldPhonesEntry_withNoCourse_readsAsItsRecipesDefault_andIsNotReuploaded', () async {
    await signIn();
    await rig.c.recipes.save(const Recipe('r-oats', 'Oats', courses: <Course>[Course.breakfast, Course.snacks]));
    await rig.c.recipes.save(const Recipe('r-cake', 'Cake'));
    expect(await rig.sync.drainOnce(), isTrue);
    rig.fake.remoteWrite(plan, 'old1', StampedDoc.stamped(oldPhoneFields('Oats', 'r-oats'), 5000));
    rig.fake.remoteWrite(plan, 'old2', StampedDoc.stamped(oldPhoneFields('Cake', 'r-cake'), 5000));
    rig.fake.remoteWrite(plan, 'old3',
        StampedDoc.stamped(<String, JsonElement>{...oldPhoneFields('Pizza night', null), 'kind': JsonPrimitive('NOTE')}, 5000));
    await rig.sync.applyRemote(plan, 'old1', rig.fake.doc(plan, 'old1')!);
    await rig.sync.applyRemote(plan, 'old2', rig.fake.doc(plan, 'old2')!);
    await rig.sync.applyRemote(plan, 'old3', rig.fake.doc(plan, 'old3')!);

    expect((await entry('old1')).course, MealSlot.breakfast);
    expect((await entry('old2')).course, MealSlot.dinner);
    expect((await entry('old3')).course, MealSlot.dinner);
    // Stored as "not set", so the same doc applied again is a no-op: nothing queued, nothing re-uploaded.
    final JsonElement? stored = (await LocalSyncStore(rig.c.db).row(SyncCollection.plan, 'old1'))!.fields['course'];
    expect(stored is JsonNull ? null : stored, isNull);
    await rig.sync.applyRemote(plan, 'old1', rig.fake.doc(plan, 'old1')!);
    expect(await rig.c.db.syncOutboxDao().count(), 0);
    expect((await LocalSyncStore(rig.c.db).row(SyncCollection.plan, 'old1'))!.pendingSync, isFalse);
  });

  test('anOldPhoneEditingAnEntry_keepsOurCourse', () async {
    await signIn();
    await rig.c.plan.upsert(const PlanEntry('pl1', 20000, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.lunch));
    expect(await rig.sync.drainOnce(), isTrue);
    // A 0.2.4 phone renames it: it sends only the fields it changed, never `course`.
    rig.fake.remoteWrite(plan, 'pl1', StampedDoc.stamped(<String, JsonElement>{'title': JsonPrimitive('Tomato soup')}, 6000));
    expect(content(rig.fake.doc(plan, 'pl1'), 'course'), 'LUNCH');
    await rig.sync.applyRemote(plan, 'pl1', rig.fake.doc(plan, 'pl1')!);
    expect((await entry('pl1')).title, 'Tomato soup');
    expect((await entry('pl1')).course, MealSlot.lunch);
  });

  test('anOldPhonesWholeRowUpload_doesNotEraseTheCourse', () async {
    await signIn();
    await rig.c.plan.upsert(const PlanEntry('pl1', 20000, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.snack));
    expect(await rig.sync.drainOnce(), isTrue);
    // First sign-in on a 0.2.4 phone uploads its copy whole: every field it knows, newer stamps, no `course`.
    rig.fake.remoteWrite(plan, 'pl1', StampedDoc.stamped(oldPhoneFields('Soup', 'r1'), 9000));
    await rig.sync.applyRemote(plan, 'pl1', rig.fake.doc(plan, 'pl1')!);
    expect((await entry('pl1')).course, MealSlot.snack);
  });

  test('movingAnEntry_queuesOnlyTheCourse', () async {
    await signIn();
    await rig.c.plan.upsert(const PlanEntry('pl1', 20000, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.dinner));
    expect(await rig.sync.drainOnce(), isTrue);
    now = 2000;
    await rig.c.plan.setCourse(await entry('pl1'), MealSlot.breakfast);
    final row = (await rig.c.db.syncOutboxDao().next(10)).single;
    expect(LocalSyncStore.parseFields(row.fieldsJson).keys.toSet(), <String>{'course'});
    expect(await rig.sync.drainOnce(), isTrue);
    expect(content(rig.fake.doc(plan, 'pl1'), 'course'), 'BREAKFAST');
  });

  test('anUnknownCourseFromANewerApp_neverDropsTheEntry', () async {
    await signIn();
    rig.fake.remoteWrite(
      plan,
      'future',
      StampedDoc.stamped(<String, JsonElement>{
        ...oldPhoneFields('Tea', null),
        'course': JsonPrimitive('ELEVENSES'),
        'mood': JsonPrimitive('cosy'),
      }, 5000),
    );
    await rig.sync.applyRemote(plan, 'future', rig.fake.doc(plan, 'future')!);
    expect((await entry('future')).course, MealSlot.dinner);
    expect((await entry('future')).title, 'Tea');
  });
}
