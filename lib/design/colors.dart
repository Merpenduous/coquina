import 'package:flutter/material.dart';

// Colour tokens, copied from the Kotlin app's design system
// (Claude/android/core/src/main/java/digital/bluegrass/coquina/core/designsystem/Color.kt), which copied them from
// the approved mockup (Outputs/mockups/foodschool-mockup.html). test/design/colors_parity_test.dart compares every
// value with Color.kt, so change both together.
//
// Screens never use these maps directly: go through Theme.of(context).colorScheme or CoquinaColors.of(context).

/// Tomato red: top app bars on tab screens and big fills. Same in both themes; text on it is white.
const Color brandColor = Color(0xFFF0493E);
const Color onBrandColor = Color(0xFFFFFFFF);

/// The Compose light ColorScheme, keyed by its Compose slot name (Color.kt LightScheme).
const Map<String, Color> lightSchemeTokens = <String, Color>{
  'primary': Color(0xFFD7382D),
  'onPrimary': Color(0xFFFFFFFF),
  'primaryContainer': Color(0xFFFDE4E1),
  'onPrimaryContainer': Color(0xFF7E1D15),
  'secondary': Color(0xFFD7382D),
  'onSecondary': Color(0xFFFFFFFF),
  'secondaryContainer': Color(0xFFFDE4E1),
  'onSecondaryContainer': Color(0xFF7E1D15),
  'tertiary': Color(0xFF8A5A00),
  'onTertiary': Color(0xFFFFFFFF),
  'tertiaryContainer': Color(0xFFF7E9CC),
  'onTertiaryContainer': Color(0xFF8A5A00),
  'background': Color(0xFFFFFFFF),
  'onBackground': Color(0xFF1E1E1E),
  'surface': Color(0xFFFFFFFF),
  'onSurface': Color(0xFF1E1E1E),
  'surfaceVariant': Color(0xFFEEEAE6),
  'onSurfaceVariant': Color(0xFF575757),
  'surfaceTint': Color(0x00000000),
  'surfaceContainerLowest': Color(0xFFFFFFFF),
  'surfaceContainerLow': Color(0xFFF8F6F4),
  'surfaceContainer': Color(0xFFF2EFEC),
  'surfaceContainerHigh': Color(0xFFEEEAE6),
  'surfaceContainerHighest': Color(0xFFE4DFDA),
  'outline': Color(0xFF86817C),
  'outlineVariant': Color(0xFFE3DED9),
  'error': Color(0xFFA23B2E),
  'onError': Color(0xFFFFFFFF),
  'errorContainer': Color(0xFFF6DCD6),
  'onErrorContainer': Color(0xFFA23B2E),
  'scrim': Color(0x66141211),
};

/// The Compose dark ColorScheme, keyed by its Compose slot name (Color.kt DarkScheme).
const Map<String, Color> darkSchemeTokens = <String, Color>{
  'primary': Color(0xFFFF8A7F),
  'onPrimary': Color(0xFF3A0905),
  'primaryContainer': Color(0xFF4A2420),
  'onPrimaryContainer': Color(0xFFFFD9D4),
  'secondary': Color(0xFFFF8A7F),
  'onSecondary': Color(0xFF3A0905),
  'secondaryContainer': Color(0xFF4A2420),
  'onSecondaryContainer': Color(0xFFFFD9D4),
  'tertiary': Color(0xFFE8C27A),
  'onTertiary': Color(0xFF2A1D00),
  'tertiaryContainer': Color(0xFF4A3B1E),
  'onTertiaryContainer': Color(0xFFE8C27A),
  'background': Color(0xFF1B1A1A),
  'onBackground': Color(0xFFEDE8E4),
  'surface': Color(0xFF1B1A1A),
  'onSurface': Color(0xFFEDE8E4),
  'surfaceVariant': Color(0xFF33302F),
  'onSurfaceVariant': Color(0xFFB4ADA8),
  'surfaceTint': Color(0x00000000),
  'surfaceContainerLowest': Color(0xFF151414),
  'surfaceContainerLow': Color(0xFF232121),
  'surfaceContainer': Color(0xFF2A2827),
  'surfaceContainerHigh': Color(0xFF33302F),
  'surfaceContainerHighest': Color(0xFF3D3938),
  'outline': Color(0xFF958D88),
  'outlineVariant': Color(0xFF46413F),
  'error': Color(0xFFF0A49A),
  'onError': Color(0xFF3A0905),
  'errorContainer': Color(0xFF4A2A25),
  'onErrorContainer': Color(0xFFF0A49A),
  'scrim': Color(0x99000000),
};

