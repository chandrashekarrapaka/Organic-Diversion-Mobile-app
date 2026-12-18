import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../models/driver_session.dart';
import '../../models/gps_point.dart';
import '../../models/tracking_config.dart';
import '../api/fleet_api_client.dart';
import '../storage/offline_store.dart';
import 'background_location_service.dart';
import 'location_provider.dart';

/// Pure priority resolver:
/// 1. Checked-out / no active session -> STOPPED
/// 2. Active live tracking request -> LIVE_TRACKING
/// 3. Active driver break -> BREAK
/// 4. Active driver session -> NORMAL
TrackingProfileType resolveEffectiveTrackingProfile({
  required bool hasActiveSession,
  required bool isOnBreak,
  required bool hasActiveLiveTracking,
}) {
  if (!hasActiveSession) return TrackingProfileType.stopped;
  if (hasActiveLiveTracking) return TrackingProfileType.liveTracking;
  if (isOnBreak) return TrackingProfileType.breakMode;
  return TrackingProfileType.normal;
}

/// Manages shift-scoped GPS capture, adaptive tracking profile priority,
/// OS background location service lifecycle, local SQLite buffering, and batch uploads.
class LocationTrackingService extends ChangeNotifier {
  LocationTrackingService({
    required OfflineStore store,
    required FleetApiClient apiClient,
    required LocationProvider locationProvider,
    BackgroundLocationController? backgroundController,
    this.deviceId = 'DEV-TABLET-001',
    this.enableTimers = true,
  })  : _store = store,
        _apiClient = apiClient,
        _locationProvider = locationProvider,
        _backgroundController = backgroundController ?? FlutterBackgroundLocationController();

  final OfflineStore _store;
  final FleetApiClient _apiClient;
  final LocationProvider _locationProvider;
  final BackgroundLocationController _backgroundController;
  String deviceId;
  final bool enableTimers;

  static const _devDefaultNormal = TrackingConfigModel(
    profileName: 'NORMAL',
    configVersion: 1,
    movingCaptureSeconds: 30,
    stationaryCaptureSeconds: 120,
    breakCaptureSeconds: 300,
    normalUploadSeconds: 300,
    liveCaptureSeconds: 10,
    liveUploadSeconds: 30,
    maxLiveDurationMinutes: 20,
    geofenceRadiusMeters: 100,
    gpsAccuracyThresholdMeters: 50,
  );

  DriverSessionModel? _activeSession;
  TrackingProfileType _activeProfile = TrackingProfileType.stopped;
  LocationAccessState _permissionState = LocationAccessState.granted;
  bool _isTracking = false;
  bool _isOffline = false;
  bool _isOnBreak = false;
  bool _hasActiveLiveTracking = false;
  bool _isSessionConfirmed = false;
  bool _lastSpeedMoving = true;
  int _pendingPointsCount = 0;
  GpsPoint? _latestPoint;
  Map<String, TrackingConfigModel> _configsByProfile = {
    'NORMAL': _devDefaultNormal,
  };

  Timer? _captureTimer;
  Timer? _uploadTimer;
  int _seq = 0;

  DriverSessionModel? get activeSession => _activeSession;
  TrackingProfileType get activeProfile => _activeProfile;
  LocationAccessState get permissionState => _permissionState;
  bool get isTracking => _isTracking;
  bool get isServiceRunning => _backgroundController.isServiceRunning;
  bool get isOffline => _isOffline;
  bool get isOnBreak => _isOnBreak;
  bool get hasActiveLiveTracking => _hasActiveLiveTracking;
  bool get isSessionConfirmed => _isSessionConfirmed;
  int get pendingPointsCount => _pendingPointsCount;
  GpsPoint? get latestPoint => _latestPoint;

  TrackingConfigModel get currentConfig =>
      _configsByProfile[_activeProfile.apiValue] ??
      _configsByProfile['NORMAL'] ??
      _devDefaultNormal;

  int get activeCaptureIntervalSeconds {
    final cfg = currentConfig;
    switch (_activeProfile) {
      case TrackingProfileType.stopped:
        return 0;
      case TrackingProfileType.liveTracking:
        return cfg.liveCaptureSeconds;
      case TrackingProfileType.breakMode:
        return cfg.breakCaptureSeconds;
      case TrackingProfileType.normal:
        return _lastSpeedMoving ? cfg.movingCaptureSeconds : cfg.stationaryCaptureSeconds;
    }
  }

