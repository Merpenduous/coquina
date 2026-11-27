// Todd's change (1.0.5): the "How was it?" prompt that comes [RateLater.delay] after a cook (see rate_later.dart).
// Sits in the tab shell and draws nothing itself; it looks when the shell appears, when the app comes back to the
// front (a tap on the notification) and when the next meal's time comes while the app stays open.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../domain/cooking/make_time.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../shell/providers.dart';
import 'rate_later.dart';

class RateLaterPrompt extends ConsumerStatefulWidget {
  const RateLaterPrompt({super.key});

  @override
  ConsumerState<RateLaterPrompt> createState() => _RateLaterPromptState();
}

class _RateLaterPromptState extends ConsumerState<RateLaterPrompt> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final RateLater _later = ref.read(rateLaterProvider);
  AppLifecycleListener? _lifecycle;
  Timer? _wake;
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _later.changes.addListener(_check);
    _lifecycle = AppLifecycleListener(onResume: _check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _later.changes.removeListener(_check);
    _lifecycle?.dispose();
    _wake?.cancel();
    super.dispose();
  }

  void _check() => unawaited(_look());

  Future<void> _look() async {
    if (!mounted || _showing) return;
    _wake?.cancel();
    final RateLaterDue? due = await _later.due();
    if (!mounted || _showing) return;
    if (due == null) {
      final int? next = await _later.next();
      if (next != null && mounted) {
        final int wait = next - DateTime.now().millisecondsSinceEpoch;
        _wake = Timer(Duration(milliseconds: wait < 0 ? 0 : wait + 500), _check);
      }
      return;
    }
    final Recipe? recipe = await _cloud.data.recipes.observe(due.recipeId).first;
    if (!mounted) return;
    if (recipe == null) {
      await _later.done(due.recipeId);
      return;
    }
    _showing = true;
    final int? stars = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) => RateMealDialog(recipe: recipe),
    );
    if (stars != null) await _cloud.data.recipes.setRating(recipe.id, stars);
    await _later.done(recipe.id);
    _showing = false;
    _check(); // another one may be waiting
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// "How was <title>?" with five stars. Pops the stars picked, or null for "Not now".
class RateMealDialog extends StatefulWidget {
  const RateMealDialog({super.key, required this.recipe});

  final Recipe recipe;

  @override
  State<RateMealDialog> createState() => _RateMealDialogState();
}

class _RateMealDialogState extends State<RateMealDialog> {
  late int? _stars = widget.recipe.rating;

  @override
  Widget build(BuildContext context) {
    final TextTheme t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text('How was ${widget.recipe.title}?', style: t.headlineSmall),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text('How did you like the meal itself?', style: t.bodyMedium),
          const SizedBox(height: 12),
          FaceRating(rating: _stars, size: 32, onRate: (int s) => setState(() => _stars = s)),
          // Todd's change (1.0.29): the average time to make it sits with the rating.
          if (MakeTime.summary(widget.recipe) case final String made) ...<Widget>[
            const SizedBox(height: 12),
            Text(made, key: const ValueKey<String>('rate-make-time'), style: t.bodySmall),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Not now')),
        TextButton(
          onPressed: _stars == null ? null : () => Navigator.of(context).pop(_stars),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
