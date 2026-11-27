// 1.0.13 store readiness (App Store 5.1.2(i)): the one-time sheet before a person's first advanced feature. It names the
// AI provider and says what is sent; "Not now" sends nothing. Shown by AiGate (services/ai/ai_gate.dart) through the
// hook app.dart installs, so every advanced feature (Simplify, Clean up, Organize, Snap, Learn this layout) gets it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../services/billing/packs.dart';
import '../shell/providers.dart';
import 'legal_links.dart';

const String aiConsentTitle = 'Before you use Advanced features';
const String aiConsentProvider = 'Advanced features use Claude, an AI service from Anthropic.';
const String aiConsentSent =
    'To make each answer, the recipe text you are working on, and any photos you choose, are sent through '
    "Coquina's server to Anthropic.";
const String aiConsentTraining = 'Anthropic does not use them to train its AI models.';
const String aiConsentAsk = 'Nothing is sent until you tap Allow. You can change your mind by not using these features.';
const String aiConsentAllow = 'Allow';
const String aiConsentNotNow = 'Not now';

/// True = Allow. Dismissing the sheet counts as Not now.
Future<bool> showAiConsentSheet(BuildContext context) async {
  final bool? yes = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => const AiConsentSheet(),
  );
  return yes ?? false;
}

class AiConsentSheet extends ConsumerWidget {
  const AiConsentSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    Widget line(IconData icon, String s) => Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 20, color: scheme.primary)),
              const SizedBox(width: Spacing.md),
              Expanded(child: Text(s, style: text.bodyMedium!.copyWith(color: scheme.onSurface))),
            ],
          ),
        );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: Text(aiConsentTitle, style: text.headlineSmall)),
            const SizedBox(height: Spacing.md),
            line(Icons.auto_awesome_rounded, aiConsentProvider),
            line(Icons.upload_rounded, aiConsentSent),
            line(Icons.school_outlined, aiConsentTraining),
            line(Icons.front_hand_outlined, aiConsentAsk),
            // Todd's change (1.0.27): why Advanced features are paid for, and that there is no subscription.
            line(Icons.savings_outlined, packsWhy),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => ref.read(platformActionsProvider).openUrl(LegalLinks.privacy),
                child: Text('Read the privacy policy', style: text.labelLarge),
              ),
            ),
            const SizedBox(height: Spacing.sm),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: Spacing.sm,
              overflowAlignment: OverflowBarAlignment.end,
              children: <Widget>[
                TextButton(
                  key: const ValueKey<String>('ai-consent-not-now'),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(aiConsentNotNow, style: text.labelLarge),
                ),
                FilledButton(
                  key: const ValueKey<String>('ai-consent-allow'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(aiConsentAllow, style: text.labelLarge!.copyWith(color: scheme.onPrimary)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
