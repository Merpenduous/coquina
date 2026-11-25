// Port of domain/src/test/.../model/PlanCoursesTest.kt (12 tests).
import 'dart:convert';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

/// PlanEntry as 0.2.4 had it (no `course`). Decodes like kotlinx with ignoreUnknownKeys.
final class _OldPlanEntry {
  _OldPlanEntry.fromJson(Map<String, Object?> json)
      : id = KotlinJson.required(json, 'id', KotlinJson.decodeString),
        epochDay = KotlinJson.required(json, 'epochDay', KotlinJson.decodeLong),
        kind = KotlinJson.required(json, 'kind', PlanKind.decode),
        title = KotlinJson.required(json, 'title', KotlinJson.decodeString),
        recipeId = KotlinJson.nullable(json, 'recipeId', KotlinJson.decodeString),
        servings = KotlinJson.nullable(json, 'servings', KotlinJson.decodeInt),
        note = KotlinJson.nullable(json, 'note', KotlinJson.decodeString),
        makesExtra = KotlinJson.optional(json, 'makesExtra', KotlinJson.decodeBoolean, () => false);

  final String id;
  final int epochDay;
  final PlanKind kind;
  final String title;
  final String? recipeId;
  final int? servings;
  final String? note;
  final bool makesExtra;
}

