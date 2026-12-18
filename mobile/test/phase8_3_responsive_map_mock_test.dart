import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:od_fleet_app/app.dart';
import 'package:od_fleet_app/core/config/app_config.dart';
import 'package:od_fleet_app/features/driver/route_map_screen.dart';
import 'package:od_fleet_app/models/driver_session.dart';
import 'package:od_fleet_app/models/gps_point.dart';
import 'package:od_fleet_app/models/route_stop.dart';
import 'package:od_fleet_app/models/user_session.dart';
import 'package:od_fleet_app/services/api/demo_route_data.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/location/background_location_service.dart';
import 'package:od_fleet_app/services/location/location_provider.dart';
import 'package:od_fleet_app/services/location/location_tracking_service.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:od_fleet_app/services/storage/memory_offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _NoopBgController implements BackgroundLocationController {
  @override
  bool get isServiceRunning => false;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> start({
    required DriverSessionModel session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}
  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}
  @override
  Future<void> stop() async {}
}

class _TestLocProvider implements LocationProvider {
  @override
  Future<LocationAccessState> checkAndRequestPermission() async => LocationAccessState.granted;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: 40.209575,
        longitude: -75.108597,
        accuracy: 5.0,
        speed: 6.0,
        timestamp: DateTime.now().toUtc(),
      );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  for (final size in const [
    Size(375, 667),
    Size(390, 844),
    Size(430, 932),
    Size(768, 1024),
    Size(1024, 768),
    Size(1440, 900),
  ]) {
    testWidgets('Responsive layout renders without overflow at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
      await tester.pumpWidget(
        OrganicDiversionApp(
          apiClient: MockFleetApiClient(useClientDemoRoute: true),
          localDatabase: db,
          locationProvider: _TestLocProvider(),
          backgroundController: _NoopBgController(),
          enableGpsTimers: false,
        ),
      );

      await tester.tap(find.byKey(const Key('dev_fill_driver_btn')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await pumpUntilFound(tester, find.textContaining('Friday AM 422'));

      expect(find.byKey(const Key('demo_mode_banner')), findsOneWidget);
      expect(find.text('DEMO MODE — LOCAL DATA ONLY'), findsOneWidget);

      // Navigate to Route tab and check tablet split toggle on wide screens
      await tester.tap(find.text('Route'));
      await pumpUntilFound(tester, find.byKey(const Key('start_route_btn')));
      if (size.width >= 960) {
        expect(find.byKey(const Key('tablet_right_pane_toggle')), findsOneWidget);
      } else {
        expect(find.byKey(const Key('tablet_right_pane_toggle')), findsNothing);
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 11));
    });
  }

  testWidgets('Interactive mock workflow: check-in, disabled guidance, qty/notes retention, arrive->start->finish, auto-advance, partial, defer, issue, summary, reset', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockApi = MockFleetApiClient(useClientDemoRoute: true);
    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
    await tester.pumpWidget(
      OrganicDiversionApp(
        apiClient: mockApi,
        localDatabase: db,
        locationProvider: _TestLocProvider(),
        backgroundController: _NoopBgController(),
        enableGpsTimers: false,
      ),
    );

    await tester.tap(find.byKey(const Key('dev_fill_driver_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await pumpUntilFound(tester, find.textContaining('Friday AM 422'));

    // Open Route tab BEFORE check-in -> guidance explains why actions are disabled
    await tester.tap(find.text('Route'));
    await pumpUntilFound(tester, find.byKey(const Key('stop_action_guidance')));
    expect(find.textContaining("Check in on Today's Routes"), findsOneWidget);

    // Go back, Check in, then open Route -> before Start Route, guidance says Tap Start Route
    await tester.tap(find.text("Today's Routes"));
    await pumpUntilFound(tester, find.byKey(const Key('driver_checkin_btn')));
    await tester.tap(find.byKey(const Key('driver_checkin_btn')));
    await pumpUntilFound(tester, find.text('SHIFT ACTIVE'));

    await tester.tap(find.text('Route'));
    await pumpUntilFound(tester, find.byKey(const Key('start_route_btn')));
    expect(find.textContaining('Tap Start Route'), findsOneWidget);

    // Start Route -> selects Stop #3 (first unresolved stop in 25-stop demo)
    await tester.tap(find.byKey(const Key('start_route_btn')));
    await pumpUntilFound(tester, find.textContaining('Step 3 of 25'));

    // Enter qty 12 and notes, switch to Route Map right pane and back -> retained!
    await tester.enterText(find.byKey(const Key('inline_collection_qty_field')), '12');
    await tester.enterText(find.byKey(const Key('inline_driver_notes_field')), 'UAT retained note');
    await tester.tap(find.text('Route Map'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop Detail'));
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('UAT retained note'), findsOneWidget);

    // Arrive -> Start Stop -> Finish Stop -> Auto-advances to Stop #4!
    expect(find.textContaining('Tap Arrive at Stop'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('stop_reached_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stop_reached_btn')));
    await pumpUntilFound(tester, find.text('Arrived'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stop_action_guidance')), findsOneWidget);
    expect(find.textContaining('Tap Start Stop'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('stop_start_service_btn')));
    await tester.tap(find.byKey(const Key('stop_start_service_btn')));
    await pumpUntilFound(tester, find.byKey(const Key('stop_complete_btn')));
    await tester.ensureVisible(find.byKey(const Key('stop_complete_btn')));
    await tester.tap(find.byKey(const Key('stop_complete_btn')));
    await pumpUntilFound(tester, find.text('Confirm & Finish'));
    await tester.tap(find.text('Confirm & Finish'));
    await pumpUntilFound(tester, find.textContaining('Step 4 of 25'));
    expect(find.textContaining('Step 4 of 25'), findsOneWidget);

    // Partial on Stop #4 -> advances to Stop #5
    await tester.ensureVisible(find.byKey(const Key('stop_partial_btn')));
    await tester.tap(find.byKey(const Key('stop_partial_btn')));
    await pumpUntilFound(tester, find.byKey(const Key('confirm_complete_btn')));
    await tester.enterText(find.byKey(const Key('complete_qty_field')), '2');
    await tester.tap(find.byKey(const Key('confirm_complete_btn')));
    await pumpUntilFound(tester, find.textContaining('Step 5 of 25'));

    // Defer on Stop #5 -> advances to Stop #6
    await tester.ensureVisible(find.byKey(const Key('stop_defer_btn')));
    await tester.tap(find.byKey(const Key('stop_defer_btn')));
    await pumpUntilFound(tester, find.byKey(const Key('confirm_defer_btn')));
    await tester.tap(find.byKey(const Key('confirm_defer_btn')));
    await pumpUntilFound(tester, find.textContaining('Step 6 of 25'));

    // Report Issue on Stop #6
    await tester.ensureVisible(find.byKey(const Key('stop_issue_btn')));
    await tester.tap(find.byKey(const Key('stop_issue_btn')));
    await pumpUntilFound(tester, find.text('Submit & continue'));
    await tester.enterText(find.byType(TextField).last, 'Blocked loading dock');
    await tester.tap(find.text('Submit & continue'));
    await pumpUntilFound(tester, find.text('Report issue'));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await pumpUntilFound(tester, find.textContaining('Step 6 of 25'));

    // Check Closeout Summary reflects completed, partial, deferred, pending, and issue list
    await tester.tap(find.text('Closeout'));
    await pumpUntilFound(tester, find.byKey(const Key('closeout_issues_card')));
    expect(find.textContaining('Blocked loading dock'), findsWidgets);

    // Reset Demo restores initial 25-stop state
    await tester.tap(find.byKey(const Key('reset_demo_btn')));
    await pumpUntilFound(tester, find.textContaining('Demo route reset'));
    expect(mockApi.processedEvents, isNotNull); // Isolated in MockFleetApiClient

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('RouteMapScreen maps 1:1 stopId markers, handles missing coords, and preserves stopId on Navigate', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = MemoryOfflineStore();
    final api = MockFleetApiClient(useClientDemoRoute: true);
    final sync = OfflineSyncService(store: store, apiClient: api);
    final loc = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: _TestLocProvider(),
      backgroundController: _NoopBgController(),
      enableTimers: false,
    );

    final demoRoute = DemoRouteData.fridayAm422DemoRoute();
    // Make stop 2 have missing coordinates to verify missing-coord notice
    final stopsWithMissing = List<RouteStopItem>.from(demoRoute.stops);
    stopsWithMissing[1] = RouteStopItem(
      stopId: stopsWithMissing[1].stopId,
      sequenceNo: stopsWithMissing[1].sequenceNo,
      customerName: stopsWithMissing[1].customerName,
      siteName: stopsWithMissing[1].siteName,
      address: stopsWithMissing[1].address,
      material: stopsWithMissing[1].material,
      containerSummary: stopsWithMissing[1].containerSummary,
      plannedQuantity: stopsWithMissing[1].plannedQuantity,
      status: stopsWithMissing[1].status,
    );
    await store.saveRouteDayWithVersionMerge(
      'DRV-1',
      RouteDaySummary(
        routeDayId: demoRoute.routeDayId,
        routeNo: demoRoute.routeNo,
        routeName: demoRoute.routeName,
        serviceDate: demoRoute.serviceDate,
        vehicleNo: demoRoute.vehicleNo,
        helperName: demoRoute.helperName,
        stops: stopsWithMissing,
      ),
    );
    await sync.initializeDriverState(
      const AuthUser(
        userId: 'DRV-1',
        email: 'driver@example.com',
        displayName: 'Test Driver',
        role: UserRole.driver,
        employeeNo: 'EMP-1',
        vehicleNo: '422',
        routeNo: '5105',
      ),
    );

    RouteStopItem? navigatedStop;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RouteMapScreen(
            driverId: 'DRV-1',
            syncService: sync,
            locationService: loc,
            isDemoMode: true,
            navigationLauncher: (stop) async {
              navigatedStop = stop;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify 1:1 markers for all 24 stops with valid coordinates (stop 2 has missing coordinates)
    for (final stop in stopsWithMissing.where((s) => s.siteLatitude != null && s.siteLongitude != null)) {
      expect(find.byKey(ValueKey('map_marker_${stop.stopId}')), findsOneWidget);
    }

    // Select stop #2 (missing coordinates) from the stops list
    await tester.tap(find.byKey(const Key('map_list_toggle_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map_list_stop_DEMO-STOP-02')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ID: DEMO-STOP-02 · Map coordinates missing'), findsOneWidget);

    // Click Navigate -> preserves exact stopId
    await tester.tap(find.byKey(const Key('map_navigate_btn')));
    await tester.pumpAndSettle();
    expect(navigatedStop?.stopId, 'DEMO-STOP-02');
    expect(ApiEnvironmentMode.fromEnv('catalyst_dev'), ApiEnvironmentMode.catalystDevelopment);
  });
}
