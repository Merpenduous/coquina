// Port of ui/feedback/FeedbackSheet.kt (0.2.8, Todd: "a button on the far right of every screen for people to give
// feedback (not the lightbulb)"): a labelled pill reading "Feedback", no icon, at the far right of every top bar (the
// shell's Chrome puts it there through topBarTrailingProvider), and the sheet it opens. Collect-only: the sender
// queues one `feedback` doc and answers at once.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/feedback/feedback.dart';
import '../../services/cloud_services.dart';
import '../common/platform_words.dart';
import '../shell/providers.dart';
import '../shell/routes.dart';

const String feedbackLabel = 'Feedback';
const String feedbackButtonTag = 'feedback-button';
const String feedbackIconDescription = 'Send feedback';
const String feedbackMessageTag = 'feedback-message';
const String feedbackSend = 'Send';

/// The labelled Feedback button. [screen] = the screen the person is on (auto-filled into the sheet and sent as
/// `screen`). It takes the bar's content colour (the bar's IconTheme), so it reads on the red tab bars and on paper.
class FeedbackButton extends ConsumerWidget {
  const FeedbackButton({super.key, required this.screen});

  final String screen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color fg = IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    void open() => unawaited(showFeedbackSheet(context, ref, screen));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.xs),
      child: Semantics(
        key: const ValueKey<String>(feedbackButtonTag),
        container: true,
        button: true,
        label: feedbackIconDescription,
        onTap: open,
        excludeSemantics: true,
        // Compose Surface(onClick) keeps a 48dp touch target around the chip (minimumInteractiveComponentSize).
        child: TouchTarget48(
          onTap: open,
          child: Material(
            color: FeedbackButtonFill.maybeOf(context) ?? Colors.transparent,
            shape: StadiumBorder(side: BorderSide(color: fg.withValues(alpha: 0.7))),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: open,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 6),
                child: Text(
                  feedbackLabel,
                  style: Theme.of(context).textTheme.labelLarge!.copyWith(color: fg),
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fable-pass fix (WelcomeScreen): a fill behind the Feedback button's label where the bar itself does not give white
/// text 4.5:1 (white on tomato is 3.67:1). Provided around the bar; the shell's button reads it.
class FeedbackButtonFill extends InheritedWidget {
  const FeedbackButtonFill({super.key, required this.color, required super.child});

  final Color color;

  static Color? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FeedbackButtonFill>()?.color;

  @override
  bool updateShouldNotify(FeedbackButtonFill oldWidget) => oldWidget.color != color;
}

/// Opens the feedback sheet for [screen].
Future<void> showFeedbackSheet(BuildContext context, WidgetRef ref, String screen) {
  final CloudServices cloud = ref.read(cloudServicesProvider);
  final FeedbackSender sender = ref.read(feedbackSenderProvider);
  final Future<DeviceInfo> Function() device = ref.read(deviceInfoProvider);
  final ColorScheme scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: scheme.surface,
    barrierColor: scheme.scrim.withValues(alpha: 0.32),
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
    builder: (BuildContext ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: FeedbackSheetContent(
        screen: screen,
        onSend: (FeedbackType type, String message, bool includeScreen) async {
          final FeedbackPayload payload = FeedbackPayload.build(
            type,
            message,
            screen,
            includeScreen,
            await device(),
            cloud.auth.signedInUser.value,
          );
          return sender.send(payload);
        },
        onDone: () => Navigator.of(ctx).pop(),
        // Todd's change (1.0.10): the ideas board is one tap away from Feedback.
        onOpenIdeas: () {
          Navigator.of(ctx).pop();
          unawaited(GoRouter.of(context).push<void>(Routes.ideas));
        },
      ),
    ),
  );
}

/// Type, message (required, up to 2000, with a counter), "include screen name". Send never waits on the network: the
/// sender queues the write and answers at once, so the person sees "Thanks, sent" straight away.
class FeedbackSheetContent extends StatefulWidget {
  const FeedbackSheetContent({super.key, required this.screen, required this.onSend, required this.onDone, this.onOpenIdeas});

  /// Todd's change (1.0.10): "See ideas and vote".
  final VoidCallback? onOpenIdeas;

  final String screen;
  final Future<FeedbackSendResult> Function(FeedbackType type, String message, bool includeScreen) onSend;
  final VoidCallback onDone;

  @override
  State<FeedbackSheetContent> createState() => _FeedbackSheetContentState();
}

class _FeedbackSheetContentState extends State<FeedbackSheetContent> {
  FeedbackType _type = FeedbackType.bug;
  final TextEditingController _message = TextEditingController();
  bool _includeScreen = true;
  bool _sent = false;
  String? _problem;
  bool _sending = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    FeedbackSendResult r;
    try {
      r = await widget.onSend(_type, _message.text, _includeScreen);
    } on Object {
      r = const FeedbackSendResultFailed();
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      switch (r) {
        case FeedbackSendResultSent():
          _sent = true;
        case FeedbackSendResultNotConfigured(:final String message):
          _problem = message;
        case FeedbackSendResultFailed(:final String message):
          _problem = message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String message = _message.text;
    final bool tooLong = message.length > FeedbackLimits.messageMax;
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: Radii.field,
      borderSide: BorderSide(color: c, width: w),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(upper('Send feedback'), style: text.headlineSmall!.copyWith(color: scheme.onSurface)),
          if (widget.onOpenIdeas != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: widget.onOpenIdeas,
                icon: const Icon(Icons.lightbulb_outline_rounded, size: 18),
                label: const Text("See others' ideas and vote"),
              ),
            ),
          if (_sent) ...<Widget>[
            const SizedBox(height: Spacing.md),
            Text(FeedbackMessages.thanks, style: text.titleMedium!.copyWith(color: scheme.primary)),
            const SizedBox(height: Spacing.xs),
            Text(
              "We read every one. It goes out as soon as you're online.",
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: Spacing.lg),
            PrimaryPillButton('Done', onPressed: widget.onDone),
            const SizedBox(height: Spacing.lg),
          ] else ...<Widget>[
            const SizedBox(height: Spacing.md),
            Wrap(
              spacing: Spacing.sm,
              children: <Widget>[
                for (final FeedbackType t in FeedbackType.values)
                  TogglePill(text: t.label, selected: _type == t, onPressed: () => setState(() => _type = t)),
              ],
            ),
            const SizedBox(height: Spacing.md),
            TextField(
              key: const ValueKey<String>(feedbackMessageTag),
              controller: _message,
              onChanged: (_) => setState(() => _problem = null),
              minLines: 4,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: text.bodyLarge!.copyWith(color: scheme.onSurface),
              decoration: InputDecoration(
                labelText: 'What happened, or what would help?',
                alignLabelWithHint: true,
                border: border(tooLong ? scheme.error : scheme.outline),
                enabledBorder: border(tooLong ? scheme.error : scheme.outline),
                focusedBorder: border(tooLong ? scheme.error : scheme.primary, 2),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.xs, Spacing.lg, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      tooLong ? FeedbackMessages.tooLong : '',
                      style: text.bodySmall!.copyWith(color: scheme.error),
                    ),
                  ),
                  Text(
                    '${message.length} / ${FeedbackLimits.messageMax}',
                    style: text.bodySmall!.copyWith(color: tooLong ? scheme.error : scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Semantics(
              checked: _includeScreen,
              child: InkWell(
                onTap: () => setState(() => _includeScreen = !_includeScreen),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  child: Row(
                    children: <Widget>[
                      CoquinaCheckbox(checked: _includeScreen),
                      const SizedBox(width: Spacing.sm),
                      Expanded(
                        child: Text(
                          'Include screen name (${widget.screen})',
                          style: text.bodyMedium!.copyWith(color: scheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Text(
              // 1.0.13 (App Store 2.3.10): the phone's own system name.
              'We also send the app version, phone model and ${PlatformWords.os} version (and your account, if '
              "you're signed in).",
              style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (_problem != null) ...<Widget>[
              const SizedBox(height: Spacing.sm),
              Text(_problem!, style: text.bodyMedium!.copyWith(color: scheme.error)),
            ],
            const SizedBox(height: Spacing.md),
            Row(
              children: <Widget>[
                Expanded(child: OutlinePillButton('Cancel', onPressed: widget.onDone)),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: PrimaryPillButton(
                    feedbackSend,
                    enabled: FeedbackValidator.isValid(message) && !_sending,
                    onPressed: () => unawaited(_send()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.lg),
          ],
        ],
      ),
    );
  }
}
