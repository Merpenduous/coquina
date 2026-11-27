// Port of core/designsystem/Components.kt: the shared widgets every screen uses. Colours, sizes and semantics follow
// the Kotlin composables; where a Flutter Material widget would draw its own defaults (state layers, tap targets,
// disabled colours), the Kotlin values are set explicitly. Phase 5 must-do 2: every Text gets an explicit style,
// because Compose's default is bodyLarge while a Flutter Material resets it to bodyMedium.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../data/sample_recipes.dart';
import '../domain/kotlin_compat.dart';
import '../domain/model/models.dart';
import '../domain/recipe_photos.dart';
import '../services/photos/cloud_photos.dart';
import 'colors.dart';
import 'spacing.dart';
import 'type.dart';

/// Kotlin `LocalTopBarTrailing`: what every top bar ([BrandTopBar], [SubTopBar] and the custom bars) draws after its
/// own actions, at the far right. The shell provides it per screen (the Feedback button with that screen's name);
/// none = nothing (screens built on their own, e.g. in tests).
class TopBarTrailing extends InheritedWidget {
  const TopBarTrailing({super.key, required this.builder, required super.child});

  final WidgetBuilder? builder;

  static WidgetBuilder? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TopBarTrailing>()?.builder;

  /// Draws the provided trailing widget, if any. Put it last in a top bar's row so it sits at the far right.
  static Widget here(BuildContext context) {
    final WidgetBuilder? b = maybeOf(context);
    return b == null ? const SizedBox.shrink() : b(context);
  }

  @override
  bool updateShouldNotify(TopBarTrailing oldWidget) => oldWidget.builder != builder;
}

