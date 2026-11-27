// Port of ui/firstrun/WelcomeScreen.kt. First run, shown only while settings.firstRunDone is false (the router makes
// it the start location): Welcome -> optional Continue with Google (clear Skip) -> the existing herb & spice starter ->
// 3 sample recipes. The starter is the real StarterScreen, hosted as a step of this route (its own "1 of 3" steps and
// back handling work as they do from Pantry). The samples are seeded when the last step opens; [onDone] runs only
// after firstRunDone is saved.
//
// The step, the hero's seed and "arrived signed out" are restorable (Kotlin rememberSaveable), so a recreated screen
// resumes the same step.
//
// Fable-pass fix (Todd: "fix all leftovers"; Kotlin: white on tomato is 3.67:1): the brand colour stays. "COQUINA" is
// large text (Anton 72), where WCAG AA asks 3:1, so it stays white on tomato. The italic promise and the Feedback
// button's label are normal-size text, so each sits on a darker band (black 20% over tomato, the Library avatar's fix):
// white on it is 5.4:1.
import 'dart:async';
import 'dart:io';
import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../account/account_parts.dart';
import '../common/apple_sign_in_button.dart';
import '../common/google_sign_in_button.dart';
import '../common/reviewer_sign_in.dart';
import '../common/state_flow_builder.dart';
import '../feedback/feedback_button.dart';
import '../pantry/starter_screen.dart';
import '../shell/providers.dart';
import '../shell/routes.dart';
import 'welcome_photos.dart';

/// The four first-run steps, in order. Saved by name so a recreated screen resumes the same step.
enum FirstRunStep { welcome, signIn, starter, samples }

/// The line under the Coquina title on the welcome screen, set in italics.
const String firstRunPromise = 'Latin for kitchen';
const String signInHeadline = 'Cook with family and friends';
const String samplesHeadline = 'Here are 3 recipes to get you started';
const String noSamplesHeadline = 'Your recipe box is ready';
const String noSamplesIntro = "You already have recipes on this phone, so we didn't add any samples.";

/// Fable-pass fix: the band behind normal-size white text on the tomato hero (black 20% over tomato = 5.4:1).
final Color welcomeTextBand = Colors.black.withValues(alpha: 0.20);

/// "Here are 3 recipes" only when 3 were really added; the count follows what was stored.
String samplesHeadlineFor(int count) => switch (count) {
      0 => noSamplesHeadline,
      3 => samplesHeadline,
      1 => "Here's a recipe to get you started",
      _ => 'Here are $count recipes to get you started',
    };

/// The `screen` a first-run step sends with feedback.
String feedbackScreenFor(FirstRunStep step) => switch (step) {
      FirstRunStep.welcome => FeedbackScreens.welcome,
      FirstRunStep.signIn => FeedbackScreens.welcomeSignIn,
      FirstRunStep.starter => FeedbackScreens.welcomeStarter,
      FirstRunStep.samples => FeedbackScreens.welcomeSamples,
    };

class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> with RestorationMixin {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  final RestorableString _step = RestorableString(FirstRunStep.welcome.name);
  // A new seed each launch (so the cards are re-picked), saved so a recreated screen keeps the same cards.
  // Phase 6 prep: a Kotlin Long, as WelcomeScreen.kt's `Random.nextLong()` (RestorableInt holds all 64 bits).
  final RestorableInt _seed = RestorableInt(KotlinRandom.defaultRandom.nextLong());
  // Only someone who arrived at the sign-in step signed out is moved on by the auth state (coming Back from the
  // starter while signed in stays put).
  final RestorableBool _arrivedSignedOut = RestorableBool(true);
  StreamSubscription<AuthUser?>? _user;

