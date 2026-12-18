import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:od_fleet_app/models/break_record.dart';
import 'package:od_fleet_app/models/driver_session.dart';
import 'package:od_fleet_app/models/gps_point.dart';
import 'package:od_fleet_app/services/api/catalyst_fleet_api_client.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/auth/catalyst_auth_service.dart';
import 'package:od_fleet_app/services/auth/secure_session_storage.dart';
import 'package:od_fleet_app/services/location/background_location_service.dart';
import 'package:od_fleet_app/services/location/break_management_service.dart';
import 'package:od_fleet_app/services/location/location_provider.dart';
import 'package:od_fleet_app/services/location/location_tracking_service.dart';
import 'package:od_fleet_app/services/storage/memory_offline_store.dart';

class _NoopBgController implements BackgroundLocationController {
  bool running = false;
  @override
  bool get isServiceRunning => running;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> start({
    required DriverSessionModel session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {
    running = true;
  }

  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}

  @override
  Future<void> stop() async {
    running = false;
  }
}

class _FakeLocProvider implements LocationProvider {
  double lat = 40.2095751234;
  double lng = -75.1085976543;
  double accuracy = 4.5;
  double speed = 12.2;
  double heading = 180.0;

  @override
  Future<LocationAccessState> checkAndRequestPermission() async => LocationAccessState.granted;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        speed: speed,
        heading: heading,
        timestamp: DateTime.now().toUtc(),
      );
}