/// Tab-screen app bar: tomato red, white Anton caps title, paints behind the status bar. Used by Recipes, Plan,
/// Pantry, List, Groups (the `.ph.brand` screens in the mockup). The title's accessibility label is [title] as
/// written, not the capitals.
class BrandTopBar extends StatelessWidget {
  const BrandTopBar(this.title, {super.key, this.actions = const <Widget>[]});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final CoquinaColors colors = CoquinaColors.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: colors.brand,
      child: IconTheme.merge(
        data: IconThemeData(color: colors.onBrand),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: colors.onBrand),
          child: Padding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, end: 6),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Semantics(
                        label: title,
                        excludeSemantics: true,
                        child: Text(
                          upper(title),
                          style: text.headlineLarge!.copyWith(color: colors.onBrand),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    ...actions,
                    TopBarTrailing.here(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sub-screen bar on paper: optional close/back icon, Anton caps title, actions.
class SubTopBar extends StatelessWidget {
  const SubTopBar({
    super.key,
    required this.title,
    this.navIcon = Icons.arrow_back_rounded,
    this.navDescription = 'Back',
    this.onNav,
    this.actions = const <Widget>[],
  });

  final String title;
  final IconData? navIcon;
  final String navDescription;
  final VoidCallback? onNav;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final VoidCallback? nav = onNav;
    final IconData? icon = navIcon;
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: nav != null ? 4 : 16, end: 6),
          child: IconTheme.merge(
            data: IconThemeData(color: scheme.onSurface),
            child: Row(
              children: <Widget>[
                if (nav != null && icon != null)
                  IconButton(onPressed: nav, icon: Icon(icon, semanticLabel: navDescription)),
                Expanded(
                  child: Text(
                    upper(title),
                    style: Theme.of(context).textTheme.headlineSmall!.copyWith(color: scheme.onSurface),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ...actions,
                TopBarTrailing.here(context),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Placeholder for recipes without a photo: paper with a red dotted pattern, red Anton initial, red border. Never a
/// broken-image icon.
class LetterTile extends StatelessWidget {
  const LetterTile(this.title, {super.key, this.borderRadius = Radii.card});

  final String title;
  final BorderRadius borderRadius;

  /// The first letter or digit, upper-cased; "R" when there is none (Kotlin `isLetterOrDigit` + `uppercaseChar`).
  static String initialOf(String title) {
    final String t = title.kotlinTrim();
    for (int i = 0; i < t.length; i++) {
      final int c = t.codeUnitAt(i); // Kotlin iterates UTF-16 chars, as here.
      if (KotlinChar.isLetterOrDigit(c)) return String.fromCharCode(KotlinChar.uppercaseChar(c));
    }
    return 'R';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color accent = scheme.primary;
    return Semantics(
      label: '$title, no photo',
      image: true,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: borderRadius,
            border: Border.all(color: accent, width: 1.5),
          ),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final double width = c.hasBoundedWidth ? c.maxWidth : 48;
              final double fontSize = (width * 0.38).clamp(18.0, 96.0);
              return CustomPaint(
                painter: _DotsPainter(accent.withValues(alpha: 0.55)),
                child: Center(
                  child: Text(
                    initialOf(title),
                    style: Theme.of(context).textTheme.bodyLarge!.copyWith(
                          fontFamily: antonFamily,
                          fontWeight: FontWeight.w400,
                          fontSize: fontSize,
                          color: accent,
                        ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.dot);

  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    const double step = 7;
    const double r = 0.9;
    final Paint paint = Paint()..color = dot;
    for (double y = step / 2; y < size.height; y += step) {
      for (double x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), r, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => oldDelegate.dot != dot;
}

/// Kotlin `LocalCloudPhotos`: where screens get backed-up photos from; none (tests) = the letter tile.
class CloudPhotosScope extends InheritedWidget {
  const CloudPhotosScope({super.key, required this.photos, required super.child});

  final CloudPhotos? photos;

  static CloudPhotos? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CloudPhotosScope>()?.photos;

  @override
  bool updateShouldNotify(CloudPhotosScope oldWidget) => oldWidget.photos != photos;
}

/// Recipe photo with a letter tile fallback (while loading, on error, or when there's no photo). [photoRef] is the
/// recipe's backed-up photo: fetched, once, only while this is on screen and [photo] has nothing to show.
class RecipeImage extends StatefulWidget {
  const RecipeImage({
    super.key,
    required this.photo,
    required this.title,
    this.borderRadius = Radii.card,
    this.photoRef,
  });

  final String? photo;
  final String title;
  final BorderRadius borderRadius;
  final String? photoRef;

  @override
  State<RecipeImage> createState() => _RecipeImageState();
}

class _RecipeImageState extends State<RecipeImage> {
  File? _cloud;
  String? _askedFor;
  FetchTicket? _ticket;
  Timer? _wait;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _askCloud();
  }

  @override
  void didUpdateWidget(RecipeImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoRef != widget.photoRef || oldWidget.photo != widget.photo) _askCloud();
  }

  bool get _photoUsable => RecipePhotos.usable(widget.photo) != null;

  /// Kotlin `rememberCloudPhoto`: the cached copy at once, otherwise wait a moment before downloading, so a photo that
  /// only flies past in a fast scroll costs nothing.
  void _askCloud() {
    final String? ref = widget.photoRef;
    final CloudPhotos? photos = CloudPhotosScope.maybeOf(context);
    final String? key = (ref == null || photos == null || _photoUsable) ? null : ref;
    if (key == _askedFor) return;
    _cancel();
    _askedFor = key;
    _cloud = null;
    if (key == null || photos == null) return;
    photos.cached(key).then((File? here) {
      if (!mounted || _askedFor != key) return;
      if (here != null) {
        setState(() => _cloud = here);
        return;
      }
      _wait = Timer(const Duration(milliseconds: 300), () {
        if (!mounted || _askedFor != key) return;
        final FetchTicket ticket = FetchTicket();
        _ticket = ticket;
        photos.fetch(key, ticket: ticket).then((File? f) {
          if (mounted && _askedFor == key && f != null) setState(() => _cloud = f);
        });
      });
    });
  }

  void _cancel() {
    _wait?.cancel();
    _wait = null;
    _ticket?.cancel();
    _ticket = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? usable = RecipePhotos.usable(widget.photo);
    final Widget tile = LetterTile(widget.title, borderRadius: widget.borderRadius);
    ImageProvider<Object>? provider;
    if (usable != null) {
      final String? asset = SamplePhotos.assetFor(usable);
      if (asset != null) {
        provider = AssetImage(asset);
      } else if (usable.startsWith('http://') || usable.startsWith('https://')) {
        provider = NetworkImage(usable);
      } else {
        final File? file = RecipePhotos.fileOf(usable);
        if (file != null) provider = FileImage(file);
      }
      // A content:// uri (Kotlin-era picker grant) cannot be opened from Flutter: the letter tile, as on an error.
    } else if (_cloud != null) {
      provider = FileImage(_cloud!);
    }
    if (provider == null) return tile;
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: Image(
        image: provider,
        semanticLabel: widget.title,
        fit: BoxFit.cover,
        frameBuilder: (BuildContext context, Widget child, int? frame, bool sync) =>
            (frame == null && !sync) ? Stack(fit: StackFit.passthrough, children: <Widget>[tile, child]) : child,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) => tile,
      ),
    );
  }
}

/// Kotlin `NoteTone`.
enum NoteTone { good, warn }

/// The rounded info strips: red-tint (AI / good news) or amber (warnings only).
class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.icon,
    required this.bold,
    required this.text,
    this.tone = NoteTone.good,
    this.trailing,
  });

  final IconData icon;
  final String bold;
  final String text;
  final NoteTone tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final CoquinaColors extra = CoquinaColors.of(context);
    final (Color bg, Color fg) = switch (tone) {
      NoteTone.good => (scheme.primaryContainer, scheme.onPrimaryContainer),
      NoteTone.warn => (extra.amberContainer, extra.amber),
    };
    final TextStyle style = sized(Theme.of(context).textTheme.bodySmall!, scaledSize(12.5)).copyWith(color: fg);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: bg, borderRadius: Radii.note),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Compose: Modifier.size(18.dp).padding(top = 1.dp) leaves the icon 17 high in an 18 box.
          SizedBox(
            width: 18,
            height: 18,
            child: Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, color: fg, size: 17)),
          ),
          const SizedBox(width: 9),
          Expanded(child: Text.rich(boldThen(bold, text), style: style)),
          if (trailing != null) ...<Widget>[const SizedBox(width: 9), trailing!],
        ],
      ),
    );
  }
}

