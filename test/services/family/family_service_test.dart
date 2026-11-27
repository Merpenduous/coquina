// Family (2026-11-27): joining swaps the plan and grocery tables to the family's (the person's own wait in a stash),
// writes then go to families/{fid}/..., "Add them" copies the person's own in, leaving puts their own back; snapshots and
// wishes. Uses CloudServices.inMemory with a FakeFamilyRemote (the server's role) and a signed-in FakeAuthService.
import 'dart:async';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/database/recipe_database.dart';
import 'package:coquina/domain/family/fake_family_remote.dart';
import 'package:coquina/domain/family/family.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/family/family_service.dart';
import 'package:flutter_test/flutter_test.dart';

const AuthUser ann = AuthUser('ann', 'ann@example.com', 'Ann', null);

Future<void> settle([int rounds = 20]) async {
  for (int i = 0; i < rounds; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> until(bool Function() ok, {String what = 'condition'}) async {
  for (int i = 0; i < 400; i++) {
    if (ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('timed out waiting for $what');
}

void main() {
  late FakeFamilyRemote remote;
  late CloudServices c;
  late FamilyService family;
  late DataContainer data;

  setUp(() async {
    remote = FakeFamilyRemote(uid: 'ann', name: 'Ann');
    final FakeAuthService auth = FakeAuthService(initialUser: ann);
    data = DataContainer.inMemory(auth: auth);
    c = CloudServices.inMemory(data: data, familyRemote: remote);
    family = c.family!;
  });
  tearDown(() async {
    await family.dispose();
    await data.db.close();
  });

  Future<List<String>> outboxPaths() async => <String>[
        for (final SyncOutboxEntity e in await data.db.syncOutboxDao().nextAfter(0, 500)) e.collection,
      ];

  test('the switch: on since the deploy (1.0.31), and one pack covers the family', () {
    expect(kFamilyEnabled, isTrue);
    expect(FamilySync.policy, FamilySyncPolicy.anyMemberEntitled);
    expect(FamilySync.syncs(false), isFalse);
    expect(FamilySync.syncs(true), isTrue);
  });

  test('an opened family invite link waits for the app; a group link is left for the groups', () {
    expect(family.offerLink('coquina://family/ABCD2345'), isTrue);
    expect(family.pendingCode.value, 'ABCD2345');
    expect(family.consumeCode(), 'ABCD2345');
    expect(family.pendingCode.value, isNull);
    expect(family.offerLink('coquina://join/ABCD2345'), isFalse);
  });

  test('family invite links: both web addresses and the app link', () {
    expect(FamilyLinks.codeFrom('https://recipe-14bb2.web.app/family/ABCD2345'), 'ABCD2345');
    expect(FamilyLinks.codeFrom('https://coquina.classical.coffee/family/abcd-2345?x=1'), 'ABCD2345');
    expect(FamilyLinks.codeFrom('coquina://family/ABCD2345/'), 'ABCD2345');
    expect(FamilyLinks.codeFrom('https://recipe-14bb2.web.app/join/ABCD2345'), isNull, reason: 'a group invite');
    expect(FamilyLinks.codeFrom('coquina://family/nope'), isNull);
  });

  test('joining an entitled family: own plan and list stashed, tables empty, offer made; Add them copies them in', () async {
    final Recipe soup = await data.recipes.save(const Recipe('', 'Soup', ingredients: <Ingredient>[Ingredient('1 onion')]));
    await data.plan.upsert(PlanEntry('mine', 100, PlanKind.recipe, 'Soup', recipeId: soup.id));
    await data.grocery.addItems(<GroceryItem>[GroceryItem('g1', 'milk', 'milk')]);
    remote.seed('f1', 'Clarks', <String, String>{'bob': 'Bob'}, isEntitled: true);
    remote.invites['ABCD2345'] = 'f1';
    remote.entitled = true;

    final int before = (await outboxPaths()).length; // the person's own edits, queued for their own cloud
    expect(await family.join('ABCD2345'), 'Clarks');
    await until(() => family.routed.value == 'f1', what: 'routed to the family');
    expect(await data.plan.range(0, 1000), isEmpty, reason: "the family's plan (empty) is on screen");
    expect(await data.grocery.all(), isEmpty);
    expect(family.mergeOffer.value, isTrue);
    expect(family.family.value!.members.map((FamilyMember m) => m.uid), containsAll(<String>['ann', 'bob']));

    await family.mergeMine();
    final List<PlanEntry> plan = await data.plan.range(0, 1000);
    expect(plan.single.title, 'Soup');
    expect(plan.single.id, isNot('mine'), reason: 'a copy, with a new id');
    expect((await data.grocery.all()).single.name, 'milk');
    final List<String> after = (await outboxPaths()).sublist(before);
    expect(after, everyElement(anyOf('families/f1/plan', 'families/f1/grocery')));
    expect(after, containsAll(<String>['families/f1/plan', 'families/f1/grocery']));
    await until(() => remote.recipes['f1']?.containsKey(soup.id) ?? false, what: 'snapshot shared');
    expect(remote.recipes['f1']![soup.id]!.ingredients, <String>['1 onion']);
    expect(family.mergeOffer.value, isFalse);
  });

  test('a family nobody has a pack for does not take over the plan; leaving puts your own back', () async {
    await data.plan.upsert(const PlanEntry('mine', 100, PlanKind.note, 'Pizza night'));
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'});
    await settle();
    await until(() => family.family.value != null, what: 'family seen');
    expect(family.routed.value, isNull, reason: 'no member is entitled: no family sync');
    expect((await data.plan.range(0, 1000)).single.title, 'Pizza night');

    // Bob buys a pack: the next check says the family syncs.
    remote.entitled = true;
    await family.recheck();
    await until(() => family.routed.value == 'f1', what: 'routed after the purchase');
    expect(await data.plan.range(0, 1000), isEmpty);
    await data.plan.upsert(const PlanEntry('fam', 101, PlanKind.note, 'Tacos'));
    expect(await outboxPaths(), contains('families/f1/plan'));

    await family.leave();
    await until(() => family.routed.value == null, what: 'back to your own');
    final List<PlanEntry> back = await data.plan.range(0, 1000);
    expect(back.map((PlanEntry e) => e.title), <String>['Pizza night'], reason: "your own plan, as it was; the family's left");
  });

  test('wishes: Sounds good shares the recipe; putting a wish on a day plans it in the family plan', () async {
    final Recipe pie = await data.recipes.save(const Recipe('', 'Pie'));
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann'}, isEntitled: true);
    remote.entitled = true;
    await until(() => family.routed.value == 'f1', what: 'routed');
    final MealWish w = (await family.wish(pie))!;
    await until(() => family.wishes.value.length == 1, what: 'wish listed');
    expect(family.wishes.value.single.wishedByName, 'Ann');
    expect(remote.recipes['f1']![pie.id]!.title, 'Pie');
    final PlanEntry e = (await family.planWish(w, 120))!;
    expect((await data.plan.range(120, 120)).single.recipeId, pie.id);
    await until(() => family.wishes.value.single.planned, what: 'wish planned');
    expect(family.wishes.value.single.planEntryId, e.id);
    await family.dropWish(family.wishes.value.single);
    await until(() => family.wishes.value.isEmpty, what: 'wish dropped');
  });

  test("a family recipe you don't have opens from the snapshot, and Save to my box copies it", () async {
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann', 'bob': 'Bob'}, isEntitled: true);
    await remote.putRecipe('f1', const FamilyRecipe(id: 'bobs-chili', title: 'Chili', ingredients: <String>['2 cups beans'],
        steps: <String>['Simmer.'], sharedBy: 'bob'));
    await until(() => family.snapshots.value.containsKey('bobs-chili'), what: 'snapshot seen');
    final Recipe shown = (await family.recipeFor('bobs-chili'))!;
    expect(shown.title, 'Chili');
    expect(shown.ingredients.single.raw, '2 cups beans');
    final Recipe saved = (await family.saveToMyBox('bobs-chili'))!;
    expect(saved.id, isNot('bobs-chili'));
    expect((await data.recipes.get(saved.id))!.steps.single.text, 'Simmer.');
  });

  test('signing in as someone else drops the routing without restoring the other account', () async {
    remote.entitled = true;
    remote.seed('f1', 'Clarks', <String, String>{'ann': 'Ann'}, isEntitled: true);
    await until(() => family.routed.value == 'f1', what: 'routed');
    (data.auth as FakeAuthService).signInAllowed = true;
    await data.auth.signOut();
    remote.uid = 'demo-uid';
    unawaited(Future<void>.value());
    // Sign in as the demo user (not in any family).
    await (data.auth as FakeAuthService).signInWithGoogleIdToken('x');
    await until(() => family.routed.value == null, what: 'routing dropped');
    expect(data.familyRoute.stashOf('ann'), isNotNull, reason: "Ann's own plan waits for her");
  });
}
