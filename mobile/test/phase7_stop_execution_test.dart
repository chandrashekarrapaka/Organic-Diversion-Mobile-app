import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:od_fleet_app/models/gps_point.dart';
import 'package:od_fleet_app/models/route_stop.dart';
import 'package:od_fleet_app/models/sync_event.dart';
import 'package:od_fleet_app/models/user_session.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/location/background_location_service.dart';
import 'package:od_fleet_app/services/location/location_provider.dart';
import 'package:od_fleet_app/services/location/location_tracking_service.dart';
import 'package:od_fleet_app/services/media/photo_service.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeLocationProvider implements LocationProvider {
  LocationAccessState permission = LocationAccessState.granted;
  double lat = 39.95881234;
  double lng = -75.13874321;
  double accuracy = 4.2;

  @override
  Future<LocationAccessState> checkAndRequestPermission() async => permission;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        speed: 0.0,
        heading: 90.0,
        timestamp: DateTime.now().toUtc(),
      );
}

class _NoopBackgroundController implements BackgroundLocationController {
  @override
  bool get isServiceRunning => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> start({
    required session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}
}

void main() {
  sqfliteFfiInit();

  const driver = AuthUser(
    userId: '5002620000000044002',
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
    tempDir = await Directory.systemTemp.createTemp('od_phase7_test_');
    dbPath = '${tempDir.path}/phase7_test.db';
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Arrival GPS evidence preserves precision and handles unavailable GPS without fabrication', () async {
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final sync = OfflineSyncService(store: store, apiClient: api);
    final locProvider = _FakeLocationProvider();
    final location = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: locProvider,
      backgroundController: _NoopBackgroundController(),
      enableTimers: false,
    );

    await sync.initializeDriverState(driver);
    await sync.downloadRouteDay(driver.userId);
    await location.checkIn(
      driverId: driver.userId,
      routeDayId: sync.routeDay!.routeDayId,
      vehicleId: driver.vehicleNo!,
    );

    final stop2 = sync.routeDay!.stops.firstWhere((s) => s.stopId == 'STOP-2');
    final point = await location.capturePointOnce();
    expect(point, isNotNull);

    await sync.recordStopArrival(
      driverId: driver.userId,
      stop: stop2,
      latitude: point!.latitude,
      longitude: point.longitude,
      accuracyMeters: point.accuracy,
      sessionId: location.activeSession!.sessionId,
    );

    final updatedStop2 = sync.routeDay!.stops.firstWhere((s) => s.stopId == 'STOP-2');
    expect(updatedStop2.status, StopStatus.arrived);
    expect(updatedStop2.arrivalLatitude, 39.95881234);
    expect(updatedStop2.arrivalLongitude, -75.13874321);
    expect(updatedStop2.arrivalAccuracyMeters, 4.2);

    // Unavailable GPS must record null coordinates rather than fabricated values
    final stop3 = sync.routeDay!.stops.firstWhere((s) => s.stopId == 'STOP-3');
    await sync.recordStopArrival(
      driverId: driver.userId,
      stop: stop3,
      sessionId: location.activeSession!.sessionId,
      gpsUnavailableReason: 'GPS permission denied',
    );
    final updatedStop3 = sync.routeDay!.stops.firstWhere((s) => s.stopId == 'STOP-3');
    expect(updatedStop3.status, StopStatus.arrived);
    expect(updatedStop3.arrivalLatitude, isNull);
    expect(updatedStop3.arrivalLongitude, isNull);

    final history = await sync.listHistoryForStop('STOP-3');
    expect(history.first.summary, contains('GPS unavailable'));

    await db.close();
  });

  test('Quantity validation rejects impossible inputs and warns on over-planned counts', () {
    final neg = validateStopQuantities(
      plannedQuantity: 4,
      partial: false,
      actualQuantityText: '-1',
      notPresentQuantityText: '0',
      leftBehindQuantityText: '0',
      actualWeightText: '100',
    );
    expect(neg.isValid, isFalse);

    final zeroAll = validateStopQuantities(
      plannedQuantity: 4,
      partial: true,
      actualQuantityText: '0',
      notPresentQuantityText: '0',
      leftBehindQuantityText: '0',
      actualWeightText: '',
    );
    expect(zeroAll.isValid, isFalse);

    final fullZero = validateStopQuantities(
      plannedQuantity: 4,
      partial: false,
      actualQuantityText: '0',
      notPresentQuantityText: '2',
      leftBehindQuantityText: '0',
      actualWeightText: '',
    );
    expect(fullZero.isValid, isFalse);

    final validPartial = validateStopQuantities(
      plannedQuantity: 4,
      partial: true,
      actualQuantityText: '2',
      notPresentQuantityText: '1',
      leftBehindQuantityText: '1',
      actualWeightText: '215.5',
    );
    expect(validPartial.isValid, isTrue);
    expect(validPartial.actualQuantity, 2);
    expect(validPartial.notPresentQuantity, 1);
    expect(validPartial.leftBehindQuantity, 1);
    expect(validPartial.actualWeightLb, 215.5);

    final overPlanned = validateStopQuantities(
      plannedQuantity: 3,
      partial: false,
      actualQuantityText: '5',
      notPresentQuantityText: '0',
      leftBehindQuantityText: '0',
      actualWeightText: '',
    );
    expect(overPlanned.isValid, isTrue);
    expect(overPlanned.warningMessage, isNotNull);
  });

  test('Completed, partially completed, deferred stops, issues, and route progress persist offline & sync with retry/dedup', () async {
    var db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    var store = OfflineStore(db);
    final api = MockFleetApiClient();
    var sync = OfflineSyncService(store: store, apiClient: api);

    await sync.initializeDriverState(driver);
    await sync.downloadRouteDay(driver.userId);
    expect(sync.routeDay!.stops.length, 3);
    expect(sync.routeDay!.completedCount, 1);
    expect(sync.routeDay!.deferredCount, 0);
    expect(sync.routeDay!.remainingCount, 2);
    expect(sync.routeDay!.isDriverRouteComplete, isFalse);

    // Go offline and execute Stop 2 (partial) + Stop 3 (defer) + Issue
    sync.setOffline(true);
    final stop2 = sync.routeDay!.stops[1];
    final stop3 = sync.routeDay!.stops[2];

    await sync.recordStopCompletion(
      driverId: driver.userId,
      stop: stop2,
      partial: true,
      actualQuantity: 2,
      notPresentQuantity: 1,
      leftBehindQuantity: 0,
      actualWeightLb: 190.5,
      notes: '1 cart locked inside',
    );

    await sync.reportIssue(
      driverId: driver.userId,
      stop: stop2,
      issueType: 'Access',
      description: 'Side gate padlocked',
      leftBehind: true,
    );

    await sync.recordStopDefer(
      driverId: driver.userId,
      stop: stop3,
      reason: 'Customer Closed',
      notes: 'Gate locked at 14:30',
    );

    expect(sync.routeDay!.stops.length, 3); // Stop not deleted or reordered
    expect(sync.routeDay!.stops[2].status, StopStatus.deferred);
    expect(sync.routeDay!.stops[2].deferReason, 'Customer Closed');
    expect(sync.routeDay!.completedCount, 2);
    expect(sync.routeDay!.deferredCount, 1);
    expect(sync.routeDay!.resolvedCount, 3);
    expect(sync.routeDay!.remainingCount, 0);
    expect(sync.routeDay!.progressFraction, 1.0);
    expect(sync.routeDay!.isDriverRouteComplete, isTrue);
    expect(sync.pendingCount, 3);

    // Simulate app restart
    await db.close();
    db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    store = OfflineStore(db);
    sync = OfflineSyncService(store: store, apiClient: api);
    await sync.initializeDriverState(driver);

    expect(sync.pendingCount, 3);
    expect(sync.routeDay!.stops[1].status, StopStatus.partiallyCompleted);
    expect(sync.routeDay!.stops[1].notPresentQuantity, 1);
    expect(sync.routeDay!.stops[2].status, StopStatus.deferred);
    expect((await sync.listHistoryForStop('STOP-3')).length, 1);
    expect((await sync.listIssuesForStop('STOP-2')).first.syncStatus, SyncOutboxStatus.pending);

    // Simulate transient failure on first event, then retry without duplicate submission
    api.failNextSyncCount = 1;
    await sync.syncPendingEvents(driver.userId);
    expect(sync.failedCount, 1);
    expect(sync.syncedCount, 2);

    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    expect(sync.failedCount, 0);
    expect(sync.syncedCount, 3);
    expect((await sync.listIssuesForStop('STOP-2')).first.syncStatus, SyncOutboxStatus.synced);

    // Verify duplicate event submission returns duplicate: true and does not create duplicates
    final firstEvt = sync.outbox.first;
    final dupRes = await api.submitSyncEvent(firstEvt);
    expect(dupRes.synced, isTrue);
    expect(dupRes.duplicate, isTrue);

    // Complete Stop 2 cleanly and verify Driver Route Complete action
    await sync.recordStopCompletion(
      driverId: driver.userId,
      stop: sync.routeDay!.stops[1],
      partial: false,
      actualQuantity: 3,
      actualWeightLb: 280.0,
      notes: 'All carts cleared after gate opened',
    );
    await sync.recordDriverRouteComplete(driver.userId);
    final routeEvt = sync.outbox.last;
    expect(routeEvt.eventType, SyncEventType.routeStatusUpdate);
    final routePayload = jsonDecode(routeEvt.payloadJson) as Map<String, dynamic>;
    expect(routePayload['status'], 'Driver Completed');

    await db.close();
  });

  test('Photo attachments persist across restart and are not discarded when upload fails', () async {
    var db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    var store = OfflineStore(db);
    final api = MockFleetApiClient();
    var sync = OfflineSyncService(store: store, apiClient: api);

    await sync.initializeDriverState(driver);
    await sync.downloadRouteDay(driver.userId);

    final photoFile = File('${tempDir.path}/evidence_1.jpg');
    await photoFile.writeAsBytes(List<int>.filled(2048, 42));

    // Offline photo capture
    sync.setOffline(true);
    final stop2 = sync.routeDay!.stops[1];
    final queued = await sync.queueStopPhoto(
      driverId: driver.userId,
      stop: stop2,
      photo: PickedPhotoResult(
        localPath: photoFile.path,
        mimeType: 'image/jpeg',
        sizeBytes: 2048,
      ),
    );

    expect(queued.bucketName, 'od-driver-attachments');
    expect(queued.objectKey, startsWith('stops/STOP-2/${driver.userId}/'));
    expect(sync.pendingCount, 1);

    // Upload fails when back online -> photo must NOT be discarded
    api.failNextSyncCount = 1;
    sync.setOffline(false);
    await sync.syncPendingEvents(driver.userId);
    expect(sync.failedCount, 1);

    var photos = await sync.listPhotosForStop('STOP-2');
    expect(photos.length, 1);
    expect(photos.first.uploadStatus, SyncOutboxStatus.failed);
    expect(await File(photos.first.localFilePath).exists(), isTrue);

    // App restart preserves failed photo and retries cleanly
    await db.close();
    db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    store = OfflineStore(db);
    sync = OfflineSyncService(store: store, apiClient: api);
    await sync.initializeDriverState(driver);

    photos = await sync.listPhotosForStop('STOP-2');
    expect(photos.length, 1);
    expect(photos.first.uploadStatus, SyncOutboxStatus.failed);

    await sync.syncPendingEvents(driver.userId, forceRetryFailed: true);
    photos = await sync.listPhotosForStop('STOP-2');
    expect(photos.first.uploadStatus, SyncOutboxStatus.synced);
    expect(sync.failedCount, 0);

    await db.close();
  });

  test('Issue reporting records GPS evidence and links photo via returned eventId', () async {
    final dir = await Directory.systemTemp.createTemp('od_phase74_issue_test_');
    final dbPath = '${dir.path}/phase7_issue.db';
    final photoFile = File('${dir.path}/issue_photo.jpg');
    await photoFile.writeAsBytes(List<int>.filled(512, 42));

    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final sync = OfflineSyncService(store: store, apiClient: api);

    await sync.initializeDriverState(driver);
    await sync.downloadRouteDay(driver.userId);
    sync.setOffline(true);
    final stop = sync.routeDay!.stops.first;

    final issueEventId = await sync.reportIssue(
      driverId: driver.userId,
      stop: stop,
      issueType: 'Blocked Gate',
      description: 'Padlock changed',
      leftBehind: true,
      sessionId: 'SESS-743',
      latitude: 40.71281234,
      longitude: -74.00591234,
      accuracyMeters: 6.5,
    );

    expect(issueEventId, isNotEmpty);
    final issues = await sync.listIssuesForStop(stop.stopId);
    expect(issues.length, 1);

    final outbox = await store.listOutboxEvents(driver.userId);
    final issueEvt = outbox.firstWhere((e) => e.eventId == issueEventId);
    final payload = jsonDecode(issueEvt.payloadJson) as Map<String, dynamic>;
    expect(payload['latitude'], closeTo(40.71281234, 0.000001));
    expect(payload['longitude'], closeTo(-74.00591234, 0.000001));
    expect(payload['accuracy'], 6.5);
    expect(payload['session_id'], 'SESS-743');

    final linkedPhoto = await sync.queueStopPhoto(
      driverId: driver.userId,
      stop: stop,
      issueId: issueEventId,
      photo: PickedPhotoResult(
        localPath: photoFile.path,
        mimeType: 'image/jpeg',
        sizeBytes: 512,
      ),
    );
    expect(linkedPhoto.issueId, issueEventId);

    await db.close();
  });
}
