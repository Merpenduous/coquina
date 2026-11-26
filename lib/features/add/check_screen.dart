// Port of ui/add/CheckScreen.kt.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/recipe_photos.dart';
import '../../importer/recipe_importer.dart';
import '../common/safety_ui.dart';
import '../shell/providers.dart';
import 'add_controllers.dart';
import 'drafts.dart';
import 'form_fields.dart';

class CheckScreen extends ConsumerStatefulWidget {
  const CheckScreen({
    super.key,
    required this.draftKey,
    required this.onClose,
    required this.onSaved,
    required this.onOpenExisting,
  });

  final String draftKey;
  final VoidCallback onClose;
  final ValueChanged<String> onSaved;
  final ValueChanged<String> onOpenExisting;

  @override
  ConsumerState<CheckScreen> createState() => _CheckScreenState();
}

class _CheckScreenState extends ConsumerState<CheckScreen> {
  late final CheckController _vm =
      CheckController(ref.read(cloudServicesProvider), widget.draftKey, filesDir: ref.read(appFilesDirProvider));
  String? _reportedSave;

  @override
  void initState() {
    super.initState();
    _vm.state.addListener(_onState);
  }

  void _onState() {
    final String? id = _vm.state.value.savedId;
    if (id != null && id != _reportedSave) {
      _reportedSave = id;
      widget.onSaved(id);
    }
  }

  @override
  void dispose() {
    _vm.state.removeListener(_onState);
    _vm.dispose();
    super.dispose();
  }

  void _discardAndClose() {
    _vm.discard();
    widget.onClose();
  }

  /// A typed or imported recipe lives only in this draft until Save: ask before throwing it away.
  Future<void> _close() async {
    final CheckUiState s = _vm.state.value;
    if (!s.wouldLoseWork) {
      _discardAndClose();
      return;
    }
    final TextTheme t = Theme.of(context).textTheme;
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(s.editing ? 'Discard your changes?' : 'Discard this recipe?', style: t.headlineSmall),
        content: Text(
          s.editing ? 'The saved recipe stays as it was.' : "It hasn't been saved, so it can't be brought back.",
          style: t.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Discard')),
        ],
      ),
    );
    if ((discard ?? false) && mounted) _discardAndClose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _close();
      },
      child: Material(
        color: scheme.surface,
        child: ValueListenableBuilder<CheckUiState>(
          valueListenable: _vm.state,
          builder: (BuildContext context, CheckUiState state, _) {
            final String? hint = state.saveError ?? state.saveHint;
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                children: <Widget>[
                  SubTopBar(
                    title: state.editing ? 'Edit the recipe' : 'Check the recipe',
                    navIcon: Icons.close_rounded,
                    navDescription: 'Close',
                    onNav: _close,
                  ),
                  if (state.expired)
                    _ExpiredDraft(onClose: _close)
                  else ...<Widget>[
                    Expanded(child: _form(context, state)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (hint != null) ...<Widget>[
                            Text(
                              hint,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall!.copyWith(
                                color: state.saveError != null ? scheme.error : scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: Spacing.xs),
                          ],
                          PrimaryPillButton(
                            state.editing ? 'Save changes' : 'Save to My box',
                            onPressed: _vm.save,
                            enabled: state.saveHint == null && !state.saving,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _form(BuildContext context, CheckUiState state) {
    final PendingRecipe? pending = state.pending;
    if (pending == null) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String? summary = pending.cleanUpSummary;
    final String? missing = state.missingNote;
    final bool addable = pending.missing.any(
      (RecipePart it) => it == RecipePart.ingredients || it == RecipePart.steps || it == RecipePart.title,
    );
    final bool hasPhoto = RecipePhotos.usable(state.photo) != null || state.photoRef != null;
    final String? source = pending.recipe.sourceName;
    final String? yieldText = pending.recipe.yieldText;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: spaced(<Widget>[
          if (pending.origin == DraftOrigin.link && summary != null)
            NoteCard(icon: Icons.auto_awesome_rounded, bold: 'Cleaned up.', text: summary),
          // 1.0.13 (App Store 5.1.2): a draft read by advanced features (Snap) can be reported.
          if (pending.aiAnswer != null) ReportAnswerButton(kind: 'scan', answer: () => pending.aiAnswer!),
          if (state.duplicate != null) _DuplicateNote(match: state.duplicate!, onOpenExisting: _openExisting),
          if (missing != null)
            NoteCard(
              icon: Icons.travel_explore_rounded,
              bold: missing,
              text: addable ? 'Add them below.' : 'You can save it without.',
              tone: NoteTone.warn,
            ),
          if (hasPhoto)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: RecipeImage(
                  photo: state.photo,
                  photoRef: state.photoRef,
                  title: state.title.kotlinIsBlank ? pending.recipe.title : state.title,
                ),
              ),
            ),
          // Fable-pass fix: editing a saved recipe can change or remove its photo (Kotlin could not).
          if (state.editing) _photoButtons(hasPhoto, state.photoBusy),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: OneLineField(
              label: 'Title',
              value: state.title,
              onChanged: _vm.setTitle,
              isError: state.title.kotlinIsBlank,
              errorText: 'A title is needed.',
              capitalization: TextCapitalization.words,
            ),
          ),
          if (source != null && source.kotlinIsNotBlank)
            Row(
              children: <Widget>[
                Icon(Icons.link_rounded, color: scheme.primary, size: 16),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(left: Spacing.xs),
                    child: Text('From $source', style: theme.textTheme.labelMedium!.copyWith(color: scheme.primary)),
                  ),
                ),
              ],
            ),
          if (state.tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Wrap(
                spacing: 6,
                children: <Widget>[
                  for (final TagUi tag in state.tags)
                    TagChip(
                      text: tag.suggested && !tag.selected ? '${tag.name}?' : tag.name,
                      selected: tag.selected,
                      onPressed: () => _vm.toggleTag(tag.name),
                      icon: tag.suggested ? Icons.auto_awesome_rounded : null,
                    ),
                ],
              ),
            ),
          _AddTagField(onAdd: _vm.addTag),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: CourseChips(selected: state.courses, onToggle: _vm.toggleCourse),
          ),
          Row(
            children: <Widget>[
              Expanded(child: NumberField('Serves', state.servings, _vm.setServings)),
              const SizedBox(width: Spacing.sm),
              Expanded(child: NumberField('Prep', state.prep, _vm.setPrep)),
              const SizedBox(width: Spacing.sm),
              Expanded(child: NumberField('Cook', state.cook, _vm.setCook)),
              const SizedBox(width: Spacing.sm),
              Expanded(child: NumberField('Total', state.total, _vm.setTotal)),
            ],
          ),
          if (yieldText != null && yieldText.kotlinIsNotBlank)
            Text(yieldText, style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
          SectionHeader('Ingredients', trailing: _FoundCount(state.ingredientCount)),
          MultilineField(
            value: state.ingredients,
            onChanged: _vm.setIngredients,
            placeholder: 'Add the ingredients, one per line',
            supporting: 'One ingredient per line.',
          ),
          SectionHeader('Steps', trailing: _FoundCount(state.stepCount)),
          MultilineField(
            value: state.steps,
            onChanged: _vm.setSteps,
            placeholder: 'Add the steps, one per line',
            supporting: 'One step per line.',
            minHeight: 180,
          ),
          const SizedBox(height: Spacing.md),
        ], Spacing.sm),
      ),
    );
  }

  Widget _photoButtons(bool hasPhoto, bool busy) => Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: <Widget>[
          OutlinePillButton(
            busy ? 'Adding photo…' : (hasPhoto ? 'Change photo' : 'Add a photo'),
            icon: Icons.photo_camera_rounded,
            enabled: !busy,
            onPressed: () => _vm.changePhoto(ref.read(platformActionsProvider)),
          ),
          if (hasPhoto)
            OutlinePillButton('Remove photo', icon: Icons.hide_image_rounded, enabled: !busy, onPressed: _vm.removePhoto),
        ],
      );

  void _openExisting(String id) {
    _vm.discard();
    widget.onOpenExisting(id);
  }
}

