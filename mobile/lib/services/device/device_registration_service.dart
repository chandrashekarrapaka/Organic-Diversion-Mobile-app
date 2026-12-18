import 'package:flutter/foundation.dart';
import '../api/fleet_api_client.dart';
import '../storage/offline_store.dart';

class DeviceRegistrationRecord {
  const DeviceRegistrationRecord({
    required this.deviceId,
    required this.driverId,
    required this.platform,
    required this.registrationStatus,
  });

  final String deviceId;
  final String driverId;
  final String platform;
  final String registrationStatus;
}

/// Manages persistent tablet device ID generation and server-side registration
/// against Catalyst `/api/v1/devices/register`.
class DeviceRegistrationService {
  DeviceRegistrationService({
    required OfflineStore store,
    required FleetApiClient apiClient,
  })  : _store = store,
        _apiClient = apiClient;

  final OfflineStore _store;
  final FleetApiClient _apiClient;

  static const _metaDeviceIdKey = 'registered_device_id';
  static const _metaDriverIdKey = 'registered_device_driver_id';

  String? _cachedDeviceId;
  String? get registeredDeviceId => _cachedDeviceId;

  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }
    final stored = await _store.getMetadata(_metaDeviceIdKey);
    if (stored != null && stored.isNotEmpty) {
      _cachedDeviceId = stored;
      return stored;
    }
    final generated = 'TAB-${defaultTargetPlatform.name.toUpperCase()}-${DateTime.now().toUtc().microsecondsSinceEpoch}';
    await _store.setMetadata(_metaDeviceIdKey, generated);
    _cachedDeviceId = generated;
    return generated;
  }

  String resolvePlatform() {
    if (kIsWeb) return 'ANDROID';
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return 'IPADOS';
    }
    return 'ANDROID';
  }

  /// Registers or refreshes the device with Catalyst for the authenticated user.
  /// Server validates ownership and rejects cross-driver hijacking with 403.
  Future<DeviceRegistrationRecord> ensureRegistered({
    required String driverId,
    String appVersion = '1.0.0+1',
    String deviceModel = 'Tablet',
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final record = await _apiClient.registerDevice(
      deviceId: deviceId,
      platform: resolvePlatform(),
      deviceModel: deviceModel,
      appVersion: appVersion,
    );
    await _store.setMetadata(_metaDeviceIdKey, record.deviceId);
    await _store.setMetadata(_metaDriverIdKey, record.driverId);
    _cachedDeviceId = record.deviceId;
    return record;
  }

  Future<String?> loadLastRegisteredDriverId() => _store.getMetadata(_metaDriverIdKey);
}
