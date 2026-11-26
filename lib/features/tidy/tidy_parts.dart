// Port of ui/tidy/TidyParts.kt: the shared frame, cards, price line and before / after rows of the Tidy up screens.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../services/ai/ai_quota_line.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/tidy/tidy_ai.dart';
import '../../services/tidy/tidy_repository.dart';

const String tidySignIn = 'Sign in to use advanced features.';
const String tidyOffline = "Can't reach advanced features right now. Connect to the internet and try again.";
const String tidyNoneLeft = 'You have no advanced feature uses left for now.';
const String tidyNotOn = "This isn't switched on yet.";

String uses(int n) => n == 1 ? '1 advanced feature use' : '$n advanced feature uses';
String recipeCount(int n) => n == 1 ? '1 recipe' : '$n recipes';

/// Paper, the sub-screen bar, then [children] (Kotlin TidyScaffold's ColumnScope content).
class TidyScaffold extends StatelessWidget {
  const TidyScaffold({super.key, required this.title, required this.onBack, required this.children});

  final String title;
  final VoidCallback onBack;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[SubTopBar(title: title, onNav: onBack), ...children],
          ),
        ),
      );
}

class TidyCard extends StatelessWidget {
  const TidyCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: Spacing.xs),
            children[i],
          ],
        ],
      ),
    );
  }
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

/// Kotlin `Arrangement.spacedBy(gap)` for a list of children.
List<Widget> spaced(List<Widget> children, double gap) => <Widget>[
      for (int i = 0; i < children.length; i++) ...<Widget>[
        if (i > 0) SizedBox(height: gap),
        children[i],
      ],
    ];

/// The price before anything runs: how many AI uses this takes, how many are left, and what stands in the way.
class AiCost extends StatelessWidget {
  const AiCost({super.key, required this.readiness, required this.needed, required this.onRetry, required this.onSignIn});

  final AiReadiness? readiness;
  final int needed;
  final VoidCallback onRetry;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final AiReadiness? r = readiness;
    final List<Widget> children = switch (r) {
      null => <Widget>[const Muted('Checking how many advanced feature uses you have…')],
      AiReadinessSignedOut() => _problem(tidySignIn, 'Sign in', onSignIn),
      AiReadinessOffline() => _problem(tidyOffline, 'Try again', onRetry),
      AiReadinessNotOnYet() => _problem(tidyNotOn, 'Try again', onRetry),
      AiReadinessReady() => () {
          final int left = r.usesLeft;
          final String text = left <= 0
              ? tidyNoneLeft
              : needed == 0
                  ? 'Pick some recipes first.'
                  : needed > left
                      ? 'All of these would take ${uses(needed)}. You have ${uses(left)} left, so it will stop after that many.'
                      : '';
          return <Widget>[
            NoteCard(
              icon: Icons.auto_awesome_rounded,
              bold: needed > 0 ? priceOf(r, needed) : '',
              text: text,
              tone: needed > left || left <= 0 ? NoteTone.warn : NoteTone.good,
            ),
            Muted(aiQuotaLabel(r.quota)),
          ];
        }(),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, Spacing.sm));
  }

  static List<Widget> _problem(String text, String button, VoidCallback onPressed) => <Widget>[
        NoteCard(icon: Icons.error_outline_rounded, bold: '', text: text, tone: NoteTone.warn),
        Align(alignment: Alignment.centerLeft, child: OutlinePillButton(button, onPressed: onPressed)),
      ];
}

/// "Uses 3 AI helps." When fewer are left, it can't spend more than those.
String priceOf(AiReadiness? readiness, int needed) {
  final int left = readiness is AiReadinessReady ? readiness.usesLeft : needed;
  return left >= 1 && left < needed ? 'Uses up to ${uses(left)}.' : 'Uses ${uses(needed)}.';
}

/// [AiCost] lets a run start.
bool canRun(AiReadiness? readiness, int needed) => readiness is AiReadinessReady && readiness.usesLeft > 0 && needed > 0;

/// After a run ended early. The server's own words, except where they'd point at the wrong thing.
class StoppedNote extends StatelessWidget {
  const StoppedNote({super.key, required this.stopped, required this.used, required this.results});

  final String? stopped;
  final int used;
  final int results;

  @override
  Widget build(BuildContext context) {
    final String? s = stopped;
    if (s == null) return const SizedBox.shrink();
    final String text = s == FunctionsAiGateway.notOnYetMessage && used > 0 ? tidyNotOn : s;
    return NoteCard(
      icon: Icons.error_outline_rounded,
      bold: 'Stopped early.',
      text: results > 0 ? '$text What came back so far is below.' : text,
      tone: NoteTone.warn,
    );
  }
}

class SkippedList extends StatelessWidget {
  const SkippedList(this.skipped, {super.key});

  final List<(String, String)> skipped;

  @override
  Widget build(BuildContext context) {
    if (skipped.isEmpty) return const SizedBox.shrink();
    return TidyCard(
      children: <Widget>[
        Text('Left as they were',
            style: Theme.of(context).textTheme.labelLarge!.copyWith(color: Theme.of(context).colorScheme.onSurface)),
        for (final (String title, String why) in skipped) Muted('$title: $why'),
      ],
    );
  }
}

/// What an Apply did, with Undo for all of it.
class AppliedCard extends StatelessWidget {
  const AppliedCard({super.key, required this.done, required this.result, required this.undone, required this.onUndo});

  final String done;
  final ApplyResult result;
  final UndoResult? undone;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: spaced(<Widget>[
          NoteCard(
            icon: Icons.check_circle_rounded,
            bold: undone != null ? 'Undone.' : done,
            text: undone == null ? '' : undoText(undone!),
          ),
          if (result.stale.isNotEmpty)
            NoteCard(
              icon: Icons.error_outline_rounded,
              bold: 'Left alone:',
              text: '${result.stale.join(', ')}. Changed since you looked, so nothing was overwritten.',
              tone: NoteTone.warn,
            ),
          if (result.batchId != null && undone == null)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinePillButton('Undo all of it', onPressed: onUndo, icon: Icons.undo_rounded),
            ),
        ], Spacing.sm),
      );
}

String undoText(UndoResult r) {
  if (r.leftAlone == 0) return 'Everything is back as it was.';
  if (r.restored == 0) return 'It was changed again since, so it was left as it is now.';
  return "Put back what hadn't changed since. ${r.leftAlone} left as they are now.";
}

/// Two lines: what it says now and what it would say.
class BeforeAfter extends StatelessWidget {
  const BeforeAfter({super.key, required this.before, required this.after});

  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    Widget row(String label, Color labelColor, String value, Color valueColor) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(label, style: text.labelSmall!.copyWith(color: labelColor)),
            const SizedBox(width: Spacing.sm),
            Expanded(
              child: Text(value.trim().isEmpty ? '(none)' : value, style: text.bodySmall!.copyWith(color: valueColor)),
            ),
          ],
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xxs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          row('Now', scheme.onSurfaceVariant, before, scheme.onSurfaceVariant),
          row('New', scheme.primary, after, scheme.onSurface),
        ],
      ),
    );
  }
}
