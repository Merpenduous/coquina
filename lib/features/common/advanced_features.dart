// Todd's change (1.0.15): "toggle off advanced feature button in settings". The Settings > Advanced features switch as
// a provider, so every screen with an AI button, prompt, banner or use count rebuilds when it flips. Off hides them;
// the gate (services/ai/advanced_features_gate.dart) also refuses any call, so a missed button still sends nothing.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../shell/providers.dart';

/// The switch, per phone (settings store key `advanced_features_enabled`, default on).
final StreamProvider<bool> advancedFeaturesProvider =
    StreamProvider<bool>((Ref ref) => ref.watch(dataProvider).settings.advancedFeaturesEnabled);

/// Is the switch on? Until the setting is read this answers on (the default); the gate checks the stored value itself
/// before anything is sent.
bool advancedFeaturesOn(WidgetRef ref) => ref.watch(advancedFeaturesProvider).value ?? true;

const String advancedSwitchLabel = 'Advanced features';
const String advancedSwitchOn = 'On: clean up, organize, simplify and read handwritten cards when you ask.';
const String advancedSwitchOff = 'Off: no advanced features anywhere, nothing is sent.';

/// The Settings switch (top of Settings > Advanced features).
class AdvancedFeaturesSwitch extends ConsumerWidget {
  const AdvancedFeaturesSwitch({super.key, this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool on = advancedFeaturesOn(ref);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    void flip(bool v) => unawaited(ref.read(dataProvider).settings.setAdvancedFeaturesEnabled(v));
    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => flip(!on) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(advancedSwitchLabel, style: theme.textTheme.labelLarge!.copyWith(color: scheme.onSurface)),
                    Text(on ? advancedSwitchOn : advancedSwitchOff,
                        style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(width: Spacing.md),
              Switch(value: on, onChanged: enabled ? flip : null),
            ],
          ),
        ),
      ),
    );
  }
}

/// [child] only while Advanced features are on; nothing at all while off.
class AdvancedOnly extends ConsumerWidget {
  const AdvancedOnly({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => advancedFeaturesOn(ref) ? child : const SizedBox.shrink();
}
