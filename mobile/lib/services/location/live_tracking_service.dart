import 'package:flutter/foundation.dart';
import '../../models/live_tracking_request.dart';
import '../api/fleet_api_client.dart';
import '../storage/offline_store.dart';
import 'location_tracking_service.dart';

/// Implements the LiveTrackingRequests workflow (Requested -> Acknowledged -> Active -> Completed/Expired/Failed).
class LiveTrackingClientService extends ChangeNotifier {
  LiveTrackingClientService({
    required OfflineStore store,
    required FleetApiClient apiClient,
    required LocationTrackingService locationTrackingService,
  })  : _store = store,
        _apiClient = apiClient,
        _locationService = locationTrackingService;

  final OfflineStore _store;
  final FleetApiClient _apiClient;
  final LocationTrackingService _locationService;

  LiveTrackingRequestModel? _currentRequest;
  LiveTrackingRequestModel? get currentRequest => _currentRequest;

  Future<void> loadOrRefresh(String driverId, {DateTime? nowOverride}) async {
    final now = nowOverride ?? DateTime.now().toUtc();
    LiveTrackingRequestModel? candidate = await _store.loadActiveLiveTrackingRequest(driverId);

    if (!_locationService.isOffline) {
      final remote = await _apiClient.fetchPendingLiveTrackingRequest(driverId);
      if (remote != null) {
        candidate = remote;
        await _store.saveLiveTrackingRequest(remote);
      }
    }

    if (candidate != null && candidate.isExpiredAt(now)) {
      final expired = candidate.copyWith(
        status: LiveTrackingStatus.expired,
        completionTime: now,
      );
      await _store.saveLiveTrackingRequest(expired);
      _currentRequest = expired;
      await _locationService.setLiveTrackingActive(false);
      notifyListeners();
      return;
    }

    _currentRequest = candidate;
    await _locationService.setLiveTrackingActive(candidate?.status == LiveTrackingStatus.active);
    notifyListeners();
  }

  Future<LiveTrackingRequestModel> acknowledge({DateTime? nowOverride}) async {
    final req = await _requireValidNonExpired(nowOverride);
    final updated = _locationService.isOffline
        ? req.copyWith(status: LiveTrackingStatus.acknowledged, ackTime: nowOverride ?? DateTime.now().toUtc())
        : await _apiClient.updateLiveTrackingStatus(
            requestId: req.requestId,
            status: LiveTrackingStatus.acknowledged,
          );
    await _store.saveLiveTrackingRequest(updated);
    _currentRequest = updated;
    notifyListeners();
    return updated;
  }

  Future<LiveTrackingRequestModel> activate({DateTime? nowOverride}) async {
    final req = await _requireValidNonExpired(nowOverride);
    final updated = _locationService.isOffline
        ? req.copyWith(
            status: LiveTrackingStatus.active,
            activationTime: nowOverride ?? DateTime.now().toUtc(),
          )
        : await _apiClient.updateLiveTrackingStatus(
            requestId: req.requestId,
            status: LiveTrackingStatus.active,
          );
    await _store.saveLiveTrackingRequest(updated);
    _currentRequest = updated;
    await _locationService.setLiveTrackingActive(true);
    notifyListeners();
    return updated;
  }

  Future<LiveTrackingRequestModel> complete() async {
    final req = _currentRequest;
    if (req == null) throw StateError('No active live tracking request');
    final updated = _locationService.isOffline
        ? req.copyWith(
            status: LiveTrackingStatus.completed,
            completionTime: DateTime.now().toUtc(),
          )
        : await _apiClient.updateLiveTrackingStatus(
            requestId: req.requestId,
            status: LiveTrackingStatus.completed,
          );
    await _store.saveLiveTrackingRequest(updated);
    _currentRequest = updated;
    await _locationService.setLiveTrackingActive(false);
    notifyListeners();
    return updated;
  }

  Future<LiveTrackingRequestModel> fail(String reason) async {
    final req = _currentRequest;
    if (req == null) throw StateError('No active live tracking request');
    final updated = _locationService.isOffline
        ? req.copyWith(
            status: LiveTrackingStatus.failed,
            completionTime: DateTime.now().toUtc(),
            failureReason: reason,
          )
        : await _apiClient.updateLiveTrackingStatus(
            requestId: req.requestId,
            status: LiveTrackingStatus.failed,
            failureReason: reason,
          );
    await _store.saveLiveTrackingRequest(updated);
    _currentRequest = updated;
    await _locationService.setLiveTrackingActive(false);
    notifyListeners();
    return updated;
  }

  Future<LiveTrackingRequestModel> _requireValidNonExpired(DateTime? nowOverride) async {
    final req = _currentRequest;
    if (req == null) {
      throw StateError('No live tracking request available');
    }
    final now = nowOverride ?? DateTime.now().toUtc();
    if (req.isExpiredAt(now)) {
      final expired = req.copyWith(status: LiveTrackingStatus.expired, completionTime: now);
      await _store.saveLiveTrackingRequest(expired);
      _currentRequest = expired;
      notifyListeners();
      throw StateError('Cannot activate an expired live tracking request');
    }
    return req;
  }
}
