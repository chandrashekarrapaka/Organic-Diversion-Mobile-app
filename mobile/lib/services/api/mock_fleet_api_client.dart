import '../../models/break_record.dart';
import '../../models/driver_session.dart';
import '../../models/fleet_driver.dart';
import '../../models/gps_point.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../models/tracking_config.dart';
import '../device/device_registration_service.dart';
import 'demo_route_data.dart';
import 'fleet_api_client.dart';

/// Clearly identified Phase 4–6 mock client (no fake production API calls).
/// Supports test hooks for route version bumps, transient failures, validation errors,
/// GPS batch deduplication, and live-tracking request lifecycle.
class MockFleetApiClient implements FleetApiClient {
  MockFleetApiClient({this.useClientDemoRoute = false});

  final bool useClientDemoRoute;
  int mockRouteVersion = 1;
  int failNextSyncCount = 0;
  int failNextGpsBatchCount = 0;
  bool forceValidationError = false;
  final Map<String, String> _processedEvents = {};
  final Map<String, List<GpsPoint>> _uploadedBatches = {};
  final Map<String, LiveTrackingRequestModel> _liveRequests = {};
  final Map<String, DeviceRegistrationRecord> _devices = {};
  final Map<String, DriverSessionModel> _sessions = {};
  final Map<String, BreakRecord> _breaks = {};
  int _seq = 1000;

  Map<String, String> get processedEvents => Map.unmodifiable(_processedEvents);
  Map<String, List<GpsPoint>> get uploadedBatches => Map.unmodifiable(_uploadedBatches);
  Map<String, LiveTrackingRequestModel> get liveRequests => Map.unmodifiable(_liveRequests);
  Map<String, DeviceRegistrationRecord> get registeredDevices => Map.unmodifiable(_devices);
  Map<String, DriverSessionModel> get sessions => Map.unmodifiable(_sessions);
  Map<String, BreakRecord> get breaks => Map.unmodifiable(_breaks);

