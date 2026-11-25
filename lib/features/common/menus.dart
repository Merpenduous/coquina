// Compose `DropdownMenu` anchored under its row, as a Flutter popup menu.
import 'package:flutter/material.dart';

/// Opens [items] just under the widget [context] belongs to (Kotlin: a DropdownMenu in a Box around the row) and
/// answers the chosen value, or null when dismissed.
Future<T?> showMenuUnder<T>(BuildContext context, List<PopupMenuEntry<T>> items) {
  final RenderBox box = context.findRenderObject()! as RenderBox;
  final RenderBox overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final Offset at = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx, overlay.size.height - at.dy),
    items: items,
  );
}

/// A menu row with the body text style (Compose DropdownMenuItem text = bodyLarge... labelLarge in M3; the app's
/// other menus use bodyLarge).
PopupMenuItem<T> menuItem<T>(BuildContext context, T value, String text, {Widget? leading}) => PopupMenuItem<T>(
      value: value,
      child: Row(
        children: <Widget>[
          if (leading != null) ...<Widget>[leading, const SizedBox(width: 12)],
          Flexible(child: Text(text, style: Theme.of(context).textTheme.bodyLarge)),
        ],
      ),
    );
