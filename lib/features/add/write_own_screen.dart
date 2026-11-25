// Port of ui/add/WriteOwnScreen.kt.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../common/discard_guard.dart';
import 'add_controllers.dart';
import 'form_fields.dart';

class WriteOwnScreen extends StatefulWidget {
  const WriteOwnScreen({super.key, required this.onClose, required this.onNext, this.initialText});

  final VoidCallback onClose;
  final ValueChanged<String> onNext;

  /// Fable-pass fix: text shared in with no link in it, pasted into "Paste it all" (Kotlin dropped it).
  final String? initialText;

  @override
  State<WriteOwnScreen> createState() => _WriteOwnScreenState();
}

class _WriteOwnScreenState extends State<WriteOwnScreen> {
  late final WriteOwnController _vm;

  @override
  void initState() {
    super.initState();
    _vm = WriteOwnController(initialText: widget.initialText);
    _vm.state.addListener(_navigate);
  }

  void _navigate() {
    final String? key = _vm.state.value.nextKey;
    if (key == null) return;
    _vm.onNavigated();
    widget.onNext(key);
  }

  @override
  void dispose() {
    _vm.state.removeListener(_navigate);
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<WriteOwnUiState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, WriteOwnUiState state, _) => DiscardGuard(
        dirty: state.hasText,
        onLeave: widget.onClose,
        builder: (BuildContext context, VoidCallback close) => Material(
          color: scheme.surface,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              children: <Widget>[
                SubTopBar(title: 'Write my own', navIcon: Icons.close_rounded, navDescription: 'Close', onNav: close),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: spaced(<Widget>[
                        Segmented(options: const <String>['Paste it all', 'Type it in'], selected: state.mode, onSelect: _vm.setMode),
                        if (state.mode == 0)
                          MultilineField(
                            value: state.pasteText,
                            onChanged: _vm.setPaste,
                            placeholder: "Paste the whole recipe: title, ingredients and steps. We'll split it up.",
                            minHeight: 320,
                          )
                        else
                          ..._typeItIn(context, state),
                        if (state.pasteError != null)
                          NoteCard(icon: Icons.error_outline_rounded, bold: '', text: state.pasteError!, tone: NoteTone.warn),
                      ], Spacing.md),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                  child: SizedBox(
                    width: double.infinity,
                    child: state.mode == 0
                        ? PrimaryPillButton('Split it up', onPressed: _vm.splitPaste, enabled: state.pasteText.kotlinIsNotBlank)
                        : PrimaryPillButton('Next: check it', onPressed: _vm.submitTyped),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _typeItIn(BuildContext context, WriteOwnUiState state) => <Widget>[
        OneLineField(
          label: 'Title',
          value: state.title,
          onChanged: _vm.setTitle,
          isError: state.titleError,
          errorText: 'Give it a title.',
          capitalization: TextCapitalization.words,
        ),
        Row(
          children: <Widget>[
            Expanded(child: NumberField('Prep', state.prep, _vm.setPrep)),
            const SizedBox(width: Spacing.sm),
            Expanded(child: NumberField('Cook', state.cook, _vm.setCook)),
            const SizedBox(width: Spacing.sm),
            Expanded(child: NumberField('Total', state.total, _vm.setTotal)),
            const SizedBox(width: Spacing.sm),
            Expanded(child: NumberField('Serves', state.serves, _vm.setServes)),
          ],
        ),
        Text(
          'Times in minutes.',
          style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        CourseChips(selected: state.courses, onToggle: _vm.toggleCourse),
        MultilineField(
          value: state.ingredients,
          onChanged: _vm.setIngredients,
          label: 'Ingredients',
          supporting: 'One per line. Paste them all at once if you like.',
        ),
        MultilineField(
          value: state.steps,
          onChanged: _vm.setSteps,
          label: 'Steps',
          supporting: 'One step per line, or paste them all.',
        ),
      ];
}
