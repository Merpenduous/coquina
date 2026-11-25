// Port of ui/cooking/CookingScreen.kt, with Todd's two cook-timer changes (HANDOVER "Phase 5: changes Todd wants"):
//  1. a -1 min button beside +1 / +5 (see TimerBook.takeTime / takePending for the 0:00 rule);
//  2. timers show only at the bottom, above Back / Next step, not also in a row under the step text.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/contracts.dart';
import '../../domain/cooking/inline_amounts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../common/messages.dart';
import '../common/platform_actions.dart';
import '../detail/recipe_text.dart';
import '../shell/providers.dart';
import 'cooking_controller.dart';
import 'made_it.dart';
import 'timers.dart';

/// Cook Together's hooks into Cook mode (Kotlin ui/cooktogether CookTogetherHooks). The Cook Together chunk builds
/// these; null = ordinary cooking.
class CookTogetherHooks {
  const CookTogetherHooks({
    required this.recipe,
    required this.onPage,
    required this.onMadeIt,
    required this.banner,
    required this.saved,
    required this.onSaveToMyRecipes,
    required this.askKeepRecipe,
  });

  /// The session's recipe copy.
  final Stream<Recipe?> recipe;

  /// Page changed: step pages 0..n-1, the "You made it" page = n.
  final void Function(int step, int totalSteps) onPage;

  /// "I made this" saved: done = true for the host.
  final void Function(int totalSteps) onMadeIt;

  /// A line under the top row, e.g. who is hosting, or that the session ended.
  final String? banner;

  /// This session's recipe is already in my box.
  final bool saved;
  final VoidCallback onSaveToMyRecipes;

  /// Kotlin KeepRecipeDialog: true = "Save to my recipes", false/null = "Not now".
  final Future<bool?> Function(BuildContext context, String title) askKeepRecipe;
}

/// Pager layout: one page per step, then the "You made it!" page.
int cookingPageCount(int stepCount) => (stepCount < 1 ? 1 : stepCount) + 1;

class CookingScreen extends ConsumerStatefulWidget {
  const CookingScreen({super.key, required this.recipeId, required this.servings, required this.onClose, this.together});

  final String recipeId;

  /// 0 = the recipe's own servings.
  final int servings;
  final VoidCallback onClose;
  final CookTogetherHooks? together;

  @override
  ConsumerState<CookingScreen> createState() => _CookingScreenState();
}

class _CookingScreenState extends ConsumerState<CookingScreen> {
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  late final TimerManager _timers = ref.read(timerManagerProvider);
  late final CookingController _vm = CookingController(
    ref.read(cloudServicesProvider),
    widget.recipeId,
    widget.servings,
    recipeSource: widget.together?.recipe,
    filesDir: ref.read(appFilesDirProvider),
  );
  final PageController _pager = PageController();
  StreamSubscription<List<KitchenTimer>>? _timerSub;
  List<KitchenTimer> _timerList = const <KitchenTimer>[];
  Map<String, int> _pending = const <String, int>{};
  StreamSubscription<Map<String, int>>? _pendingSub;

  int _page = 0;
  int _now = DateTime.now().millisecondsSinceEpoch;
  Timer? _tick;
  String? _highlightId;
  Timer? _highlightTimer;
  bool _exactWarningShown = false;
  bool _showExactWarning = false;

  /// Kotlin `askedNotifications` (remember): the POST_NOTIFICATIONS prompt is offered once per cook-mode visit.
  bool _askedNotifications = false;
  bool? _lastSimplified;
  bool _sheetShown = false;
  bool _pantryDone = false;
  bool _offerSave = false;
  bool _keepAsked = false;
  int? _reportedPage;

  @override
  void initState() {
    super.initState();
    // Keep the screen on while cooking.
    _platform.keepScreenOn(true);
    _timerList = _timers.timers.value;
    _pending = _timers.pending.value;
    _timerSub = _timers.timers.stream.listen((List<KitchenTimer> t) {
      if (!mounted) return;
      setState(() => _timerList = t);
      _restartTick();
    });
    _pendingSub = _timers.pending.stream.listen((Map<String, int> p) {
      if (mounted) setState(() => _pending = p);
    });
    _vm.state.addListener(_onState);
    _restartTick();
  }