void main() {
  // Json { ignoreUnknownKeys = true; encodeDefaults = true }
  String encode(PlanEntry e) => kotlinJsonEncode(e.toJson(encodeDefaults: true));
  PlanEntry decode(String text) => PlanEntry.fromJson(jsonDecode(text) as Map<String, Object?>);

  Recipe recipe(List<Course> courses) => Recipe('r1', 'Soup', courses: courses);

  test('slots_areInDayOrder', () {
    expect(MealSlot.values.map((MealSlot s) => s.label).toList(), <String>['Breakfast', 'Lunch', 'Dinner', 'Snack']);
  });

  test('defaultSlot_isTheFirstSavedCourse', () {
    expect(PlanCourses.defaultSlot(recipe(<Course>[Course.lunch, Course.dinner])), MealSlot.lunch);
    expect(PlanCourses.defaultSlot(recipe(<Course>[Course.breakfast, Course.lunch])), MealSlot.breakfast);
    expect(PlanCourses.defaultSlot(recipe(<Course>[Course.snacks])), MealSlot.snack);
  });

  test('defaultSlot_isDinner_withNoCoursesOrNoRecipe', () {
    expect(PlanCourses.defaultSlot(recipe(<Course>[])), MealSlot.dinner);
    expect(PlanCourses.defaultSlot(null), MealSlot.dinner);
  });

  test('defaultSlot_mapsNamesCaseInsensitively_andNonSlotsFirstMeanDinner', () {
    expect(PlanCourses.defaultSlotOfNames(<String>['lunch']), MealSlot.lunch);
    expect(PlanCourses.defaultSlotOfNames(<String>['snacks']), MealSlot.snack);
    expect(PlanCourses.defaultSlotOfNames(<String>['Snack']), MealSlot.snack);
    expect(PlanCourses.defaultSlotOfNames(<String>[' BREAKFAST ']), MealSlot.breakfast);
    expect(PlanCourses.defaultSlotOfNames(<String>['Dessert', 'Lunch']), MealSlot.dinner);
    expect(PlanCourses.defaultSlotOfNames(<String>['Side']), MealSlot.dinner);
    expect(PlanCourses.defaultSlotOfNames(<String>[]), MealSlot.dinner);
  });

  test('slotOf_keepsAnEntrysOwnCourse_elseTheRecipeDefault', () {
    const PlanEntry e = PlanEntry('p', 1, PlanKind.recipe, 'Soup', recipeId: 'r1');
    expect(PlanCourses.slotOf(e, recipe(<Course>[Course.lunch])), MealSlot.lunch);
    expect(PlanCourses.slotOf(e.copyWith(course: MealSlot.snack), recipe(<Course>[Course.lunch])), MealSlot.snack);
  });

  test('withCourse_addsTheSlotsCourse_keepingTheOthers', () {
    final Recipe r = PlanCourses.withCourse(recipe(<Course>[Course.dinner, Course.snacks]), MealSlot.lunch);
    expect(r.courses, <Course>[Course.lunch, Course.dinner, Course.snacks]);
    expect(PlanCourses.withCourse(recipe(<Course>[Course.dinner]), MealSlot.dinner).courses, <Course>[Course.dinner]);
  });

  test('offer_onlyOutsideTheCourses_andNotAfterNotNow', () {
    final CourseOfferMemory memory = CourseOfferMemory();
    final Recipe soup = recipe(<Course>[Course.dinner]);
    expect(memory.shouldOffer(soup, MealSlot.dinner), isFalse);
    expect(memory.shouldOffer(soup, MealSlot.lunch), isTrue);
    expect(memory.shouldOffer(null, MealSlot.lunch), isFalse);
    memory.decline('r1', MealSlot.lunch);
    expect(memory.shouldOffer(soup, MealSlot.lunch), isFalse);
    expect(memory.shouldOffer(soup, MealSlot.breakfast), isTrue, reason: 'another slot is still offered');
    expect(memory.shouldOffer(soup.copyWith(id: 'r2'), MealSlot.lunch), isTrue, reason: 'another recipe is still offered');
    expect(CourseOfferMemory().shouldOffer(soup, MealSlot.lunch), isTrue, reason: 'a new session starts clean');
  });

  test('offer_notForACourselessRecipeInItsDefaultDinnerSlot_butStillForAPickedSlot', () {
    final CourseOfferMemory memory = CourseOfferMemory();
    final Recipe plain = recipe(<Course>[]);
    expect(memory.shouldOffer(plain, MealSlot.dinner), isFalse);
    expect(memory.shouldOffer(plain, MealSlot.lunch), isTrue);
  });

  test('planEntry_roundTripsItsCourse', () {
    const PlanEntry e = PlanEntry('p', 20000, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.snack);
    final String text = encode(e);
    expect(text.contains('"course":"SNACK"'), isTrue, reason: text);
    expect(decode(text), e);
  });

  test('planEntry_fromAnOldPhone_withoutCourse_readsAsNull', () {
    // Exactly the fields a 0.2.4 phone writes.
    const String old =
        '{"id":"p","epochDay":20000,"kind":"RECIPE","title":"Soup","recipeId":"r1","servings":null,"note":null,"makesExtra":false}';
    final PlanEntry e = decode(old);
    expect(e.course, isNull);
    expect(PlanCourses.slotOf(e, recipe(<Course>[Course.lunch])), MealSlot.lunch);
  });

  test('planEntry_unknownOrBadCourse_readsAsNull_andUnknownKeysAreIgnored', () {
    for (final String v in <String>['"BRUNCH"', '42', 'null', '{"x":1}', '["LUNCH"]', 'true']) {
      final String doc = '{"id":"p","epochDay":1,"kind":"NOTE","title":"Pizza","course":$v,"futureField":{"a":1}}';
      expect(decode(doc).course, isNull, reason: v);
    }
    const String lower = '{"id":"p","epochDay":1,"kind":"NOTE","title":"Pizza","course":"lunch"}';
    expect(decode(lower).course, MealSlot.lunch);
  });

  test('oldPhoneDecoder_ignoresTheNewField', () {
    // A 0.2.4 phone decodes with ignoreUnknownKeys into a PlanEntry without `course` (_OldPlanEntry stands in).
    final String newDoc =
        encode(const PlanEntry('p', 5, PlanKind.recipe, 'Soup', recipeId: 'r1', course: MealSlot.breakfast));
    final _OldPlanEntry old = _OldPlanEntry.fromJson(jsonDecode(newDoc) as Map<String, Object?>);
    expect(old.title, 'Soup');
  });
}
