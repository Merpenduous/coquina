// Port of ui/cooking/CookingScreen.kt, with Todd's two cook-timer changes (HANDOVER "Phase 5: changes Todd wants"):
//  1. a -1 min button beside +1 / +5 (see TimerBook.takeTime / takePending for the 0:00 rule);
//  2. timers show only at the bottom, above Back / Next step, not also in a row under the step text.
// Todd's changes (1.0.2): each timer is two rows (name, then time + buttons); no timer under one minute (timersIn);
// no "For this step" ingredient drawer at the bottom (the amounts are in the step text).
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/advanced_feature.dart';
import '../../domain/contracts.dart';
import '../../domain/cooking/inline_amounts.dart';
import '../../domain/cooking/voice_commands.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../common/reading_text_scale.dart';
import '../common/advanced_features.dart';
import '../common/messages.dart';
import '../common/platform_actions.dart';
import '../detail/recipe_text.dart';
import '../../services/voice/natural_voice.dart';
import '../shell/providers.dart';
import 'cooking_controller.dart';
import 'rate_later.dart';
import 'hands_free.dart';
import 'natural_voice_io.dart';
import 'voice.dart';
import 'voice_pack.dart';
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
  const CookingScreen({
    super.key,
    required this.recipeId,
    required this.servings,
    required this.onClose,
    this.together,
    this.simplified = false,
  });

  final String recipeId;

  /// 0 = the recipe's own servings.
  final int servings;
  final VoidCallback onClose;
  final CookTogetherHooks? together;

  /// Open on the simplified steps (when the recipe has them), as the recipe page was showing.
  final bool simplified;

  @override
  ConsumerState<CookingScreen> createState() => _CookingScreenState();
}

class _CookingScreenState extends ConsumerState<CookingScreen> {
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  late final TimerManager _timers = ref.read(timerManagerProvider);
  /// Todd's change (1.0.22): the listening loop is hands_free.dart (keeps listening, pauses while reading aloud, the
  /// offline voice pack on a phone with no recognizer).
  /// Built on first use, never in [dispose]: reading `ref` there throws once the widget is unmounted.
  HandsFree? _handsMade;
  HandsFree get _hands => _handsMade ??= HandsFree(_voiceOut(), pack: ref.read(voicePackProvider));

  /// Todd's change (1.0.39): a natural voice reads when one is picked in Settings (and Advanced features are on); the
  /// phone's own voice otherwise, or whenever the natural one can't.
  NaturalVoice? get _natural => ref.read(cloudServicesProvider).naturalVoice;
  String? _cookVoice;
  NaturalVoice? _naturalHeld;

  VoiceIO _voiceOut() {
    final VoiceIO phone = ref.read(voiceIOProvider);
    final NaturalVoice? natural = _natural;
    if (natural == null) return phone;
    return NaturalVoiceIO(phone, natural,
        voice: () => _naturalAllowed() ? _cookVoice : null,
        recipeKey: recipeKeyOf(widget.recipeId));
  }

  Set<AdvancedFeature> _offNow() => ref.read(advancedOffProvider).value ?? const <AdvancedFeature>{};

  bool _naturalAllowed() =>
      ref.read(advancedFeaturesProvider).value != false && !_offNow().contains(AdvancedFeature.voice);

  bool _simplifyAllowed() =>
      ref.read(advancedFeaturesProvider).value != false && !_offNow().contains(AdvancedFeature.simplify);

  void _onNaturalNotice() {
    final String? text = _natural?.notice.value;
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (text == null || m == null || !mounted) return;
    m.hideCurrentSnackBar();
    m.showSnackBar(coquinaSnackBar(context, text));
  }