  int get activeUploadIntervalSeconds {
    final cfg = currentConfig;
    return _activeProfile == TrackingProfileType.liveTracking
        ? cfg.liveUploadSeconds
        : cfg.normalUploadSeconds;
  }

  Future<void> initializeForDriver(String driverId) async {
    final cachedConfigs = await _store.loadTrackingConfigs();
    if (cachedConfigs.isNotEmpty) {
      _configsByProfile = {for (final c in cachedConfigs) c.profileName: c};
    } else if (!_isOffline) {
      final remote = await _apiClient.fetchTrackingConfigs();
      await _store.saveTrackingConfigs(remote);
      _configsByProfile = {for (final c in remote) c.profileName: c};
    }

    _activeSession = await _store.loadActiveSession(driverId);
    _isSessionConfirmed = false;
    final pending = await _store.listPendingGpsPoints(driverId);
    _pendingPointsCount = pending.length;
    if (pending.isNotEmpty) _latestPoint = pending.last;

    if (!_isOffline) {
      await _syncPendingSessionTransitions(driverId);
      try {
        final serverSession = await _apiClient.fetchActiveSession(driverId: driverId);
        if (serverSession != null) {
          final normalizedServer = DriverSessionModel(
            sessionId: serverSession.sessionId,
            driverId: driverId,
            deviceId: serverSession.deviceId.isNotEmpty ? serverSession.deviceId : deviceId,
            routeDayId: serverSession.routeDayId,
            vehicleId: serverSession.vehicleId,
            status: serverSession.status,
            checkInTime: serverSession.checkInTime,
            checkOutTime: serverSession.checkOutTime,
            checkInLatitude: serverSession.checkInLatitude,
            checkInLongitude: serverSession.checkInLongitude,
            checkOutLatitude: serverSession.checkOutLatitude,
            checkOutLongitude: serverSession.checkOutLongitude,
          );
          await _store.saveDriverSession(normalizedServer);
          _activeSession = normalizedServer;
          _isSessionConfirmed = true;
        } else if (_activeSession != null) {
          final hasPendingIn = (await _store.getMetadata('pending_checkin_$driverId'))?.isNotEmpty ?? false;
          if (!hasPendingIn) {
            final closed = DriverSessionModel(
              sessionId: _activeSession!.sessionId,
              driverId: _activeSession!.driverId,
              deviceId: _activeSession!.deviceId,
              routeDayId: _activeSession!.routeDayId,
              vehicleId: _activeSession!.vehicleId,
              status: 'COMPLETED',
              checkInTime: _activeSession!.checkInTime,
              checkOutTime: DateTime.now().toUtc(),
              checkInLatitude: _activeSession!.checkInLatitude,
              checkInLongitude: _activeSession!.checkInLongitude,
            );
            await _store.saveDriverSession(closed);
            _activeSession = null;
          }
        }
      } catch (_) {
        // Keep local offline session state if server check fails transiently
      }
    }

    if (_activeSession != null) {
      _isOnBreak = _activeSession!.status == 'ON_BREAK';
      _recomputeProfile();
      _permissionState = await _locationProvider.checkAndRequestPermission();
      if (_permissionState == LocationAccessState.granted) {
        _isTracking = true;
        await _backgroundController.start(
          session: _activeSession!,
          profile: _activeProfile,
          captureIntervalSeconds: activeCaptureIntervalSeconds,
        );
        _restartTimers();
      }
    } else {
      _isOnBreak = false;
      _hasActiveLiveTracking = false;
      _activeProfile = TrackingProfileType.stopped;
    }
    notifyListeners();
  }

  void setOffline(bool offline, {String? driverId}) {
    _isOffline = offline;
    notifyListeners();
    if (!offline && driverId != null) {
      flushPendingBatches(driverId);
    }
  }

