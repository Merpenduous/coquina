// Todd's change (1.0.39): Settings > Reading voice: the phone's own voice (free, works offline) or a natural voice.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/advanced_feature.dart';
import '../../services/voice/natural_voice.dart';
import '../common/advanced_features.dart';
import '../shell/providers.dart';

const String cookVoiceTitle = 'Reading voice';

const String cookVoiceNote = 'Cook mode reads steps out loud. A natural voice sounds like a person: the first read of '
    'each recipe uses 1 advanced feature use, and the rest of that recipe is free. It needs the internet, and the '
    "words are sent to Google to make the sound. When it can't, the phone's own voice reads.";

class CookVoiceSection extends ConsumerStatefulWidget {
  const CookVoiceSection({super.key, required this.enabled});

  final bool enabled;

  @override
  ConsumerState<CookVoiceSection> createState() => _CookVoiceSectionState();
}

class _CookVoiceSectionState extends ConsumerState<CookVoiceSection> {
  String? _voice;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(cloudServicesProvider).data.settings.cookVoice().then((String? v) {
      if (!mounted) return;
      setState(() {
        _voice = isNaturalVoice(v) ? v : null;
        _loaded = true;
      });
    }, onError: (Object _) {}));
  }

  Future<void> _pick(String? id) async {
    setState(() => _voice = id);
    await ref.read(cloudServicesProvider).data.settings.setCookVoice(id);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.read(cloudServicesProvider).naturalVoice == null || !featureOn(ref, AdvancedFeature.voice)) {
      return const SizedBox.shrink();
    }
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool on = widget.enabled && _loaded;
    return Column(
      key: const ValueKey<String>('cook-voice'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(cookVoiceTitle, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
        Text(cookVoiceNote, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: Spacing.sm),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: <Widget>[
            TogglePill(text: 'Phone voice', selected: _voice == null, onPressed: () {
                  if (on) unawaited(_pick(null));
                }),
            for (final NaturalVoiceOption v in naturalVoices)
              TogglePill(text: v.label, selected: _voice == v.id, onPressed: () {
                  if (on) unawaited(_pick(v.id));
                }),
          ],
        ),
      ],
    );
  }
}
