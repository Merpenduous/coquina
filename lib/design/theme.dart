import 'package:flutter/material.dart';

import 'colors.dart';
import 'spacing.dart';
import 'type.dart';

/// The Coquina theme for [brightness]: the Kotlin app's colour scheme, type scale, shape scale and extra colours.
///
/// Component looks live in the widgets of lib/design/components.dart (ported from Components.kt), which set their
/// colours explicitly as the Kotlin composables do, so they do not depend on Flutter's component defaults.
ThemeData coquinaTheme(Brightness brightness) {
  final bool dark = brightness == Brightness.dark;
  final ColorScheme scheme = dark ? darkColorScheme : lightColorScheme;
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: nunitoSansFamily,
    textTheme: coquinaTextTheme,
    typography: coquinaTypography(scheme),
    scaffoldBackgroundColor: scheme.surface,
    // Compose's Material3 Shapes as set in Theme.kt (RecipeShapes); used by dialogs, menus and sheets.
    dialogTheme: const DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(ShapeScale.extraLarge))),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(borderRadius: Radii.sheet),
    ),
    extensions: <ThemeExtension<dynamic>>[dark ? CoquinaColors.darkColors : CoquinaColors.light],
  );
}

/// Phase 5 must-do 4: Material 2021 typography sets `decorationColor` to onSurface on every style, so a struck-through
/// row would draw its line in onSurface instead of its own (muted) text colour, as Compose does. These black / white
/// themes are the 2021 ones with the colours applied and no decorationColor, so a line-through takes the text colour.
Typography coquinaTypography(ColorScheme scheme) {
  final Color dark = scheme.brightness == Brightness.light ? scheme.onSurface : scheme.surface;
  final Color light = scheme.brightness == Brightness.light ? scheme.surface : scheme.onSurface;
  return Typography.material2021(colorScheme: scheme).copyWith(
    black: Typography.blackMountainView.apply(displayColor: dark, bodyColor: dark),
    white: Typography.whiteMountainView.apply(displayColor: light, bodyColor: light),
  );
}

/// Phase 5 must-do 1: Compose draws every Type.kt style with `LineHeightStyle(Proportional, Trim.Both)` (its default
/// for a TextStyle with a line height): the extra line height is shared between lines in proportion to ascent and
/// descent, and none is added above the first line or below the last. Flutter's default adds it to both ends (and M3
/// distributes it evenly), so text would sit a few pixels lower and every text box would be taller.
const TextHeightBehavior coquinaTextHeightBehavior = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
  leadingDistribution: TextLeadingDistribution.proportional,
);

/// Wraps the app (MaterialApp.builder) and every widget test in Compose's text metrics ([coquinaTextHeightBehavior]).
Widget withCoquinaTextBehavior(Widget child) =>
    DefaultTextHeightBehavior(textHeightBehavior: coquinaTextHeightBehavior, child: child);