class _ExpiredDraft extends StatelessWidget {
  const _ExpiredDraft({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.xxl),
        child: Column(
          children: <Widget>[
            Semantics(
              header: true,
              child: Text(
                'This draft expired. Start again.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
            const SizedBox(height: Spacing.md),
            PrimaryPillButton('Start again', onPressed: onClose),
          ],
        ),
      );
}

/// "Add a tag": type one and press Add or the keyboard's Done.
class _AddTagField extends StatefulWidget {
  const _AddTagField({required this.onAdd});

  final ValueChanged<String> onAdd;

  @override
  State<_AddTagField> createState() => _AddTagFieldState();
}

class _AddTagFieldState extends State<_AddTagField> {
  String _text = '';

  void _submit() {
    widget.onAdd(_text);
    setState(() => _text = '');
  }

  @override
  Widget build(BuildContext context) => Row(
        children: <Widget>[
          Expanded(
            child: SyncedTextField(
              value: _text,
              onChanged: (String v) => setState(() => _text = v),
              label: 'Add a tag',
              placeholder: 'Weeknight',
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: TextButton(onPressed: _text.kotlinIsNotBlank ? _submit : null, child: const Text('Add')),
          ),
        ],
      );
}

class _FoundCount extends StatelessWidget {
  const _FoundCount(this.n);

  final int n;

  @override
  Widget build(BuildContext context) => Text(
        '$n found',
        style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

class _DuplicateNote extends StatelessWidget {
  const _DuplicateNote({required this.match, required this.onOpenExisting});

  final DuplicateMatch match;
  final ValueChanged<String> onOpenExisting;

  @override
  Widget build(BuildContext context) {
    final bool sameSource = match.reason == DuplicateMatchReason.sameSourceUrl;
    return NoteCard(
      icon: sameSource ? Icons.error_outline_rounded : Icons.content_copy_rounded,
      bold: sameSource ? 'You already saved this recipe.' : 'Looks like one you have:',
      text: sameSource ? '' : '${match.existing.title}. Keep both?',
      tone: NoteTone.warn,
      trailing: TextButton(onPressed: () => onOpenExisting(match.existing.id), child: const Text('Open it')),
    );
  }
}