/// Kotlin `buildBold`: [bold] in SemiBold, a space, then [text].
TextSpan boldThen(String bold, String text) => TextSpan(
      children: <InlineSpan>[
        if (bold.isNotEmpty) TextSpan(text: bold, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (bold.isNotEmpty && text.isNotEmpty) const TextSpan(text: ' '),
        TextSpan(text: text),
      ],
    );

/// "INGREDIENTS ........ 9 found"
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                upper(title),
                style: Theme.of(context).textTheme.titleMedium!.copyWith(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
            ?trailing,
          ],
        ),
      );
}

/// Small all-caps grey label: HERBS, PRODUCE, FRIDGE.
class CategoryHeading extends StatelessWidget {
  const CategoryHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Text(
          text.kotlinUppercase(),
          style: categoryLabel.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}

ButtonStyle _pillStyle(BuildContext context) => ButtonStyle(
      minimumSize: const WidgetStatePropertyAll<Size>(Size(58, 48)),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.symmetric(horizontal: 24, vertical: 8)),
      shape: const WidgetStatePropertyAll<OutlinedBorder>(Radii.pill),
      textStyle: WidgetStatePropertyAll<TextStyle?>(Theme.of(context).textTheme.labelLarge),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      iconSize: const WidgetStatePropertyAll<double>(18),
    );