  /// Todd's change (1.0.6): hands-free.
  bool _handsFree = false;
  late final CookingController _vm = CookingController(
    ref.read(cloudServicesProvider),
    widget.recipeId,
    widget.servings,
    recipeSource: widget.together?.recipe,
    filesDir: ref.read(appFilesDirProvider),
    // Todd's change (1.0.16): never the simplified steps while Advanced features are off.
    simplified: widget.simplified && _simplifyAllowed(),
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

  /// Todd's change (1.0.18): where the "Added ... to your list" bar shows (see [build]).
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();

  /// Todd's change (1.0.18): a long press on an amount written into the step puts that ingredient on the grocery
  /// list, with the recipe page's words, plus Undo.
  Future<void> _addIngredient(int index) async {
    final (String, List<(GroceryItem?, GroceryItem)>?)? done = await _vm.addIngredientToList(index);
    if (done == null || !mounted) return;
    final (String msg, List<(GroceryItem?, GroceryItem)>? changes) = done;
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (m == null) return;
    final bool undo = changes != null && changes.isNotEmpty;
    m.hideCurrentSnackBar();
    m.showSnackBar(coquinaSnackBar(
      context,
      msg,
      actionLabel: undo ? 'Undo' : null,
      onAction: undo ? () => _vm.undoIngredientAdd(changes) : null,
      showClose: undo,
    ));
  }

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
    final NaturalVoice? natural = _naturalHeld = _natural;
    if (natural != null) {
      natural.reset();
      natural.notice.addListener(_onNaturalNotice);
      unawaited(ref.read(cloudServicesProvider).data.settings.cookVoice().then((String? v) {
        if (mounted) _cookVoice = isNaturalVoice(v) ? v : null;
      }, onError: (Object _) {}));
    }
  }

