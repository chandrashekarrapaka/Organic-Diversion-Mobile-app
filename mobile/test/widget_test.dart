import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:od_fleet_app/app.dart';
import 'package:od_fleet_app/models/driver_session.dart';
import 'package:od_fleet_app/models/gps_point.dart';
import 'package:od_fleet_app/services/api/mock_fleet_api_client.dart';
import 'package:od_fleet_app/services/location/background_location_service.dart';
import 'package:od_fleet_app/services/location/location_provider.dart';
import 'package:od_fleet_app/services/storage/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestBackgroundController implements BackgroundLocationController {
  bool _running = false;
  @override
  bool get isServiceRunning => _running;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> start({required DriverSessionModel session, required TrackingProfileType profile, required int captureIntervalSeconds}) async {
    _running = true;
  }
  @override
  Future<void> updateProfile({required TrackingProfileType profile, required int captureIntervalSeconds}) async {}
  @override
  Future<void> stop() async {
    _running = false;
  }
}

class _TestLocationProvider implements LocationProvider {
  @override
  Future<LocationAccessState> checkAndRequestPermission() async => LocationAccessState.granted;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: 40.0895678,
        longitude: -75.1489123,
        accuracy: 5.0,
        speed: 10.0,
        timestamp: DateTime.now().toUtc(),
      );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  LocalDatabase createMemoryDb() => LocalDatabase(
        factory: databaseFactoryFfi,
        dbPath: inMemoryDatabasePath,
      );

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  testWidgets('Admin login, fleet dashboard, responsive rail, and logout', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      OrganicDiversionApp(
        apiClient: MockFleetApiClient(useClientDemoRoute: false),
        localDatabase: createMemoryDb(),
        locationProvider: _TestLocationProvider(),
        backgroundController: _TestBackgroundController(),
        enableGpsTimers: false,
      ),
    );

    await tester.tap(find.byKey(const Key('dev_fill_admin_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('Fleet Operations Overview'), findsOneWidget);
    expect(find.text('DEMO Driver 326'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_logout_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
  });

  testWidgets('Driver login, offline stop arrival blocks logout, sync allows logout', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      OrganicDiversionApp(
        apiClient: MockFleetApiClient(useClientDemoRoute: false),
        localDatabase: createMemoryDb(),
        locationProvider: _TestLocationProvider(),
        backgroundController: _TestBackgroundController(),
        enableGpsTimers: false,
      ),
    );

    await tester.tap(find.byKey(const Key('dev_fill_driver_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await pumpUntilFound(tester, find.textContaining('UAT-ROUTE-326'));

    expect(find.textContaining('UAT-ROUTE-326'), findsOneWidget);

    // Go offline, start shift, record stop arrival -> creates pending outbox item
    await tester.tap(find.byKey(const Key('driver_offline_toggle')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('driver_checkin_btn')));
    await pumpUntilFound(tester, find.text('SHIFT ACTIVE'));
    await tester.tap(find.text('Route'));
    await pumpUntilFound(tester, find.byKey(const Key('start_route_btn')));
    await tester.tap(find.byKey(const Key('start_route_btn')));
    await pumpUntilFound(tester, find.byKey(const Key('stop_reached_btn')));
    await tester.ensureVisible(find.byKey(const Key('stop_reached_btn')));
    await tester.tap(find.byKey(const Key('stop_reached_btn')));
    await pumpUntilFound(tester, find.text('Arrived'));

    // Logout must be blocked while unsynced work exists
    await tester.tap(find.byKey(const Key('driver_logout_button')));
    await pumpUntilFound(tester, find.byKey(const Key('logout_blocked_dialog')));
    expect(find.byKey(const Key('logout_blocked_dialog')), findsOneWidget);
    expect(find.textContaining('Unsynced Work Exists'), findsOneWidget);

    // Open Sync Centre from dialog, reconnect, and sync
    await tester.tap(find.text('Open Sync Centre'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync_retry_all_btn')), findsOneWidget);

    // Return from pushed Sync Centre -> go back online -> auto-syncs pending event
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('driver_offline_toggle')));
    await pumpUntilFound(tester, find.byKey(const Key('driver_logout_button')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump();

    // Now logout succeeds
    await tester.tap(find.byKey(const Key('driver_logout_button')));
    await pumpUntilFound(tester, find.byKey(const Key('login_submit_button')));
    expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
  });

  testWidgets('Invalid credentials show error and stay on LoginScreen', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      OrganicDiversionApp(
        apiClient: MockFleetApiClient(useClientDemoRoute: false),
        localDatabase: createMemoryDb(),
        locationProvider: _TestLocationProvider(),
        backgroundController: _TestBackgroundController(),
        enableGpsTimers: false,
      ),
    );

    await tester.enterText(find.byKey(const Key('login_email_field')), 'wrong@example.com');
    await tester.enterText(find.byKey(const Key('login_password_field')), 'badpass');
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Invalid development credentials'), findsOneWidget);
  });
}