/// Builds a Flutter [ColorScheme] from the Compose tokens [t]; [opposite] is the other theme's tokens.
///
/// Flutter has dropped `background`, `onBackground` and `surfaceVariant` (they equal surface/onSurface here, and
/// surfaceVariant is kept on [CoquinaColors]). Note: Flutter's Material widgets read `surfaceContainerHighest` in
/// places where Compose read `surfaceVariant`, so check each component's fill against Outputs/screenshots.
/// `surfaceTint` is transparent, as in the Kotlin app, so elevation never tints surfaces.
///
/// Inverse slots (snackbars: container inverseSurface, text onInverseSurface, action inversePrimary) are a
/// deliberate change from the Kotlin app, decided 2026-11-24 (Todd: "do it with your recommendation"; the Kotlin app
/// is frozen, so only Flutter changes). Color.kt never set them, so Compose drew its M3 baseline: lavender `#D0BCFF`
/// actions on `#322F35` in light, purple `#6750A4` on `#E6E0E9` in dark, off-brand on every Undo / Add again. Here
/// they are the opposite theme's surface, onSurface and primary, which is how Material defines the roles and needs no
/// new colour: light shows a night-surface bar with coral `#FF8A7F` actions (7.6:1), dark a white bar with tomato
/// `#D7382D` actions (4.7:1). Each pair is already a designed text-on-surface pair in its own theme.
/// surfaceDim / surfaceBright (no Flutter or Compose component reads them) follow the same tones from Coquina's own
/// neutrals instead of Flutter's fallback (both = surface). test/design/inverse_slots_test.dart pins all of this.
ColorScheme schemeFromTokens(Map<String, Color> t, Brightness brightness, {required Map<String, Color> opposite}) {
  Color from(Map<String, Color> tokens, String name) {
    final Color? value = tokens[name];
    if (value == null) throw ArgumentError('No colour token "$name"');
    return value;
  }

  Color c(String name) => from(t, name);
  final bool dark = brightness == Brightness.dark;

  return ColorScheme(
    inverseSurface: from(opposite, 'surface'),
    onInverseSurface: from(opposite, 'onSurface'),
    inversePrimary: from(opposite, 'primary'),
    surfaceDim: dark ? c('surface') : c('surfaceContainerHighest'),
    surfaceBright: dark ? c('surfaceContainerHighest') : c('surface'),
    brightness: brightness,
    primary: c('primary'),
    onPrimary: c('onPrimary'),
    primaryContainer: c('primaryContainer'),
    onPrimaryContainer: c('onPrimaryContainer'),
    secondary: c('secondary'),
    onSecondary: c('onSecondary'),
    secondaryContainer: c('secondaryContainer'),
    onSecondaryContainer: c('onSecondaryContainer'),
    tertiary: c('tertiary'),
    onTertiary: c('onTertiary'),
    tertiaryContainer: c('tertiaryContainer'),
    onTertiaryContainer: c('onTertiaryContainer'),
    error: c('error'),
    onError: c('onError'),
    errorContainer: c('errorContainer'),
    onErrorContainer: c('onErrorContainer'),
    surface: c('surface'),
    onSurface: c('onSurface'),
    onSurfaceVariant: c('onSurfaceVariant'),
    surfaceTint: c('surfaceTint'),
    surfaceContainerLowest: c('surfaceContainerLowest'),
    surfaceContainerLow: c('surfaceContainerLow'),
    surfaceContainer: c('surfaceContainer'),
    surfaceContainerHigh: c('surfaceContainerHigh'),
    surfaceContainerHighest: c('surfaceContainerHighest'),
    outline: c('outline'),
    outlineVariant: c('outlineVariant'),
    scrim: c('scrim'),
  );
}

final ColorScheme lightColorScheme = schemeFromTokens(lightSchemeTokens, Brightness.light, opposite: darkSchemeTokens);
final ColorScheme darkColorScheme = schemeFromTokens(darkSchemeTokens, Brightness.dark, opposite: lightSchemeTokens);

/// Colours Material 3 has no slot for (Color.kt RecipeExtraColors), as a [ThemeExtension].
@immutable
class CoquinaColors extends ThemeExtension<CoquinaColors> {
  const CoquinaColors({
    required this.brand,
    required this.onBrand,
    required this.amber,
    required this.amberContainer,
    required this.red,
    required this.redContainer,
    required this.gaugeGreen,
    required this.gaugeOrange,
    required this.gaugeRed,
    required this.tiles,
    required this.surfaceVariant,
    required this.dark,
  });