  @override
  void dispose() {
    _handsFree = false;
    final HandsFree? hands = _handsMade;
    if (hands != null) unawaited(hands.stop());
    _platform.keepScreenOn(false);
    _naturalHeld?.notice.removeListener(_onNaturalNotice);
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

  /// Hands-free on or off (the mic in the top row).
  Future<void> _toggleHandsFree() async {
    if (_handsFree) {
      setState(() => _handsFree = false);
      await _hands.stop();
      return;
    }
    final HandsFreeTrouble? trouble = await _hands.start(
      onCommand: _obey,
      onStopped: (HandsFreeTrouble why) {
        if (!mounted) return;
        setState(() => _handsFree = false);
        unawaited(_explainHandsFree(why));
      },
    );
    if (!mounted) {
      unawaited(_hands.stop());
      return;
    }
    if (trouble != null) {
      await _explainHandsFree(trouble);
      return;
    }
    setState(() => _handsFree = true);
    showToast(
      context,
      _hands.engine == HandsFreeEngine.offline
          ? 'Listening with the offline voice pack. Say "next step", "step 3" or "read step 2".'
          : 'Listening. Say "next step", "step 3" or "read step 2".',
    );
  }

  /// Todd's change (1.0.22): why hands-free can't run and how to fix it, with "Download" when the voice pack would help.
  Future<void> _explainHandsFree(HandsFreeTrouble why) async {
    final bool offered = await _hands.packOffered();
    if (!mounted) return;
    final HandsFreeMessage m =
        handsFreeMessage(why, packOffered: offered, iPhone: defaultTargetPlatform == TargetPlatform.iOS);
    final TextTheme t = Theme.of(context).textTheme;
    final bool? download = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(m.title, style: t.headlineSmall),
        content: Text(m.body, style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(m.offerPack ? 'Not now' : 'OK')),
          if (m.offerPack)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Download (${VoicePack.sizeLabel})'),
            ),
        ],
      ),
    );
    if ((download ?? false) && mounted) unawaited(_downloadVoicePack());
  }

  /// Todd's change (1.0.22): gets the voice pack, then turns hands-free on with it.
  Future<void> _downloadVoicePack() async {
    final VoicePack? pack = _hands.pack;
    if (pack == null) return;
    showToast(context, 'Downloading the voice pack (${VoicePack.sizeLabel}). Hands-free starts when it is ready.');
    final bool ok = await pack.download();
    if (!mounted) return;
    if (!ok) {
      final VoicePackState s = pack.state.value;
      showToast(context, s is VoicePackFailed ? s.message : "Couldn't download the voice pack");
      return;
    }
    if (!_handsFree) await _toggleHandsFree();
  }

  /// One spoken command. Steps are 1-based, as on screen; a step number out of range is ignored.
  Future<void> _obey(VoiceCommand command) async {
    final CookingUiState s = _vm.state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null) return;
    final List<Step> steps = s.steps;
    final int last = steps.isEmpty ? 0 : steps.length - 1;
    final int current = _page > last ? last : _page;
    String textOf(int i) {
      final Step step = steps[i];
      return InlineAmounts.build(step.text, recipe.ingredients, s.factor, s.unitSystem, step.section).text;
    }

    switch (command) {
      case VoiceNext():
        if (_page < steps.length) _toPage(_page + 1); // past the last step: "You made it!"
      case VoiceBack():
        if (_page > 0) _toPage(_page - 1);
      case VoiceGoTo(:final int step):
        if (step >= 1 && step <= steps.length) _toPage(step - 1);
      case VoiceRead(:final int? step):
        if (steps.isEmpty) return;
        final int i = step == null ? current : step - 1;
        if (i < 0 || i > last) return;
        if (i != current) _toPage(i);
        // Not listening while it talks, so it never hears itself.
        await _hands.say('Step ${i + 1}. ${textOf(i)}');
      case VoiceQuiet():
        await _hands.io.stopSpeaking();
      // Todd's change (1.0.26): timers and the ingredient list by voice.
      case VoiceStartTimer():
        if (steps.isEmpty || _page > last) return;
        final List<DetectedTimer> found = timersIn(textOf(current));
        if (found.isEmpty) {
          await _hands.say('This step has no time to start.');
          return;
        }
        _startTimer(found.first, '${s.showSimplified ? 's' : 'o'}:$current:${found.first.start}');
        await _hands.say('Started the ${found.first.label.toLowerCase()} timer.');
      case VoiceStopTimer():
        final List<KitchenTimer> running = <KitchenTimer>[for (final KitchenTimer t in _timers.timers.value) if (!t.done) t];
        if (running.isEmpty) {
          await _hands.say('No timer is running.');
          return;
        }
        final KitchenTimer newest = running.reduce((KitchenTimer a, KitchenTimer b) => a.endsAtMillis >= b.endsAtMillis ? a : b);
        _timers.cancel(newest.id);
        await _hands.say('Stopped the ${newest.label.toLowerCase()} timer.');
      case VoiceIngredients():
        final List<String> lines = <String>[
          for (final Ingredient i in recipe.ingredients) if (i.raw.trim().isNotEmpty || i.name.trim().isNotEmpty) i.raw.trim().isEmpty ? i.name : i.raw,
        ];
        await _hands.say(lines.isEmpty ? 'This recipe lists no ingredients.' : 'Ingredients. ${lines.join('. ')}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Todd's change (1.0.39): the Original / Simplified choice also needs Simplify's own switch.
    final bool advanced = featureOn(ref, AdvancedFeature.simplify);
    // Todd's change (1.0.18): a messenger and Scaffold of Cook mode's own, only so the "Added ... to your list" bar has
    // somewhere to show (the screen had no Scaffold). No app bar, the same colour and no keyboard resize, so the page
    // lays out exactly as before.
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surfaceContainerLowest,
        resizeToAvoidBottomInset: false,
        body: _screenBody(context, scheme, advanced),
      ),
    );
  }

  Widget _screenBody(BuildContext context, ColorScheme scheme, bool advanced) {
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
          return _content(context, recipe, state, advanced);
        },
      ),
    );
  }

  Widget _content(BuildContext context, Recipe recipe, CookingUiState state, bool advanced) {
    final List<Step> steps = state.steps;
    final int stepPages = steps.isEmpty ? 1 : steps.length;
    final int madeItPage = stepPages; // the extra last page
    final bool onMadeIt = _page >= madeItPage;
    final int page = _page > stepPages - 1 ? stepPages - 1 : _page;
    final bool isLast = page == stepPages - 1;
    final CookTogetherHooks? together = widget.together;
    final String prefix = state.showSimplified ? 's' : 'o';
    // Todd's change (1.0.16): with Advanced features off there is no Original / Simplified choice and Cook mode shows
    // the original steps (the saved simplified ones are kept for when the switch is back on).
    if (!advanced && state.showSimplified) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_simplifyAllowed()) _vm.setShowSimplified(false);
      });
    }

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
              handsFree: _handsFree,
              onHandsFree: () => unawaited(_toggleHandsFree()),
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
                  if (advanced && state.hasSimplified && !onMadeIt)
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
              // Todd's change (1.0.25): pinch the step text bigger or smaller (kept for the recipe page too).
              child: PinchTextScale(
                child: PageView.builder(
                controller: _pager,
                itemCount: cookingPageCount(steps.length),
                onPageChanged: (int p) {
                  if (p >= madeItPage) _vm.reachedMadeIt(); // Todd's change (1.0.29): the cook's time stops here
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
                    onAddIngredient: (int i) => unawaited(_addIngredient(i)),
                    // Todd's change (1.0.29): swipe up at the end of a step goes on, like swiping left (the last
                    // step goes to "You made it!").
                    onSwipeUpAtEnd: () => _toPage(index + 1),
                  );
                },
              ),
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
                      // Todd's change (1.0.2): the "For this step" drawer under these buttons is gone, so they keep
                      // clear of the system bar themselves.
                      padding: EdgeInsets.only(top: Spacing.md, bottom: Spacing.md + MediaQuery.paddingOf(context).bottom),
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
              // Todd's change (1.0.2): "Don't put ingredients at bottom, they are in the step". Kotlin's "For this step"
              // drawer is not drawn: the step text already carries each amount ("Whisk in 2 cups flour").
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
            ease: state.madeItEase,
            note: state.madeItNote,
            photo: state.madeItPhoto,
            saving: state.saving,
            photoBusy: state.photoBusy,
            title: recipe.title,
            onEase: _vm.setMadeItEase,
            onNote: _vm.setMadeItNote,
            onPickPhoto: () async {
              final String? path = await _platform.pickPhoto();
              if (path != null) await _vm.attachPhoto(path);
            },
            onRemovePhoto: _vm.removePhoto,
            onSave: () => _vm.saveMadeIt((bool ok) {
              if (!mounted) return;
              showToast(context, ok ? 'Saved. Nice cooking!' : "Couldn't save this cook");
              // Todd's change (1.0.5): the meal's stars are asked half an hour on, once it has been eaten.
              if (ok) askLater(ref.read(rateLaterProvider), recipe);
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

class _TopRow extends StatelessWidget {
  const _TopRow({required this.title, required this.onClose, this.handsFree = false, this.onHandsFree});

  final String title;
  final VoidCallback onClose;

  /// Todd's change (1.0.6): the hands-free mic (filled while listening).
  final bool handsFree;
  final VoidCallback? onHandsFree;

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
          if (onHandsFree != null)
            IconButton(
              onPressed: onHandsFree,
              isSelected: handsFree,
              icon: Icon(
                handsFree ? Icons.mic_rounded : Icons.mic_none_rounded,
                color: handsFree ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                semanticLabel: handsFree ? 'Stop hands-free' : 'Hands-free: control by voice',
              ),
            ),
          if (trailing) TopBarTrailing.here(context) else if (onHandsFree == null) const SizedBox(width: 48, height: 48),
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
/// How far (logical pixels) a swipe up must pull past the end of a step to go to the next one (1.0.29).
const double cookSwipeUpDistance = 48;

class _StepPage extends StatefulWidget {
  const _StepPage({
    required this.number,
    required this.step,
    required this.ingredients,
    required this.factor,
    required this.unitSystem,
    required this.onTimer,
    required this.onAddIngredient,
    this.onSwipeUpAtEnd,
  });

  final int number;
  final Step? step;
  final List<Ingredient> ingredients;
  final double factor;
  final UnitSystem unitSystem;
  final ValueChanged<DetectedTimer> onTimer;

  /// Todd's change (1.0.18): a long press on a written-in amount; the index is into Recipe.ingredients.
  final ValueChanged<int> onAddIngredient;

  /// Todd's change (1.0.29): a swipe up that starts with the step already scrolled to its end (a short step always is).
  final VoidCallback? onSwipeUpAtEnd;

  @override
  State<_StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<_StepPage> {
  final List<GestureRecognizer> _recognizers = <GestureRecognizer>[];

  /// Swipe up past the end: armed only when the drag starts at the end, so scrolling a long step down never skips it.
  bool _startedAtEnd = false;
  double _pull = 0;
  bool _fired = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || widget.onSwipeUpAtEnd == null) return false;
    if (n is ScrollStartNotification) {
      _startedAtEnd = n.dragDetails != null && n.metrics.pixels >= n.metrics.maxScrollExtent - 1;
      _pull = 0;
      _fired = false;
    } else if (n is OverscrollNotification) {
      if (_startedAtEnd && !_fired && n.dragDetails != null && n.overscroll > 0) {
        _pull += n.overscroll;
        if (_pull >= cookSwipeUpDistance) {
          _fired = true;
          widget.onSwipeUpAtEnd!();
        }
      }
    } else if (n is ScrollEndNotification) {
      _startedAtEnd = false;
      _pull = 0;
    }
    return false;
  }

  void _dropRecognizers() {
    for (final GestureRecognizer r in _recognizers) {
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
      final int? ing = r.ingredientIndex;
      GestureRecognizer? tap;
      if (t != null) {
        tap = TapGestureRecognizer()..onTap = () => widget.onTimer(t);
        _recognizers.add(tap);
      } else if (ing != null) {
        // Todd's change (1.0.18): a long press on "2 cups flour" adds the flour to the grocery list (a timer keeps its
        // tap). The same long-press feedback the recipe page's ingredient row gives (InkWell's).
        tap = LongPressGestureRecognizer()
          ..onLongPress = () {
            Feedback.forLongPress(context);
            widget.onAddIngredient(ing);
          };
        _recognizers.add(tap);
      }
      spans.add(TextSpan(text: r.text, style: style, recognizer: tap));
    }
    final String? detail = step.detail;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: SingleChildScrollView(
      // Always scrollable (and clamped) so a short step still sees the drag and reports the pull past its end.
      physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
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
            child: ReadingText(
              child: Text.rich(
                TextSpan(children: spans),
                key: const ValueKey<String>('cook-step-text'),
                style: cookingBody.copyWith(color: scheme.onSurface),
              ),
            ),
          ),
          if (detail != null && detail.kotlinIsNotBlank)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: ReadingText(
                  child: Text(detail, style: theme.textTheme.bodyLarge!.copyWith(color: scheme.onSurfaceVariant))),
            ),
          const SizedBox(height: Spacing.lg),
        ],
      ),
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
///
/// Todd's change (1.0.2): "Timer name on its own row, timer below": the name ("Roast") on the first row, the time and
/// its buttons on the row beneath, so a long name never squeezes the controls.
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
    final TextStyle style = theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface);
    return Container(
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: Radii.card),
      padding: const EdgeInsets.only(left: Spacing.md, right: Spacing.xs, top: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.timer_rounded, color: scheme.primary, size: 20),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Text(timer.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              const SizedBox(width: 20 + Spacing.sm),
              Expanded(
                child: Text(
                  duration(timer.seconds + extraSeconds),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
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
        ],
      ),
    );
  }
}