  Future<DriverSessionModel> checkIn({
    required String driverId,
    required String routeDayId,
    required String vehicleId,
  }) async {
    if (_activeSession != null && _activeSession!.status != 'COMPLETED') {
      return _activeSession!;
    }

    _permissionState = await _locationProvider.checkAndRequestPermission();
    LocationReading? reading;
    if (_permissionState == LocationAccessState.granted) {
      reading = await _locationProvider.getCurrentReading();
    }

    final now = DateTime.now().toUtc();
    final session = DriverSessionModel(
      sessionId: 'SESS-${now.microsecondsSinceEpoch}-${++_seq}',
      driverId: driverId,
      deviceId: deviceId,
      routeDayId: routeDayId,
      vehicleId: vehicleId,
      status: 'ACTIVE',
      checkInTime: now,
      checkInLatitude: reading?.latitude,
      checkInLongitude: reading?.longitude,
    );

    await _store.saveDriverSession(session);
    _activeSession = session;
    _isOnBreak = false;
    _isSessionConfirmed = false;

    if (reading != null) {
      if (!_isOffline) {
        try {
          final serverSession = await _apiClient.checkInSession(
            sessionId: session.sessionId,
            deviceId: deviceId,
            routeDayId: routeDayId,
            vehicleId: vehicleId.length > 8 ? vehicleId : null,
            latitude: reading.latitude,
            longitude: reading.longitude,
            checkInTime: now,
          );
          final normalizedServer = DriverSessionModel(
            sessionId: serverSession.sessionId,
            driverId: driverId,
            deviceId: serverSession.deviceId.isNotEmpty ? serverSession.deviceId : deviceId,
            routeDayId: serverSession.routeDayId.isNotEmpty ? serverSession.routeDayId : routeDayId,
            vehicleId: serverSession.vehicleId.isNotEmpty ? serverSession.vehicleId : vehicleId,
            status: serverSession.status,
            checkInTime: serverSession.checkInTime,
            checkOutTime: serverSession.checkOutTime,
            checkInLatitude: serverSession.checkInLatitude,
            checkInLongitude: serverSession.checkInLongitude,
            checkOutLatitude: serverSession.checkOutLatitude,
            checkOutLongitude: serverSession.checkOutLongitude,
          );
          await _store.saveDriverSession(normalizedServer);
          _activeSession = normalizedServer;
          _isSessionConfirmed = true;
        } catch (_) {
          await _queuePendingCheckIn(session);
        }
      } else {
        await _queuePendingCheckIn(session);
      }
    }

    _recomputeProfile();

    if (_permissionState == LocationAccessState.granted) {
      _isTracking = true;
      await capturePointOnce();
      await _backgroundController.start(
        session: _activeSession ?? session,
        profile: _activeProfile,
        captureIntervalSeconds: activeCaptureIntervalSeconds,
      );
      _restartTimers();
    } else {
      _isTracking = false;
    }

    notifyListeners();
    return session;
  }

  Future<DriverSessionModel?> checkOut() async {
    final session = _activeSession;
    if (session == null) return null;

    LocationReading? reading;
    if (_permissionState == LocationAccessState.granted) {
      try {
        reading = await _locationProvider.getCurrentReading();
      } catch (_) {}
    }

    final completed = DriverSessionModel(
      sessionId: session.sessionId,
      driverId: session.driverId,
      deviceId: session.deviceId,
      routeDayId: session.routeDayId,
      vehicleId: session.vehicleId,
      status: 'COMPLETED',
      checkInTime: session.checkInTime,
      checkOutTime: DateTime.now().toUtc(),
      checkInLatitude: session.checkInLatitude,
      checkInLongitude: session.checkInLongitude,
      checkOutLatitude: reading?.latitude,
      checkOutLongitude: reading?.longitude,
    );

    await _store.saveDriverSession(completed);
    _stopTimers();
    await _backgroundController.stop();
    _isTracking = false;
    _isOnBreak = false;
    _hasActiveLiveTracking = false;

    if (!_isOffline) {
      await _syncPendingSessionTransitions(completed.driverId);
      await flushPendingBatches(completed.driverId);
      final outLat = reading?.latitude ?? completed.checkInLatitude;
      final outLng = reading?.longitude ?? completed.checkInLongitude;
      if (outLat != null && outLng != null) {
        try {
          await _apiClient.checkOutSession(
            sessionId: completed.sessionId,
            latitude: outLat,
            longitude: outLng,
            checkOutTime: completed.checkOutTime,
          );
        } catch (_) {
          await _queuePendingCheckOut(completed, outLat, outLng);
        }
      }
    } else {
      final outLat = reading?.latitude ?? completed.checkInLatitude;
      final outLng = reading?.longitude ?? completed.checkInLongitude;
      if (outLat != null && outLng != null) {
        await _queuePendingCheckOut(completed, outLat, outLng);
      }
    }

    _activeSession = null;
    _isSessionConfirmed = false;
    _activeProfile = TrackingProfileType.stopped;

    notifyListeners();
    return completed;
  }

