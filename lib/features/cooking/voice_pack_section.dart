// Todd's change (1.0.22): Settings > Hands-free: the offline voice pack (voice_pack.dart). Download it (its size and
// "Wi-Fi recommended" said first) or remove it. Shown only where the app has one (Android).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../shell/providers.dart';
import 'voice_pack.dart';

const String voicePackTitle = 'Offline voice pack';

/// One line about the pack in [s].
String voicePackLine(VoicePackState s) => switch (s) {
      VoicePackMissing() => 'For hands-free on a phone with no speech recognizer. It only understands the hands-free '
          'commands and works without the internet. ${VoicePack.sizeLabel} download, Wi-Fi recommended.',
      VoicePackDownloading() => 'Downloading: ${voicePackProgress(s)}.',
      VoicePackUnpacking() => 'Setting it up...',
      VoicePackReady() => 'On this phone. Hands-free uses it when the phone has no speech recognizer.',
      VoicePackFailed(:final String message) => message,
    };

class VoicePackSection extends ConsumerWidget {
  const VoicePackSection({super.key, required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final VoicePack? pack = ref.watch(voicePackProvider);
    if (pack == null) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ValueListenableBuilder<VoicePackState>(
      valueListenable: pack.state,
      builder: (BuildContext context, VoicePackState s, _) {
        final bool busy = s is VoicePackDownloading || s is VoicePackUnpacking;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: const CategoryHeading('Hands-free')),
            const SizedBox(height: Spacing.lg),
            Text(voicePackTitle, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
            Text(voicePackLine(s), style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: Spacing.sm),
            if (s is VoicePackReady)
              OutlinePillButton(
                'Remove voice pack',
                icon: Icons.delete_outline_rounded,
                enabled: enabled,
                onPressed: () => unawaited(pack.remove()),
              )
            else
              OutlinePillButton(
                s is VoicePackFailed ? 'Try again' : 'Download (${VoicePack.sizeLabel})',
                icon: Icons.download_rounded,
                enabled: enabled && !busy,
                onPressed: () => unawaited(pack.download()),
              ),
          ],
        );
      },
    );
  }
}