List<Widget> _pillContent(BuildContext context, String text, IconData? icon, IconData? trailingIcon, int maxLines) =>
    <Widget>[
      if (icon != null) ...<Widget>[Icon(icon, size: 18), const SizedBox(width: 6)],
      // Phase 5b fix: no style of its own. The button's textStyle (labelLarge, _pillStyle) arrives through its
      // DefaultTextStyle WITH the button's content colour (onPrimary, or 38% when disabled); an explicit labelLarge
      // here carried the theme's onSurface and drew a black "Save" on tomato and a black disabled "Back".
      Flexible(
        child: Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (trailingIcon != null) ...<Widget>[const SizedBox(width: 6), Icon(trailingIcon, size: 18)],
    ];

/// 48dp pill, filled accent.
class PrimaryPillButton extends StatelessWidget {
  const PrimaryPillButton(
    this.text, {
    super.key,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.enabled = true,
    this.maxLines = 1,
  });

  final String text;
  final VoidCallback onPressed;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool enabled;
  final int maxLines;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: enabled ? onPressed : null,
        style: _pillStyle(context),
        child: Row(mainAxisSize: MainAxisSize.min, children: _pillContent(context, text, icon, trailingIcon, maxLines)),
      );
}

/// 48dp pill, outlined (1dp outline border, onSurface content).
class OutlinePillButton extends StatelessWidget {
  const OutlinePillButton(
    this.text, {
    super.key,
    required this.onPressed,
    this.icon,
    this.enabled = true,
    this.maxLines = 1,
  });

  final String text;
  final VoidCallback onPressed;
  final IconData? icon;
  final bool enabled;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return OutlinedButton(
      onPressed: enabled ? onPressed : null,
      style: _pillStyle(context).copyWith(
        side: WidgetStatePropertyAll<BorderSide>(BorderSide(color: scheme.outline)),
        foregroundColor: WidgetStateProperty.resolveWith(
          (Set<WidgetState> s) =>
              s.contains(WidgetState.disabled) ? scheme.onSurface.withValues(alpha: 0.38) : scheme.onSurface,
        ),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: _pillContent(context, text, icon, null, maxLines)),
    );
  }
}

/// Pantry gauge: three short bars that empty as you use something. FULL = 3 green, HALF = 2 orange, LOW = 1 red, OUT
/// = none lit (all grey).
class LevelGauge extends StatelessWidget {
  const LevelGauge(this.level, {super.key});

  final PantryLevel level;

