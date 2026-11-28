// Todd's barcode pantry (2026-11-28 05:18Z): a scanned product goes in the pantry with its exact package amount from
// Open Food Facts (product_quantity + product_quantity_unit, never a guess), and cooking then takes what a recipe used
// from it, so the gauge knows when a bag or bottle is running low.
//
// The size lives in the item's note as "500 g pack" (first thing in the note). That needs no new column in recipe.db
// (a schema bump would lock older builds out of the file), syncs like any note to every phone and the web, reads fine
// on older apps, and the person can fix or remove it by editing the note.
import '../model/models.dart';
import '../units/units.dart' show Fractions, UnitConverter;

final class PantryPackage {
  const PantryPackage(this.amount, this.unit);

  /// How much a full package holds, in [unit] (weight or volume only).
  final double amount;
  final MeasureUnit unit;

  /// Open Food Facts' own numbers: [quantity] is product_quantity (a number, or a number in a string), [unit] is
  /// product_quantity_unit ("g", "ml", "cl", "kg", "l", "oz", "lb", "fl oz"). Anything else is null: no package
  /// amount rather than a wrong one.
  static PantryPackage? fromOpenFoodFacts(Object? quantity, Object? unit) {
    final double? q = switch (quantity) {
      final num n => n.toDouble(),
      final String s => double.tryParse(s.trim()),
      _ => null,
    };
    if (q == null || !q.isFinite || q <= 0 || unit is! String) return null;
    final String u = unit.trim().toLowerCase();
    if (u == 'cl') return PantryPackage(q * 10, MeasureUnit.ml);
    return of(q, UnitConverter.parseUnit(u));
  }

  static PantryPackage? of(double amount, MeasureUnit? unit) {
    if (unit == null || !(unit.kind == UnitKind.weight || unit.kind == UnitKind.volume)) return null;
    if (!amount.isFinite || amount <= 0) return null;
    return PantryPackage(amount, unit);
  }

  static final RegExp _noteRx = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*([a-zA-Z][a-zA-Z .]*?)\s+pack\b', caseSensitive: false);

  /// The package size at the start of [note] ("500 g pack", "1.5 l pack · use by Thu"), or null.
  static PantryPackage? inNote(String? note) {
    if (note == null) return null;
    final RegExpMatch? m = _noteRx.firstMatch(note);
    if (m == null) return null;
    return of(double.parse(m.group(1)!), UnitConverter.parseUnit(m.group(2)!));
  }

  static final RegExp _typedRx = RegExp(r'^\s*(\d+(?:[.,]\d+)?)\s*([a-zA-Z][a-zA-Z .]*?)\s*(?:pack)?\s*$', caseSensitive: false);

  /// What a person typed in the Package size box ("500 g", "1,5 l", "16 oz"), or null when it doesn't read.
  static PantryPackage? typed(String text) {
    final RegExpMatch? m = _typedRx.firstMatch(text);
    if (m == null) return null;
    final double? q = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    final String u = m.group(2)!.trim().toLowerCase();
    if (q == null) return null;
    if (u == 'cl') return of(q * 10, MeasureUnit.ml);
    return of(q, UnitConverter.parseUnit(u));
  }

  /// "500 g" (what the Package size box shows).
  String get amountText => '${Fractions.decimal(amount)} ${UnitConverter.label(unit, amount > 1)}';

  /// [note] without a package size at its start (null when nothing else is left).
  static String? noteWithout(String? note) {
    if (note == null) return null;
    if (inNote(note) == null) return note;
    final String rest = note.replaceFirst(_noteRx, '').replaceFirst(RegExp(r'^\s*[·,;-]?\s*'), '').trim();
    return rest.isEmpty ? null : rest;
  }

  /// "500 g pack".
  String get label => '$amountText pack';

  /// [note] with this size first (an older size there is replaced; the rest of the note is kept).
  String noteWith(String? note) {
    final String rest = (note ?? '').replaceFirst(_noteRx, '').replaceFirst(RegExp(r'^\s*[·,;-]?\s*'), '').trim();
    return rest.isEmpty ? label : '$label · $rest';
  }

  /// How much of a full package [ing] takes (already scaled by [factor]): 0.25 = a quarter of the pack. Null when the
  /// amounts don't compare exactly (no amount, a count, weight against volume).
  double? shareUsedBy(Ingredient ing, {double factor = 1.0}) {
    final Amount? a = ing.amount;
    final MeasureUnit? u = ing.unit;
    if (a == null || u == null || u.kind != unit.kind) return null;
    final double f = factor.isFinite && factor > 0 ? factor : 1.0;
    final double qty = (a.min + (a.max ?? a.min)) / 2.0 * f;
    if (!qty.isFinite || qty <= 0) return null;
    return qty * UnitConverter.baseFactor(u) / (amount * UnitConverter.baseFactor(unit));
  }

  @override
  bool operator ==(Object other) => other is PantryPackage && other.amount == amount && other.unit == unit;

  @override
  int get hashCode => Object.hash(amount, unit);

  @override
  String toString() => 'PantryPackage($label)';
}
