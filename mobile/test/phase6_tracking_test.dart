import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:od_fleet_app/core/config/dev_auth_config.dart';
import 'package:od_fleet_app/models/break_record.dart';
import 'package:od_fleet_app/models/driver_session.dart';
import 'package:od_fleet_app/models/gps_point.dart';
import 'package:od_fleet_app/models/live_tracking_request.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/location/background_location_service.dart';
import 'package:od_fleet_app/services/location/break_management_service.dart';
import 'package:od_fleet_app/services/location/live_tracking_service.dart';
import 'package:od_fleet_app/services/location/location_provider.dart';
import 'package:od_fleet_app/services/location/location_tracking_service.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/offline_store.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeBackgroundController implements BackgroundLocationController {
  bool _running = false;
  int startCalls = 0;
  int stopCalls = 0;
  TrackingProfileType? lastProfile;

  @override
  bool get isServiceRunning => _running;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> start({
    required DriverSessionModel session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {
    if (_running) return;
    _running = true;
    startCalls++;
    lastProfile = profile;
  }

  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {
    lastProfile = profile;
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    stopCalls++;
    lastProfile = TrackingProfileType.stopped;
  }
}

class FakeLocationProvider implements LocationProvider {
  LocationAccessState accessState = LocationAccessState.granted;
  double lat = 40.0895678;
  double lng = -75.1489123;
  double speed = 10.5;
  int _tick = 0;

  @override
  Future<LocationAccessState> checkAndRequestPermission() async => accessState;

  @override
  Future<LocationReading> getCurrentReading() async {
    _tick++;
    return LocationReading(
      latitude: lat + (_tick * 0.0001),
      longitude: lng - (_tick * 0.0001),
      accuracy: 5.5,
      speed: speed,
      heading: 90.0,
      timestamp: DateTime.now().toUtc(),
    );
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('od_phase6_test_');
    dbPath = p.join(tempDir.path, 'phase6_test.db');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Check-in/out tracking, profile intervals, offline GPS batching, and duplicate prevention', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();

    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );

    await locService.initializeForDriver(driver.userId);
    expect(locService.isTracking, isFalse);

    // 1. Check-in starts tracking with NORMAL profile (30s moving, 300s upload)
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    expect(locService.isTracking, isTrue);
    expect(locService.activeProfile, TrackingProfileType.normal);
    expect(locService.activeCaptureIntervalSeconds, 30);
    expect(locService.activeUploadIntervalSeconds, 300);

    // 2. Stationary speed changes NORMAL capture interval to 120s
    fakeLoc.speed = 0.0;
    await locService.capturePointOnce();
    expect(locService.activeCaptureIntervalSeconds, 120);

    // 3. Offline GPS points persist locally across restart
    locService.setOffline(true);
    fakeLoc.speed = 12.0;
    await locService.capturePointOnce();
    expect(locService.pendingPointsCount, 3); // 1 on check-in + 2 captures

    await db.close();

    final db2 = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store2 = OfflineStore(db2);
    final loc2 = LocationTrackingService(
      store: store2,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    loc2.setOffline(true);
    await loc2.initializeForDriver(driver.userId);
    expect(loc2.pendingPointsCount, 3);
    expect(loc2.isTracking, isTrue);

    // 4. Reconnecting flushes batch; duplicate batch ID is prevented on server
    loc2.setOffline(false);
    final res1 = await loc2.flushPendingBatches(driver.userId, explicitBatchId: 'UAT-BATCH-FIXED');
    expect(res1?.accepted, isTrue);
    expect(res1?.duplicate, isFalse);
    expect(loc2.pendingPointsCount, 0);

    // Duplicate upload with same batchId returns duplicate=true without creating another batch
    final dupRes = await api.uploadGpsBatch(
      batchId: 'UAT-BATCH-FIXED',
      sessionId: loc2.activeSession!.sessionId,
      driverId: driver.userId,
      deviceId: loc2.deviceId,
      routeDayId: 'UAT-RD-326',
      points: const [],
    );
    expect(dupRes.duplicate, isTrue);
    expect(api.uploadedBatches.length, 1);

    // 5. Check-out stops tracking
    await loc2.checkOut();
    expect(loc2.isTracking, isFalse);
    expect(loc2.activeSession, isNull);

    await db2.close();
  });

  test('Breaks enforce single active break, switch to BREAK profile, and recover after restart', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();

    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    final breakService = BreakManagementService(
      store: store,
      locationTrackingService: locService,
    );

    await locService.initializeForDriver(driver.userId);
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );

    final brk = await breakService.startBreak(breakType: BreakType.lunch, notes: 'Midday lunch');
    expect(brk.status, 'ACTIVE');
    expect(locService.activeProfile, TrackingProfileType.breakMode);
    expect(locService.activeCaptureIntervalSeconds, 300);

    // Overlapping break rejected
    expect(
      () => breakService.startBreak(breakType: BreakType.fuel),
      throwsStateError,
    );

    // Restart recovery
    final sessId = locService.activeSession!.sessionId;
    await db.close();

    final db2 = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store2 = OfflineStore(db2);
    final loc2 = LocationTrackingService(
      store: store2,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    final break2 = BreakManagementService(
      store: store2,
      locationTrackingService: loc2,
    );

    await loc2.initializeForDriver(driver.userId);
    await break2.loadForSession(sessId);
    expect(break2.isOnBreak, isTrue);
    expect(break2.activeBreak?.breakType, BreakType.lunch);
    expect(loc2.activeProfile, TrackingProfileType.breakMode);

    final ended = await break2.endBreak();
    expect(ended.status, 'ENDED');
    expect(loc2.activeProfile, TrackingProfileType.normal);

    final outbox = await store2.listOutboxEvents(driver.userId);
    expect(outbox.length, 2); // BREAK_START + BREAK_END

    await db2.close();
  });

  test('Live tracking lifecycle (Requested -> Acknowledged -> Active -> Completed) & expired request guard', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();

    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    final liveService = LiveTrackingClientService(
      store: store,
      apiClient: api,
      locationTrackingService: locService,
    );

    await locService.initializeForDriver(driver.userId);
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );

    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 10);
    await liveService.loadOrRefresh(driver.userId);
    expect(liveService.currentRequest?.status, LiveTrackingStatus.requested);

    await liveService.acknowledge();
    expect(liveService.currentRequest?.status, LiveTrackingStatus.acknowledged);

    await liveService.activate();
    expect(liveService.currentRequest?.status, LiveTrackingStatus.active);
    expect(locService.activeProfile, TrackingProfileType.liveTracking);
    expect(locService.activeCaptureIntervalSeconds, 10);
    expect(locService.activeUploadIntervalSeconds, 30);

    await liveService.complete();
    expect(liveService.currentRequest?.status, LiveTrackingStatus.completed);
    expect(locService.activeProfile, TrackingProfileType.normal);

    // Expired request must NOT be activated
    final past = DateTime.now().toUtc().subtract(const Duration(minutes: 30));
    await store.saveLiveTrackingRequest(
      LiveTrackingRequestModel(
        requestId: 'LIVE-EXPIRED-1',
        driverId: driver.userId,
        requestedBy: 'admin@organicdiversion.local',
        durationMinutes: 20,
        requestTime: past,
        expiryTime: past.add(const Duration(minutes: 20)),
        status: LiveTrackingStatus.requested,
      ),
    );
    await liveService.loadOrRefresh(driver.userId);
    expect(liveService.currentRequest?.status, LiveTrackingStatus.expired);
    await expectLater(liveService.activate(), throwsStateError);

    await db.close();
  });

  test('Permission denied and location service disabled prevent tracking gracefully', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();

    // 1. Permission denied
    fakeLoc.accessState = LocationAccessState.denied;
    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    expect(locService.permissionState, LocationAccessState.denied);
    expect(locService.isTracking, isFalse);

    // 2. Service disabled
    fakeLoc.accessState = LocationAccessState.serviceDisabled;
    final pt = await locService.capturePointOnce();
    expect(pt, isNull);
    expect(locService.permissionState, LocationAccessState.serviceDisabled);
    expect(locService.isTracking, isFalse);

    await db.close();
  });

  test('Duplicate check-in is idempotent, mid-session permission revocation stops tracking, and live fail reverts to NORMAL', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();

    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: FakeBackgroundController(),
      enableTimers: false,
    );
    final liveService = LiveTrackingClientService(
      store: store,
      apiClient: api,
      locationTrackingService: locService,
    );

    // 1. Duplicate check-in returns the same session
    final s1 = await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    final s2 = await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    expect(s2.sessionId, s1.sessionId);
    expect(locService.isTracking, isTrue);

    // 2. Live tracking failure state transitions to Failed and reverts profile to NORMAL
    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 20);
    await liveService.loadOrRefresh(driver.userId);
    await liveService.activate();
    expect(locService.activeProfile, TrackingProfileType.liveTracking);

    final failed = await liveService.fail('GPS signal lost');
    expect(failed.status, LiveTrackingStatus.failed);
    expect(failed.failureReason, 'GPS signal lost');
    expect(locService.activeProfile, TrackingProfileType.normal);

    // 3. Permission revoked mid-session stops tracking cleanly
    fakeLoc.accessState = LocationAccessState.denied;
    final pt = await locService.capturePointOnce();
    expect(pt, isNull);
    expect(locService.isTracking, isFalse);

    await db.close();
  });

  test('Profile priority: live tracking during break, restoration on complete/fail/expiry, restart recovery, and service lifecycle', () async {
    final driver = DevAuthConfig.driverAccount.user;
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store = OfflineStore(db);
    final api = MockFleetApiClient();
    final fakeLoc = FakeLocationProvider();
    final fakeBg = FakeBackgroundController();

    final locService = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: fakeBg,
      enableTimers: false,
    );
    final breakService = BreakManagementService(
      store: store,
      locationTrackingService: locService,
    );
    final liveService = LiveTrackingClientService(
      store: store,
      apiClient: api,
      locationTrackingService: locService,
    );

    // Checked out -> STOPPED
    expect(locService.activeProfile, TrackingProfileType.stopped);
    expect(fakeBg.isServiceRunning, isFalse);

    // Check-in -> starts background service exactly once, NORMAL
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    await locService.checkIn(
      driverId: driver.userId,
      routeDayId: 'UAT-RD-326',
      vehicleId: 'DEMO-TRUCK-326',
    );
    expect(fakeBg.startCalls, 1);
    expect(fakeBg.isServiceRunning, isTrue);
    expect(locService.activeProfile, TrackingProfileType.normal);

    // Start break -> BREAK
    await breakService.startBreak(breakType: BreakType.rest);
    expect(locService.activeProfile, TrackingProfileType.breakMode);
    expect(fakeBg.lastProfile, TrackingProfileType.breakMode);

    // Live tracking activated during break -> LIVE_TRACKING (highest priority)
    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 10);
    await liveService.loadOrRefresh(driver.userId);
    await liveService.activate();
    expect(locService.activeProfile, TrackingProfileType.liveTracking);
    expect(fakeBg.lastProfile, TrackingProfileType.liveTracking);

    // Live tracking completes during break -> restores BREAK (not NORMAL!)
    await liveService.complete();
    expect(locService.activeProfile, TrackingProfileType.breakMode);
    expect(fakeBg.lastProfile, TrackingProfileType.breakMode);

    // Live tracking fails during break -> restores BREAK
    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 10);
    await liveService.loadOrRefresh(driver.userId);
    await liveService.activate();
    expect(locService.activeProfile, TrackingProfileType.liveTracking);
    await liveService.fail('Network timeout');
    expect(locService.activeProfile, TrackingProfileType.breakMode);

    // Live tracking expires during break -> restores BREAK
    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 10);
    await liveService.loadOrRefresh(driver.userId);
    await liveService.activate();
    expect(locService.activeProfile, TrackingProfileType.liveTracking);
    await liveService.loadOrRefresh(
      driver.userId,
      nowOverride: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
    expect(liveService.currentRequest?.status, LiveTrackingStatus.expired);
    expect(locService.activeProfile, TrackingProfileType.breakMode);

    // Restart recovery with active break + active live tracking request
    await api.requestLiveTracking(driverId: driver.userId, durationMinutes: 20);
    await liveService.loadOrRefresh(driver.userId);
    await liveService.activate();
    final sessId = locService.activeSession!.sessionId;
    await db.close();

    final db2 = LocalDatabase(factory: databaseFactoryFfi, dbPath: dbPath);
    final store2 = OfflineStore(db2);
    final fakeBg2 = FakeBackgroundController();
    final loc2 = LocationTrackingService(
      store: store2,
      apiClient: api,
      locationProvider: fakeLoc,
      backgroundController: fakeBg2,
      enableTimers: false,
    );
    final break2 = BreakManagementService(store: store2, locationTrackingService: loc2);
    final live2 = LiveTrackingClientService(store: store2, apiClient: api, locationTrackingService: loc2);

    await loc2.initializeForDriver(driver.userId);
    await break2.loadForSession(sessId);
    await live2.loadOrRefresh(driver.userId);
    expect(loc2.activeProfile, TrackingProfileType.liveTracking);
    expect(fakeBg2.isServiceRunning, isTrue);

    // Completing live tracking after restart restores BREAK, then ending break restores NORMAL, then check-out -> STOPPED
    await live2.complete();
    expect(loc2.activeProfile, TrackingProfileType.breakMode);
    await break2.endBreak();
    expect(loc2.activeProfile, TrackingProfileType.normal);
    await loc2.checkOut();
    expect(loc2.activeProfile, TrackingProfileType.stopped);
    expect(fakeBg2.isServiceRunning, isFalse);
    expect(fakeBg2.stopCalls, 1);

    await db2.close();
  });
}
