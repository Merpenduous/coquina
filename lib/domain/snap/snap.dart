// Todd's change (1.0.10): "Build snap a picture of handwritten" and "... of cookbook". The pure part: deciding whether
// the text the phone read is clean enough to structure here (no advanced feature used), and turning the scan answer
// (the server's "scan" kind) into a draft. Amounts are never invented: unclear lines keep their [?] and are named in
// the recipe's notes for the cook to check.
import 'dart:convert';

import 'package:meta/meta.dart';

import '../contracts.dart' show RecipeDraft;
import '../parse/parsing.dart' show PasteSplitter;

enum SnapMode {
  handwritten('handwritten', 'Handwritten card'),
  cookbook('cookbook', 'Cookbook page');

  const SnapMode(this.wire, this.label);

  final String wire;
  final String label;

  static SnapMode fromWire(String? w) => w == 'handwritten' ? handwritten : cookbook;
}

/// A draft from a scan, with what the cook should check.
@immutable
final class SnapResult {
  const SnapResult(this.draft, {this.notes = '', this.unsure = 0, this.local = false});

  final RecipeDraft draft;

  /// Notes for the recipe (the card's own notes, then "Check: ...").
  final String notes;

  /// Lines marked as hard to read.
  final int unsure;

  /// Structured on the phone (no advanced feature used).
  final bool local;
}

abstract final class SnapText {
  /// The share of a line's characters that are letters or digits.
  static double _wordy(String line) {
    final String t = line.replaceAll(RegExp(r'\s'), '');
    if (t.isEmpty) return 1;
    return RegExp(r'[A-Za-z0-9]').allMatches(t).length / t.length;
  }

  /// The text the phone read, structured here when it is clean: a title, at least two ingredients and a step, and
  /// hardly any garbled lines. Null = messy: let advanced features structure it.
  static SnapResult? local(String text) {
    final List<String> lines = text.split('\n').map((String l) => l.trim()).where((String l) => l.isNotEmpty).toList();
    if (lines.length < 4) return null;
    final int garbled = lines.where((String l) => l.length > 3 && _wordy(l) < 0.6).length;
    if (garbled / lines.length > 0.15) return null;
    final RecipeDraft d;
    try {
      d = PasteSplitter.split(lines.join('\n'));
    } on Object {
      return null;
    }
    if (d.title.trim().isEmpty || d.ingredients.length < 2 || d.steps.isEmpty) return null;
    return SnapResult(d, local: true);
  }

  /// The scan payload: mode, the phone's text, and (base64 JPEG) photos.
  static String payload(SnapMode mode, String text, List<String> imagesBase64) => jsonEncode(<String, Object?>{
        'mode': mode.wire,
        'text': text.length > 8000 ? text.substring(0, 8000) : text,
        'images': <Object?>[
          for (final String b in imagesBase64) <String, Object?>{'mediaType': 'image/jpeg', 'data': b},
        ],
      });

  static int? _servings(String s) {
    final RegExpMatch? m = RegExp(r'^\s*(\d{1,3})\s*$').firstMatch(s) ?? RegExp(r'(?:serves|servings?)\D{0,3}(\d{1,3})', caseSensitive: false).firstMatch(s);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// The server's scan answer as a draft. Throws [FormatException] when it isn't one.
  static SnapResult fromAnswer(String answerJson) {
    final Object? j = jsonDecode(answerJson);
    if (j is! Map) throw const FormatException('not an object');
    List<(String, bool)> lines(Object? v) => <(String, bool)>[
          if (v is List)
            for (final Object? e in v)
              if (e is Map && e['text'] is String && (e['text'] as String).trim().isNotEmpty)
                ((e['text'] as String).trim(), e['unsure'] == true),
        ];
    final List<(String, bool)> ing = lines(j['ingredients']);
    final List<(String, bool)> steps = lines(j['steps']);
    final String title = (j['title'] is String ? j['title'] as String : '').trim();
    final String servings = (j['servings'] is String ? j['servings'] as String : '').trim();
    final String cardNotes = (j['notes'] is String ? j['notes'] as String : '').trim();
    final List<String> unclear = <String>[
      if (j['unclear'] is List)
        for (final Object? u in j['unclear'] as List<Object?>)
          if (u is String && u.trim().isNotEmpty) u.trim(),
    ];
    String mark((String, bool) l) => l.$2 && !l.$1.contains('[?]') ? '${l.$1} [?]' : l.$1;
    final int unsure = ing.where(((String, bool) l) => l.$2).length + steps.where(((String, bool) l) => l.$2).length;
    final int? n = _servings(servings);
    final List<String> check = <String>[
      ...unclear,
      if (unsure > 0) '${unsure == 1 ? 'the line' : 'the $unsure lines'} marked [?]',
    ];
    final String notes = <String>[
      if (cardNotes.isNotEmpty) cardNotes,
      if (check.isNotEmpty) 'Check: ${check.join('; ')}.',
    ].join('\n\n');
    return SnapResult(
      RecipeDraft(
        title: title.isEmpty ? 'Scanned recipe' : title,
        servings: n,
        yieldText: n == null && servings.isNotEmpty ? servings : null,
        ingredients: ing.map(mark).toList(),
        steps: steps.map(mark).toList(),
      ),
      notes: notes,
      unsure: unsure,
    );
  }
}
