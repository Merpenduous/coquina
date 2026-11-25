// Port of importer/Extracted.kt.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../domain/kotlin_compat.dart';

/// What one extractor found, before it becomes a `ParsedRecipe`. All text is already cleaned.
@immutable
final class Extracted {
  const Extracted({
    this.title = '',
    this.description = '',
    this.ingredients = const <String>[],
    this.ingredientSections = const <String?>[],
    this.steps = const <String>[],
    this.stepSections = const <String?>[],
    this.image,
    this.prepMinutes,
    this.cookMinutes,
    this.totalMinutes,
    this.servings,
    this.yieldText,
    this.tags = const <String>[],
    this.publisherName,
  });

  final String title;
  final String description;
  final List<String> ingredients;
  final List<String?> ingredientSections;
  final List<String> steps;
  final List<String?> stepSections;
  final String? image;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;
  final int? servings;
  final String? yieldText;
  final List<String> tags;
  final String? publisherName;

  bool get hasBody => ingredients.isNotEmpty || steps.isNotEmpty;

  Extracted copyWith({
    String? title,
    String? description,
    List<String>? ingredients,
    List<String?>? ingredientSections,
    List<String>? steps,
    List<String?>? stepSections,
    Object? image = unset,
    Object? prepMinutes = unset,
    Object? cookMinutes = unset,
    Object? totalMinutes = unset,
    Object? servings = unset,
    Object? yieldText = unset,
    List<String>? tags,
    Object? publisherName = unset,
  }) =>
      Extracted(
        title: title ?? this.title,
        description: description ?? this.description,
        ingredients: ingredients ?? this.ingredients,
        ingredientSections: ingredientSections ?? this.ingredientSections,
        steps: steps ?? this.steps,
        stepSections: stepSections ?? this.stepSections,
        image: copyArg<String?>(image, this.image),
        prepMinutes: copyArg<int?>(prepMinutes, this.prepMinutes),
        cookMinutes: copyArg<int?>(cookMinutes, this.cookMinutes),
        totalMinutes: copyArg<int?>(totalMinutes, this.totalMinutes),
        servings: copyArg<int?>(servings, this.servings),
        yieldText: copyArg<String?>(yieldText, this.yieldText),
        tags: tags ?? this.tags,
        publisherName: copyArg<String?>(publisherName, this.publisherName),
      );

  @override
  bool operator ==(Object other) =>
      other is Extracted &&
      other.title == title &&
      other.description == description &&
      const ListEquality<String>().equals(other.ingredients, ingredients) &&
      const ListEquality<String?>().equals(other.ingredientSections, ingredientSections) &&
      const ListEquality<String>().equals(other.steps, steps) &&
      const ListEquality<String?>().equals(other.stepSections, stepSections) &&
      other.image == image &&
      other.prepMinutes == prepMinutes &&
      other.cookMinutes == cookMinutes &&
      other.totalMinutes == totalMinutes &&
      other.servings == servings &&
      other.yieldText == yieldText &&
      const ListEquality<String>().equals(other.tags, tags) &&
      other.publisherName == publisherName;

  @override
  int get hashCode => Object.hash(
        title,
        description,
        const ListEquality<String>().hash(ingredients),
        const ListEquality<String?>().hash(ingredientSections),
        const ListEquality<String>().hash(steps),
        const ListEquality<String?>().hash(stepSections),
        image,
        prepMinutes,
        cookMinutes,
        totalMinutes,
        servings,
        yieldText,
        const ListEquality<String>().hash(tags),
        publisherName,
      );

  @override
  String toString() => 'Extracted(title=$title, description=$description, ingredients=${kotlinToString(ingredients)}, '
      'ingredientSections=${kotlinToString(ingredientSections)}, steps=${kotlinToString(steps)}, '
      'stepSections=${kotlinToString(stepSections)}, image=$image, prepMinutes=$prepMinutes, '
      'cookMinutes=$cookMinutes, totalMinutes=$totalMinutes, servings=$servings, yieldText=$yieldText, '
      'tags=${kotlinToString(tags)}, publisherName=$publisherName)';
}