  Future<void> _queuePendingCheckIn(DriverSessionModel s) async {
    if (s.checkInLatitude == null || s.checkInLongitude == null) return;
    await _store.setMetadata(
      'pending_checkin_${s.driverId}',
      jsonEncode({
        'session_id': s.sessionId,
        'device_id': s.deviceId,
        'route_day_id': s.routeDayId,
        'vehicle_id': s.vehicleId,
        'latitude': s.checkInLatitude,
        'longitude': s.checkInLongitude,
        'check_in_time': s.checkInTime.toIso8601String(),
      }),
    );
  }

  Future<void> _queuePendingCheckOut(DriverSessionModel s, double lat, double lng) async {
    await _store.setMetadata(
      'pending_checkout_${s.driverId}',
      jsonEncode({
        'session_id': s.sessionId,
        'latitude': lat,
        'longitude': lng,
        'check_out_time': (s.checkOutTime ?? DateTime.now().toUtc()).toIso8601String(),
      }),
    );
  }

  Future<void> _syncPendingSessionTransitions(String driverId) async {
    await _syncPendingCheckIn(driverId);
    await _syncPendingCheckOut(driverId);
  }

  Future<void> _syncPendingCheckIn(String driverId) async {
    final rawIn = await _store.getMetadata('pending_checkin_$driverId');
    if (rawIn != null && rawIn.isNotEmpty) {
      try {
        final m = jsonDecode(rawIn) as Map<String, dynamic>;
        final vehicleId = (m['vehicle_id'] ?? '').toString();
        final serverSession = await _apiClient.checkInSession(
          sessionId: m['session_id'] as String,
          deviceId: m['device_id'] as String,
          routeDayId: m['route_day_id'] as String,
          vehicleId: vehicleId.length > 8 ? vehicleId : null,
          latitude: (m['latitude'] as num).toDouble(),
          longitude: (m['longitude'] as num).toDouble(),
          checkInTime: DateTime.tryParse((m['check_in_time'] ?? '').toString()),
        );
        await _store.setMetadata('pending_checkin_$driverId', '');
        if (_activeSession?.sessionId == serverSession.sessionId) {
          _activeSession = serverSession;
          _isSessionConfirmed = true;
        }
      } catch (_) {
        // Keep queued for next online sync
      }
    }
  }

  Future<void> _syncPendingCheckOut(String driverId) async {
    final rawOut = await _store.getMetadata('pending_checkout_$driverId');
    if (rawOut != null && rawOut.isNotEmpty) {
      try {
        final m = jsonDecode(rawOut) as Map<String, dynamic>;
        await _apiClient.checkOutSession(
          sessionId: m['session_id'] as String,
          latitude: (m['latitude'] as num).toDouble(),
          longitude: (m['longitude'] as num).toDouble(),
          checkOutTime: DateTime.tryParse((m['check_out_time'] ?? '').toString()),
        );
        await _store.setMetadata('pending_checkout_$driverId', '');
      } catch (_) {
        // Keep queued for next online sync
      }
    }
  }

  Future<void> setBreakActive(bool onBreak) async {
    _isOnBreak = onBreak;
    await _syncProfileAndSessionStatus();
  }

  Future<void> setLiveTrackingActive(bool active) async {
    _hasActiveLiveTracking = active;
    await _syncProfileAndSessionStatus();
  }

  Future<void> _syncProfileAndSessionStatus() async {
    _recomputeProfile();
    if (_activeSession != null) {
      final nextStatus = _isOnBreak ? 'ON_BREAK' : 'ACTIVE';
      if (_activeSession!.status != nextStatus) {
        final updated = DriverSessionModel(
          sessionId: _activeSession!.sessionId,
          driverId: _activeSession!.driverId,
          deviceId: _activeSession!.deviceId,
          routeDayId: _activeSession!.routeDayId,
          vehicleId: _activeSession!.vehicleId,
          status: nextStatus,
          checkInTime: _activeSession!.checkInTime,
          checkInLatitude: _activeSession!.checkInLatitude,
          checkInLongitude: _activeSession!.checkInLongitude,
        );
        await _store.saveDriverSession(updated);
        _activeSession = updated;
      }
    }
    if (_isTracking && _activeProfile != TrackingProfileType.stopped) {
      await _backgroundController.updateProfile(
        profile: _activeProfile,
        captureIntervalSeconds: activeCaptureIntervalSeconds,
      );
      _restartTimers();
    }
    notifyListeners();
  }