  @override
  void dispose() {
    _platform.keepScreenOn(false);
    _vm.state.removeListener(_onState);
    _timerSub?.cancel();
    _pendingSub?.cancel();
    _tick?.cancel();
    _highlightTimer?.cancel();
    _pager.dispose();
    _vm.dispose();
    super.dispose();
  }

  int _clockNow() => DateTime.now().millisecondsSinceEpoch;

  /// One clock for every chip, ticking only while something is counting down.
  void _restartTick() {
    _tick?.cancel();
    _tick = null;
    final int n = _clockNow();
    if (mounted) setState(() => _now = n);
    if (!_timerList.any((KitchenTimer t) => !t.isFinished(n))) return;
    _tick = Timer(Duration(milliseconds: 1000 - (n % 1000)), () {
      if (mounted) _restartTick();
    });
  }

  void _onState() {
    final CookingUiState s = _vm.state.value;
    // Back to step 1 only when the user flips Original/Simplified.
    if (_lastSimplified != null && _lastSimplified != s.showSimplified && _pager.hasClients && _page != 0) {
      _pager.jumpToPage(0);
    }
    _lastSimplified = s.showSimplified;
    final PantryUseReport? report = s.pantryUsed;
    if (report != null && !_sheetShown && !_pantryDone) {
      _sheetShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showPantrySheet());
    }
    _reportPage(s);
  }

  /// Cook Together: report the step (step pages 0..n-1, the made-it page = n) for the host's progress view.
  void _reportPage(CookingUiState s) {
    final CookTogetherHooks? t = widget.together;
    if (t == null || !s.loaded) return;
    final int n = s.steps.length;
    final int at = _page > n ? n : _page;
    if (_reportedPage == at * 1000 + n) return;
    _reportedPage = at * 1000 + n;
    t.onPage(at, n);
  }

  Future<void> _showPantrySheet() async {
    if (!mounted) return;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: scheme.surface,
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.only(
          left: Spacing.xl,
          right: Spacing.xl,
          bottom: MediaQuery.paddingOf(ctx).bottom,
        ),
        child: ValueListenableBuilder<CookingUiState>(
          valueListenable: _vm.state,
          builder: (BuildContext c, CookingUiState s, _) {
            final PantryUseReport? r = s.pantryUsed;
            if (r == null) return const SizedBox.shrink();
            return PantryUsedContent(
              report: r,
              onUndo: _vm.undoPantryUse,
              onAddToList: _vm.addOutToList,
              onDone: () => Navigator.of(ctx).pop(),
            );
          },
        ),
      ),
    );
    if (!mounted) return;
    // Done, a drag down or a tap outside: Kotlin's onDismissRequest = onDone.
    if (widget.together != null && _offerSave) {
      setState(() => _pantryDone = true);
      unawaited(_maybeAskKeep());
    } else {
      widget.onClose();
    }
  }

  /// Cook Together: after "I made this", offer to keep the recipe (after the pantry sheet, if there is one).
  Future<void> _maybeAskKeep() async {
    final CookTogetherHooks? t = widget.together;
    final Recipe? recipe = _vm.state.value.recipe;
    if (t == null || !_offerSave || _keepAsked || recipe == null) return;
    if (_vm.state.value.pantryUsed != null && !_pantryDone) return;
    _keepAsked = true;
    final bool? save = await t.askKeepRecipe(context, recipe.title);
    if (save ?? false) t.onSaveToMyRecipes();
    widget.onClose();
  }

  /// One tap on a time phrase (or Start on its row) starts it now. Already running: point at it instead.
  void _startTimer(DetectedTimer t, String key) {
    // Kotlin: the first timer asks for POST_NOTIFICATIONS (Android 13+, not yet granted; the native side decides),
    // and "Timers can't ring" is re-checked once it is answered.
    if (!_askedNotifications) {
      _askedNotifications = true;
      unawaited(ref.read(notificationPermissionProvider).request().then((_) {
        if (mounted) setState(() {});
      }, onError: (Object _) {}));
    }
    final List<String> parts = key.split(':');
    final int? stepNumber = parts.length > 1 ? (int.tryParse(parts[1]) ?? -1) + 1 : null;
    final TimerStart result = _timers.start(t.label, t.seconds, pendingKey: key, stepNumber: stepNumber);
    _highlight(result.timer.id);
    if (result.alreadyRunning) {
      showToast(context, 'Your ${result.timer.label.kotlinLowercase()} timer is already running');
    } else if (!_exactWarningShown && !_timers.canScheduleExact()) {
      setState(() {
        _exactWarningShown = true;
        _showExactWarning = true;
      });
    }
  }

  void _highlight(String id) {
    _highlightTimer?.cancel();
    setState(() => _highlightId = id);
    _highlightTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  void _toPage(int page) =>
      _pager.animateToPage(page, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      child: ValueListenableBuilder<CookingUiState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, CookingUiState state, _) {
          final Recipe? recipe = state.recipe;
          if (!state.loaded) return const SizedBox.expand();
          if (recipe == null) {
            return Padding(
              padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top) + const EdgeInsets.all(Spacing.xl),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text('This recipe was deleted.', style: Theme.of(context).textTheme.bodyLarge),
                    const SizedBox(height: Spacing.lg),
                    OutlinePillButton('Close', onPressed: widget.onClose, icon: Icons.close_rounded),
                  ],
                ),
              ),
            );
          }
          return _content(context, recipe, state);
        },
      ),
    );
  }

  Widget _content(BuildContext context, Recipe recipe, CookingUiState state) {
    final List<Step> steps = state.steps;
    final int stepPages = steps.isEmpty ? 1 : steps.length;
    final int madeItPage = stepPages; // the extra last page
    final bool onMadeIt = _page >= madeItPage;
    final int page = _page > stepPages - 1 ? stepPages - 1 : _page;
    final bool isLast = page == stepPages - 1;
    final CookTogetherHooks? together = widget.together;
    final String prefix = state.showSimplified ? 's' : 'o';

    return PopScope<Object?>(
      // System back on the made-it page returns to the last step, not out of cooking mode.
      canPop: !onMadeIt,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && onMadeIt) _toPage(stepPages - 1);
      },
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
        child: Column(
          children: <Widget>[
            _TopRow(
              title: onMadeIt
                  ? 'Last step done · screen stays on'
                  : steps.isEmpty
                      ? 'No steps · screen stays on'
                      : 'Step ${page + 1} of ${steps.length} · screen stays on',
              onClose: widget.onClose,
            ),
            if (together?.banner != null)
              Padding(
                padding: const EdgeInsets.only(left: Spacing.xl, right: Spacing.xl, bottom: Spacing.sm),
                child: NoteCard(icon: Icons.groups_rounded, bold: '', text: together!.banner!),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
              child: Column(
                children: <Widget>[
                  if (state.hasSimplified && !onMadeIt)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.sm),
                      child: SizedBox(
                        width: 200,
                        child: Segmented(
                          options: const <String>['Original', 'Simplified'],
                          selected: state.showSimplified ? 1 : 0,
                          onSelect: (int i) => _vm.setShowSimplified(i == 1),
                          small: true,
                        ),
                      ),
                    ),
                  _ProgressBars(count: steps.length, current: onMadeIt ? steps.length : page),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pager,
                itemCount: cookingPageCount(steps.length),
                onPageChanged: (int p) {
                  setState(() => _page = p);
                  _reportPage(_vm.state.value);
                },
                itemBuilder: (BuildContext context, int index) {
                  if (index >= madeItPage) return _madeItPage(context, recipe, state, stepPages);
                  return _StepPage(
                    number: index + 1,
                    step: index < steps.length ? steps[index] : null,
                    ingredients: recipe.ingredients,
                    factor: state.factor,
                    unitSystem: state.unitSystem,
                    onTimer: (DetectedTimer t) => _startTimer(t, '$prefix:$index:${t.start}'),
                  );
                },
              ),
            ),
            if (!onMadeIt) ...<Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (!_timers.canNotify() && _timerList.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.sm),
                        child: NoteCard(
                          icon: Icons.alarm_on_rounded,
                          bold: "Timers can't ring: allow notifications.",
                          text: 'With the app open they still beep and buzz.',
                          tone: NoteTone.warn,
                          trailing: TextButton(
                            onPressed: _timers.alarms.openNotificationSettings,
                            child: Text('Allow', style: TextStyle(color: CoquinaColors.of(context).amber)),
                          ),
                        ),
                      ),
                    if (_showExactWarning)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.sm),
                        child: NoteCard(
                          icon: Icons.alarm_on_rounded,
                          bold: 'Timers may ring a little late.',
                          text: 'Allow Alarms & reminders',
                          tone: NoteTone.warn,
                          trailing: TextButton(
                            onPressed: () {
                              setState(() => _showExactWarning = false);
                              _timers.alarms.openExactAlarmSettings();
                            },
                            child: Text('Allow', style: TextStyle(color: CoquinaColors.of(context).amber)),
                          ),
                        ),
                      ),
                    // Todd's change 2: the step's own timers (not started yet) sit here, with the running chips,
                    // above Back / Next step; nothing timer-like is drawn under the step text any more.
                    ..._pendingRows(steps, page, prefix),
                    if (_timerList.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.sm),
                        child: _TimerChips(
                          timers: _timerList,
                          now: _now,
                          highlightId: _highlightId,
                          onAdd: (KitchenTimer t, int s) => _timers.addTime(t.id, s),
                          onTake: (KitchenTimer t, int s) => _timers.takeTime(t.id, s),
                          onStop: (KitchenTimer t) => _timers.cancel(t.id),
                          onDismiss: (KitchenTimer t) => _timers.dismiss(t.id),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinePillButton(
                              'Back',
                              onPressed: () => _toPage(page - 1),
                              icon: Icons.arrow_back_rounded,
                              enabled: page > 0,
                            ),
                          ),
                          const SizedBox(width: Spacing.md),
                          Expanded(
                            child: PrimaryPillButton(
                              isLast ? 'I made this' : 'Next step',
                              onPressed: () => _toPage(isLast ? madeItPage : page + 1),
                              trailingIcon: isLast ? null : Icons.arrow_forward_rounded,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              _StepDrawer(
                items: page < steps.length ? _stepIngredients(recipe, steps[page], state) : const <DisplayIngredient>[],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The current step's detected timers that are not running: "Roast · 35 min  [-1 min] [+1 min] [+5 min] [Start]".
  List<Widget> _pendingRows(List<Step> steps, int page, String prefix) {
    if (page >= steps.length) return const <Widget>[];
    final List<DetectedTimer> detected = timersIn(steps[page].text);
    final List<Widget> rows = <Widget>[];
    for (final DetectedTimer t in detected) {
      final String key = '$prefix:$page:${t.start}';
      final bool running = _timerList.any((KitchenTimer it) => !it.isFinished(_now) && it.sourceKey == key);
      if (running) continue;
      final int extra = _pending[key] ?? 0;
      rows.add(Padding(
        padding: const EdgeInsets.only(top: Spacing.sm),
        child: _PendingTimerRow(
          timer: t,
          extraSeconds: extra,
          onStart: () => _startTimer(t, key),
          onAdd: (int seconds) => _timers.addPending(key, seconds),
          onTake: (int seconds) => _timers.takePending(key, seconds, t.seconds),
          canTake: t.seconds + extra > 60,
        ),
      ));
    }
    return rows;
  }

  Widget _madeItPage(BuildContext context, Recipe recipe, CookingUiState state, int stepPages) {
    final CookTogetherHooks? together = widget.together;
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: Spacing.xl,
        right: Spacing.xl,
        top: Spacing.xl,
        bottom: MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          MadeItContent(
            rating: state.madeItRating,
            note: state.madeItNote,
            photo: state.madeItPhoto,
            saving: state.saving,
            photoBusy: state.photoBusy,
            title: recipe.title,
            onRate: _vm.setMadeItRating,
            onNote: _vm.setMadeItNote,
            onPickPhoto: () async {
              final String? path = await _platform.pickPhoto();
              if (path != null) await _vm.attachPhoto(path);
            },
            onRemovePhoto: _vm.removePhoto,
            onSave: () => _vm.saveMadeIt((bool ok) {
              if (!mounted) return;
              showToast(context, ok ? 'Saved. Nice cooking!' : "Couldn't save this cook");
              if (ok && together != null) {
                together.onMadeIt(state.steps.length);
                if (!together.saved) {
                  setState(() => _offerSave = true);
                  unawaited(_maybeAskKeep());
                } else if (!_vm.hasPantrySheet()) {
                  widget.onClose();
                }
              } else if (ok && !_vm.hasPantrySheet()) {
                // Something came out of the spice rack: the "Used from your pantry" sheet closes the screen.
                widget.onClose();
              }
            }),
            secondaryLabel: 'Last step',
            onSecondary: () => _toPage(stepPages - 1),
            onFinishWithoutSaving: widget.onClose,
          ),
          if (together != null) ...<Widget>[
            const SizedBox(height: Spacing.md),
            OutlinePillButton(
              together.saved ? 'Saved to your recipes' : 'Save to my recipes',
              onPressed: together.onSaveToMyRecipes,
              icon: Icons.groups_rounded,
              enabled: !together.saved,
            ),
          ],
        ],
      ),
    );
  }
}

