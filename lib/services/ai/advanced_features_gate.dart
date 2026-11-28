// Todd's change (1.0.15): "toggle off advanced feature button in settings". The outer door in front of every AI call
// (CloudServices wraps its aiGateway in this, so in the app it sits round AiGate, which shows the consent sheet). With
// Settings > Advanced features off, [ask] answers at once: nothing is sent, the consent sheet never appears, the
// no-actions screen never opens. On = straight through, so the first real use still asks for consent as before.
//
// [remaining] (getQuota: no recipe text, only the account's balance and family status) still goes through: the
// entitlement check reads it. The screens hide the quota line while off, so it is not read for display.
import '../../domain/advanced_feature.dart';
import '../../domain/cloud_contracts.dart';
import 'functions_ai_gateway.dart';

class AdvancedFeaturesGate implements AiGateway, AiServerStatus {
  AdvancedFeaturesGate(this.inner, this._enabled, {Future<Set<AdvancedFeature>> Function()? off})
      : _off = off; // ignore: prefer_initializing_formals

  /// The gateway behind the switch (AiGate in the app; a fake in tests).
  final AiGateway inner;

  /// The switch, read fresh on every call (settings store; default on).
  final Future<bool> Function() _enabled;

  /// Todd's change (1.0.39): the features switched off one by one (read fresh on every call).
  final Future<Set<AdvancedFeature>> Function()? _off;

  /// Todd's change (1.0.39): true while the family switched advanced features off for every member (set once the
  /// family service exists; CloudServices.makeFamily).
  bool Function()? familyOff;

  static const String familyOffMessage = 'Advanced features are off for your whole family. A family member can turn '
      'them back on in Family.';

  /// "Clean up is off. You can turn it on in Settings."
  static String featureOffMessage(AdvancedFeature f) => '${f.label} is off. You can turn it on in Settings.';

  static const String offMessage = 'Advanced features are off. You can turn them on in Settings.';

  @override
  bool get serverMissing {
    final AiGateway g = inner;
    return g is AiServerStatus && g.serverMissing;
  }

  Future<bool> _on() async {
    try {
      return await _enabled();
    } on Object {
      // A settings read that fails must not send anything.
      return false;
    }
  }

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    if (familyOff?.call() ?? false) return const AiResultError(familyOffMessage);
    if (!await _on()) return const AiResultError(offMessage);
    final AdvancedFeature? f = AdvancedFeature.of(kind);
    if (f != null && _off != null) {
      bool off;
      try {
        off = (await _off()).contains(f);
      } on Object {
        off = true; // a settings read that fails must not send anything
      }
      if (off) return AiResultError(featureOffMessage(f));
    }
    return inner.ask(kind, payload);
  }

  @override
  Future<AiQuota?> remaining() => inner.remaining();
}
