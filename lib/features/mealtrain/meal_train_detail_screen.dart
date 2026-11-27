// Port of ui/mealtrain/MealTrainDetailScreen.kt: one meal train. Calendar of slots, sign up for a day, private
// details for the organiser and claimers, the organiser's nudge / edit / end.
//
// Fable-pass fix (Todd: "fix all leftovers"): the organiser's "Edit details" opens MealTrainEditSheet (the form and
// the slot-reconcile rule Kotlin lacked).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'delivery_section.dart';
import '../../services/mealtrain/meal_train_delivery.dart';
import '../../domain/groups/groups.dart';
import '../../data/meal_train_repository.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../common/platform_actions.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import 'claim_sheet.dart';
import 'meal_train_common.dart';
import 'meal_train_edit_sheet.dart';
import 'meal_train_reminders.dart';

const String passedLabel = 'Passed';
const String pastDayMessage = 'That day has passed. Pick an upcoming one?';

/// ClaimResult.NoSlot: only the organiser opens days (creates slots).
const String noSlotMessage = "The organizer hasn't opened this day yet.";

class MealTrainDetailScreen extends ConsumerStatefulWidget {
  const MealTrainDetailScreen({super.key, required this.trainId, required this.onBack, required this.onOpenSummary});

  final String trainId;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenSummary;

  @override
  ConsumerState<MealTrainDetailScreen> createState() => _MealTrainDetailScreenState();
}