  final Color brand;
  final Color onBrand;

  /// Warnings only ("probably low", thaw reminders, duplicates).
  final Color amber;
  final Color amberContainer;

  /// "Out" level and sale prices.
  final Color red;
  final Color redContainer;

  /// Pantry gauge: 3 bars green, 2 orange, 1 red.
  final Color gaugeGreen;
  final Color gaugeOrange;
  final Color gaugeRed;

  /// Background tints for letter tiles / plan thumbnails (4, picked by a Java-compatible string hash later).
  final List<Color> tiles;

  /// Compose's `surfaceVariant`, which Flutter's ColorScheme no longer has.
  final Color surfaceVariant;

  final bool dark;

  static const CoquinaColors light = CoquinaColors(
    brand: brandColor,
    onBrand: onBrandColor,
    amber: Color(0xFF8A5A00),
    amberContainer: Color(0xFFF7E9CC),
    red: Color(0xFFA23B2E),
    redContainer: Color(0xFFF6DCD6),
    gaugeGreen: Color(0xFF2E7D32),
    gaugeOrange: Color(0xFFE07B00),
    gaugeRed: Color(0xFFC62828),
    tiles: <Color>[Color(0xFFFFF4F2), Color(0xFFFDE4E1), Color(0xFFF1EEEA), Color(0xFFEEF0F2)],
    surfaceVariant: Color(0xFFEEEAE6),
    dark: false,
  );

  static const CoquinaColors darkColors = CoquinaColors(
    brand: brandColor,
    onBrand: onBrandColor,
    amber: Color(0xFFE8C27A),
    amberContainer: Color(0xFF4A3B1E),
    red: Color(0xFFF0A49A),
    redContainer: Color(0xFF4A2A25),
    gaugeGreen: Color(0xFF81C784),
    gaugeOrange: Color(0xFFFFB74D),
    gaugeRed: Color(0xFFEF7A72),
    tiles: <Color>[Color(0xFF2C2221), Color(0xFF4A2420), Color(0xFF2E2B2A), Color(0xFF2E3236)],
    surfaceVariant: Color(0xFF33302F),
    dark: true,
  );

  /// The extra colours of the current theme.
  static CoquinaColors of(BuildContext context) {
    final CoquinaColors? colors = Theme.of(context).extension<CoquinaColors>();
    assert(colors != null, 'CoquinaColors missing: build the theme with coquinaTheme()');
    return colors ?? light;
  }

  @override
  CoquinaColors copyWith({
    Color? brand,
    Color? onBrand,
    Color? amber,
    Color? amberContainer,
    Color? red,
    Color? redContainer,
    Color? gaugeGreen,
    Color? gaugeOrange,
    Color? gaugeRed,
    List<Color>? tiles,
    Color? surfaceVariant,
    bool? dark,
  }) {
    return CoquinaColors(
      brand: brand ?? this.brand,
      onBrand: onBrand ?? this.onBrand,
      amber: amber ?? this.amber,
      amberContainer: amberContainer ?? this.amberContainer,
      red: red ?? this.red,
      redContainer: redContainer ?? this.redContainer,
      gaugeGreen: gaugeGreen ?? this.gaugeGreen,
      gaugeOrange: gaugeOrange ?? this.gaugeOrange,
      gaugeRed: gaugeRed ?? this.gaugeRed,
      tiles: tiles ?? this.tiles,
      surfaceVariant: surfaceVariant ?? this.surfaceVariant,
      dark: dark ?? this.dark,
    );
  }

  @override
  CoquinaColors lerp(ThemeExtension<CoquinaColors>? other, double t) {
    if (other is! CoquinaColors) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return CoquinaColors(
      brand: mix(brand, other.brand),
      onBrand: mix(onBrand, other.onBrand),
      amber: mix(amber, other.amber),
      amberContainer: mix(amberContainer, other.amberContainer),
      red: mix(red, other.red),
      redContainer: mix(redContainer, other.redContainer),
      gaugeGreen: mix(gaugeGreen, other.gaugeGreen),
      gaugeOrange: mix(gaugeOrange, other.gaugeOrange),
      gaugeRed: mix(gaugeRed, other.gaugeRed),
      tiles: <Color>[
        for (int i = 0; i < tiles.length; i++) mix(tiles[i], i < other.tiles.length ? other.tiles[i] : tiles[i]),
      ],
      surfaceVariant: mix(surfaceVariant, other.surfaceVariant),
      dark: t < 0.5 ? dark : other.dark,
    );
  }
}
