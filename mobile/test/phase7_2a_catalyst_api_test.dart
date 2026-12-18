import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:od_fleet_app/core/config/app_config.dart';
import 'package:od_fleet_app/models/route_stop.dart';
import 'package:od_fleet_app/models/sync_event.dart';
import 'package:od_fleet_app/models/user_session.dart';
import 'package:od_fleet_app/services/api/api_exception.dart';
import 'package:od_fleet_app/services/api/catalyst_fleet_api_client.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/auth/auth_service.dart';
import 'package:od_fleet_app/services/auth/catalyst_auth_service.dart';
import 'package:od_fleet_app/services/device/device_registration_service.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('od_phase72a_test_');
    dbPath = '${tempDir.path}/phase72a.db';
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Successful authenticated Catalyst API requests and CatalystAuthService sign-in', () async {
    final sessionMgr = CatalystSessionManager();
    String? capturedAuthHeader;

    final mockHttp = MockClient((req) async {
      capturedAuthHeader = req.headers['Authorization'];
      if (req.url.path.endsWith('/health')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {'service': 'od_fleet_api', 'environment': 'development', 'creator_oauth_configured': true},
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/v1/me')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'user': {
                'userId': '179945000000021383',
                'zuid': '10001',
                'email': 'chandur00003@gmail.com',
                'role': 'DRIVER',
                'driverId': '5002620000000044002',
                'employeeName': 'DEMO Driver 326',
              },
              'tracking_configs': [
                {'Profile_Name': 'NORMAL', 'Config_Version': 2, 'Moving_Capture_Seconds': 30}
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/v1/sync/events')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['device_id'], 'TAB-DEV-001');
        expect(body['event_type'], 'STOP_ARRIVAL');
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {'synced': true, 'duplicate': false, 'creator_record_id': 'CR-9001'},
          }),
          201,
        );
      }
      return http.Response('Not Found', 404);
    });

    final client = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: mockHttp,
      baseUrl: 'https://example.catalyst.test',
      apiPrefix: '/server/od_fleet_api',
      deviceIdProvider: () => 'TAB-DEV-001',
    );

    final health = await client.checkHealth();
    expect(health['service'], 'od_fleet_api');

    final auth = CatalystAuthService(
      sessionManager: sessionMgr,
      fetchMe: client.fetchCurrentUserAndConfigs,
    );

    final user = await auth.authenticateWithToken(accessToken: 'uat-session-token-123');
    expect(user.userId, '5002620000000044002');
    expect(user.role, UserRole.driver);
    expect(capturedAuthHeader, 'Zoho-oauthtoken uat-session-token-123');
    expect(auth.isAuthenticated, isTrue);

    final syncRes = await client.submitSyncEvent(
      SyncOutboxEvent(
        eventId: 'EVT-1',
        driverId: user.userId,
        routeDayId: 'RD-1',
        routeStopId: 'STOP-1',
        eventType: SyncEventType.stopArrival,
        payloadJson: jsonEncode({'route_stop_id': 'STOP-1'}),
        createdAt: DateTime.now().toUtc(),
        status: SyncOutboxStatus.pending,
      ),
    );
    expect(syncRes.synced, isTrue);
    expect(syncRes.creatorRecordId, 'CR-9001');
  });

  test('Unauthorized (401) and expired session clear auth state and throw structured error', () async {
    final sessionMgr = CatalystSessionManager();
    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/api/v1/me')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'user': {'userId': 'u1', 'email': 'd@test.com', 'role': 'DRIVER', 'driverId': 'd1'},
              'tracking_configs': [],
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'status': 'error',
          'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired', 'retryable': false},
        }),
        401,
      );
    });

    final client = CatalystFleetApiClient(sessionManager: sessionMgr, httpClient: mockHttp);
    final auth = CatalystAuthService(sessionManager: sessionMgr, fetchMe: client.fetchCurrentUserAndConfigs);
    await auth.authenticateWithToken(accessToken: 'valid-token');
    expect(auth.isAuthenticated, isTrue);

    await expectLater(
      client.fetchTrackingConfigs(),
      throwsA(isA<CatalystApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );
    expect(auth.isAuthenticated, isFalse);
    expect(sessionMgr.hasValidToken, isFalse);

    // Pre-expired local token fails fast before HTTP call
    sessionMgr.setSession(
      accessToken: 'expired-token',
      expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    );
    await expectLater(
      client.fetchTrackingConfigs(),
      throwsA(isA<CatalystApiException>().having((e) => e.code, 'code', 'SESSION_EXPIRED')),
    );

    // Raw email/password sign-in is rejected safely without bypassing Embedded Auth
    await expectLater(
      auth.signIn(email: 'a@b.com', password: 'secret'),
      throwsA(isA<AuthException>()),
    );
  });

  test('Network timeout, offline socket errors, and structured API error parsing', () async {
    final sessionMgr = CatalystSessionManager()..setSession(accessToken: 'tok');

    final timeoutClient = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      timeout: const Duration(milliseconds: 20),
      httpClient: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      timeoutClient.fetchTrackingConfigs(),
      throwsA(
        isA<CatalystApiException>()
            .having((e) => e.code, 'code', 'TIMEOUT')
            .having((e) => e.retryable, 'retryable', isTrue),
      ),
    );

    final offlineClient = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: MockClient((_) => throw const SocketException('Network unreachable')),
    );
    await expectLater(
      offlineClient.fetchTrackingConfigs(),
      throwsA(
        isA<CatalystApiException>()
            .having((e) => e.code, 'code', 'NETWORK_OFFLINE')
            .having((e) => e.isNetworkError, 'isNetworkError', isTrue),
      ),
    );

    final validationClient = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: MockClient((_) async {
        return http.Response(
          jsonEncode({
            'status': 'error',
            'error': {
              'code': 'VALIDATION_ERROR',
              'message': 'Invalid route_stop_id',
              'retryable': false,
              'details': {'field': 'route_stop_id'},
            },
          }),
          400,
        );
      }),
    );
    final res = await validationClient.submitSyncEvent(
      SyncOutboxEvent(
        eventId: 'EVT-BAD',
        driverId: 'D1',
        routeDayId: 'RD1',
        routeStopId: 'BAD',
        eventType: SyncEventType.stopArrival,
        payloadJson: '{}',
        createdAt: DateTime.now().toUtc(),
        status: SyncOutboxStatus.pending,
      ),
    );
    expect(res.synced, isFalse);
    expect(res.retryable, isFalse);
    expect(res.errorMessage, contains('VALIDATION_ERROR'));
  });

  test('Device registration persists across restart, integrates with OfflineSyncService, and enforces 403 ownership', () async {
    final sessionMgr = CatalystSessionManager()..setSession(accessToken: 'tok');
    bool rejectOwnership = false;

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/api/v1/devices/register')) {
        if (rejectOwnership) {
          return http.Response(
            jsonEncode({
              'status': 'error',
              'error': {'code': 'FORBIDDEN', 'message': 'Device is already registered to another driver', 'retryable': false},
            }),
            403,
          );
        }
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'Device_ID': body['device_id'],
              'Driver_ID': '5002620000000044002',
              'Device_Platform': body['device_platform'],
              'Registration_Status': 'ACTIVE',
            },
          }),
          201,
        );
      }
      return http.Response('{}', 404);
    });

    final client = CatalystFleetApiClient(sessionManager: sessionMgr, httpClient: mockHttp);

    var db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    var store = OfflineStore(db);
    var sync = OfflineSyncService(store: store, apiClient: client);

    final deviceId1 = await sync.ensureDeviceRegistered('5002620000000044002');
    expect(deviceId1, isNotEmpty);
    expect(sync.registeredDeviceId, deviceId1);

    // Enqueue offline event -> payload includes registered device_id
    sync.setOffline(true);
    await sync.recordStopArrival(
      driverId: '5002620000000044002',
      stop: const RouteStopItem(
        stopId: 'STOP-1',
        sequenceNo: 1,
        customerName: 'C',
        siteName: 'S',
        address: 'A',
        material: 'M',
        containerSummary: '1',
        plannedQuantity: 1,
        status: StopStatus.assigned,
      ),
    );
    final payload = jsonDecode(sync.outbox.first.payloadJson) as Map<String, dynamic>;
    expect(payload['device_id'], deviceId1);

    // Simulate app restart -> same deviceId is restored from SQLite
    await db.close();
    db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    store = OfflineStore(db);
    final regService2 = DeviceRegistrationService(store: store, apiClient: client);
    final deviceId2 = await regService2.getOrCreateDeviceId();
    expect(deviceId2, deviceId1);

    // Server 403 ownership conflict propagates cleanly
    rejectOwnership = true;
    await expectLater(
      regService2.ensureRegistered(driverId: 'OTHER-DRIVER'),
      throwsA(isA<CatalystApiException>().having((e) => e.isForbidden, 'isForbidden', isTrue)),
    );

    await db.close();
  });

  test('Environment config defaults to mockDevelopment and MockFleetApiClient remains functional', () async {
    expect(AppConfig.apiMode, ApiEnvironmentMode.mockDevelopment);
    expect(AppConfig.useMockApi, isTrue);

    final mockApi = MockFleetApiClient();
    final reg = await mockApi.registerDevice(deviceId: 'MOCK-TAB-1', platform: 'ANDROID');
    expect(reg.registrationStatus, 'ACTIVE');
    final route = await mockApi.fetchAssignedRouteDay('5002620000000044002');
    expect(route.stops, isNotEmpty);
  });
}
