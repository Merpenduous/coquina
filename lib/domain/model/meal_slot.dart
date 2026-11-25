// Port of domain/model/MealSlot.kt.
import '../kotlin_compat.dart';
import 'course.dart';
import 'models.dart';

/// The four meal slots of a plan day, in the order the day shows them (0.2.5). Each slot matches one recipe [Course];
/// Snack is the slot for the Snacks course.
///
/// Stored by name (Room column `plan.course`, Firestore field `course`): 'SNACK' here, singular, while the course is
/// 'SNACKS'. A plan entry with no course (one written by a 0.2.4 or older phone, or a name this version doesn't know)
/// gets [PlanCourses.defaultSlot] when it is read.
///
/// Not to be confused with the meal train's slot class (`MealTrainSlot` in the Dart port).
enum MealSlot {
  breakfast('BREAKFAST', 'Breakfast', Course.breakfast),
  lunch('LUNCH', 'Lunch', Course.lunch),
  dinner('DINNER', 'Dinner', Course.dinner),
  snack('SNACK', 'Snack', Course.snacks);

  const MealSlot(this.wire, this.label, this.course);

  /// The Kotlin enum name, as stored and synced.
  final String wire;
  final String label;
  final Course course;

  /// Kotlin `MealSlot.DEFAULT`: the slot used when nothing better is known.
  static const MealSlot defaultSlot = MealSlot.dinner;

  /// By slot or course name, ignoring case ("snack" and "Snacks" are both [snack]); null for anything else.
  static MealSlot? fromName(String? name) {
    final String n = (name ?? '').kotlinTrim();
    if (n.isEmpty) return null;
    for (final MealSlot s in values) {
      if (s.wire.equalsIgnoreCase(n) || s.course.wire.equalsIgnoreCase(n)) return s;
    }
    return null;
  }

  static MealSlot fromCourse(Course course) => values.firstWhere((MealSlot s) => s.course == course);

  /// Exact Kotlin enum name; null for anything else.
  static MealSlot? fromWire(String wire) {
    for (final MealSlot s in values) {
      if (s.wire == wire) return s;
    }
    return null;
  }

  /// Kotlin's enum `toString()` is its name.
  @override
  String toString() => wire;
}

/// Meal plan course rules (0.2.5): the default slot for a recipe, and when to offer "Add Lunch to this recipe's
/// courses?".
abstract final class PlanCourses {
  /// The recipe's FIRST saved course when that is a slot (case-insensitive), otherwise Dinner. "Dessert" or "Side"
  /// first (a later app might add them) means Dinner, not the next course in the list.
  ///
  /// Kotlin overload `defaultSlot(courseNames: List<String>)` (Dart has no overloading; see [defaultSlot]).
  static MealSlot defaultSlotOfNames(List<String> courseNames) =>
      (courseNames.isEmpty ? null : MealSlot.fromName(courseNames.first)) ?? MealSlot.defaultSlot;

  /// Kotlin overload `defaultSlot(recipe: Recipe?)`.
  static MealSlot defaultSlot(Recipe? recipe) =>
      defaultSlotOfNames(<String>[for (final Course c in recipe?.courses ?? const <Course>[]) c.wire]);

  /// A stored entry's slot: its own when set, otherwise the default for its recipe (0.2.4 phones never write one).
  static MealSlot slotOf(PlanEntry entry, Recipe? recipe) => entry.course ?? defaultSlot(recipe);

  /// True when the recipe is placed in a slot that is not among its saved courses.
  static bool isOutsideCourses(Recipe recipe, MealSlot slot) => !recipe.courses.contains(slot.course);

  /// The recipe with [slot]'s course added; existing courses are kept (stored in [Course] order, see
  /// [Course.normalize]).
  static Recipe withCourse(Recipe recipe, MealSlot slot) =>
      recipe.copyWith(courses: Course.normalize(<Course>[...recipe.courses, slot.course]));
}

/// Remembers "Not now" answers to the add-a-course offer for the life of the app process, so the same recipe and slot
/// is not offered twice in one session. The app keeps one in its container. (Kotlin's is `@Synchronized`; a Dart
/// isolate is single-threaded, so no lock is needed.)
class CourseOfferMemory {
  final Set<(String, MealSlot)> _declined = <(String, MealSlot)>{};

  void decline(String recipeId, MealSlot slot) => _declined.add((recipeId, slot));

  bool isDeclined(String recipeId, MealSlot slot) => _declined.contains((recipeId, slot));

  /// Offer only when the slot is outside the recipe's courses and this session hasn't said "Not now" to it. A recipe
  /// with no courses left in its default slot (Dinner) is not offered: it went there because it has no courses, so
  /// the offer would fire for every course-less recipe, every session. Picking another slot for it still offers.
  bool shouldOffer(Recipe? recipe, MealSlot slot) =>
      recipe != null &&
      PlanCourses.isOutsideCourses(recipe, slot) &&
      !isDeclined(recipe.id, slot) &&
      !(recipe.courses.isEmpty && slot == MealSlot.defaultSlot);
}

/// `MealSlot?` as a name or null. Never fails a whole plan entry: an unknown name, a number or any other shape from a
/// newer app reads as null (the entry then gets its default slot).
abstract final class LenientMealSlotSerializer {
  static String? serialize(MealSlot? value) => value?.wire;

  /// A JSON string goes through [MealSlot.fromName] (so "lunch" and "Snacks" are read); anything else is null.
  static MealSlot? deserialize(Object? value, String path) => value is String ? MealSlot.fromName(value) : null;
}
