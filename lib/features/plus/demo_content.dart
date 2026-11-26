// Phase 8 (app 1.0.13; Todd: "No free actions. Do a demo of a recipe"): the Advanced features example, read from
// assets/demo/advanced_features_demo.json. It is data made ahead of time and shipped with the app: showing it never
// calls aiRequest, costs nothing, works offline and needs no sign-in (and so no AI consent: nothing is sent).
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

const String demoAsset = 'assets/demo/advanced_features_demo.json';

@immutable
final class DemoText {
  const DemoText(this.title, this.ingredients, this.steps);

  final String title;
  final List<String> ingredients;
  final List<String> steps;

  static DemoText of(Map<String, Object?> j) =>
      DemoText(j['title']! as String, _strings(j['ingredients']), _strings(j['steps']));
}

@immutable
final class DemoContent {
  const DemoContent({
    required this.photo,
    required this.before,
    required this.cleaned,
    required this.changes,
    required this.simplified,
    required this.courses,
    required this.tags,
    required this.cuisine,
  });

  /// A bundled sample photo name (SamplePhotos), e.g. sample_tomato_soup.
  final String photo;

  /// As a recipe site gives it.
  final DemoText before;

  /// After Clean up.
  final DemoText cleaned;
  final List<String> changes;

  /// Simplify, from [cleaned]'s steps.
  final List<String> simplified;

  /// Organize.
  final List<String> courses;
  final List<String> tags;
  final String cuisine;

  static DemoContent parse(String json) {
    final Map<String, Object?> j = (jsonDecode(json) as Map<Object?, Object?>).cast<String, Object?>();
    final Map<String, Object?> clean = _map(j['cleanUp']);
    final Map<String, Object?> simp = _map(j['simplify']);
    final Map<String, Object?> org = _map(j['organize']);
    return DemoContent(
      photo: j['photo']! as String,
      before: DemoText.of(_map(clean['before'])),
      cleaned: DemoText.of(_map(clean['after'])),
      changes: _strings(clean['changes']),
      simplified: _strings(simp['after']),
      courses: _strings(org['courses']),
      tags: _strings(org['tags']),
      cuisine: org['cuisine']! as String,
    );
  }

  static Future<DemoContent> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(demoAsset));
}

Map<String, Object?> _map(Object? v) => (v! as Map<Object?, Object?>).cast<String, Object?>();

List<String> _strings(Object? v) => <String>[for (final Object? s in v! as List<Object?>) s! as String];