void main() {
  test('CatalystFleetApiClient + LocationTrackingService: check-in, GPS precision upload, active recovery, checkout after restart', () async {
    final calls = <String>[];
    final serverSessions = <String, Map<String, dynamic>>{};
    final uploadedBatches = <String, List<dynamic>>{};
    final serverBreaks = <String, Map<String, dynamic>>{};

    final httpClient = MockClient((req) async {
      final path = req.url.path;
      calls.add('${req.method} $path');
      final body = req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{};

      if (req.method == 'POST' && path.endsWith('/sessions/check-in')) {
        final sid = body['session_id'] as String;
        final row = {
          'Session_ID': sid,
          'Driver_ID': 'DRV-1',
          'Device_ID': body['device_id'],
          'Route_Day_ID': body['route_day_id'],
          'Vehicle_ID': body['vehicle_id'] ?? '',
          'Session_Status': 'ACTIVE',
          'Check_In_Time': '2026-12-17 13:30:00',
          'Check_In_Latitude': body['latitude'],
          'Check_In_Longitude': body['longitude'],
        };
        serverSessions[sid] = row;
        return http.Response(jsonEncode({'status': 'success', 'data': {'session': row, 'duplicate': false}}), 201);
      }

      if (req.method == 'GET' && path.endsWith('/sessions/active')) {
        final active = serverSessions.values.where((s) => s['Session_Status'] != 'COMPLETED').toList();
        return http.Response(jsonEncode({'status': 'success', 'data': active.isNotEmpty ? active.first : null}), 200);
      }

      if (req.method == 'POST' && path.endsWith('/sessions/check-out')) {
        final sid = body['session_id'] as String;
        final row = serverSessions[sid]!;
        row['Session_Status'] = 'COMPLETED';
        row['Check_Out_Time'] = '2026-12-17 14:30:00';
        row['Check_Out_Latitude'] = body['latitude'];
        row['Check_Out_Longitude'] = body['longitude'];
        return http.Response(jsonEncode({'status': 'success', 'data': {'session': row, 'duplicate': false}}), 200);
      }

      if (req.method == 'POST' && path.endsWith('/telemetry/gps-batch')) {
        final sid = body['session_id'] as String;
        if (!serverSessions.containsKey(sid)) {
          return http.Response(jsonEncode({'status': 'error', 'error': {'code': 'NOT_FOUND', 'message': 'Session not found'}}), 404);
        }
        final batchId = body['batch_id'] as String;
        final pts = body['points'] as List<dynamic>;
        final dup = uploadedBatches.containsKey(batchId);
        uploadedBatches.putIfAbsent(batchId, () => pts);
        return http.Response(jsonEncode({'status': 'success', 'data': {'batch_id': batchId, 'duplicate': dup, 'point_count': pts.length}}), dup ? 200 : 201);
      }

      if (req.method == 'POST' && path.endsWith('/breaks/start')) {
        final bid = body['break_id'] as String;
        final brk = {
          'Break_ID': bid,
          'Session_ID': body['session_id'],
          'Driver_ID': 'DRV-1',
          'Break_Type': body['break_type'],
          'Break_Start_Time': '2026-12-17 13:45:00',
          'Break_Status': 'ACTIVE',
          'Start_Latitude': body['latitude'],
          'Start_Longitude': body['longitude'],
        };
        serverBreaks[bid] = brk;
        serverSessions[body['session_id']]!['Session_Status'] = 'ON_BREAK';
        return http.Response(jsonEncode({'status': 'success', 'data': {'breakRecord': brk, 'duplicate': false}}), 201);
      }

      if (req.method == 'POST' && path.endsWith('/breaks/end')) {
        final bid = body['break_id'] as String;
        final brk = serverBreaks[bid]!;
        brk['Break_Status'] = 'ENDED';
        brk['Break_End_Time'] = '2026-12-17 14:00:00';
        brk['Duration_Seconds'] = 900;
        serverSessions[brk['Session_ID']]!['Session_Status'] = 'ACTIVE';
        return http.Response(jsonEncode({'status': 'success', 'data': {'breakRecord': brk, 'duplicate': false}}), 200);
      }

      if (req.method == 'GET' && path.endsWith('/config/tracking')) {
        return http.Response(jsonEncode({'status': 'success', 'data': []}), 200);
      }

      return http.Response(jsonEncode({'status': 'error', 'error': {'code': 'NOT_FOUND'}}), 404);
    });

    final sessionMgr = CatalystSessionManager(storage: InMemorySecureSessionStorage());
    sessionMgr.setSession(
      sessionCookie: 'sid=ok',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    final api = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: httpClient,
      baseUrl: 'https://example.catalyst.test',
    );

    final store = MemoryOfflineStore();
    final locProvider = _FakeLocProvider();
    final bg = _NoopBgController();
    final loc = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: locProvider,
      backgroundController: bg,
      deviceId: 'DEV-1',
      enableTimers: false,
    );
    final brkSvc = BreakManagementService(store: store, locationTrackingService: loc, apiClient: api);

    // 1. Check in -> creates server session and confirms it
    final s1 = await loc.checkIn(driverId: 'DRV-1', routeDayId: 'RD-1', vehicleId: '422');
    expect(loc.isSessionConfirmed, isTrue);
    expect(serverSessions.containsKey(s1.sessionId), isTrue);

    // 2. Duplicate check-in returns same session without creating another
    final sDup = await loc.checkIn(driverId: 'DRV-1', routeDayId: 'RD-1', vehicleId: '422');
    expect(sDup.sessionId, s1.sessionId);
    expect(serverSessions.length, 1);

    // 3. Upload GPS preserves full precision & idempotency
    final res = await loc.flushPendingBatches('DRV-1', explicitBatchId: 'B-1');
    expect(res?.accepted, isTrue);
    final sentPt = uploadedBatches['B-1']!.first as Map<String, dynamic>;
    expect(sentPt['latitude'], 40.2095751234);
    expect(sentPt['longitude'], -75.1085976543);
    expect(sentPt['speed'], 12.2);
    expect(sentPt['heading'], 180.0);

    // 4. Break start & duplicate prevention & end
    final brk = await brkSvc.startBreak(breakType: BreakType.lunch, notes: 'Lunch');
    expect(serverBreaks[brk.breakId]?['Break_Status'], 'ACTIVE');
    await expectLater(() => brkSvc.startBreak(breakType: BreakType.rest), throwsStateError);
    await brkSvc.endBreak();
    expect(serverBreaks[brk.breakId]?['Break_Status'], 'ENDED');

    // 5. Simulate app restart (fresh MemoryOfflineStore) -> active session recovery via GET /sessions/active
    final restartedStore = MemoryOfflineStore();
    final restartedLoc = LocationTrackingService(
      store: restartedStore,
      apiClient: api,
      locationProvider: locProvider,
      backgroundController: _NoopBgController(),
      deviceId: 'DEV-1',
      enableTimers: false,
    );
    await restartedLoc.initializeForDriver('DRV-1');
    expect(restartedLoc.activeSession?.sessionId, s1.sessionId);
    expect(restartedLoc.isSessionConfirmed, isTrue);

    // 6. Checkout after restart closes the exact same server session & stops tracking
    await restartedLoc.checkOut();
    expect(restartedLoc.activeSession, isNull);
    expect(restartedLoc.activeProfile, TrackingProfileType.stopped);
    expect(serverSessions[s1.sessionId]?['Session_Status'], 'COMPLETED');
    expect(serverSessions.length, 1);
  });

  test('Offline check-in, GPS queue, break sync, and no GPS upload without active session', () async {
    final store = MemoryOfflineStore();
    final api = MockFleetApiClient();
    final loc = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: _FakeLocProvider(),
      backgroundController: _NoopBgController(),
      deviceId: 'DEV-OFF',
      enableTimers: false,
    );
    final brkSvc = BreakManagementService(store: store, locationTrackingService: loc, apiClient: api);

    // Unchecked-in: flushPendingBatches does nothing
    expect(await loc.flushPendingBatches('DRV-1'), isNull);

    // Offline check-in + GPS + break -> queued locally, NOT in MockFleetApiClient yet
    loc.setOffline(true);
    final sess = await loc.checkIn(driverId: 'DRV-1', routeDayId: 'RD-1', vehicleId: '422');
    expect(loc.isSessionConfirmed, isFalse);
    expect(api.sessions, isEmpty);

    await brkSvc.startBreak(breakType: BreakType.fuel);
    await brkSvc.endBreak();
    expect(api.breaks, isEmpty);

    // Reconnect -> syncs check-in BEFORE GPS batch, and syncs offline breaks
    loc.setOffline(false);
    final batchRes = await loc.flushPendingBatches('DRV-1');
    await brkSvc.syncPendingBreaks('DRV-1');
    expect(api.sessions.containsKey(sess.sessionId), isTrue);
    expect(batchRes?.accepted, isTrue);
    expect(api.breaks.values.first.status, 'ENDED');
  });
}