  void _recomputeProfile() {
    _activeProfile = resolveEffectiveTrackingProfile(
      hasActiveSession: _activeSession != null,
      isOnBreak: _isOnBreak,
      hasActiveLiveTracking: _hasActiveLiveTracking,
    );
  }

  Future<GpsPoint?> capturePointOnce() async {
    final session = _activeSession;
    if (session == null) return null;

    _permissionState = await _locationProvider.checkAndRequestPermission();
    if (_permissionState != LocationAccessState.granted) {
      _isTracking = false;
      _stopTimers();
      await _backgroundController.stop();
      notifyListeners();
      return null;
    }

    final reading = await _locationProvider.getCurrentReading();
    final wasMoving = _lastSpeedMoving;
    _lastSpeedMoving = (reading.speed ?? 1.0) >= 1.0;

    final point = GpsPoint(
      pointId: 'PT-${reading.timestamp.microsecondsSinceEpoch}-${++_seq}',
      sessionId: session.sessionId,
      driverId: session.driverId,
      deviceId: session.deviceId,
      routeDayId: session.routeDayId,
      latitude: reading.latitude,
      longitude: reading.longitude,
      accuracy: reading.accuracy,
      speed: reading.speed,
      heading: reading.heading,
      networkStatus: _isOffline ? 'OFFLINE' : 'ONLINE',
      trackingProfile: _activeProfile,
      capturedAt: reading.timestamp,
    );

    await _store.insertGpsPoint(point);
    _latestPoint = point;
    _pendingPointsCount = (await _store.listPendingGpsPoints(session.driverId)).length;
    if (wasMoving != _lastSpeedMoving && _activeProfile == TrackingProfileType.normal && _isTracking) {
      await _backgroundController.updateProfile(
        profile: _activeProfile,
        captureIntervalSeconds: activeCaptureIntervalSeconds,
      );
      _restartTimers();
    }
    notifyListeners();
    return point;
  }

  Future<GpsBatchUploadResult?> flushPendingBatches(
    String driverId, {
    String? explicitBatchId,
    int maxAttempts = 3,
  }) async {
    if (_isOffline) return null;
    await _syncPendingCheckIn(driverId);
    if (_activeSession != null && !_isSessionConfirmed) {
      try {
        final active = await _apiClient.fetchActiveSession(driverId: driverId);
        if (active != null) {
          _isSessionConfirmed = true;
        } else {
          return null;
        }
      } catch (_) {
        return null;
      }
    }
    final pending = await _store.listPendingGpsPoints(driverId, limit: 200);
    if (pending.isEmpty) {
      await _syncPendingCheckOut(driverId);
      return null;
    }

    final first = pending.first;
    final targetSessionId = _activeSession?.sessionId ?? first.sessionId;
    if (targetSessionId.isEmpty) return null;
    final batchId = explicitBatchId ?? 'BATCH-${DateTime.now().toUtc().microsecondsSinceEpoch}-${++_seq}';

    GpsBatchUploadResult? lastResult;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      lastResult = await _apiClient.uploadGpsBatch(
        batchId: batchId,
        sessionId: targetSessionId,
        driverId: driverId,
        deviceId: first.deviceId,
        routeDayId: first.routeDayId,
        points: pending,
      );
      if (lastResult.accepted) {
        await _store.markGpsPointsUploaded(pending.map((p) => p.pointId).toList(), batchId);
        _pendingPointsCount = (await _store.listPendingGpsPoints(driverId)).length;
        await _syncPendingCheckOut(driverId);
        notifyListeners();
        return lastResult;
      }
      if (attempt < maxAttempts - 1) {
        await Future<void>.delayed(Duration(milliseconds: 50 * pow(2, attempt).toInt()));
      }
    }
    return lastResult;
  }

  void _restartTimers() {
    _stopTimers();
    if (!enableTimers || _activeProfile == TrackingProfileType.stopped) return;
    _captureTimer = Timer.periodic(
      Duration(seconds: activeCaptureIntervalSeconds),
      (_) => capturePointOnce(),
    );
    _uploadTimer = Timer.periodic(
      Duration(seconds: activeUploadIntervalSeconds),
      (_) {
        final driverId = _activeSession?.driverId;
        if (driverId != null && !_isOffline) {
          flushPendingBatches(driverId);
        }
      },
    );
  }

  void _stopTimers() {
    _captureTimer?.cancel();
    _captureTimer = null;
    _uploadTimer?.cancel();
    _uploadTimer = null;
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }
}
