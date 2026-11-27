// Todd's change (1.0.33): the meal train's "When and where". The organizer picks who the meals are for; that person
// (and the organizer) edits the drop-off window, address and notes, and a note on any day. See
// services/mealtrain/meal_train_delivery.dart.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/spacing.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../services/mealtrain/meal_train_delivery.dart';

/// Follows [remote] for one train and rebuilds with what it says.
class DeliveryBuilder extends StatefulWidget {
  const DeliveryBuilder({super.key, required this.remote, required this.groupId, required this.trainId, required this.builder});

  final MealTrainDeliveryRemote remote;
  final String groupId;
  final String trainId;
  final Widget Function(BuildContext context, DeliveryInfo info) builder;

  @override
  State<DeliveryBuilder> createState() => _DeliveryBuilderState();
}

class _DeliveryBuilderState extends State<DeliveryBuilder> {
  DeliveryInfo _info = const DeliveryInfo();
  AutoCloseable? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.remote.listen(widget.groupId, widget.trainId, (DeliveryInfo i) {
      if (mounted) setState(() => _info = i);
    });
  }

  @override
  void dispose() {
    _sub?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _info);
}

/// The "When and where" card: the organizer's recipient picker, and the editable details for organizer + recipient.
class DeliverySection extends StatelessWidget {
  const DeliverySection({
    super.key,
    required this.remote,
    required this.groupId,
    required this.trainId,
    required this.info,
    required this.isOrganizer,
    required this.isRecipient,
    required this.members,
  });

  final MealTrainDeliveryRemote remote;
  final String groupId;
  final String trainId;
  final DeliveryInfo info;
  final bool isOrganizer;
  final bool isRecipient;
  final List<GroupMember> members;

  Future<void> _edit(BuildContext context) async {
    final TextEditingController window = TextEditingController(text: info.window ?? '');
    final TextEditingController address = TextEditingController(text: info.address ?? '');
    final TextEditingController notes = TextEditingController(text: info.notes ?? '');
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('When and where'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                key: const ValueKey<String>('delivery-window'),
                controller: window,
                decoration: const InputDecoration(labelText: 'When', hintText: 'Weekdays 5 to 6 pm'),
              ),
              TextField(
                key: const ValueKey<String>('delivery-address'),
                controller: address,
                decoration: const InputDecoration(labelText: 'Where (address)'),
              ),
              TextField(
                key: const ValueKey<String>('delivery-notes'),
                controller: notes,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Notes', hintText: 'Leave it in the cooler by the door'),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Save')),
        ],
      ),
    );
    if (save == true) {
      await remote.saveDetails(groupId, trainId, address: address.text, window: window.text, notes: notes.text);
    }
  }

  Future<void> _pickRecipient(BuildContext context) async {
    final String? picked = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: const Text('Who are the meals for?'),
        children: <Widget>[
          for (final GroupMember m in members)
            SimpleDialogOption(onPressed: () => Navigator.of(context).pop(m.uid), child: Text(m.name)),
          SimpleDialogOption(onPressed: () => Navigator.of(context).pop(''), child: const Text('Not in the group')),
        ],
      ),
    );
    if (picked == null) return;
    await remote.setRecipient(groupId, trainId, picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String? recipientName = <String?>[for (final GroupMember m in members) if (m.uid == info.recipientUid) m.name].firstOrNull;
    final TextStyle body = text.bodyMedium!.copyWith(color: scheme.onSurface);
    return Container(
      key: const ValueKey<String>('delivery-section'),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.local_shipping_rounded, color: scheme.primary),
              const SizedBox(width: Spacing.sm),
              Expanded(child: Text('When and where', style: text.labelLarge!.copyWith(color: scheme.onSurface))),
              if (isOrganizer || isRecipient)
                TextButton(
                  key: const ValueKey<String>('delivery-edit'),
                  onPressed: () => unawaited(_edit(context)),
                  child: const Text('Edit'),
                ),
            ],
          ),
          Text('When: ${info.window ?? 'not given yet'}', style: body),
          Text('Where: ${info.address ?? 'not given yet'}', style: body),
          if (info.notes != null) Text('Notes: ${info.notes}', style: body),
          if (isOrganizer) ...<Widget>[
            const SizedBox(height: Spacing.sm),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    recipientName == null
                        ? 'Add the person you are cooking for to the group, then pick them so they can add the when and where.'
                        : 'Meals are for $recipientName. They can edit this too.',
                    style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  key: const ValueKey<String>('delivery-recipient'),
                  onPressed: () => unawaited(_pickRecipient(context)),
                  child: Text(recipientName == null ? 'Pick' : 'Change'),
                ),
              ],
            ),
          ] else if (isRecipient)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Text('These meals are for you. Add when and where to drop them off, and a note on any day.',
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }
}

/// A day's delivery note, under the day in "Who's bringing what" (the recipient can edit it).
Future<void> editDayNote(BuildContext context, MealTrainDeliveryRemote remote, String groupId, String trainId,
    String slotId, String? current, String dayLabel) async {
  final TextEditingController c = TextEditingController(text: current ?? '');
  final bool? save = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text('Note for $dayLabel'),
      content: TextField(
        key: const ValueKey<String>('day-note'),
        controller: c,
        maxLines: 3,
        decoration: const InputDecoration(hintText: 'Back door after 6 tonight'),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Save')),
      ],
    ),
  );
  if (save == true) await remote.setDayNote(groupId, trainId, slotId, c.text);
}
