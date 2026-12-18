import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:od_fleet_app/models/route_stop.dart';
import 'package:od_fleet_app/models/sync_event.dart';
import 'package:od_fleet_app/models/user_session.dart';
import 'package:od_fleet_app/services/api/catalyst_fleet_api_client.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/auth/catalyst_auth_service.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  const driver = AuthUser(
    userId: 'EMP-UAT-326',
    email: 'chandur00003@gmail.com',
    displayName: 'DEMO Driver 326',
    role: UserRole.driver,
    employeeNo: 'EMP-326',
    vehicleNo: 'DEMO-TRUCK-326',
    routeNo: 'UAT-ROUTE-326',
  );

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('od_phase72b_test_');
    dbPath = '${tempDir.path}/phase72b.db';
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('CatalystFleetApiClient + OfflineSyncService: route download, all events, rejected 202, transient retry, dedup, and restart survival', () async {
    final sessionMgr = CatalystSessionManager()..setSession(accessToken: 'uat-tok');
    final recordedBodies = <Map<String, dynamic>>[];
    final seenEventIds = <String>{};
    var failNextWith503 = false;
    var rejectNextPermanent = false;

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/api/v1/devices/register')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {'Device_ID': 'TAB-326', 'Driver_ID': 'EMP-UAT-326', 'Device_Platform': 'ANDROID', 'Registration_Status': 'ACTIVE'},
          }),
          201,
        );
      }
      if (req.url.path.endsWith('/api/v1/routes/assigned')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'route_day_id': 'RD-UAT-100',
              'route_no': 'UAT-ROUTE-326',
              'route_name': 'Central',
              'service_date': '09-Dec-2026',
              'vehicle_no': 'DEMO-TRUCK-326',
              'helper_name': '',
              'route_status': 'Dispatched',
              'route_version': 1,
              'stops': [
                {
                  'stop_id': 'STOP-1',
                  'sequence_no': 1,
                  'customer_name': 'Green Valley',
                  'site_name': 'Dock A',
                  'address': '1200 Market St',
                  'material': 'Food Organics',
                  'container_summary': '4 Carts',
                  'planned_quantity': 4,
                  'status': 'Assigned',
                },
                {
                  'stop_id': 'STOP-2',
                  'sequence_no': 2,
                  'customer_name': 'Oakridge',
                  'site_name': 'North Hall',
                  'address': '800 Lehigh Ave',
                  'material': 'Food Organics',
                  'container_summary': '2 Carts',
                  'planned_quantity': 2,
                  'status': 'Assigned',
                },
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/v1/sync/events')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        recordedBodies.add(body);
        if (failNextWith503) {
          failNextWith503 = false;
          return http.Response(
            jsonEncode({
              'status': 'error',
              'error': {'code': 'CREATOR_API_ERROR', 'message': 'Temporary 503', 'retryable': true},
            }),
            502,
          );
        }
        if (rejectNextPermanent) {
          rejectNextPermanent = false;
          // HTTP 202 with synced=false, retryable=false must NOT be marked synced!
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {'synced': false, 'retryable': false, 'error': 'Route Day is Office Closed'},
            }),
            202,
          );
        }
        final eventId = body['event_id'] as String;
        final isDup = !seenEventIds.add(eventId);
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {'synced': true, 'duplicate': isDup, 'creator_record_id': 'CR-$eventId'},
          }),
          isDup ? 200 : 201,
        );
      }
      return http.Response('{}', 404);
    });

    final client = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: mockHttp,
      deviceIdProvider: () => 'TAB-326',
    );

    var db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    var store = OfflineStore(db);
    var sync = OfflineSyncService(store: store, apiClient: client);

    await sync.initializeDriverState(driver);
    await sync.ensureDeviceRegistered(driver.userId);
    await sync.downloadRouteDay(driver.userId);
    expect(sync.routeDay!.routeDayId, 'RD-UAT-100');
    expect(sync.routeDay!.stops.length, 2);

    // Offline execution of STOP_ARRIVAL, STOP_PARTIAL, ISSUE_CREATE, STOP_DEFER
    sync.setOffline(true);
    final stop1 = sync.routeDay!.stops[0];
    final stop2 = sync.routeDay!.stops[1];
    await sync.recordStopArrival(driverId: driver.userId, stop: stop1, latitude: 39.95, longitude: -75.15, accuracyMeters: 4.0);
    await sync.recordStopCompletion(
      driverId: driver.userId,
      stop: stop1,
      partial: true,
      actualQuantity: 2,
      notPresentQuantity: 1,
      leftBehindQuantity: 1,
      actualWeightLb: 220.0,
      notes: '1 blocked',
    );
    await sync.reportIssue(driverId: driver.userId, stop: stop1, issueType: 'Access', description: 'Gate', leftBehind: true);
    await sync.recordStopDefer(driverId: driver.userId, stop: stop2, reason: 'Customer Closed', notes: 'Locked');
    await sync.recordDriverRouteComplete(driver.userId);
    expect(sync.pendingCount, 5);

    // Restart SQLite before syncing -> all 5 events survive
    await db.close();
    db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    store = OfflineStore(db);
    sync = OfflineSyncService(store: store, apiClient: client);
    await sync.initializeDriverState(driver);
    expect(sync.pendingCount, 5);

    // 1st event hits 503 transient failure, others sync; then manual retry succeeds without duplicates
    failNextWith503 = true;
    sync.setOffline(false);
    await sync.syncPendingEvents(driver.userId);
    expect(sync.failedCount, 1);
    expect(sync.syncedCount, 4);

    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync.failedCount, 0);
    expect(sync.syncedCount, 5);
    expect(seenEventIds.length, 5);
    expect(recordedBodies.every((b) => b['device_id'] == 'TAB-326'), isTrue);

    // Permanent 202 rejection must remain failed with maxRetries (not marked synced!)
    rejectNextPermanent = true;
    await sync.recordStopArrival(driverId: driver.userId, stop: stop1);
    expect(sync.failedCount, 1);
    expect(sync.outbox.last.status, SyncOutboxStatus.failed);
    expect(sync.outbox.last.retryCount, sync.maxRetries);

    await db.close();
  });

  test('Mock mode regression remains functional', () async {
    final mock = MockFleetApiClient();
    final route = await mock.fetchAssignedRouteDay(driver.userId);
    expect(route.stops.length, 3);
  });
}