  @override
  Future<DeviceRegistrationRecord> registerDevice({
    required String deviceId,
    required String platform,
    String? deviceModel,
    String? appVersion,
    String? pushToken,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final record = DeviceRegistrationRecord(
      deviceId: deviceId,
      driverId: '5002620000000044002',
      platform: platform,
      registrationStatus: 'ACTIVE',
    );
    _devices[deviceId] = record;
    return record;
  }

  @override
  Future<DriverSessionModel> checkInSession({
    required String sessionId,
    required String deviceId,
    required String routeDayId,
    String? vehicleId,
    required double latitude,
    required double longitude,
    DateTime? checkInTime,
  }) async {
    final existing = _sessions[sessionId];
    if (existing != null) return existing;
    final active = _sessions.values.where((s) => s.status != 'COMPLETED').toList();
    if (active.isNotEmpty) {
      throw StateError('Driver already has an active session (${active.first.sessionId})');
    }
    final created = DriverSessionModel(
      sessionId: sessionId,
      driverId: '5002620000000044002',
      deviceId: deviceId,
      routeDayId: routeDayId,
      vehicleId: vehicleId ?? '',
      status: 'ACTIVE',
      checkInTime: (checkInTime ?? DateTime.now()).toUtc(),
      checkInLatitude: latitude,
      checkInLongitude: longitude,
    );
    _sessions[sessionId] = created;
    return created;
  }

  @override
  Future<DriverSessionModel> checkOutSession({
    required String sessionId,
    required double latitude,
    required double longitude,
    DateTime? checkOutTime,
  }) async {
    final existing = _sessions[sessionId];
    if (existing == null) {
      throw StateError('Session $sessionId not found');
    }
    if (existing.status == 'COMPLETED') return existing;
    final completed = DriverSessionModel(
      sessionId: existing.sessionId,
      driverId: existing.driverId,
      deviceId: existing.deviceId,
      routeDayId: existing.routeDayId,
      vehicleId: existing.vehicleId,
      status: 'COMPLETED',
      checkInTime: existing.checkInTime,
      checkOutTime: (checkOutTime ?? DateTime.now()).toUtc(),
      checkInLatitude: existing.checkInLatitude,
      checkInLongitude: existing.checkInLongitude,
      checkOutLatitude: latitude,
      checkOutLongitude: longitude,
    );
    _sessions[sessionId] = completed;
    return completed;
  }

  @override
  Future<DriverSessionModel?> fetchActiveSession({String? driverId}) async {
    for (final s in _sessions.values) {
      if (s.status != 'COMPLETED') return s;
    }
    return null;
  }

  @override
  Future<BreakRecord> startBreak({
    required String breakId,
    required String sessionId,
    required BreakType breakType,
    required double latitude,
    required double longitude,
    DateTime? startTime,
    String? notes,
  }) async {
    final existing = _breaks[breakId];
    if (existing != null) return existing;
    final activeBreaks = _breaks.values.where((b) => b.sessionId == sessionId && b.status == 'ACTIVE');
    if (activeBreaks.isNotEmpty) {
      throw StateError('An active break is already in progress for this session');
    }
    final created = BreakRecord(
      breakId: breakId,
      sessionId: sessionId,
      driverId: _sessions[sessionId]?.driverId ?? '5002620000000044002',
      breakType: breakType,
      startTime: (startTime ?? DateTime.now()).toUtc(),
      startLatitude: latitude,
      startLongitude: longitude,
      status: 'ACTIVE',
      notes: notes,
    );
    _breaks[breakId] = created;
    return created;
  }

  @override
  Future<BreakRecord> endBreak({
    required String breakId,
    required double latitude,
    required double longitude,
    DateTime? endTime,
  }) async {
    final existing = _breaks[breakId];
    if (existing == null) throw StateError('Break $breakId not found');
    if (existing.status == 'ENDED') return existing;
    final endedAt = (endTime ?? DateTime.now()).toUtc();
    final ended = BreakRecord(
      breakId: existing.breakId,
      sessionId: existing.sessionId,
      driverId: existing.driverId,
      breakType: existing.breakType,
      startTime: existing.startTime,
      endTime: endedAt,
      startLatitude: existing.startLatitude,
      startLongitude: existing.startLongitude,
      endLatitude: latitude,
      endLongitude: longitude,
      durationSeconds: endedAt.difference(existing.startTime).inSeconds,
      status: 'ENDED',
      notes: existing.notes,
    );
    _breaks[breakId] = ended;
    return ended;
  }
  @override
  Future<List<FleetDriverStatus>> fetchFleetLiveLocations() async {
    await Future<void>.delayed(const Duration(milliseconds: 180));
    return const [
      FleetDriverStatus(
        driverId: '5002620000000044002',
        driverName: 'DEMO Driver 326',
        vehicleNo: 'DEMO-TRUCK-326',
        routeNo: 'UAT-ROUTE-326',
        driverStatus: 'ACTIVE',
        trackingProfile: 'NORMAL',
        connectivityStatus: 'ONLINE',
        stopsCompleted: 3,
        stopsTotal: 5,
        lastUpdatedLabel: '12s ago',
        latitude: 40.0895678,
        longitude: -75.1489123,
      ),
      FleetDriverStatus(
        driverId: '5002620000000051002',
        driverName: 'DEMO Driver 327',
        vehicleNo: 'DEMO-TRUCK-327',
        routeNo: 'UAT-ROUTE-327',
        driverStatus: 'ON_BREAK',
        trackingProfile: 'BREAK',
        connectivityStatus: 'ONLINE',
        stopsCompleted: 2,
        stopsTotal: 5,
        lastUpdatedLabel: '2m ago',
        latitude: 40.1124500,
        longitude: -75.1642000,
      ),
      FleetDriverStatus(
        driverId: 'DEMO-DRV-328',
        driverName: 'UAT Driver 328',
        vehicleNo: 'DEMO-TRUCK-328',
        routeNo: 'UAT-ROUTE-328',
        driverStatus: 'ACTIVE',
        trackingProfile: 'LIVE_TRACKING',
        connectivityStatus: 'OFFLINE',
        stopsCompleted: 1,
        stopsTotal: 3,
        lastUpdatedLabel: '6m ago (buffered)',
        latitude: 40.0551000,
        longitude: -75.1219000,
      ),
    ];
  }

  @override
  Future<RouteDaySummary> fetchAssignedRouteDay(String driverId) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (useClientDemoRoute) {
      return DemoRouteData.fridayAm422DemoRoute(version: mockRouteVersion);
    }
    return RouteDaySummary(
      routeDayId: 'UAT-RD-326',
      routeNo: 'UAT-ROUTE-326',
      routeName: mockRouteVersion > 1
          ? 'UAT - Route 326 - Central (v$mockRouteVersion)'
          : 'UAT - Route 326 - Central',
      serviceDate: '08-Dec-2026',
      vehicleNo: 'DEMO-TRUCK-326',
      helperName: 'DEMO Helper 327',
      routeVersion: mockRouteVersion,
      downloadedAt: DateTime.now().toUtc(),
      stops: const [
        RouteStopItem(
          stopId: 'STOP-1',
          sequenceNo: 1,
          customerName: 'Green Valley Market',
          siteName: 'Loading Dock A',
          address: '1200 Market St, Philadelphia, PA',
          material: 'Food Organics',
          serviceType: 'Commercial Organics Collection',
          siteLatitude: 39.9519000,
          siteLongitude: -75.1597000,
          containerSummary: '4 x 64-gal Carts',
          plannedQuantity: 4,
          status: StopStatus.completed,
          gateInstructions: 'Use rear service alley off 12th St.',
        ),
        RouteStopItem(
          stopId: 'STOP-2',
          sequenceNo: 2,
          customerName: 'Riverfront Kitchen',
          siteName: 'Commissary Bay 2',
          address: '450 N Delaware Ave, Philadelphia, PA',
          material: 'Compostable Organics',
          serviceType: 'Cart Exchange & Tipping',
          siteLatitude: 39.9588000,
          siteLongitude: -75.1387000,
          containerSummary: '3 x 64-gal Carts',
          plannedQuantity: 3,
          status: StopStatus.enRoute,
          driverInstructions: 'Check for contamination before tipping.',
          gateInstructions: 'Call dock attendant if gate is closed.',
        ),
        RouteStopItem(
          stopId: 'STOP-3',
          sequenceNo: 3,
          customerName: 'Oakridge University',
          siteName: 'North Dining Hall',
          address: '800 W Lehigh Ave, Philadelphia, PA',
          material: 'Food Organics',
          serviceType: 'Scheduled Bulk Organics Pickup',
          siteLatitude: 39.9921000,
          siteLongitude: -75.1453000,
          containerSummary: '6 x 64-gal Carts',
          plannedQuantity: 6,
          status: StopStatus.assigned,
        ),
      ],
    );
  }

