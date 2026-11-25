import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import 'providers.dart';

/// Kotlin `Chrome(container, screen)`: every screen's top bar gets the labelled Feedback button at the far right, with
/// [screen] (a FeedbackScreens name) as the auto-filled screen name: the real screen, not just the tab it came from.
class Chrome extends ConsumerWidget {
  const Chrome({super.key, required this.screen, required this.child});

  final String screen;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Widget Function(BuildContext, String)? trailing = ref.watch(topBarTrailingProvider);
    return TopBarTrailing(
      builder: trailing == null ? null : (BuildContext c) => trailing(c, screen),
      child: child,
    );
  }
}