List<DisplayIngredient> _stepIngredients(Recipe recipe, Step step, CookingUiState state) => <DisplayIngredient>[
      for (final int i in step.ingredientRefs)
        if (i >= 0 && i < recipe.ingredients.length) displayOf(recipe.ingredients[i], state.factor, state.unitSystem),
    ];

class _TopRow extends StatelessWidget {
  const _TopRow({required this.title, required this.onClose});

  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool trailing = TopBarTrailing.maybeOf(context) != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.xs),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, color: theme.colorScheme.onSurface, semanticLabel: 'Close cooking mode'),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium!.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          // 0.2.8: the labelled Feedback button when the shell provides one; otherwise a spacer the width of the close
          // button, so the title stays centred.
          if (trailing) TopBarTrailing.here(context) else const SizedBox(width: 48, height: 48),
        ],
      ),
    );
  }
}

class _ProgressBars extends StatelessWidget {
  const _ProgressBars({required this.count, required this.current});

  final int count;
  final int current;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: current >= count ? 'All $count steps done' : 'Step ${current + 1} of $count',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: Spacing.xs),
        child: Row(
          children: <Widget>[
            for (int i = 0; i < count; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i <= current ? scheme.primary : scheme.outlineVariant,
                    borderRadius: const BorderRadius.all(Radius.circular(2)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One step: the big number, the step text with the amounts written in (bold) and its time phrases as links.
class _StepPage extends StatefulWidget {
  const _StepPage({
    required this.number,
    required this.step,
    required this.ingredients,
    required this.factor,
    required this.unitSystem,
    required this.onTimer,
  });

  final int number;
  final Step? step;
  final List<Ingredient> ingredients;
  final double factor;
  final UnitSystem unitSystem;
  final ValueChanged<DetectedTimer> onTimer;

  @override
  State<_StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<_StepPage> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  void _dropRecognizers() {
    for (final TapGestureRecognizer r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _dropRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Step? step = widget.step;
    if (step == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
        child: Padding(
          padding: const EdgeInsets.only(top: Spacing.xxl),
          child: Text('This recipe has no steps yet.', style: cookingBody.copyWith(color: scheme.onSurface)),
        ),
      );
    }
    _dropRecognizers();
    final TextStyle highlight = TextStyle(
      backgroundColor: scheme.primaryContainer,
      color: scheme.onPrimaryContainer,
      fontWeight: FontWeight.w600,
    );
    // Todd: the amounts go in the big text, in line with everything else ("Whisk in 2 cups flour and ½ cup sugar").
    final InlineStep inline =
        InlineAmounts.build(step.text, widget.ingredients, widget.factor, widget.unitSystem, step.section);
    final List<InlineSpan> spans = <InlineSpan>[];
    for (final StepRun r in stepRuns(step, inline: inline, amounts: true)) {
      TextStyle? style = r.highlight ? highlight : null;
      if (r.amount) style = (style ?? const TextStyle()).copyWith(fontWeight: FontWeight.w600);
      final DetectedTimer? t = r.timer;
      TapGestureRecognizer? tap;
      if (t != null) {
        tap = TapGestureRecognizer()..onTap = () => widget.onTimer(t);
        _recognizers.add(tap);
      }
      spans.add(TextSpan(text: r.text, style: style, recognizer: tap));
    }
    final String? detail = step.detail;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xl),
            child: Text('${widget.number}', style: theme.textTheme.displayLarge!.copyWith(color: scheme.primary)),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Text.rich(
              TextSpan(children: spans),
              key: const ValueKey<String>('cook-step-text'),
              style: cookingBody.copyWith(color: scheme.onSurface),
            ),
          ),
          if (detail != null && detail.kotlinIsNotBlank)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text(detail, style: theme.textTheme.bodyLarge!.copyWith(color: scheme.onSurfaceVariant)),
            ),
          const SizedBox(height: Spacing.lg),
        ],
      ),
    );
  }
}