  @override
  String? get restorationId => 'welcome';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_step, 'step');
    registerForRestoration(_seed, 'seed');
    registerForRestoration(_arrivedSignedOut, 'arrived-signed-out');
    if (initialRestore && oldBucket == null) _arrivedSignedOut.value = _cloud.auth.signedInUser.value == null;
  }

  @override
  void initState() {
    super.initState();
    // Advance on the auth state, not only on the button's result: a sign-in that lands after the screen was recreated
    // (the button's future is gone by then) still moves on.
    _user = _cloud.auth.signedInUser.stream.listen((_) => _followAuth());
    WidgetsBinding.instance.addPostFrameCallback((_) => _followAuth());
  }

  @override
  void dispose() {
    unawaited(_user?.cancel());
    _step.dispose();
    _seed.dispose();
    _arrivedSignedOut.dispose();
    super.dispose();
  }

  FirstRunStep get _current => FirstRunStep.values.firstWhere((FirstRunStep s) => s.name == _step.value,
      orElse: () => FirstRunStep.welcome);

  void _go(FirstRunStep step) => setState(() => _step.value = step.name);

  void _followAuth() {
    if (!mounted || _current != FirstRunStep.signIn) return;
    if (_arrivedSignedOut.value && _cloud.auth.signedInUser.value != null) {
      _arrivedSignedOut.value = false;
      _go(FirstRunStep.starter);
    }
  }

  void _toSignIn() {
    _arrivedSignedOut.value = _cloud.auth.signedInUser.value == null;
    _go(FirstRunStep.signIn);
  }

  @override
  Widget build(BuildContext context) {
    final FirstRunStep step = _current;
    // 0.2.8 review: feedback names the step the person is on, not just "Welcome". Only when the route provides a
    // Feedback button at all (a screen shown on its own shows none).
    final Widget Function(BuildContext, String)? trailing = ref.watch(topBarTrailingProvider);
    final bool hasOuter = TopBarTrailing.maybeOf(context) != null;
    final Widget body = switch (step) {
      FirstRunStep.welcome => _WelcomeStep(seed: _seed.value, onStart: _toSignIn),
      FirstRunStep.signIn => _SignInStep(onNext: () => _go(FirstRunStep.starter)),
      FirstRunStep.starter => StarterScreen(
          onDone: () => _go(FirstRunStep.samples),
          onBack: _toSignIn,
        ),
      FirstRunStep.samples => _SamplesStep(onDone: widget.onDone),
    };
    // Back walks the steps; the starter handles its own pages first (its onBack lands here on step 1).
    return PopScope(
      canPop: step != FirstRunStep.signIn && step != FirstRunStep.starter,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && step == FirstRunStep.signIn) _go(FirstRunStep.welcome);
      },
      child: TopBarTrailing(
        builder: hasOuter && trailing != null ? (BuildContext c) => trailing(c, feedbackScreenFor(step)) : null,
        child: KeyedSubtree(key: ValueKey<FirstRunStep>(step), child: body),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------- 1. Welcome

class _WelcomeStep extends ConsumerStatefulWidget {
  const _WelcomeStep({required this.seed, required this.onStart});

  final int seed;
  final VoidCallback onStart;

  @override
  ConsumerState<_WelcomeStep> createState() => _WelcomeStepState();
}

class _WelcomeStepState extends ConsumerState<_WelcomeStep> {
  List<WelcomeCard>? _cards;

  @override
  void initState() {
    super.initState();
    unawaited(_pick());
  }

  Future<void> _pick() async {
    List<Recipe> recipes;
    try {
      recipes = await ref.read(dataProvider).recipes.all();
    } on Object {
      recipes = const <Recipe>[];
    }
    final List<WelcomeCard> cards =
        pickWelcomeCards(recipes, KotlinRandom.ofLong(widget.seed), photoExists: _localPhotoExists);
    if (mounted) setState(() => _cards = cards);
  }

  @override
  Widget build(BuildContext context) {
    final CoquinaColors colors = CoquinaColors.of(context);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool hasFeedback = TopBarTrailing.maybeOf(context) != null;
    return Material(
      color: scheme.surface,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Tomato hero block: big Anton name, the promise, and the photo cards.
            ColoredBox(
              color: colors.brand,
              child: Padding(
                padding: EdgeInsets.only(
                  top: MediaQuery.paddingOf(context).top + (hasFeedback ? Spacing.sm : Spacing.xxl),
                  bottom: Spacing.xxl,
                  left: Spacing.xl,
                  right: Spacing.xl,
                ),
                child: Column(
                  children: <Widget>[
                    // 0.2.8: the labelled Feedback button, top right of the red block (sign-in trouble is reported
                    // from here). Fable-pass fix: on the darker band.
                    if (hasFeedback) ...<Widget>[
                      IconTheme(
                        data: IconThemeData(color: colors.onBrand),
                        child: FeedbackButtonFill(
                          color: welcomeTextBand,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: <Widget>[TopBarTrailing.here(context)],
                          ),
                        ),
                      ),
                      const SizedBox(height: Spacing.md),
                    ],
                    Semantics(
                      header: true,
                      child: Text(upper('Coquina'), style: text.displayLarge!.copyWith(color: colors.onBrand)),
                    ),
                    const SizedBox(height: Spacing.md),
                    Container(
                      decoration: ShapeDecoration(shape: const StadiumBorder(), color: welcomeTextBand),
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xxs),
                      child: Text(
                        firstRunPromise,
                        textAlign: TextAlign.center,
                        style: text.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                          fontStyle: FontStyle.italic,
                          color: colors.onBrand,
                        ),
                      ),
                    ),
                    const SizedBox(height: Spacing.md + Spacing.sm + Spacing.md),
                    _PhotoCollage(cards: _cards),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Spacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Save recipes from any site in one tap, cook with big friendly steps, and plan the week. '
                    'It all works on this phone, no account needed.',
                    style: text.bodyLarge!.copyWith(color: scheme.onSurface),
                  ),
                  const SizedBox(height: Spacing.md),
                  PrimaryPillButton('Get started', onPressed: widget.onStart),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Photo cards from the person's own recipes (or the bundled samples), gently tilted and overlapping like cards
/// spilled from a recipe box. Decorative: hidden from TalkBack. Holds its height while the pick loads.
class _PhotoCollage extends StatelessWidget {
  const _PhotoCollage({required this.cards});

  final List<WelcomeCard>? cards;

  static const List<double> _tilts = <double>[-7, 4, -3, 6, -5];
  static const List<double> _lifts = <double>[6, -6, 8, -4, 4];

  @override
  Widget build(BuildContext context) {
    final CoquinaColors colors = CoquinaColors.of(context);
    final List<WelcomeCard> list = cards ?? const <WelcomeCard>[];
    return ExcludeSemantics(
      child: SizedBox(
        height: 140,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            for (int i = 0; i < list.length; i++)
              // Compose spacedBy(-14.dp): each card after the first overlaps the one before by 14dp.
              Transform.translate(
                offset: Offset(-14.0 * i + 7.0 * (list.length - 1), _lifts[i % _lifts.length]),
                child: Transform.rotate(
                  angle: _tilts[i % _tilts.length] * pi / 180,
                  child: Container(
                    width: 96,
                    height: 120,
                    foregroundDecoration: BoxDecoration(
                      borderRadius: Radii.card,
                      border: Border.all(color: colors.onBrand, width: 3),
                    ),
                    child: RecipeImage(photo: list[i].photo, title: list[i].title),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A file path / file:// photo that is still on disk; content:// uris are trusted (the resolver decides).
bool _localPhotoExists(String photo) {
  try {
    if (photo.toLowerCase().startsWith('file://')) return File(Uri.parse(photo).toFilePath()).existsSync();
    if (photo.toLowerCase().startsWith('content://')) return true;
    return File(photo).existsSync();
  } on Object {
    return false;
  }
}

// ------------------------------------------------------------------------------------------- 2. Sign in (optional)

class _SignInStep extends ConsumerWidget {
  const _SignInStep({required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CloudServices cloud = ref.read(cloudServicesProvider);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return StateFlowBuilder<AuthUser?>(
      flow: cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? user) => _StepFrame(
        headline: signInHeadline,
        intro: 'Signing in is optional. Coquina works fully on this phone without it.',
        bottom: user == null
            ? <Widget>[
                // Phase 7: Sign in with Apple first on iOS (App Review 4.8); never on Android.
                if (cloud.auth.appleSignInAvailable) AppleSignInButton(onSignedIn: onNext),
                GoogleSignInButton(primary: true, onSignedIn: onNext),
                OutlinePillButton('Skip for now', onPressed: onNext),
                // Todd's change (1.0.23): the low-key link for app store reviewers (email + password).
                ReviewerSignInLink(onSignedIn: onNext),
              ]
            : <Widget>[
                Text(
                  'Signed in as ${user.displayName ?? user.email ?? 'you'}',
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                ),
                PrimaryPillButton('Next', onPressed: onNext),
              ],
        content: const <Widget>[SignInBenefits()],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------- 4. Samples

class _SamplesStep extends ConsumerStatefulWidget {
  const _SamplesStep({required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<_SamplesStep> createState() => _SamplesStepState();
}

class _SamplesStepState extends ConsumerState<_SamplesStep> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<GroceryStorePreference> _store = _cloud.data.settings.storePreference;
  List<Recipe>? _samples;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_seed());
  }

  Future<void> _seed() async {
    List<Recipe> samples;
    try {
      samples = await _cloud.data.seedFirstRunSamples();
    } on Object {
      samples = const <Recipe>[];
    }
    if (mounted) setState(() => _samples = samples);
  }

  Future<void> _finish() async {
    setState(() => _finishing = true);
    await _cloud.data.settings.setFirstRunDone(true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final int? count = _samples?.length;
    return _StepFrame(
      // Until the seed answers, claim nothing (the button stays disabled meanwhile).
      headline: count == null ? 'Setting up your recipe box' : samplesHeadlineFor(count),
      intro: switch (count) {
        null => 'Just a moment.',
        0 => noSamplesIntro,
        1 => "It's in your recipe box now. Keep it, change it or delete it.",
        _ => "They're in your recipe box now. Keep them, change them or delete them.",
      },
      bottom: <Widget>[
        PrimaryPillButton(
          'Open my recipe box',
          enabled: _samples != null && !_finishing,
          onPressed: () => unawaited(_finish()),
        ),
      ],
      content: <Widget>[
        for (final Recipe r in _samples ?? const <Recipe>[]) _SampleRow(r),
        Semantics(header: true, child: const CategoryHeading('Where do you shop?')),
        StreamBuilder<GroceryStorePreference>(
          stream: _store,
          initialData: GroceryStorePreference.kroger,
          builder: (BuildContext context, AsyncSnapshot<GroceryStorePreference> store) => Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: <Widget>[
              for (final GroceryStorePreference s in GroceryStorePreference.values)
                TogglePill(
                  text: s.label,
                  selected: s == store.data,
                  onPressed: () => unawaited(_cloud.data.settings.setStorePreference(s)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SampleRow extends StatelessWidget {
  const _SampleRow(this.recipe);

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        children: <Widget>[
          SizedBox(width: 56, height: 56, child: LetterTile(recipe.title, borderRadius: Radii.thumb)),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(recipe.title, style: cardTitle.copyWith(color: scheme.onSurface)),
                Text(
                  recipe.description,
                  style: Theme.of(context).textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------- shared frame

class _StepFrame extends StatelessWidget {
  const _StepFrame({required this.headline, required this.intro, required this.bottom, required this.content});

  final String headline;
  final String intro;
  final List<Widget> bottom;
  final List<Widget> content;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool hasFeedback = TopBarTrailing.maybeOf(context) != null;
    return Material(
      color: scheme.surface,
      child: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top,
          bottom: MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          children: <Widget>[
            // 0.2.8: the labelled Feedback button, top right (sign-in trouble on these steps can be reported here).
            if (hasFeedback)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                child: IconTheme(
                  data: IconThemeData(color: scheme.onSurface),
                  child: Row(mainAxisAlignment: MainAxisAlignment.end, children: <Widget>[TopBarTrailing.here(context)]),
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(Spacing.xl, hasFeedback ? 0 : Spacing.xl, Spacing.xl, Spacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Semantics(
                      header: true,
                      child: Text(upper(headline), style: text.headlineMedium!.copyWith(color: scheme.primary)),
                    ),
                    const SizedBox(height: Spacing.md),
                    Text(intro, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: Spacing.md + Spacing.xs + Spacing.md),
                    for (int i = 0; i < content.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: Spacing.md),
                      content[i],
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.xl, vertical: Spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (int i = 0; i < bottom.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: Spacing.sm),
                    bottom[i],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