  @override
  Widget build(BuildContext context) {
    final Color on = gaugeColor(context, level);
    final Color off = Theme.of(context).colorScheme.outlineVariant;
    return Semantics(
      label: 'Level: ${level.label.toLowerCase()}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < 3; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 2),
            Container(
              width: 14,
              height: 6,
              decoration: BoxDecoration(
                color: i < level.bars ? on : off,
                borderRadius: const BorderRadius.all(Radius.circular(3)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Lit-bar colour for [level] (OUT has no lit bars; it gets the off colour).
Color gaugeColor(BuildContext context, PantryLevel level) {
  final CoquinaColors c = CoquinaColors.of(context);
  return switch (level) {
    PantryLevel.full => c.gaugeGreen,
    PantryLevel.half => c.gaugeOrange,
    PantryLevel.low => c.gaugeRed,
    PantryLevel.out => Theme.of(context).colorScheme.outlineVariant,
  };
}

/// Fable-pass fix (Kotlin's chips, pills, stars and segments were under 48dp): a 48dp-high touch target around
/// [child], which keeps its own (smaller) visual size and stays centred in it. A tap on the visual reaches [child]'s
/// own InkWell (ripple); a tap in the margin runs [onTap]. The layout grows to 48 high where the visual is shorter,
/// as Compose's minimumInteractiveComponentSize would.
class TouchTarget48 extends StatelessWidget {
  const TouchTarget48({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(widthFactor: 1, child: child),
        ),
      );
}

/// Todd's change (1.0.29): "Rating for meals should include happy face rating." Ratings (the meal's own and a group
/// vote) are five faces, frown in red to big smile in green, like the made-it page's "How easy" faces. The value is the
/// same 1..5 as the stars were, so nothing synced changes.
const List<IconData> ratingFaces = <IconData>[
  Icons.sentiment_very_dissatisfied_rounded,
  Icons.sentiment_dissatisfied_rounded,
  Icons.sentiment_neutral_rounded,
  Icons.sentiment_satisfied_rounded,
  Icons.sentiment_very_satisfied_rounded,
];

/// Red to green, one per face.
const List<Color> ratingFaceColors = <Color>[
  Color(0xFFD32F2F),
  Color(0xFFEF6C00),
  Color(0xFFF9A825),
  Color(0xFF7CB342),
  Color(0xFF2E7D32),
];

const List<String> _ratingWords = <String>['did not like it', 'not great', 'it was OK', 'liked it', 'loved it'];

/// What face [i] (1..5) means: "liked it".
String ratingWord(int i) => _ratingWords[i.clamp(1, 5) - 1];

/// The spoken label of face [i] (1..5): "4 of 5, liked it".
String ratingFaceLabel(int i) => '$i of 5, ${ratingWord(i)}';

/// The face for a rating or an average (rounded), or null for none.
IconData? ratingFaceFor(num? rating) {
  if (rating == null || rating <= 0) return null;
  return ratingFaces[(rating.round().clamp(1, 5)) - 1];
}

/// Five faces showing [rating]: the given face in its colour, the others grey (all in colour until one is given).
/// Tappable faces are (size + 12) circles in a 48dp-high target, labelled "1 of 5, did not like it", ...
class FaceRating extends StatelessWidget {
  const FaceRating({super.key, required this.rating, this.size = 18, this.onRate});

  final int? rating;
  final double size;
  final ValueChanged<int>? onRate;

  @override
  Widget build(BuildContext context) {
    final Color off = Theme.of(context).colorScheme.outlineVariant;
    final ValueChanged<int>? rate = onRate;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 1; i <= 5; i++) ...<Widget>[
          if (i > 1) const SizedBox(width: 2),
          _face(i, off, rate),
        ],
      ],
    );
  }

  Widget _face(int i, Color off, ValueChanged<int>? rate) {
    final bool given = rating == i;
    final Color color = rating == null || given ? ratingFaceColors[i - 1] : off;
    final Widget icon = Icon(ratingFaces[i - 1], key: ValueKey<String>('rating-face-$i'), color: color, size: size);
    if (rate == null) return SizedBox(width: size, height: size, child: icon);
    return Semantics(
      label: ratingFaceLabel(i),
      button: true,
      selected: given,
      excludeSemantics: true,
      // 48dp high; each stays size + 12 wide so five fit a 160dp card.
      child: TouchTarget48(
        onTap: () => rate(i),
        child: SizedBox(
          width: size + 12,
          height: size + 12,
          child: Material(
            type: MaterialType.transparency,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: () => rate(i), child: Center(child: icon)),
          ),
        ),
      ),
    );
  }
}

/// The grey segmented control ("My box | Family | Supper Club", "US | Metric").
class Segmented extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.small = false,
  });

  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle base = sized(Theme.of(context).textTheme.labelMedium!, scaledSize(small ? 11.0 : 12.5))
        .copyWith(fontWeight: FontWeight.w600);
    // Fable-pass fix: the control keeps its visual height but sits in a 48dp-high touch area; a tap above or below a
    // segment picks the segment in that column.
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (TapUpDetails d) {
          if (options.isEmpty || !c.hasBoundedWidth) return;
          onSelect((d.localPosition.dx / c.maxWidth * options.length).floor().clamp(0, options.length - 1));
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            heightFactor: 1,
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: const BorderRadius.all(Radius.circular(20)),
              ),
              padding: const EdgeInsets.all(3),
              child: Row(
                children: <Widget>[
                  for (int i = 0; i < options.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      child: Semantics(
                        role: SemanticsRole.tab,
                        selected: i == selected,
                        button: true,
                        child: Material(
                          color: i == selected ? scheme.surface : Colors.transparent,
                          borderRadius: const BorderRadius.all(Radius.circular(17)),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => onSelect(i),
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: small ? 5 : 7, horizontal: 8),
                              child: Text(
                                options[i],
                                style: base.copyWith(
                                  color: i == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Filter chip in the mockup style: outlined 8dp, red-tint when on. Announced as a checkbox (checked = on).
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.text,
    required this.selected,
    required this.onPressed,
    this.icon,
  });

  final String text;
  final bool selected;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Semantics(
      checked: selected,
      // Fable-pass fix: a 48dp touch target around the 32dp chip.
      child: TouchTarget48(
        onTap: onPressed,
        child: Material(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: Radii.chip,
            side: selected ? BorderSide.none : BorderSide(color: scheme.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (icon != null) ...<Widget>[Icon(icon, color: fg, size: 16), const SizedBox(width: 5)],
                    Flexible(
                      child: Text(
                        text,
                        style: Theme.of(context).textTheme.labelMedium!.copyWith(color: fg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Big "spice rack" toggle pill: outlined, or solid accent with a check when on.
class TogglePill extends StatelessWidget {
  const TogglePill({super.key, required this.text, required this.selected, required this.onPressed});

  final String text;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = selected ? scheme.onPrimary : scheme.onSurface;
    return Semantics(
      checked: selected,
      // Fable-pass fix: a 48dp touch target around the 36dp pill.
      child: TouchTarget48(
        onTap: onPressed,
        child: Material(
          color: selected ? scheme.primary : Colors.transparent,
          shape: StadiumBorder(side: BorderSide(color: selected ? scheme.primary : scheme.outline)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: selected ? 9 : 13, end: 13),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (selected) ...<Widget>[Icon(Icons.check_rounded, color: fg, size: 16), const SizedBox(width: 5)],
                    Flexible(
                      child: Text(
                        text,
                        style: sized(Theme.of(context).textTheme.labelLarge!, scaledSize(13)).copyWith(color: fg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Stable tile tint for a title (used behind plan thumbnails etc.): Kotlin `abs(key.hashCode()) % tiles.size`.
Color tileTintFor(BuildContext context, String key) {
  final List<Color> tiles = CoquinaColors.of(context).tiles;
  return tiles[javaStringHash(key).abs() % tiles.length];
}

/// Compose's Material3 Checkbox as drawn with `onCheckedChange = null` (the row around it is the toggle): a 20dp box
/// with a 2dp border and 2dp corners inside 2dp padding, primary with an onPrimary tick when checked, an
/// onSurfaceVariant outline when not. Flutter's Checkbox would draw its disabled colours when it is not tappable.
class CoquinaCheckbox extends StatelessWidget {
  const CoquinaCheckbox({super.key, required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 24,
      height: 24,
      child: CustomPaint(
        painter: _CheckboxPainter(
          checked: checked,
          box: checked ? scheme.primary : scheme.onSurfaceVariant,
          tick: scheme.onPrimary,
        ),
      ),
    );
  }
}

class _CheckboxPainter extends CustomPainter {
  _CheckboxPainter({required this.checked, required this.box, required this.tick});

  final bool checked;
  final Color box;
  final Color tick;

  @override
  void paint(Canvas canvas, Size size) {
    const double stroke = 2;
    final Rect outer = const Offset(2, 2) & const Size(20, 20);
    if (checked) {
      canvas.drawRRect(RRect.fromRectAndRadius(outer, const Radius.circular(2)), Paint()..color = box);
      // Compose's check path: (0.2, 0.5) -> (0.4, 0.7) -> (0.8, 0.3) of the box, stroked 2dp, square caps.
      final Path path = Path()
        ..moveTo(outer.left + 20 * 0.2, outer.top + 20 * 0.5)
        ..lineTo(outer.left + 20 * 0.4, outer.top + 20 * 0.7)
        ..lineTo(outer.left + 20 * 0.8, outer.top + 20 * 0.3);
      canvas.drawPath(
        path,
        Paint()
          ..color = tick
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.square,
      );
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(outer.deflate(stroke / 2), const Radius.circular(1)),
        Paint()
          ..color = box
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_CheckboxPainter old) => old.checked != checked || old.box != box || old.tick != tick;
}
