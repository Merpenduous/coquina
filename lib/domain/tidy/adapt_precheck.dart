// Todd's change (1.0.22): "make it so people aren't wasting money". Before any advanced feature use, a cheap check on
// the phone flags the obvious no-gos, e.g. "No dairy" on a cheesecake, "No eggs" on a meringue, "Vegetarian swap" on a
// steak. The screen then asks "Probably not adaptable. Try anyway?"; nothing is sent and nothing is charged for it.
//
// Deliberately conservative: only a dish whose TITLE names the thing the preference takes out (or, for dairy, a recipe
// where most ingredient lines are dairy). Anything else goes to the server, whose own verdict ("not") also costs
// nothing.
import '../kotlin_compat.dart';
import '../model/models.dart';

abstract final class AdaptPreCheck {
  static final RegExp _noDairy = RegExp(r'\bdairy\b|\bno (?:milk|cheese|cream|butter)\b|\blactose\b');
  static final RegExp _noEggs = RegExp(r'\beggs?\b');
  static final RegExp _noMeat = RegExp(r'\bvegetarian\b|\bvegan\b|\bmeatless\b|\bno meat\b|\bwithout meat\b');

  static final RegExp _dairyDish = RegExp(r'\b(?:cheesecake|cheese|cheesy|queso|fondue|alfredo|ricotta|mascarpone'
      r'|paneer|custard|panna cotta|ice cream|gelato|buttercream|butter cookies?|shortbread|milkshake|tres leches'
      r'|bechamel|cream cheese|whipped cream|creme brulee)\b');
  static final RegExp _dairyLine = RegExp(r'\b(?:milk|cream|cheese|cheddar|parmesan|mozzarella|butter|yogurt|yoghurt'
      r'|ricotta|mascarpone|buttermilk|ghee)\b');
  static final RegExp _eggDish = RegExp(r'\b(?:meringues?|custard|souffle|quiche|frittata|omelet|omelette|flan|pavlova'
      r'|eggs?|creme brulee|eggnog|angel food)\b');
  static final RegExp _meatDish = RegExp(r'\b(?:steaks?|brisket|ribs|pork chops?|roast beef|prime rib|meatloaf'
      r'|meatballs?|pulled pork|roast chicken|fried chicken|chicken wings|rack of lamb|lamb chops?|roast turkey'
      r'|pot roast|bacon|beef jerky|carnitas|pork belly|baked ham|glazed ham)\b');

  /// The first preference that obviously cannot be met for [recipe], or null (send it to the server).
  static String? flag(Recipe recipe, List<String> preferences) {
    final String title = _plain(recipe.title);
    for (final String p in preferences) {
      final String pref = _plain(p);
      // "Use chicken instead of beef" names a swap, not a removal: never flagged here.
      if (pref.contains('instead')) continue;
      if (_noDairy.hasMatch(pref) && (_dairyDish.hasMatch(title) || _mostlyDairy(recipe))) return p;
      if (pref.startsWith('no ') && _noEggs.hasMatch(pref) && _eggDish.hasMatch(title)) return p;
      if (_noMeat.hasMatch(pref) && _meatDish.hasMatch(title)) return p;
    }
    return null;
  }

  /// At least 3 ingredient lines and most of them dairy.
  static bool _mostlyDairy(Recipe recipe) {
    final List<String> lines = <String>[for (final Ingredient i in recipe.ingredients) _plain(i.raw)];
    if (lines.length < 3) return false;
    return lines.where(_dairyLine.hasMatch).length * 2 > lines.length;
  }

  /// Lower case, accents off the few letters recipe titles use, dashes and spaces as one space.
  static String _plain(String s) {
    String t = s.kotlinLowercase();
    const Map<String, String> accents = <String, String>{
      'é': 'e', 'è': 'e', 'ê': 'e', 'û': 'u', 'ù': 'u', 'â': 'a', 'à': 'a', 'î': 'i', 'ô': 'o', 'ç': 'c', //
    };
    accents.forEach((String a, String b) => t = t.replaceAll(a, b));
    return t.replaceAll(RegExp(r'[-‐‑–\s]+'), ' ').kotlinTrim();
  }
}
