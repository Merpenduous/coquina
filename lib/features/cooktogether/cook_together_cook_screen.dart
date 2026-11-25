// Port of ui/cooktogether/CookTogetherCookScreen.kt: a cook in a session gets ordinary Cook mode on the session's
// recipe copy. Joining writes progress/{uid} at once, every step change is written debounced (~1 s, latest wins),
// leaving flushes, "I made this" sets done. The pantry draw-down and its sheet work exactly as in ordinary cooking.
// "Save to my recipes" copies the recipe into the box once per session.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/cooktogether/cook_together.dart';
import '../../domain/cooktogether/progress_writer.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../../services/cooktogether/cook_together_repository.dart';
import '../cooking/cooking_screen.dart';
import '../shell/providers.dart';
import 'cook_together_parts.dart';

class CookTogetherCookScreen extends ConsumerStatefulWidget {
  const CookTogetherCookScreen({super.key, required this.groupId, required this.sessionId, required this.onClose});

  final String groupId;
  final String sessionId;
  final VoidCallback onClose;

  @override
  ConsumerState<CookTogetherCookScreen> createState() => _CookTogetherCookScreenState();
}

class _CookTogetherCookScreenState extends ConsumerState<CookTogetherCookScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final CookTogetherRepository _repo = _cloud.cookTogether;
  late final ProgressWriter? _writer = _repo.progressWriter(widget.groupId, widget.sessionId);
  final StreamController<Recipe?> _recipes = StreamController<Recipe?>.broadcast();
  late final Stream<Recipe?> _recipeStream = _recipeFlow();
  StreamSubscription<CookSession?>? _sessionSub;
  Timer? _tick;

  CookSession? _session;
  bool _saved = false;
  bool _started = false;

  /// Where the cook is (step page, total), so a join write can go out as soon as the session has loaded.
  (int, int)? _lastPage;

  @override
  void initState() {
    super.initState();
    _sessionSub = _repo.session(widget.groupId, widget.sessionId).listen((CookSession? s) {
      final bool first = _session?.id != s?.id;
      _session = s;
      _recipes.add(s == null ? null : _repo.recipeFor(s));
      if (first && s != null) {
        unawaited(_repo.isSaved(s).then((bool saved) {
          if (mounted) setState(() => _saved = saved);
        }));
      }
      if (mounted) setState(() {});
      _maybeStart();
    });
    // Kotlin rememberNow: the banner and the join write re-check "open" with the clock.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  /// The session's recipe: the current one at once (a late listener), then every change.
  Stream<Recipe?> _recipeFlow() async* {
    final CookSession? s = _session;
    if (s != null) yield _repo.recipeFor(s);
    yield* _recipes.stream;
  }

  bool _open() => _session?.isOpen(_cloud.data.clock()) ?? false;

  void _maybeStart() {
    final (int, int)? page = _lastPage;
    final ProgressWriter? w = _writer;
    if (_open() && !_started && w != null && page != null) {
      _started = true;
      w.start(page.$1, page.$2);
    }
  }

  @override
  void dispose() {
    _writer?.flush();
    _sessionSub?.cancel();
    _tick?.cancel();
    unawaited(_recipes.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final CookSession? s = _session;
    final bool open = _open();
    final String? banner = s == null
        ? null
        : !open
            ? CookTogetherText.bannerEnded(s.hostName)
            : s.isHost(_repo.uid)
                ? CookTogetherText.bannerHost
                : CookTogetherText.bannerCook(s.hostName);
    return CookingScreen(
      recipeId: CookTogetherIds.savedRecipeId(widget.groupId, widget.sessionId),
      servings: 0,
      onClose: widget.onClose,
      together: CookTogetherHooks(
        recipe: _recipeStream,
        onPage: (int step, int total) {
          _lastPage = (step, total);
          final ProgressWriter? w = _writer;
          if (w != null && _open()) {
            if (!_started) {
              _started = true;
              w.start(step, total);
            } else {
              w.step(step, total);
            }
          }
        },
        onMadeIt: (int total) {
          if (_writer != null && _open()) _writer.done(total);
        },
        banner: banner,
        saved: _saved,
        onSaveToMyRecipes: () {
          final CookSession? current = _session;
          if (current == null) return;
          setState(() => _saved = true);
          _repo.saveToMyRecipesLater(current);
        },
        askKeepRecipe: showKeepRecipeDialog,
      ),
    );
  }
}
