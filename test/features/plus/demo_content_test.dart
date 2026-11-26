// Phase 8 (1.0.13): the made-ahead Advanced features example. Todd: "Every amount, temperature, and time must be
// kept." These checks hold the shipped asset to that: Clean up and Simplify keep every number (fractions by value),
// Clean up keeps every ingredient except the junk line it names, and Organize uses the app's own course names.
import 'dart:io';

import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/plus/demo_content.dart';
import 'package:flutter_test/flutter_test.dart';

final RegExp _number = RegExp(r'(\d+\s*/\s*\d+|\d+(?:\.\d+)?|[½¼¾⅓⅔⅛])');

double _value(String n) {
  const Map<String, double> vulgar = <String, double>{'½': .5, '¼': .25, '¾': .75, '⅓': 1 / 3, '⅔': 2 / 3, '⅛': .125};
  if (vulgar.containsKey(n)) return vulgar[n]!;
  if (n.contains('/')) {
    final List<String> p = n.split('/');
    return double.parse(p[0].trim()) / double.parse(p[1].trim());
  }
  return double.parse(n);
}

List<double> _numbers(Iterable<String> lines) =>
    <double>[for (final String l in lines) for (final RegExpMatch m in _number.allMatches(l)) _value(m.group(0)!)]..sort();

void main() {
  final DemoContent d = DemoContent.parse(File(demoAsset).readAsStringSync());

  test('the asset is listed in pubspec.yaml', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/demo/'));
  });

  test('Clean up keeps every amount in the ingredients and every temperature and time in the steps', () {
    expect(_numbers(d.cleaned.ingredients), _numbers(d.before.ingredients));
    expect(_numbers(d.cleaned.steps), _numbers(d.before.steps));
    expect(d.cleaned.steps.length, d.before.steps.length, reason: 'Clean up tidies; it never merges steps');
  });

  test('Clean up drops only the junk line, and the clean recipe is the shipped sample', () {
    expect(d.before.ingredients.length, d.cleaned.ingredients.length + 1);
    expect(d.before.ingredients.last, 'Advertisement');
    final List<String> sample = <String>[
      for (final Ingredient i in SampleRecipes.starters().first.ingredients) i.raw,
    ];
    expect(d.cleaned.ingredients, sample);
    expect(d.cleaned.title, SampleRecipes.starters().first.title);
    expect(SamplePhotos.assetFor(SamplePhotos.uri(d.photo)), isNotNull);
  });

  test('Simplify keeps every temperature and time, in fewer steps', () {
    expect(_numbers(d.simplified), _numbers(d.cleaned.steps));
    expect(d.simplified.length, lessThan(d.cleaned.steps.length));
    // and the result is the sample's own steps
    expect(d.simplified, <String>[for (final Step s in SampleRecipes.starters().first.steps) s.text]);
  });

  test('Organize uses the app\'s course names', () {
    final Set<String> courses = <String>{for (final Course c in Course.values) c.label};
    expect(d.courses, isNotEmpty);
    expect(courses.containsAll(d.courses), isTrue);
    expect(d.tags, isNotEmpty);
    expect(d.cuisine, isNotEmpty);
  });
}