/// One card per started timer. A tap never cancels: the name row opens a menu with Stop / Dismiss; -1 / +1 / +5 min
/// change a running timer, and +1 / +5 restart one that rang ("needs a few more minutes").
///
/// Todd's change (1.0.2): "Timer name on its own row, timer below": the name (with the menu) on the first row, the
/// countdown and its buttons on the row beneath (Kotlin drew one pill, "Roast · 34:59 [-1] [+1] [+5]").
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
            final String time = finished ? 'done' : clock(timer.remainingSeconds(now));
            return Container(
              key: ValueKey<String>('timer-${timer.id}'),
              decoration: ShapeDecoration(
                color: bg,
                shape: RoundedRectangleBorder(
                  borderRadius: Radii.card,
                  side: timer.id == highlightId ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
                ),
              ),
              padding: const EdgeInsets.only(right: Spacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  MenuAnchor(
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
                        borderRadius: Radii.card,
                        onTap: menu.open,
                        onLongPress: menu.open,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 40),
                          child: Padding(
                            padding: const EdgeInsets.only(left: 12, right: 4),
                            child: Row(
                              children: <Widget>[
                                Icon(Icons.timer_rounded, color: fg, size: 18),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    timer.label,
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
                  Row(
                    children: <Widget>[
                      const SizedBox(width: 12 + 18 + 6),
                      Expanded(
                        child: Text(
                          time,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium!.copyWith(color: fg),
                        ),
                      ),
                      // Todd's change 1: -1 min (running only; it stops at 0:00, see TimerBook.takeTime).
                      if (!finished)
                        _TimeButton(minutes: -1, label: timer.label, onPressed: () => onTake(timer, 60), tint: fg),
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
                ],
              ),
            );
          }(),
        ],
      ],
    );
  }
}
