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
import 'package:od_fleet_app/services/media/photo_service.dart';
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
    tempDir = await Directory.systemTemp.createTemp('od_phase72c_test_');
    dbPath = '${tempDir.path}/phase72c.db';
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Full 7-step photo lifecycle: restart survival, expired auth, Stratus PUT, failed Creator link, retry, and dedup', () async {
    final sessionMgr = CatalystSessionManager()..setSession(accessToken: 'uat-tok');
    var failPutWith403Once = false;
    var failPutNetworkOnce = false;
    var failCompleteOnce = false;
    var putCallCount = 0;
    final completedEvents = <String>{};

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/api/v1/attachments/prepare-upload')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final cid = body['client_event_id'] as String;
        final stopId = body['route_stop_id'] as String;
        final key = 'stops/$stopId/EMP-UAT-326/$cid.jpg';
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'bucket_name': 'od-driver-attachments',
              'object_key': key,
              'mime_type': 'image/jpeg',
              'size_bytes': body['size_bytes'],
              'upload_url': 'https://stratus.test/upload/$key',
              'method': 'PUT',
              'expires_in_seconds': 300,
              'required_headers': {'Content-Type': 'image/jpeg'},
            },
          }),
          200,
        );
      }

      if (req.url.host == 'stratus.test' && req.method == 'PUT') {
        putCallCount++;
        // Catalyst Bearer/OAuth header must NEVER be sent to Stratus pre-signed URL
        expect(req.headers.containsKey('Authorization'), isFalse);
        if (failPutNetworkOnce) {
          failPutNetworkOnce = false;
          throw const SocketException('Temporary Stratus network drop');
        }
        if (failPutWith403Once) {
          failPutWith403Once = false;
          return http.Response('Expired signed URL', 403);
        }
        return http.Response('', 200);
      }

      if (req.url.path.endsWith('/api/v1/attachments/complete')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final cid = body['client_event_id'] as String;
        if (failCompleteOnce) {
          failCompleteOnce = false;
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {'verified': true, 'synced': false, 'retryable': true, 'error': 'Creator temporarily busy'},
            }),
            202,
          );
        }
        final isDup = !completedEvents.add(cid);
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'verified': true,
              'synced': true,
              'duplicate': isDup,
              'object_key': body['object_key'],
              'creator_record_id': 'CR-PHO-$cid',
            },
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

    final photoFile = File('${tempDir.path}/stop_photo.jpg');
    await photoFile.writeAsBytes(List<int>.filled(4096, 7));

    var db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    var store = OfflineStore(db);
    var sync = OfflineSyncService(store: store, apiClient: client);
    sync.setOffline(true);
    await sync.initializeDriverState(driver);
    sync.setRegisteredDeviceId('TAB-326');

    const stop2 = RouteStopItem(
      stopId: 'STOP-2',
      sequenceNo: 2,
      customerName: 'Riverfront',
      siteName: 'Bay 2',
      address: '450 Delaware Ave',
      material: 'Compostables',
      containerSummary: '3 Carts',
      plannedQuantity: 3,
      status: StopStatus.arrived,
    );

    await sync.queueStopPhoto(
      driverId: driver.userId,
      stop: stop2,
      photo: PickedPhotoResult(localPath: photoFile.path, mimeType: 'image/jpeg', sizeBytes: 4096),
    );
    expect(sync.pendingCount, 1);

    // Simulate app restart before upload
    await db.close();
    db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    store = OfflineStore(db);
    sync = OfflineSyncService(store: store, apiClient: client, maxRetries: 5);
    await sync.initializeDriverState(driver);

    // 1. Network drop during Stratus PUT -> fails cleanly, photo retained
    failPutNetworkOnce = true;
    sync.setOffline(false);
    await sync.syncPendingEvents(driver.userId);
    expect(sync.failedCount, 1);
    expect(await photoFile.exists(), isTrue);

    // 2. Expired Stratus upload auth (403) -> fails retryable, photo retained
    failPutWith403Once = true;
    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync.failedCount, 1);
    expect(await photoFile.exists(), isTrue);

    // 3. Stratus PUT succeeds, Creator linking fails -> still failed, photo retained
    failCompleteOnce = true;
    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync.failedCount, 1);
    expect(await photoFile.exists(), isTrue);

    // 4. Final retry succeeds -> photo & outbox marked synced
    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync.failedCount, 0);
    expect(sync.syncedCount, 1);
    expect(putCallCount, 4);
    expect(completedEvents.length, 1);
    final photos = await sync.listPhotosForStop('STOP-2');
    expect(photos.first.uploadStatus, SyncOutboxStatus.synced);

    // 5. Duplicate completion check returns duplicate: true
    final dupRes = await client.completeAttachmentUpload(
      clientEventId: photos.first.clientEventId,
      deviceId: 'TAB-326',
      routeDayId: photos.first.routeDayId,
      routeStopId: 'STOP-2',
      objectKey: photos.first.objectKey,
    );
    expect(dupRes.synced, isTrue);
    expect(dupRes.duplicate, isTrue);

    await db.close();
  });

  test('Mock mode photo upload lifecycle remains functional', () async {
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final mock = MockFleetApiClient();
    final sync = OfflineSyncService(store: store, apiClient: mock);
    final photoFile = File('${tempDir.path}/mock_photo.jpg');
    await photoFile.writeAsBytes(List<int>.filled(1024, 9));

    await sync.initializeDriverState(driver);
    await sync.downloadRouteDay(driver.userId);
    await sync.queueStopPhoto(
      driverId: driver.userId,
      stop: sync.routeDay!.stops[1],
      photo: PickedPhotoResult(localPath: photoFile.path, mimeType: 'image/jpeg', sizeBytes: 1024),
    );
    expect(sync.syncedCount, 1);
    await db.close();
  });
}
