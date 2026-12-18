import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:od_fleet_app/core/config/dev_auth_config.dart';
import 'package:od_fleet_app/models/route_stop.dart';
import 'package:od_fleet_app/models/sync_event.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('od_phase5_test_');
    dbPath = p.join(tempDir.path, 'offline_test.db');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Route download, offline reopen, restart persistence, sync, retry, idempotency, and validation error', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final api = MockFleetApiClient();

    // 1. Download and store complete route
    final db1 = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final sync1 = OfflineSyncService(store: OfflineStore(db1), apiClient: api);
    await sync1.initializeDriverState(driver);
    await sync1.downloadRouteDay(driver.userId);

    expect(sync1.routeDay, isNotNull);
    expect(sync1.routeDay!.stops.length, 3);
    expect(sync1.routeDay!.routeVersion, 1);

    // 2. Go offline, create offline events (arrival, completion, issue)
    sync1.setOffline(true);
    final stop2 = sync1.routeDay!.stops[1];
    await sync1.recordStopArrival(driverId: driver.userId, stop: stop2);
    await sync1.recordStopCompletion(
      driverId: driver.userId,
      stop: stop2,
      partial: true,
      actualQuantity: 2,
      actualWeightLb: 240.5,
      notes: '1 cart blocked',
    );
    await sync1.reportIssue(
      driverId: driver.userId,
      stop: stop2,
      issueType: 'Access',
      description: 'Gate partially blocked',
      leftBehind: true,
    );

    expect(sync1.pendingCount, 3);
    expect(await sync1.canSignOut(driver.userId), isFalse);

    // 3. Simulate app restart by closing DB and opening fresh instances on the same SQLite file
    await db1.close();

    final db2 = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final sync2 = OfflineSyncService(store: OfflineStore(db2), apiClient: api);
    sync2.setOffline(true);
    await sync2.initializeDriverState(driver);

    // Route & pending events survive restart while offline
    expect(sync2.routeDay, isNotNull);
    expect(sync2.routeDay!.stops[1].status, StopStatus.partiallyCompleted);
    expect(sync2.routeDay!.stops[1].actualWeightLb, 240.5);
    expect(sync2.pendingCount, 3);
    expect(await sync2.canSignOut(driver.userId), isFalse);

    // 4. Simulate 1 transient failure -> failed -> manual retry -> synced
    api.failNextSyncCount = 1;
    sync2.setOffline(false, driverId: driver.userId);
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(sync2.failedCount, 1);
    expect(sync2.syncedCount, 2);
    expect(await sync2.canSignOut(driver.userId), isFalse);

    await sync2.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync2.failedCount, 0);
    expect(sync2.syncedCount, 3);
    expect(await sync2.canSignOut(driver.userId), isTrue);

    // 5. Duplicate submission prevention (same event IDs never create extra Creator records)
    final countBefore = api.processedEvents.length;
    await sync2.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(api.processedEvents.length, countBefore);

    // 6. Route version update preserves completed/partial offline stop status
    api.mockRouteVersion = 2;
    await sync2.downloadRouteDay(driver.userId);
    expect(sync2.routeDay!.routeVersion, 2);
    expect(sync2.routeDay!.stops[1].status, StopStatus.partiallyCompleted);
    expect(sync2.versionUpdateNotice, contains('version 2'));

    // 7. Non-retryable server validation error moves event to failed with retryCount == maxRetries
    api.forceValidationError = true;
    await sync2.recordStopArrival(driverId: driver.userId, stop: sync2.routeDay!.stops[2]);
    expect(sync2.failedCount, 1);
    final failedEvt = sync2.outbox.firstWhere((e) => e.status == SyncOutboxStatus.failed);
    expect(failedEvt.retryCount, sync2.maxRetries);
    expect(failedEvt.lastError, contains('VALIDATION_ERROR'));

    await db2.close();
  });
}
