// Port of ui/add/FormFields.kt and ui/add/CourseChips.kt.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/model/course.dart';

/// Test key of the course chip for [course] on the add / check screens (Kotlin `courseChipTag`).
Key courseChipKey(Course course) => ValueKey<String>('course-${course.wire}');

/// Compose's `OutlinedTextField(value, onValueChange)`: the field shows [value]; typing calls [onChanged], and a value
/// the controller rewrites (digits only) replaces what was typed.
class SyncedTextField extends StatefulWidget {
  const SyncedTextField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.supporting,
    this.errorText,
    this.isError = false,
    this.singleLine = true,
    this.minLines,
    this.minHeight,
    this.enabled = true,
    this.style,
    this.keyboardType,
    this.textInputAction,
    this.capitalization = TextCapitalization.sentences,
    this.onSubmitted,
    this.prefixIcon,
    this.autocorrect = true,
    this.inputFormatters,
    this.suffixIcon,
    this.autofocus = false,
  });

  /// Phase 5d: a trailing icon (the List's "Add to the list" button) and focus on first build (Pantry search).
  final Widget? suffixIcon;
  final bool autofocus;

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? placeholder;
  final String? supporting;
  final String? errorText;
  final bool isError;
  final bool singleLine;
  final int? minLines;
  final double? minHeight;
  final bool enabled;
  final TextStyle? style;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization capitalization;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefixIcon;
  final bool autocorrect;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<SyncedTextField> createState() => _SyncedTextFieldState();
}

class _SyncedTextFieldState extends State<SyncedTextField> {
  late final TextEditingController _c = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(SyncedTextField old) {
    super.didUpdateWidget(old);
    if (widget.value != _c.text) {
      _c.value = TextEditingValue(text: widget.value, selection: TextSelection.collapsed(offset: widget.value.length));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    OutlineInputBorder border(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: Radii.field, borderSide: BorderSide(color: c, width: w));
    final Widget field = TextField(
      controller: _c,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      maxLines: widget.singleLine ? 1 : null,
      minLines: widget.singleLine ? null : (widget.minLines ?? 1),
      style: (widget.style ?? theme.textTheme.bodyLarge!).copyWith(color: scheme.onSurface),
      keyboardType: widget.keyboardType ?? (widget.singleLine ? TextInputType.text : TextInputType.multiline),
      textInputAction: widget.textInputAction,
      textCapitalization: widget.capitalization,
      autocorrect: widget.autocorrect,
      inputFormatters: widget.inputFormatters,
      decoration: InputDecoration(
        labelText: widget.label,
        // Compose: a multi-line field's label sits on its first line, not in the middle.
        alignLabelWithHint: !widget.singleLine,
        hintText: widget.placeholder,
        helperText: widget.isError ? null : widget.supporting,
        errorText: widget.isError ? (widget.errorText ?? '') : null,
        prefixIcon: widget.prefixIcon,
        suffixIcon: widget.suffixIcon,
        border: border(scheme.outline),
        enabledBorder: border(scheme.outline),
        focusedBorder: border(scheme.primary, 2),
        errorBorder: border(scheme.error),
        focusedErrorBorder: border(scheme.error, 2),
        disabledBorder: border(scheme.onSurface.withValues(alpha: 0.12)),
        // Compose's 16dp text inset, measured against 03-check-recipe (Flutter adds ~4dp of its own).
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      ),
    );
    final double? h = widget.minHeight;
    final Widget sized = h == null ? field : ConstrainedBox(constraints: BoxConstraints(minHeight: h), child: field);
    // Compose OutlinedTextField keeps 8dp above the box for a label (OutlinedTextFieldTopPadding); Flutter draws the
    // floating label inside its own height.
    return widget.label == null ? sized : Padding(padding: const EdgeInsets.only(top: 8), child: sized);
  }
}

/// One-line text field in the app's field shape.
class OneLineField extends StatelessWidget {
  const OneLineField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.isError = false,
    this.errorText,
    this.capitalization = TextCapitalization.sentences,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final bool isError;
  final String? errorText;
  final TextCapitalization capitalization;

  @override
  Widget build(BuildContext context) => SyncedTextField(
        value: value,
        onChanged: onChanged,
        label: label,
        isError: isError,
        errorText: errorText,
        capitalization: capitalization,
        textInputAction: TextInputAction.next,
      );
}

/// Small numeric field for minutes / servings.
class NumberField extends StatelessWidget {
  const NumberField(this.label, this.value, this.onChanged, {super.key});

  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SyncedTextField(
        value: value,
        onChanged: onChanged,
        label: label,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.next,
      );
}

/// Tall multi-line field (ingredients, steps, a whole pasted recipe).
class MultilineField extends StatelessWidget {
  const MultilineField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.supporting,
    this.minHeight = 140,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? placeholder;
  final String? supporting;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    // Compose heightIn(min) on the whole field: the text box grows to fill it. Rows of bodyMedium text: enough lines
    // to reach the height (16dp padding top and bottom).
    final TextStyle style = Theme.of(context).textTheme.bodyMedium!;
    final double line = (style.fontSize ?? 14) * (style.height ?? 1.4);
    final int lines = ((minHeight - 32) / line).floor().clamp(1, 40);
    return SyncedTextField(
      value: value,
      onChanged: onChanged,
      label: label,
      placeholder: placeholder,
      supporting: supporting,
      singleLine: false,
      minLines: lines,
      style: style,
    );
  }
}

/// "Meal (pick any)" label + one chip per [Course]. Any number can be on (Breakfast and Lunch, say).
class CourseChips extends StatelessWidget {
  const CourseChips({super.key, required this.selected, required this.onToggle});

  final Set<Course> selected;
  final ValueChanged<Course> onToggle;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Meal (pick any)',
            style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          Wrap(
            spacing: 6,
            children: <Widget>[
              for (final Course course in Course.values)
                TagChip(
                  key: courseChipKey(course),
                  text: course.label,
                  selected: selected.contains(course),
                  onPressed: () => onToggle(course),
                ),
            ],
          ),
        ],
      );
}

/// Vertical gap helper used by the add screens (Compose `Arrangement.spacedBy`).
List<Widget> spaced(List<Widget> children, double gap) => <Widget>[
      for (int i = 0; i < children.length; i++) ...<Widget>[if (i > 0) SizedBox(height: gap), children[i]],
    ];

/// Spacing.md, for the add screens' default gap.
const double addGap = Spacing.md;
