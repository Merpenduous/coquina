// Todd's change (1.0.6): hands-free Cook mode. "Can you listen while in the steps so I can say next step or step 3?
// Is it possible to ask read step 2 to me?" What was heard (the phone's own speech recognizer, on the device) becomes
// one of these commands; anything else is ignored, so kitchen chatter does nothing.
import 'package:meta/meta.dart';

sealed class VoiceCommand {
  const VoiceCommand();
}

/// "next", "next step", "go on"
final class VoiceNext extends VoiceCommand {
  const VoiceNext();
}

/// "back", "previous step", "go back"
final class VoiceBack extends VoiceCommand {
  const VoiceBack();
}

/// "step 3", "go to step three" (1-based, as on screen)
@immutable
final class VoiceGoTo extends VoiceCommand {
  const VoiceGoTo(this.step);
  final int step;

  @override
  bool operator ==(Object other) => other is VoiceGoTo && other.step == step;
  @override
  int get hashCode => step.hashCode;
  @override
  String toString() => 'VoiceGoTo($step)';
}

/// "read step 2" (step set) or "read it" / "read this step" / "repeat" (step null = the one on screen)
@immutable
final class VoiceRead extends VoiceCommand {
  const VoiceRead([this.step]);
  final int? step;

  @override
  bool operator ==(Object other) => other is VoiceRead && other.step == step;
  @override
  int get hashCode => step.hashCode;
  @override
  String toString() => 'VoiceRead($step)';
}

/// "stop", "quiet", "be quiet", "pause" (1.0.26): stops reading aloud.
final class VoiceQuiet extends VoiceCommand {
  const VoiceQuiet();
}

/// Todd's change (1.0.26): "start timer" / "start the timer": the first time on the step on screen.
final class VoiceStartTimer extends VoiceCommand {
  const VoiceStartTimer();
}

/// Todd's change (1.0.26): "stop timer" / "cancel the timer": the newest running timer.
final class VoiceStopTimer extends VoiceCommand {
  const VoiceStopTimer();
}

/// Todd's change (1.0.26): "ingredients" / "read the ingredients": reads the ingredient list aloud.
final class VoiceIngredients extends VoiceCommand {
  const VoiceIngredients();
}

abstract final class VoiceCommands {
  static const Map<String, int> _words = <String, int>{
    'one': 1, 'won': 1, 'first': 1, //
    'two': 2, 'to': 2, 'too': 2, 'second': 2,
    'three': 3, 'third': 3, 'tree': 3,
    'four': 4, 'for': 4, 'fourth': 4,
    'five': 5, 'fifth': 5,
    'six': 6, 'sixth': 6,
    'seven': 7, 'seventh': 7,
    'eight': 8, 'ate': 8, 'eighth': 8,
    'nine': 9, 'ninth': 9,
    'ten': 10, 'tenth': 10,
    'eleven': 11, 'eleventh': 11,
    'twelve': 12, 'twelfth': 12,
    'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18,
    'nineteen': 19, 'twenty': 20,
  };

  static int? _number(String w) {
    final int? n = int.tryParse(w.replaceAll(RegExp(r'(st|nd|rd|th)$'), ''));
    return n ?? _words[w];
  }

  /// The step number right after "step" in [words], or null.
  static int? _stepNumber(List<String> words) {
    for (int i = 0; i < words.length - 1; i++) {
      if (words[i] == 'step' || words[i] == 'steps' || words[i] == 'number') {
        final int? n = _number(words[i + 1]);
        if (n != null && n > 0) return n;
      }
    }
    return null;
  }

  /// One recognizer result (it may offer several guesses; the first that is a command wins: see [parseAny]).
  static VoiceCommand? parse(String heard) {
    final List<String> w = heard
        .toLowerCase()
        .replaceAll(RegExp(r"[^a-z0-9' ]"), ' ')
        .split(RegExp(r'\s+'))
        .where((String s) => s.isNotEmpty)
        .toList();
    if (w.isEmpty) return null;
    final Set<String> set = w.toSet();
    final int? n = _stepNumber(w);
    // Todd's change (1.0.26): timers and the ingredient list come first ("stop the timer" is not "stop reading",
    // "read the ingredients" is not "read the step").
    if (set.contains('timer') || set.contains('timers')) {
      if (set.contains('stop') || set.contains('cancel') || set.contains('end')) return const VoiceStopTimer();
      if (set.contains('start') || set.contains('set') || set.contains('begin')) return const VoiceStartTimer();
      return null;
    }
    if (set.contains('ingredients') || set.contains('ingredient')) return const VoiceIngredients();
    if (set.contains('pause')) return const VoiceQuiet();
    if (set.contains('read') || set.contains('repeat') || set.contains('say') || set.contains('again')) {
      return VoiceRead(n);
    }
    if (set.contains('stop') || set.contains('quiet') || set.contains('shush') || set.contains('silence')) {
      return const VoiceQuiet();
    }
    if (n != null) return VoiceGoTo(n);
    if (set.contains('next') || (set.contains('go') && set.contains('on')) || set.contains('forward')) {
      return const VoiceNext();
    }
    if (set.contains('back') || set.contains('previous') || set.contains('last')) return const VoiceBack();
    return null;
  }

  /// Todd's change (1.0.22): every phrase the offline engine (Vosk, for phones with no speech recognizer) may hear.
  /// It only ever picks one of these (or "[unk]"), so kitchen chatter still does nothing. Each one parses to a command.
  static List<String> phrases() {
    const List<String> numbers = <String>[
      'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', //
      'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen', 'twenty',
    ];
    return <String>[
      'next', 'next step', 'go on', 'forward', //
      'back', 'go back', 'previous', 'previous step', 'last step',
      'read it', 'read this step', 'read the step', 'repeat', 'repeat that', 'say it again', 'again', 'read again',
      'stop', 'quiet', 'be quiet', 'silence', 'pause',
      // Todd's change (1.0.26): "Listen for specific commands".
      'start timer', 'start the timer', 'set timer', 'set a timer', 'stop timer', 'stop the timer', 'cancel timer',
      'cancel the timer', 'ingredients', 'read the ingredients', 'read ingredients',
      for (final String n in numbers) ...<String>['step $n', 'go to step $n', 'read step $n'],
    ];
  }

  static VoiceCommand? parseAny(Iterable<String> guesses) {
    for (final String g in guesses) {
      final VoiceCommand? c = parse(g);
      if (c != null) return c;
    }
    return null;
  }
}
