// The pure half of core/ai/AiQuotaLine.kt: the words of the "18 of 30 AI helps left this month" line and whether it
// offers Plus. The composables (AiQuotaLine, AiQuotaText, AiNotReadyText) are Phase 5 widgets that call these.
import '../../domain/cloud_contracts.dart';

const String plusOfferLabel = 'Get more with Plus';

/// The limit is reached on the free plan, so Plus is worth offering.
bool showsPlusOffer(AiQuota quota) => quota.remaining <= 0 && !quota.plus;

/// java.time `Month.getDisplayName(TextStyle.FULL, Locale.US)`.
const List<String> _monthsUs = <String>[
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Plain words for [quota] (Kotlin's default Locale.US; the app has no other locale).
String aiQuotaLabel(AiQuota quota) {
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
