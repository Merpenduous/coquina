// Port of domain/model/Course.kt.
import '../kotlin_compat.dart';

/// The meal a recipe is for. A recipe can have several (`Recipe.courses`). Stored by [wire] (the Kotlin enum name);
/// the order here is the order chips and stored lists use.
enum Course {
  breakfast('BREAKFAST', 'Breakfast'),
  lunch('LUNCH', 'Lunch'),
  dinner('DINNER', 'Dinner'),

  /// Plural, unlike the plan slot `MealSlot.snack` ('SNACK').
  snacks('SNACKS', 'Snacks');

  const Course(this.wire, this.label);

  /// The Kotlin enum name, as stored and synced.
  final String wire;
  final String label;

  /// Distinct, in declaration order.
  static List<Course> normalize(Iterable<Course> courses) => <Course>[
        for (final Course c in values)
          if (courses.contains(c)) c,
      ];

  /// By enum name, ignoring case (and surrounding whitespace); null for anything else.
  static Course? fromName(String name) {
    final String n = name.kotlinTrim();
    for (final Course c in values) {
      if (c.wire.equalsIgnoreCase(n)) return c;
    }
    return null;
  }

  /// Exact Kotlin enum name (kotlinx's strict enum decoding); null for anything else.
  static Course? fromWire(String wire) {
    for (final Course c in values) {
      if (c.wire == wire) return c;
    }
    return null;
  }

  /// Kotlin's enum `toString()` is its name.
  @override
  String toString() => wire;
}

/// `List<Course>` as a JSON array of names. Reading drops names this version doesn't know (a later app may add a
/// course) instead of failing the whole recipe, and normalizes order/repeats so equal sets compare equal.
abstract final class CourseListSerializer {
  static List<String> serialize(List<Course> value) => <String>[for (final Course c in Course.normalize(value)) c.wire];

  /// Strict about the shape (an array of strings, like kotlinx's `ListSerializer(String.serializer())`), lenient about
  /// the names.
  static List<Course> deserialize(Object? value, String path) {
    final List<String> names = KotlinJson.decodeList<String>(value, path, KotlinJson.decodeString);
    return List<Course>.unmodifiable(Course.normalize(<Course>[
      for (final String n in names)
        if (Course.fromName(n) case final Course c) c,
    ]));
  }
}