/// "+1 min" / "+5 min" / "-1 min": a 48dp touch target around a small pill.
class _TimeButton extends StatelessWidget {
  const _TimeButton({required this.minutes, required this.label, required this.onPressed, this.tint, this.enabled = true});

  /// Negative = take time off (Todd's change).
  final int minutes;
  final String label;
  final VoidCallback onPressed;
  final Color? tint;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final Color base = tint ?? Theme.of(context).colorScheme.primary;
    final Color color = enabled ? base : base.withValues(alpha: 0.38);
    final int m = minutes.abs();
    final String unit = 'minute${m == 1 ? '' : 's'}';
    final String what = label.kotlinLowercase();
    final String description =
        minutes < 0 ? 'Take $m $unit off the $what timer' : 'Add $m $unit to the $what timer';
    return Semantics(
      label: description,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onPressed : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: color))),
              child: Text(
                minutes < 0 ? '−$m min' : '+$m min',
                maxLines: 1,
                style: Theme.of(context).textTheme.labelLarge!.copyWith(color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A detected timer of the current step, not started yet (Kotlin's DetectedTimerRow, moved to the bottom and given
/// -1 min by Todd's changes).
class _PendingTimerRow extends StatelessWidget {
  const _PendingTimerRow({
    required this.timer,
    required this.extraSeconds,
    required this.onStart,
    required this.onAdd,
    required this.onTake,
    required this.canTake,
  });

  final DetectedTimer timer;
  final int extraSeconds;
  final VoidCallback onStart;
  final ValueChanged<int> onAdd;
  final ValueChanged<int> onTake;
  final bool canTake;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: Radii.card),
      padding: const EdgeInsets.only(left: Spacing.md, right: Spacing.xs),
      child: Row(
        children: <Widget>[
          Icon(Icons.timer_rounded, color: scheme.primary, size: 20),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: Text(
              '${timer.label} · ${duration(timer.seconds + extraSeconds)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
            ),
          ),
          // Todd's change 1: -1 min beside +1 / +5.
          _TimeButton(minutes: -1, label: timer.label, onPressed: () => onTake(60), enabled: canTake),
          _TimeButton(minutes: 1, label: timer.label, onPressed: () => onAdd(60)),
          _TimeButton(minutes: 5, label: timer.label, onPressed: () => onAdd(300)),
          IconButton(
            onPressed: onStart,
            icon: Icon(
              Icons.play_arrow_rounded,
              color: scheme.primary,
              semanticLabel: 'Start the ${timer.label.kotlinLowercase()} timer',
            ),
          ),
        ],
      ),
    );
  }
}

