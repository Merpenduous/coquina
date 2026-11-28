// Todd's change (1.0.15): "toggle off advanced feature button in settings". The Settings > Advanced features switch as
// a provider, so every screen with an AI button, prompt, banner or use count rebuilds when it flips. Off hides them;
// the gate (services/ai/advanced_features_gate.dart) also refuses any call, so a missed button still sends nothing.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../domain/family/family.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/advanced_feature.dart';
import '../shell/providers.dart';

/// The switch, per phone (settings store key `advanced_features_enabled`, default on).
final StreamProvider<bool> phoneAdvancedProvider =
    StreamProvider<bool>((Ref ref) => ref.watch(dataProvider).settings.advancedFeaturesEnabled);

/// Todd's change (1.0.39): "For the whole family": true while the family this phone is in has switched advanced
/// features off for every member (families/{fid}.advancedOff).
final StreamProvider<bool> familyAdvancedOffProvider = StreamProvider<bool>((Ref ref) {
  final StateFlow<Family?>? family = ref.watch(cloudServicesProvider).family?.family;
  if (family == null) return Stream<bool>.value(false);
  return family.stream.map((Family? f) => f?.advancedOff ?? false).distinct();
});

/// Advanced features are on: this phone's switch, unless the family switched them off for everyone.
final Provider<AsyncValue<bool>> advancedFeaturesProvider = Provider<AsyncValue<bool>>((Ref ref) {
  final AsyncValue<bool> phone = ref.watch(phoneAdvancedProvider);
  final bool familyOff = ref.watch(familyAdvancedOffProvider).value ?? false;
  return familyOff ? const AsyncValue<bool>.data(false) : phone;
});

/// Is the switch on? Until the setting is read this answers OFF, so nothing advanced flashes up for a phone that switched
/// them off (feedback cr5is5EEjjb8iBdOudaW: "When advanced features are turned off, don't show them"). The default
/// itself is still on: the first read answers true for a phone that never changed it. The gate checks the stored
/// value itself before anything is sent.
bool advancedFeaturesOn(WidgetRef ref) => ref.watch(advancedFeaturesProvider).value ?? false;

/// Todd's change (1.0.39): the features switched off one by one in Settings.
final StreamProvider<Set<AdvancedFeature>> advancedOffProvider = StreamProvider<Set<AdvancedFeature>>(
    (Ref ref) => ref.watch(dataProvider).settings.advancedOff.map(AdvancedFeature.parse));

/// Is [feature] on: the main switch on and this feature not switched off?
/// Hidden until both settings are read (see [advancedFeaturesOn]).
bool featureOn(WidgetRef ref, AdvancedFeature feature) {
  final bool on = advancedFeaturesOn(ref);
  final Set<AdvancedFeature>? off = ref.watch(advancedOffProvider).value;
  return on && off != null && !off.contains(feature);
}

/// One switch per feature, under the main one (shown while the main switch is on).
class AdvancedFeatureSwitches extends ConsumerWidget {
  const AdvancedFeatureSwitches({super.key, this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!advancedFeaturesOn(ref)) return const SizedBox.shrink();
    final Set<AdvancedFeature> off = ref.watch(advancedOffProvider).value ?? const <AdvancedFeature>{};
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    void flip(AdvancedFeature f, bool on) {
      final Set<AdvancedFeature> next = <AdvancedFeature>{...off};
      on ? next.remove(f) : next.add(f);
      unawaited(ref.read(dataProvider).settings.setAdvancedOff(AdvancedFeature.encode(next)));
    }

    return Padding(
      key: const ValueKey<String>('advanced-feature-switches'),
      padding: const EdgeInsetsDirectional.only(start: Spacing.lg),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final AdvancedFeature f in AdvancedFeature.values)
          MergeSemantics(
            child: InkWell(
              key: ValueKey<String>('advanced-${f.name}'),
              onTap: enabled ? () => flip(f, off.contains(f)) : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(f.label, style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface)),
                          Text(f.note, style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    const SizedBox(width: Spacing.md),
                    Switch(value: !off.contains(f), onChanged: enabled ? (bool v) => flip(f, v) : null),
                  ],
                ),
              ),
            ),
          ),
      ],
    ));
  }
}

const String advancedSwitchLabel = 'Advanced features';
const String advancedSwitchOn = 'On: clean up, organize, simplify and read handwritten cards when you ask.';
const String advancedSwitchOff = 'Off: no advanced features anywhere, nothing is sent.';
const String advancedFamilyOff = 'Off for the whole family. A family member can turn them back on in Family.';

/// The Settings switch (top of Settings > Advanced features).
class AdvancedFeaturesSwitch extends ConsumerWidget {
  const AdvancedFeaturesSwitch({super.key, this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Todd's change (1.0.39): this phone's own switch; while the family has them off it can't be turned on here.
    final bool familyOff = ref.watch(familyAdvancedOffProvider).value ?? false;
    final bool on = !familyOff && (ref.watch(phoneAdvancedProvider).value ?? true);
    final bool enabled = this.enabled && !familyOff;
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
                    Text(familyOff ? advancedFamilyOff : on ? advancedSwitchOn : advancedSwitchOff,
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
