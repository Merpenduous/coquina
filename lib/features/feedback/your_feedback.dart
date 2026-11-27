// Todd's change (1.0.20): Settings > Feedback > "Your feedback": what the signed-in person sent, newest first, each
// with "Shipped in 1.0.x", "Closed" or "Received". While the read is not allowed (the live rules before 1.0.20's are
// deployed) or there is no network, it says "Status isn't available yet." and nothing else: never an error.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../domain/feedback/feedback_status.dart';
import '../shell/providers.dart';
import 'feedback_button.dart' show ideasFromEveryone;

const String yourFeedbackTag = 'your-feedback';

/// Todd's change (1.0.22): the "Ideas from everyone" link at the top of the section.
const String yourFeedbackIdeasTag = 'your-feedback-ideas';

class YourFeedbackSection extends ConsumerStatefulWidget {
  const YourFeedbackSection({super.key, required this.uid, this.onOpenIdeas});

  final String uid;

  /// Todd's change (1.0.22): opens the ideas board; null = no link.
  final VoidCallback? onOpenIdeas;

  @override
  ConsumerState<YourFeedbackSection> createState() => _YourFeedbackSectionState();
}

class _YourFeedbackSectionState extends ConsumerState<YourFeedbackSection> {
  late Future<List<MyFeedback>?> _mine = _load();

  Future<List<MyFeedback>?> _load() async {
    try {
      return await ref.read(feedbackStatusProvider).mine(widget.uid);
    } on Object {
      return null;
    }
  }

  @override
  void didUpdateWidget(YourFeedbackSection old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _mine = _load();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Widget list = FutureBuilder<List<MyFeedback>?>(
      future: _mine,
      builder: (BuildContext context, AsyncSnapshot<List<MyFeedback>?> snap) {
        if (snap.connectionState != ConnectionState.done) return const SizedBox.shrink();
        final List<MyFeedback>? mine = snap.hasError ? null : snap.data;
        final TextStyle quiet = text.bodySmall!.copyWith(color: scheme.onSurfaceVariant);
        return Column(
          key: const ValueKey<String>(yourFeedbackTag),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(FeedbackStatusText.heading, style: text.titleSmall!.copyWith(color: scheme.onSurface)),
            const SizedBox(height: Spacing.xs),
            if (mine == null)
              Text(FeedbackStatusText.unavailable, style: quiet)
            else if (mine.isEmpty)
              Text(FeedbackStatusText.none, style: quiet)
            else
              for (final MyFeedback f in mine) _FeedbackRow(f),
          ],
        );
      },
    );
    if (widget.onOpenIdeas == null) return list;
    // Todd's change (1.0.22): everyone's ideas, one tap from your own feedback (shown while the list still loads).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey<String>(yourFeedbackIdeasTag),
            onPressed: widget.onOpenIdeas,
            icon: const Icon(Icons.lightbulb_outline_rounded, size: 18),
            label: const Text(ideasFromEveryone),
          ),
        ),
        list,
      ],
    );
  }
}

class _FeedbackRow extends StatelessWidget {
  const _FeedbackRow(this.item);

  final MyFeedback item;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool shipped = item.statusLabel.startsWith('Shipped');
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Text(
                item.snippet.isEmpty ? '(no text)' : item.snippet,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium!.copyWith(color: scheme.onSurface),
              ),
            ),
            const SizedBox(width: Spacing.sm),
            DecoratedBox(
              decoration: ShapeDecoration(
                color: shipped ? scheme.primaryContainer : Colors.transparent,
                shape: StadiumBorder(side: shipped ? BorderSide.none : BorderSide(color: scheme.outline)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 2),
                child: Text(
                  item.statusLabel,
                  style: text.labelMedium!.copyWith(color: shipped ? scheme.onPrimaryContainer : scheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