/// One row per started timer. A tap never cancels: the body opens a menu with Stop / Dismiss; -1 / +1 / +5 min change
/// a running timer, and +1 / +5 restart one that rang ("needs a few more minutes").
class _TimerChips extends StatelessWidget {
  const _TimerChips({
    required this.timers,
    required this.now,
    required this.highlightId,
    required this.onAdd,
    required this.onTake,
    required this.onStop,
    required this.onDismiss,
  });

  final List<KitchenTimer> timers;
  final int now;
  final String? highlightId;
  final void Function(KitchenTimer, int) onAdd;
  final void Function(KitchenTimer, int) onTake;
  final ValueChanged<KitchenTimer> onStop;
  final ValueChanged<KitchenTimer> onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final CoquinaColors extra = CoquinaColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < timers.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: Spacing.xs),
          () {
            final KitchenTimer timer = timers[i];
            final bool finished = timer.isFinished(now);
            final Color bg = finished ? extra.amberContainer : scheme.primaryContainer;
            final Color fg = finished ? extra.amber : scheme.onPrimaryContainer;
            final String label =
                finished ? '${timer.label} · done' : '${timer.label} · ${clock(timer.remainingSeconds(now))}';
            return Container(
              key: ValueKey<String>('timer-${timer.id}'),
              decoration: ShapeDecoration(
                color: bg,
                shape: StadiumBorder(
                  side: timer.id == highlightId ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
                ),
              ),
              padding: const EdgeInsets.only(right: Spacing.xs),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: MenuAnchor(
                      menuChildren: <Widget>[
                        if (finished)
                          MenuItemButton(onPressed: () => onDismiss(timer), child: const Text('Dismiss'))
                        else
                          MenuItemButton(onPressed: () => onStop(timer), child: const Text('Stop timer')),
                      ],
                      builder: (BuildContext context, MenuController menu, Widget? child) => Semantics(
                        button: true,
                        onTapHint: 'Timer options',
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: menu.open,
                          onLongPress: menu.open,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Padding(
                              padding: const EdgeInsets.only(left: 12, right: 4),
                              child: Row(
                                children: <Widget>[
                                  Icon(Icons.timer_rounded, color: fg, size: 18),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge!.copyWith(color: fg),
                                    ),
                                  ),
                                  Icon(Icons.more_vert_rounded, color: fg, size: 18),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Todd's change 1: -1 min (running only; it stops at 0:00, see TimerBook.takeTime).
                  if (!finished) _TimeButton(minutes: -1, label: timer.label, onPressed: () => onTake(timer, 60), tint: fg),
                  _TimeButton(minutes: 1, label: timer.label, onPressed: () => onAdd(timer, 60), tint: fg),
                  _TimeButton(minutes: 5, label: timer.label, onPressed: () => onAdd(timer, 300), tint: fg),
                  if (finished)
                    IconButton(
                      onPressed: () => onDismiss(timer),
                      icon: Icon(
                        Icons.close_rounded,
                        color: fg,
                        semanticLabel: 'Dismiss the ${timer.label.kotlinLowercase()} timer',
                      ),
                    ),
                ],
              ),
            );
          }(),
        ],
      ],
    );
  }
}