  @override
  Future<List<TrackingConfigModel>> fetchTrackingConfigs() async {
    return const [
      TrackingConfigModel(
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
      ),
      TrackingConfigModel(
        profileName: 'BREAK',
        configVersion: 1,
        movingCaptureSeconds: 300,
        stationaryCaptureSeconds: 300,
        breakCaptureSeconds: 300,
        normalUploadSeconds: 300,
        liveCaptureSeconds: 10,
        liveUploadSeconds: 30,
        maxLiveDurationMinutes: 20,
        geofenceRadiusMeters: 100,
        gpsAccuracyThresholdMeters: 50,
      ),
      TrackingConfigModel(
        profileName: 'LIVE_TRACKING',
        configVersion: 1,
        movingCaptureSeconds: 10,
        stationaryCaptureSeconds: 10,
        breakCaptureSeconds: 10,
        normalUploadSeconds: 30,
        liveCaptureSeconds: 10,
        liveUploadSeconds: 30,
        maxLiveDurationMinutes: 20,
        geofenceRadiusMeters: 100,
        gpsAccuracyThresholdMeters: 50,
      ),
    ];
  }

  @override
  Future<LiveTrackingRequestModel> requestLiveTracking({
    required String driverId,
    required int durationMinutes,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final now = DateTime.now().toUtc();
    final req = LiveTrackingRequestModel(
      requestId: 'LIVE-${++_seq}',
      driverId: driverId,
      requestedBy: 'mock-admin@organicdiversion.local',
      durationMinutes: durationMinutes,
      requestTime: now,
      expiryTime: now.add(Duration(minutes: durationMinutes)),
      status: LiveTrackingStatus.requested,
    );
    _liveRequests[req.requestId] = req;
    return req;
  }

  @override
  Future<LiveTrackingRequestModel?> fetchPendingLiveTrackingRequest(String driverId) async {
    final now = DateTime.now().toUtc();
    for (final entry in _liveRequests.entries) {
      final req = entry.value;
      if (req.driverId == driverId &&
          (req.status == LiveTrackingStatus.requested ||
              req.status == LiveTrackingStatus.acknowledged ||
              req.status == LiveTrackingStatus.active)) {
        if (req.isExpiredAt(now)) {
          final expired = req.copyWith(
            status: LiveTrackingStatus.expired,
            completionTime: now,
          );
          _liveRequests[entry.key] = expired;
          continue;
        }
        return req;
      }
    }
    return null;
  }

  @override
  Future<LiveTrackingRequestModel> updateLiveTrackingStatus({
    required String requestId,
    required LiveTrackingStatus status,
    String? failureReason,
  }) async {
    final existing = _liveRequests[requestId];
    if (existing == null) {
      throw StateError('LiveTrackingRequest $requestId not found');
    }
    final now = DateTime.now().toUtc();
    final updated = existing.copyWith(
      status: status,
      ackTime: status == LiveTrackingStatus.acknowledged ? now : existing.ackTime,
      activationTime: status == LiveTrackingStatus.active ? now : existing.activationTime,
      completionTime: (status == LiveTrackingStatus.completed ||
              status == LiveTrackingStatus.expired ||
              status == LiveTrackingStatus.failed)
          ? now
          : existing.completionTime,
      failureReason: failureReason,
    );
    _liveRequests[requestId] = updated;
    return updated;
  }

  @override
  Future<GpsBatchUploadResult> uploadGpsBatch({
    required String batchId,
    required String sessionId,
    required String driverId,
    required String deviceId,
    required String routeDayId,
    required List<GpsPoint> points,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (failNextGpsBatchCount > 0) {
      failNextGpsBatchCount--;
      return GpsBatchUploadResult(
        batchId: batchId,
        accepted: false,
        errorMessage: 'UPSTREAM_ERROR: Simulated GPS batch 503',
      );
    }
    if (_uploadedBatches.containsKey(batchId)) {
      return GpsBatchUploadResult(
        batchId: batchId,
        accepted: true,
        duplicate: true,
      );
    }
    _uploadedBatches[batchId] = List.of(points);
    return GpsBatchUploadResult(batchId: batchId, accepted: true, duplicate: false);
  }

  @override
  Future<SyncSubmissionResult> submitSyncEvent(SyncOutboxEvent event) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));