class _MealTrainDetailScreenState extends ConsumerState<MealTrainDetailScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final MealTrainRepository _repo = _cloud.data.mealTrains;
  late final Stream<TrainLoad> _train = _repo.observe(widget.trainId).map(TrainLoad.of);
  late final Stream<List<MealTrainSlot>> _slots = _repo.observeSlots(widget.trainId);
  late final MealTrainReminders _reminders = ref.read(mealTrainRemindersProvider);
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  final ValueNotifier<String?> _sheetMessage = ValueNotifier<String?>(null);
  String? _message;

  /// Kotlin `askedNotifications` (rememberSaveable; here per screen visit): the POST_NOTIFICATIONS prompt once.
  bool _askedNotifications = false;

  @override
  void dispose() {
    _sheetMessage.dispose();
    super.dispose();
  }

  Future<void> _confirmEnd(List<MealTrainSlot> slots) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? end = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('End this meal train?', style: t.headlineSmall),
        content: Text('It is removed for everyone, with its sign-ups and reminders.', style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('End it')),
        ],
      ),
    );
    if (!(end ?? false)) return;
    final List<String> ids = <String>[for (final MealTrainSlot s in slots) s.id];
    if (await _repo.delete(widget.trainId)) {
      ids.forEach(_reminders.cancel);
      if (mounted) widget.onBack();
    } else if (mounted) {
      setState(() => _message = 'Only the organizer can end this meal train.');
    }
  }

  Future<void> _confirmRelease(LocalDate d, Map<LocalDate, MealTrainSlot> byDay) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? give = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Give up ${MealTrainLogic.longDay(d)}?', style: t.headlineSmall),
        content: Text('The day opens up for someone else, and its reminders are cancelled.', style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Give it up')),
        ],
      ),
    );
    if (!(give ?? false)) return;
    final String? slotId = byDay[d]?.id;
    if (await _repo.unclaim(widget.trainId, d) && slotId != null) _reminders.cancel(slotId);
  }

  Future<void> _openClaim(MealTrain train, List<MealTrainSlot> slots, LocalDate day) async {
    _sheetMessage.value = null;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: scheme.surface,
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => ClaimSheet(
        train: train,
        slots: slots,
        day: day,
        message: _sheetMessage,
        onClaim: (String dish, ClaimKind kind, String? recipeId, String? note, bool addToList) =>
            unawaited(_claim(ctx, train, day, dish, kind, recipeId, note, addToList)),
      ),
    );
  }

  Future<void> _claim(BuildContext sheet, MealTrain train, LocalDate day, String dish, ClaimKind kind, String? recipeId,
      String? note, bool addToList) async {
    final ClaimResult r = await _repo.claim(widget.trainId, day, dish, kind, recipeId: recipeId, note: note);
    if (!mounted) return;
    void close() {
      if (sheet.mounted) Navigator.of(sheet).pop();
    }

    switch (r) {
      case ClaimResultClaimed(:final MealTrainSlot slot):
        close();
        if (addToList && recipeId != null) {
          final Recipe? recipe = await _cloud.data.recipes.get(recipeId);
          if (recipe != null) await _cloud.data.grocery.addRecipe(recipe);
        }
        // Kotlin: the first claim on this screen asks for POST_NOTIFICATIONS (Android 13+, not yet granted; the native
        // side decides), then schedules the reminders either way (Phase 6: WorkManager on Android).
        if (!_askedNotifications) {
          _askedNotifications = true;
          unawaited(ref.read(notificationPermissionProvider).request().then((_) {}, onError: (Object _) {}));
        }
        _reminders.schedule(train, slot);
        if (mounted) setState(() => _message = null);
      case ClaimResultAlreadyClaimed(:final String by):
        close();
        setState(() => _message = '$by just took that day. Pick another one?');
      case ClaimResultNotNeeded():
        close();
        setState(() => _message = 'That day no longer needs a meal.');
      case ClaimResultPastDay():
        close();
        setState(() => _message = pastDayMessage);
      case ClaimResultOutsideRange():
        close();
        setState(() => _message = 'That day is outside this meal train.');
      case ClaimResultTakeoutNotAllowed():
        setState(() => _message = _sheetMessage.value = 'This meal train asks for home-cooked meals.');
      case ClaimResultMissingDish():
        setState(() => _message = _sheetMessage.value = "Say what you're bringing.");
      case ClaimResultNoSlot():
        close();
        setState(() => _message = noSlotMessage);
    }
  }

  Future<void> _openEdit(MealTrain train, List<MealTrainSlot> slots, LocalDate today) async {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool? saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: scheme.surface,
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => MealTrainEditSheet(
        train: train,
        slots: slots,
        today: today,
        onDone: (bool saved) => Navigator.of(ctx).pop(saved),
      ),
    );
    if ((saved ?? false) && mounted) setState(() => _message = null);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    // Re-read identity whenever sign-in changes.
    return StateFlowBuilder<AuthUser?>(
      flow: _cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? _) => StreamBuilder<TrainLoad>(
        stream: _train,
        initialData: const TrainLoadLoading(),
        builder: (BuildContext context, AsyncSnapshot<TrainLoad> load) => StreamBuilder<List<MealTrainSlot>>(
          stream: _slots,
          initialData: const <MealTrainSlot>[],
          builder: (BuildContext context, AsyncSnapshot<List<MealTrainSlot>> slotsSnap) {
            final TrainLoad state = load.data ?? const TrainLoadLoading();
            final MealTrain? train = state is TrainLoadReady ? state.train : null;
            final List<MealTrainSlot> slots = slotsSnap.data ?? const <MealTrainSlot>[];
            return Material(
              color: scheme.surface,
              child: Column(
                children: <Widget>[
                  SubTopBar(
                    title: 'Meal train',
                    onNav: widget.onBack,
                    actions: <Widget>[
                      if (train != null)
                        IconButton(
                          onPressed: () => widget.onOpenSummary(widget.trainId),
                          icon: const Icon(Icons.share_rounded, semanticLabel: 'Share summary for the family'),
                        ),
                    ],
                  ),
                  if (train == null)
                    TrainNotReady(loading: state is TrainLoadLoading)
                  else
                    Expanded(child: _body(context, train, slots, scheme, text)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, MealTrain train, List<MealTrainSlot> slots, ColorScheme scheme, TextTheme text) {
    final Set<String> myIds = _repo.myIds();
    final bool isOrganizer = myIds.contains(train.organizerUid);
    final bool canSeePrivate = _repo.canSeePrivate(train, slots);
    final LocalDate today = todayFrom(_cloud.data.clock());
    final Set<LocalDate> needed = MealTrainLogic.neededDays(train, slots).toSet();
    final Map<LocalDate, MealTrainSlot> byDay = <LocalDate, MealTrainSlot>{for (final MealTrainSlot s in slots) s.day: s};
    final List<LocalDate> openUpcoming = MealTrainLogic.upcomingOpenDays(train, slots, today);
    final List<String> facts = <String>[
      if (train.householdSize != null) 'Cooking for ${train.householdSize}',
      if (train.allergies != null) 'Allergies / dislikes: ${train.allergies}',
      if (train.takeoutOk) 'Takeout or gift cards welcome',
    ];
    final List<LocalDate> dayRows = sortedNatural(needed.toList());
    final List<Widget> children = <Widget>[
      MealTrainHeadline(title: 'For ${train.recipientName}', subtitle: rangeText(train.start, train.end)),
      for (final String f in facts) Text(f, style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
      if (canSeePrivate)
        _PrivateDetails(train)
      else
        const NoteCard(
          icon: Icons.lock_rounded,
          bold: 'Address and drop-off details',
          text: 'are shared with you once you sign up for a day.',
        ),
      // Todd's change (1.0.33): the person the meals are for adds the when and where (and a note on any day).
      if (_cloud.mealTrainDelivery case final MealTrainDeliveryRemote delivery when train.groupId != phoneGroupId)
        DeliveryBuilder(
          remote: delivery,
          groupId: train.groupId,
          trainId: train.id,
          builder: (BuildContext context, DeliveryInfo info) {
            final bool isRecipient = info.recipientUid != null && myIds.contains(info.recipientUid);
            if (!isOrganizer && !isRecipient && !canSeePrivate && info.dayNotes.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (isOrganizer || isRecipient || canSeePrivate)
                  DeliverySection(
                    remote: delivery,
                    groupId: train.groupId,
                    trainId: train.id,
                    info: info,
                    isOrganizer: isOrganizer,
                    isRecipient: isRecipient,
                    members: _cloud.groups.group(train.groupId)?.members ?? const <GroupMember>[],
                  ),
                for (final LocalDate d in dayRows)
                  if (byDay[d] case final MealTrainSlot slot)
                    if (info.dayNotes[slot.id] != null || isRecipient || isOrganizer)
                      ListTile(
                        key: ValueKey<String>('day-note-${slot.id}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.sticky_note_2_outlined),
                        title: Text(MealTrainLogic.longDay(d)),
                        subtitle: Text(info.dayNotes[slot.id] ?? 'No delivery note'),
                        trailing: isRecipient || isOrganizer
                            ? TextButton(
                                onPressed: () => unawaited(editDayNote(context, delivery, train.groupId, train.id,
                                    slot.id, info.dayNotes[slot.id], MealTrainLogic.longDay(d))),
                                child: Text(info.dayNotes[slot.id] == null ? 'Add note' : 'Edit'),
                              )
                            : null,
                      ),
              ],
            );
          },
        ),
      if (_message != null) NoteCard(icon: Icons.info_rounded, bold: '', text: _message!, tone: NoteTone.warn),
      SectionHeader(
        'Calendar',
        trailing: Text(
          switch (openUpcoming.length) { 0 => 'All covered', 1 => '1 day open', _ => '${openUpcoming.length} days open' },
          style: text.labelMedium!.copyWith(color: scheme.primary),
        ),
      ),
      MealCalendar(
        start: train.start,
        end: train.end,
        cell: (LocalDate d) {
          final Claim? c = byDay[d]?.claim;
          if (!needed.contains(d)) return const DayCellOff();
          if (c == null && d.isBefore(today)) return const DayCellPassed();
          if (c == null) return const DayCellOpen();
          return DayCellClaimed(firstName(c.volunteerName),
              takeout: c.kind == ClaimKind.takeout, mine: myIds.contains(c.volunteerUid));
        },
        onTap: (LocalDate d) {
          setState(() => _message = null);
          if (needed.contains(d) && byDay[d]?.claim == null && !d.isBefore(today)) {
            unawaited(_openClaim(train, slots, d));
          }
        },
      ),
      const SectionHeader("Who's bringing what"),
      if (dayRows.isEmpty) Text('No meal days picked.', style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
      for (final LocalDate d in dayRows)
        _DayRow(
          day: d,
          slot: byDay[d],
          mine: myIds.contains(byDay[d]?.claim?.volunteerUid),
          past: d.isBefore(today),
          canRelease: byDay[d] != null && myIds.any((String it) => MealTrainLogic.canUnclaim(train, byDay[d]!, it)),
          onClaim: () {
            setState(() => _message = null);
            unawaited(_openClaim(train, slots, d));
          },
          onRelease: () => unawaited(_confirmRelease(d, byDay)),
        ),
      if (isOrganizer) ...<Widget>[
        const SectionHeader('Organiser'),
        Text(
          openUpcoming.isEmpty
              ? 'Every upcoming day is covered.'
              : 'Still open: ${openUpcoming.map(MealTrainLogic.longDay).join(', ')}',
          style: text.bodyMedium!.copyWith(color: scheme.onSurface),
        ),
        // Fable-pass fix: the edit form Kotlin lacked.
        OutlinePillButton(editDetailsLabel, icon: Icons.edit_rounded, onPressed: () => unawaited(_openEdit(train, slots, today))),
        OutlinePillButton(
          'Nudge the group',
          icon: Icons.campaign_rounded,
          enabled: openUpcoming.isNotEmpty,
          onPressed: () => unawaited(_platform.shareText(
            subject: 'Meal train for ${train.recipientName}',
            text: MealTrainLogic.nudgeText(train, slots, today),
          )),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: TextButton(
            onPressed: () => unawaited(_confirmEnd(slots)),
            child: Text('End this meal train', style: text.labelLarge!.copyWith(color: scheme.error)),
          ),
        ),
      ],
      Padding(
        padding: const EdgeInsets.only(bottom: Spacing.xl),
        child: PrimaryPillButton(
          'Share summary for the family',
          icon: Icons.share_rounded,
          onPressed: () => widget.onOpenSummary(widget.trainId),
        ),
      ),
    ];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: Spacing.md),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _PrivateDetails extends StatelessWidget {
  const _PrivateDetails(this.train);

  final MealTrain train;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle body = text.bodyMedium!.copyWith(color: scheme.onSurface);
    return Container(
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
              Icon(Icons.home_rounded, color: scheme.primary),
              const SizedBox(width: Spacing.sm),
              Expanded(child: Text('Drop-off (private)', style: text.labelLarge!.copyWith(color: scheme.onSurface))),
            ],
          ),
          const SizedBox(height: Spacing.xs),
          Text('Address: ${train.address ?? 'not given yet'}', style: body),
          const SizedBox(height: Spacing.xs),
          Text('Window: ${train.dropoffWindow ?? 'any time'}', style: body),
          if (train.dropoffNotes != null) ...<Widget>[
            const SizedBox(height: Spacing.xs),
            Text('Notes: ${train.dropoffNotes}', style: body),
          ],
        ],
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.day,
    required this.slot,
    required this.mine,
    required this.past,
    required this.canRelease,
    required this.onClaim,
    required this.onRelease,
  });

  final LocalDate day;
  final MealTrainSlot? slot;
  final bool mine;
  final bool past;
  final bool canRelease;
  final VoidCallback onClaim;
  final VoidCallback onRelease;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Claim? claim = slot?.claim;
    final Widget? action = claim == null && past
        ? null // nobody can bring a meal to the past
        : claim == null
            ? TextButton(onPressed: onClaim, child: const Text('Bring a meal'))
            : canRelease
                ? TextButton(onPressed: onRelease, child: Text(mine ? "Can't make it" : 'Free up'))
                : null;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 9,
            child: Text(MealTrainLogic.longDay(day),
                style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface)),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (claim == null && past)
                  Text(passedLabel, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant))
                else if (claim == null)
                  Text('Open', style: text.bodyMedium!.copyWith(color: scheme.primary))
                else ...<Widget>[
                  Text('${mine ? 'You' : firstName(claim.volunteerName)}: ${claim.dishTitle}',
                      style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                  if (claim.kind == ClaimKind.takeout)
                    Text('Takeout / gift card', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ],
            ),
          ),
          if (action != null) ...<Widget>[const SizedBox(width: Spacing.sm), action],
        ],
      ),
    );
  }
}
