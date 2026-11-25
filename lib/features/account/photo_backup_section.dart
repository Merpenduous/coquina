// Port of ui/account/PhotoBackupSection.kt: Settings > Photo backup (one progress line, two switches) and the
// once-per-phone notice on the Recipes tab before the first upload ever.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/photo_backup.dart';
import '../../services/cloud_services.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';

const String photosOnThisPhone = "Photos you add are stored on this phone only and aren't backed up yet.";
const String photoBackupNotOn = "Photo backup isn't switched on yet.";
const String photoBackupSwitch = 'Back up my photos';
const String photoBackupAnyNetwork = 'Also use mobile data';
const String photoBackupWhat =
    'Smaller copies of your own photos are kept in your private account storage (Google Firebase, United States), with '
    "location data removed. Only you can see them: groups can't. Website photos and the sample photos are never uploaded. "
    'A photo you replace, or a recipe you delete, leaves the backup about 30 days later. '
    'Switching this off keeps what is already backed up.';
const String photoBackupNoticeTitle = 'Back up your photos?';

/// Kotlin `PhotoBackupStatus.lines(anyNetwork)`.
List<String> photoBackupLines(PhotoBackupStatus s, bool anyNetwork) {
  final List<String> out = <String>[];
  final String n = '${s.done} of ${s.total} photo${s.total == 1 ? '' : 's'} backed up';
  switch (s.state) {
    case PhotoBackupState.signedOut:
      out
        ..add(photosOnThisPhone)
        ..add('Sign in to back up your own photos.');
    case PhotoBackupState.notAvailable:
      out
        ..add(photoBackupNotOn)
        ..add(s.done == 0 ? photosOnThisPhone : '$n.');
    case PhotoBackupState.off:
      out.add(s.done == 0
          ? 'Photo backup is off. Photos you add are stored on this phone only.'
          : 'Photo backup is off. $n; new photos stay on this phone only.');
    case PhotoBackupState.running:
      out.add('$n.');
    case PhotoBackupState.waiting:
      out.add('$n. ${anyNetwork ? "The rest go when you're online." : 'The rest wait for Wi-Fi.'}');
    case PhotoBackupState.done:
      out.add(s.total == 0 ? 'No photos to back up yet.' : '$n.');
  }
  if (s.unreadable > 0 && s.state != PhotoBackupState.signedOut) {
    out.add(s.unreadable == 1
        ? "1 photo can't be read, so it isn't backed up."
        : "${s.unreadable} photos can't be read, so they aren't backed up.");
  }
  return out;
}

/// Once per phone, before the first upload ever: people who signed in before photo backup existed never read about
/// it. Needs an answer (no dismiss); nothing is uploaded before it.
class PhotoBackupNotice extends ConsumerStatefulWidget {
  const PhotoBackupNotice({super.key});

  @override
  ConsumerState<PhotoBackupNotice> createState() => _PhotoBackupNoticeState();
}

class _PhotoBackupNoticeState extends ConsumerState<PhotoBackupNotice> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  StreamSubscription<PhotoBackupStatus>? _sub;
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _sub = _cloud.photoBackup.status.stream.listen((_) => _check());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _check() async {
    if (!mounted || _showing || !_cloud.photoBackup.status.value.ask) return;
    _showing = true;
    final TextTheme t = Theme.of(context).textTheme;
    final bool? on = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(photoBackupNoticeTitle, style: t.headlineSmall),
          content: SingleChildScrollView(
            child: Text('$photoBackupWhat It waits for Wi-Fi, and you can change it in Settings.', style: t.bodyMedium),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Not now')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Back up')),
          ],
        ),
      ),
    );
    if (on != null) await _cloud.photoBackup.setOn(on);
    _showing = false;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Settings > Photo backup: one progress line and two switches. Quiet while Storage isn't set up.
class PhotoBackupSection extends ConsumerStatefulWidget {
  const PhotoBackupSection({super.key, required this.enabled});

  final bool enabled;

  @override
  ConsumerState<PhotoBackupSection> createState() => _PhotoBackupSectionState();
}

class _PhotoBackupSectionState extends ConsumerState<PhotoBackupSection> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<bool> _on = _cloud.data.settings.photoBackupOn;
  late final Stream<bool> _any = _cloud.data.settings.photoBackupAnyNetwork;
  StreamSubscription<AuthUser?>? _user;

  @override
  void initState() {
    super.initState();
    // Kotlin LaunchedEffect(user) { refresh() }: once now, and again whenever sign-in changes.
    unawaited(_cloud.photoBackup.refresh());
    _user = _cloud.auth.signedInUser.stream.listen((_) => unawaited(_cloud.photoBackup.refresh()));
  }

  @override
  void dispose() {
    unawaited(_user?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    Widget quiet(String s) => Text(s, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant));
    return StateFlowBuilder<PhotoBackupStatus>(
      flow: _cloud.photoBackup.status,
      builder: (BuildContext context, PhotoBackupStatus status) => StreamBuilder<bool>(
        stream: _on,
        initialData: true,
        builder: (BuildContext context, AsyncSnapshot<bool> on) => StreamBuilder<bool>(
          stream: _any,
          initialData: false,
          builder: (BuildContext context, AsyncSnapshot<bool> any) {
            final bool isOn = on.data ?? true;
            final bool isAny = any.data ?? false;
            // The switch stays reachable while backup is off or unavailable, so it can be turned off beforehand.
            final bool switches = status.state != PhotoBackupState.signedOut &&
                !(status.state == PhotoBackupState.notAvailable && status.total == 0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Semantics(header: true, child: const CategoryHeading('Photo backup')),
                const SizedBox(height: Spacing.lg),
                for (final String line in photoBackupLines(status, isAny)) ...<Widget>[
                  quiet(line),
                  const SizedBox(height: Spacing.sm),
                ],
                if (switches) ...<Widget>[
                  _SwitchRow(
                    label: photoBackupSwitch,
                    checked: isOn,
                    enabled: widget.enabled,
                    onChanged: (bool v) => unawaited(_cloud.photoBackup.setOn(v)),
                  ),
                  const SizedBox(height: Spacing.sm),
                  _SwitchRow(
                    label: photoBackupAnyNetwork,
                    checked: isAny,
                    enabled: widget.enabled && isOn,
                    onChanged: (bool v) => unawaited(_cloud.photoBackup.setAnyNetwork(v)),
                  ),
                  const SizedBox(height: Spacing.sm),
                  quiet(photoBackupWhat),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.label, required this.checked, required this.enabled, required this.onChanged});

  final String label;
  final bool checked;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: enabled ? () => onChanged(!checked) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelLarge!.copyWith(
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: enabled ? 1 : 0.38),
                        ),
                  ),
                ),
                const SizedBox(width: Spacing.md),
                Switch(value: checked, onChanged: enabled ? onChanged : null),
              ],
            ),
          ),
        ),
      );
}
