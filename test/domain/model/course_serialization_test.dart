// Port of domain/src/test/.../model/CourseSerializationTest.kt (4 tests).
import 'dart:convert';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

/// Recipe.courses through JSON, the shape Room (RecipeEntity.json) and sync field maps both use.
void main() {
  // Same settings as core's RecipeJson (Room): ignoreUnknownKeys, encodeDefaults = false ...
  String roomEncode(Recipe r) => kotlinJsonEncode(r.toJson());
  Recipe roomDecode(String text) => Recipe.fromJson(jsonDecode(text) as Map<String, Object?>);
  // ... and SyncMappers' full field maps: encodeDefaults = true.
  Map<String, Object?> full(Recipe r) => r.toJson(encodeDefaults: true);

  test('roundTripKeepsSeveralCourses', () {
    const Recipe r = Recipe('r1', 'Frittata', courses: <Course>[Course.breakfast, Course.lunch]);
    final String json = roomEncode(r);
    expect(roomDecode(json), r);
    final Map<String, Object?> fields = full(r);
    expect(fields['courses'], <String>['BREAKFAST', 'LUNCH']);
  });

  test('oldJsonWithoutCoursesDecodesToEmpty', () {
    const String old = '{"id":"r1","title":"Soup","tags":["Soups"],"favorite":true,"updatedAt":5}';
    final Recipe r = roomDecode(old);
    expect(r.courses, <Course>[]);
    expect(r.tags, <String>['Soups']);
    expect(r.favorite, isTrue);
    // Room JSON leaves the default out; the sync field map says it explicitly (empty array).
    expect(roomEncode(r).contains('courses'), isFalse);
    final Map<String, Object?> fields = full(r);
    expect(fields.containsKey('courses'), isTrue);
    expect(fields['courses'], <String>[]);
  });

  test('unknownNamesAreDroppedAndOrderNormalized', () {
    const String json = '{"id":"r1","title":"x","courses":["SNACKS","dessert","breakfast","SNACKS","BRUNCH"]}';
    expect(roomDecode(json).courses, <Course>[Course.breakfast, Course.snacks]);
    final String written = roomEncode(
      const Recipe('r', 'x', courses: <Course>[Course.dinner, Course.lunch, Course.dinner]),
    );
    expect(written.contains('"courses":["LUNCH","DINNER"]'), isTrue, reason: written);
  });

  test('normalizeAndFromName', () {
    expect(Course.normalize(<Course>{Course.snacks, Course.lunch}), <Course>[Course.lunch, Course.snacks]);
    expect(Course.fromName(' dinner '), Course.dinner);
    expect(Course.fromName('Main dish'), isNull);
    expect(Course.values.map((Course c) => c.label).toList(), <String>['Breakfast', 'Lunch', 'Dinner', 'Snacks']);
  });
}
