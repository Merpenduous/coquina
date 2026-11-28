// Todd's change (1.0.39): "give ability to turn advanced features off ... feature by feature". Each feature that can be
// switched off on its own in Settings, and the server kinds it sends. With a feature off its buttons are hidden and
// the gate (services/ai/advanced_features_gate.dart) refuses its kinds, so a missed button still sends nothing.
// Kinds not listed here (Ask, substitutes, meal ideas, learning an import format) follow only the main switch.
import 'cloud_contracts.dart';

enum AdvancedFeature {
  cleanUp('Clean up', 'Fixes spelling, capitals and messy lines.', <AiKind>{AiKind.tidy, AiKind.tidyBatch, AiKind.cleanUp}),
  organize('Organize', 'Suggests courses, tags and cuisine.', <AiKind>{AiKind.organize, AiKind.suggestTags}),
  simplify('Simplify and standardize', 'Fewer, shorter steps on a recipe.', <AiKind>{AiKind.simplify}),
  adapt('Adapt to my preferences', 'Swaps ingredients for what you eat, as a new copy.', <AiKind>{AiKind.adapt, AiKind.adaptSave}),
  snap('Snap a recipe', 'Reads a handwritten card or a cookbook page from a photo.', <AiKind>{AiKind.scan}),
  voice('Natural reading voice', 'Cook mode reads in a natural voice instead of the phone\'s.', <AiKind>{});

  const AdvancedFeature(this.label, this.note, this.kinds);

  final String label;
  final String note;
  final Set<AiKind> kinds;

  /// The stored form: names, comma separated (unknown names from a newer app are kept as they are, and ignored).
  static Set<AdvancedFeature> parse(String stored) => <AdvancedFeature>{
        for (final String n in stored.split(','))
          for (final AdvancedFeature f in AdvancedFeature.values)
            if (f.name == n.trim()) f,
      };

  static String encode(Set<AdvancedFeature> off) =>
      <String>[for (final AdvancedFeature f in AdvancedFeature.values) if (off.contains(f)) f.name].join(',');

  /// The feature a kind belongs to, or null (main switch only).
  static AdvancedFeature? of(AiKind kind) {
    for (final AdvancedFeature f in AdvancedFeature.values) {
      if (f.kinds.contains(kind)) return f;
    }
    return null;
  }
}
