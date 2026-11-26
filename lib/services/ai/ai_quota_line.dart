// The pure half of core/ai/AiQuotaLine.kt: the words of the "18 of 30 AI helps left this month" line and whether it
// offers Plus. The composables (AiQuotaLine, AiQuotaText, AiNotReadyText) are Phase 5 widgets that call these.
import '../../domain/cloud_contracts.dart';

/// 1.0.13 (packs, no subscription): the offer opens Settings > Advanced features (the example + packs).
const String plusOfferLabel = 'Get actions';

/// Worth offering more: no actions (or, from an older server, no uses) left, and not on the family allowlist.
/// 1.0.13: a pack buyer running low (5 or fewer) is offered more too.
bool showsPlusOffer(AiQuota quota) {
  if (quota.family || (quota.plus && !quota.ledger)) return false;
  if (quota.ledger) return (quota.balance ?? 0) <= 5;
  return quota.remaining <= 0 && !quota.plus;
}

/// java.time `Month.getDisplayName(TextStyle.FULL, Locale.US)`.
const List<String> _monthsUs = <String>[
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Plain words for [quota] (Kotlin's default Locale.US; the app has no other locale).
String aiQuotaLabel(AiQuota quota) {
  // 1.0.13 server: actions from packs (the family allowlist keeps the monthly words below).
  if (quota.ledger && !quota.family) {
    final int b = quota.balance ?? 0;
    if (b <= 0) return 'No advanced feature actions yet';
    return b == 1 ? '1 advanced feature action left' : '$b advanced feature actions left';
  }
  final String plus = quota.plus ? ' · Plus' : '';
  if (quota.remaining > 0) {
    final String month = '${quota.remaining} of ${quota.limit} advanced feature uses left this month';
    final int? leftToday = quota.remainingToday;
    if (leftToday == null) return '$month$plus';
    // The soft daily cap is reached: say so first, the month's helps are still there tomorrow.
    if (leftToday <= 0) return "All ${quota.dailyLimit} of today's advanced feature uses are gone · more tomorrow · $month$plus";
    return '$month · ${quota.usedToday} of ${quota.dailyLimit} used today$plus';
  }
  final String? back = quota.resetsOn == null ? null : '${_monthsUs[quota.resetsOn!.month - 1]} ${quota.resetsOn!.dayOfMonth}';
  return back != null ? 'No advanced feature uses left this month · back on $back$plus' : 'No advanced feature uses left this month$plus';
}
