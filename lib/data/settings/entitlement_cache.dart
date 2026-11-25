// Port of the cache half of core/billing/PlusEntitlementService.kt: CachedEntitlement, EntitlementCache,
// InMemoryEntitlementCache and DataStoreEntitlementCache over the SAME files/datastore/entitlement.preferences_pb.
// Holds no tokens. The entitlement service itself (Play Billing, the getQuota callable) is Phase 4.
import 'package:meta/meta.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import 'preferences_file.dart';
import 'preferences_proto.dart';
import 'settings_store.dart' show PreferencesRead;

@immutable
final class CachedEntitlement {
  const CachedEntitlement(this.uid, this.source, this.family);

  final String? uid;
  final EntitlementSource source;
  final bool family;

  @override
  bool operator ==(Object other) =>
      other is CachedEntitlement && other.uid == uid && other.source == source && other.family == family;

  @override
  int get hashCode => Object.hash(uid, source, family);

  @override
  String toString() => 'CachedEntitlement(uid=${kotlinToString(uid)}, source=$source, family=$family)';
}

abstract class EntitlementCache {
  Future<CachedEntitlement?> read();

  Future<void> write(CachedEntitlement value);

  Future<void> clear() async {}
}

class InMemoryEntitlementCache extends EntitlementCache {
  InMemoryEntitlementCache([this.value]);

  CachedEntitlement? value;
  int _writes = 0;

  int get writes => _writes;

  @override
  Future<CachedEntitlement?> read() async => value;

  @override
  Future<void> write(CachedEntitlement value) async {
    this.value = value;
    _writes++;
  }

  @override
  Future<void> clear() async => value = null;
}

/// DataStore cache (its own file, "entitlement", separate from app settings).
class DataStoreEntitlementCache extends EntitlementCache {
  DataStoreEntitlementCache(this.store);

  final PreferencesFile store;

  static const String _uidKey = 'uid';
  static const String _sourceKey = 'source';
  static const String _familyKey = 'family';

  /// An absent or unknown source means no cache (Kotlin `valueOf` in runCatching).
  @override
  Future<CachedEntitlement?> read() async {
    final Map<String, PreferenceValue> p = await store.current();
    final String? s = p.string(_sourceKey);
    final EntitlementSource? source = s == null ? null : EntitlementSource.fromWire(s);
    if (source == null) return null;
    return CachedEntitlement(p.string(_uidKey), source, p.boolean(_familyKey) ?? false);
  }

  @override
  Future<void> write(CachedEntitlement value) => store.edit((Map<String, PreferenceValue> p) {
        if (value.uid == null) {
          p.remove(_uidKey);
        } else {
          p[_uidKey] = StringPreference(value.uid!);
        }
        p[_sourceKey] = StringPreference(value.source.wire);
        p[_familyKey] = BoolPreference(value.family);
      });

  @override
  Future<void> clear() => store.edit((Map<String, PreferenceValue> p) => p.clear());
}