    if (forceValidationError) {
      return const SyncSubmissionResult(
        synced: false,
        retryable: false,
        errorMessage: 'VALIDATION_ERROR: Invalid route_stop_id or weight',
      );
    }

    if (failNextSyncCount > 0) {
      failNextSyncCount--;
      return const SyncSubmissionResult(
        synced: false,
        retryable: true,
        errorMessage: 'UPSTREAM_ERROR: Temporary Catalyst/Creator 503',
      );
    }

    if (_processedEvents.containsKey(event.eventId)) {
      return SyncSubmissionResult(
        synced: true,
        duplicate: true,
        creatorRecordId: _processedEvents[event.eventId],
      );
    }

    final creatorId = 'CR-UAT-${++_seq}';
    _processedEvents[event.eventId] = creatorId;
    return SyncSubmissionResult(
      synced: true,
      duplicate: false,
      creatorRecordId: creatorId,
    );
  }

  @override
  Future<AttachmentUploadAuthorization> prepareAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String mimeType,
    required int sizeBytes,
    String? issueId,
  }) async {
    final ext = mimeType == 'image/png' ? 'png' : mimeType == 'image/webp' ? 'webp' : 'jpg';
    final objectKey = 'stops/$routeStopId/mock-driver/$clientEventId.$ext';
    return AttachmentUploadAuthorization(
      bucketName: 'od-driver-attachments',
      objectKey: objectKey,
      uploadUrl: 'https://mock-stratus.local/put/$objectKey',
      method: 'PUT',
      requiredHeaders: {'Content-Type': mimeType},
      expiresInSeconds: 300,
    );
  }

  @override
  Future<void> uploadBytesToAuthorizedUrl({
    required AttachmentUploadAuthorization authorization,
    required List<int> bytes,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  @override
  Future<SyncSubmissionResult> completeAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String objectKey,
    String? issueId,
  }) async {
    if (failNextSyncCount > 0) {
      failNextSyncCount--;
      return const SyncSubmissionResult(
        synced: false,
        retryable: true,
        errorMessage: 'UPSTREAM_ERROR: Simulated Stratus/Creator link failure',
      );
    }
    if (_processedEvents.containsKey(clientEventId)) {
      return SyncSubmissionResult(
        synced: true,
        duplicate: true,
        creatorRecordId: _processedEvents[clientEventId],
      );
    }
    final creatorId = 'CR-PHOTO-${++_seq}';
    _processedEvents[clientEventId] = creatorId;
    return SyncSubmissionResult(
      synced: true,
      duplicate: false,
      creatorRecordId: creatorId,
    );
  }
}