/// "For this step": same size and contrast as the step text, one ingredient per line, amount bold.
class _StepDrawer extends StatefulWidget {
  const _StepDrawer({required this.items});

  final List<DisplayIngredient> items;

  @override
  State<_StepDrawer> createState() => _StepDrawerState();
}

class _StepDrawerState extends State<_StepDrawer> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color ink = scheme.onSurface;
    final List<DisplayIngredient> items = widget.items;
    final TextStyle body = cookingBody.copyWith(color: ink);
    InlineSpan line(DisplayIngredient ing) => TextSpan(children: <InlineSpan>[
          if (ing.amountText.kotlinIsNotBlank) ...<InlineSpan>[
            TextSpan(text: ing.amountText, style: const TextStyle(fontWeight: FontWeight.w700)),
            const TextSpan(text: ' '),
          ],
          TextSpan(text: ing.rest),
        ]);
    return Semantics(
      button: items.isNotEmpty,
      onTapHint: items.isEmpty ? null : (_expanded ? 'Collapse' : 'Show the ingredients for this step'),
      child: Material(
        color: scheme.surfaceContainer,
        borderRadius: Radii.sheet,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: items.isEmpty ? null : () => setState(() => _expanded = !_expanded),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(
                left: Spacing.xl,
                right: Spacing.xl,
                top: Spacing.sm,
                bottom: Spacing.sm + MediaQuery.paddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 32),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text('For this step', style: theme.textTheme.labelLarge!.copyWith(color: ink)),
                        ),
                        Text(
                          items.isEmpty
                              ? 'Nothing to measure'
                              : '${items.length} item${items.length == 1 ? '' : 's'} ${_expanded ? '⌄' : '⌃'}',
                          style: theme.textTheme.labelSmall!.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (items.isNotEmpty)
                    if (_expanded)
                      // Big type takes room: cap the drawer and let it scroll so the step stays visible.
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 300),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              for (final DisplayIngredient ing in items)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                                  child: Text.rich(line(ing), style: body),
                                ),
                            ],
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: Spacing.xs),
                        child: Text.rich(
                          TextSpan(children: <InlineSpan>[
                            for (int i = 0; i < items.length; i++) ...<InlineSpan>[
                              if (i > 0) const TextSpan(text: ' · '),
                              line(items[i]),
                            ],
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: body,
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
