import 'package:flutter/material.dart';

// Type scale, ported from the Kotlin app's designsystem/Type.kt. test/design/type_scale_test.dart ports
// TypeScaleTest, and test/design/type_parity_test.dart re-reads Type.kt and checks every style against it.

/// Anton: condensed caps for screen titles, section heads and step numbers. Bundled (OFL), one weight.
const String antonFamily = 'Anton';

/// Nunito Sans: body and UI. Bundled (OFL), four static weights (400, 600, 700, 800).
const String nunitoSansFamily = 'NunitoSans';

/// 0.2.8 (Todd: "make the text a little bigger everywhere"): every size in the app is the mockup size times
/// [textScale], rounded to the nearest half. Font sizes are logical pixels that scale with the phone's own text
/// size setting (MediaQuery.textScaler), like Compose sp; never clamp the scaler.
const double textScale = 1.12;

/// [base] times [textScale], rounded to the nearest 0.5 (same order of operations as Kotlin's
/// `Math.round(base * TEXT_SCALE * 2.0) / 2.0`; for positive sizes Dart's round() agrees with Math.round).
double scaledSize(double base) => (base * textScale * 2.0).roundToDouble() / 2.0;

/// Builds a style whose line height is [line] times the mockup size, scaled and rounded the same way.
/// Flutter's `height` is a multiple of the font size, so it is stored as scaledLine / scaledSize.
TextStyle _style({
  required String family,
  required double size,
  required FontWeight weight,
  required double line,
  required double spacingEm,
}) {
  final double fontSize = scaledSize(size);
  final double lineHeight = scaledSize(size * line);
  return TextStyle(
    fontFamily: family,
    fontWeight: weight,
    fontSize: fontSize,
    height: lineHeight / fontSize,
    // Compose letterSpacing is in em; Flutter's is in logical pixels.
    letterSpacing: spacingEm * fontSize,
  );
}

TextStyle _anton(double size, {double line = 1.1, double spacing = 0.012}) => _style(
      family: antonFamily,
      size: size,
      weight: FontWeight.w400,
      line: line,
      spacingEm: spacing,
    );

// Nunito styles set letterSpacing 0 on purpose: the Kotlin styles leave it unset (0), and without it Flutter would
// keep Material 3's default tracking when it merges these into the theme.
TextStyle _nunito(double size, {FontWeight weight = FontWeight.w400, double line = 1.45}) => _style(
      family: nunitoSansFamily,
      size: size,
      weight: weight,
      line: line,
      spacingEm: 0,
    );

/// The line height of [style] in logical pixels (fontSize x height).
double lineHeightOf(TextStyle style) => (style.fontSize ?? 0) * (style.height ?? 0);

/// Mapping (mockup class -> slot), mockup sizes (the app shows them times [textScale]):
///  .bign (cooking step number, 72)        displayLarge
///  .ph.brand .tb h3 (tab screen title 26) headlineLarge   (uppercase at the call site, see [upper])
///  .title (recipe title 27)               headlineMedium  (NOT uppercase)
///  .tb h3 (sub-screen title 21)           headlineSmall   (uppercase)
///  .sheet h5 (sheet title 19)             titleLarge
///  .sh h6 (section head 18)               titleMedium     (uppercase)
///  .day .dn b (plan day number 22)        titleSmall (Anton)
///  body 14/13.5                           bodyLarge / bodyMedium / bodySmall
///  buttons, chips (700)                   labelLarge / labelMedium / labelSmall
final TextTheme coquinaTextTheme = TextTheme(
  displayLarge: _anton(72, line: 1.0),
  displayMedium: _anton(56, line: 1.0),
  displaySmall: _anton(40, line: 1.0),
  headlineLarge: _anton(26),
  headlineMedium: _anton(27, line: 1.05),
  headlineSmall: _anton(21),
  titleLarge: _anton(19),
  titleMedium: _anton(18),
  titleSmall: _anton(22, line: 1.0),
  bodyLarge: _nunito(16),
  bodyMedium: _nunito(14),
  bodySmall: _nunito(12, line: 1.35),
  labelLarge: _nunito(14, weight: FontWeight.w700, line: 1.2),
  labelMedium: _nunito(12.5, weight: FontWeight.w700, line: 1.2),
  labelSmall: _nunito(11, weight: FontWeight.w600, line: 1.2),
);

/// The mockup (unscaled) font size of each [coquinaTextTheme] slot, for the scale test and the record.
const Map<String, double> baseFontSizes = <String, double>{
  'displayLarge': 72,
  'displayMedium': 56,
  'displaySmall': 40,
  'headlineLarge': 26,
  'headlineMedium': 27,
  'headlineSmall': 21,
  'titleLarge': 19,
  'titleMedium': 18,
  'titleSmall': 22,
  'bodyLarge': 16,
  'bodyMedium': 14,
  'bodySmall': 12,
  'labelLarge': 14,
  'labelMedium': 12.5,
  'labelSmall': 11,
};

/// Every [coquinaTextTheme] slot by its name (the Compose Typography slot names).
Map<String, TextStyle?> textThemeSlots(TextTheme t) => <String, TextStyle?>{
      'displayLarge': t.displayLarge,
      'displayMedium': t.displayMedium,
      'displaySmall': t.displaySmall,
      'headlineLarge': t.headlineLarge,
      'headlineMedium': t.headlineMedium,
      'headlineSmall': t.headlineSmall,
      'titleLarge': t.titleLarge,
      'titleMedium': t.titleMedium,
      'titleSmall': t.titleSmall,
      'bodyLarge': t.bodyLarge,
      'bodyMedium': t.bodyMedium,
      'bodySmall': t.bodySmall,
      'labelLarge': t.labelLarge,
      'labelMedium': t.labelMedium,
      'labelSmall': t.labelSmall,
    };

/// Card titles in the library grid: Nunito Sans 800, 14.5 (mockup).
final TextStyle cardTitle = _nunito(14.5, weight: FontWeight.w800, line: 1.25);

/// Cooking-mode step text: large, readable at arm's length (mockup 22).
final TextStyle cookingBody = _nunito(22, line: 1.4);

/// Small all-caps category labels ("HERBS", "PRODUCE"), mockup 11.5, tracked 0.02em.
final TextStyle categoryLabel = _style(
  family: nunitoSansFamily,
  size: 11.5,
  weight: FontWeight.w700,
  line: 1.2,
  spacingEm: 0.02,
);

/// Anton headings are written in caps.
String upper(String text) => text.toUpperCase();

/// Compose `style.copy(fontSize = x)`: a new size that keeps the style's line height in logical pixels (Compose line
/// heights are absolute sp; Flutter's `height` is a multiple of the size, so it must be recomputed).
TextStyle sized(TextStyle style, double fontSize) {
  final double line = lineHeightOf(style);
  return style.copyWith(fontSize: fontSize, height: line > 0 ? line / fontSize : null);
}
