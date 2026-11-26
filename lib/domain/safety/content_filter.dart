// 1.0.13 store readiness (Play UGC policy, App Store 1.2 "a method for filtering objectionable material"): a simple
// word filter run on the phone before an idea, a group name or any other text other people will see is posted.
// It is deliberately small and plain: whole words (and their endings for the strongest ones), letters and digits only,
// common look-alike digits read as letters ("sh1t"). Reports and blocking catch what it misses; it is not a moderator.
//
// Kitchen words are safe on purpose: "cock-a-leekie", "spotted dick", "rapeseed", "faggots and peas" (the British
// dish), "shitake" and "retard the dough" are kitchen talk in a recipe app, so the ambiguous words below only match
// on their own and the dish names are allowed first ("retard" is not listed at all).
abstract final class ContentFilter {
  /// Match as the start of a word ("fucking", "shitty").
  static const List<String> _stems = <String>[
    'fuck', 'shit', 'cunt', 'motherf', 'nigger', 'nigga', 'kike', 'wetback', 'tranny', 'whore', 'slut',
    'bitch', 'porn', 'asshole', 'bullshit',
  ];

  /// Match only as the whole word.
  static const List<String> _words = <String>[
    'dick', 'dicks', 'cock', 'cocks', 'pussy', 'fag', 'fags', 'faggot', 'spic', 'chink', 'rape', 'raped', 'rapist',
    'nazi', 'kys', 'bastard', 'twat', 'wank', 'wanker', 'dildo', 'cum', 'jizz', 'tits', 'boobs', 'nude', 'nudes',
  ];

  /// Food (and other ordinary) phrases containing a word above; taken out before checking.
  static const List<String> _allowed = <String>[
    'spotted dick', 'cock a leekie', 'cockaleekie', 'cock-a-leekie', 'faggots and peas', 'rapeseed', 'rape seed',
    'cumin', 'cumberland', 'cucumber', 'shitake', 'shittake',
  ];

  static const Map<String, String> _lookAlike = <String, String>{
    '0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't', '@': 'a', r'$': 's', '!': 'i',
  };

  static final RegExp _nonWord = RegExp(r'[^a-z0-9]+');

  /// Lower case, look-alikes read as letters, everything else a single space.
  static String normalize(String text) {
    final StringBuffer b = StringBuffer();
    for (final int rune in text.toLowerCase().runes) {
      final String c = String.fromCharCode(rune);
      b.write(_lookAlike[c] ?? c);
    }
    return ' ${b.toString().replaceAll(_nonWord, ' ').trim()} ';
  }

  /// True when [text] holds a word the filter refuses.
  static bool flags(String text) {
    String s = normalize(text);
    for (final String ok in _allowed) {
      s = s.replaceAll(normalize(ok), ' ');
    }
    for (final String w in s.split(' ')) {
      if (w.isEmpty) continue;
      if (_words.contains(w)) return true;
      for (final String stem in _stems) {
        if (w.startsWith(stem)) return true;
      }
    }
    return false;
  }

  /// What the app says when [flags] is true.
  static const String message =
      "That has words Coquina doesn't allow in things other people see. Please reword it.";
}
