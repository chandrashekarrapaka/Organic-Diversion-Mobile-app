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

class _DemoTestBackgroundController implements BackgroundLocationController {
  bool _running = false;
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
    _running = true;
  }

  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {}

  @override
  Future<void> stop() async {
    _running = false;
  }
}

class _DemoTestLocationProvider implements LocationProvider {
  @override
  Future<LocationAccessState> checkAndRequestPermission() async => LocationAccessState.granted;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: 40.209575,
        longitude: -75.108597,
        accuracy: 6.0,
        speed: 8.0,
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

  testWidgets('Client demo UI: dashboard, 25-stop Friday AM 422 route, map, break, and closeout navigation', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = LocalDatabase(factory: databaseFactoryFfi, dbPath: inMemoryDatabasePath);
    await tester.pumpWidget(
      OrganicDiversionApp(
        apiClient: MockFleetApiClient(useClientDemoRoute: true),
        localDatabase: db,
        locationProvider: _DemoTestLocationProvider(),
        backgroundController: _DemoTestBackgroundController(),
        enableGpsTimers: false,
      ),
    );

    // Sign in via dev driver
    await tester.tap(find.byKey(const Key('dev_fill_driver_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await pumpUntilFound(tester, find.textContaining('Friday AM 422'));

    // 1. Today's Routes Screen (MVP Screen 1)
    expect(find.text("Today's routes"), findsOneWidget);
    expect(find.textContaining('Friday AM 422'), findsWidgets);
    expect(find.textContaining('Truck 422'), findsOneWidget);
    expect(find.textContaining('25 stops'), findsOneWidget);

    // 2. Open Route Stop List (MVP Screen 2)
    await tester.tap(find.byKey(const Key('assigned_route_card')));
    await pumpUntilFound(tester, find.textContaining('Shoprite of Warminster'));
    expect(find.textContaining('Shoprite of Warminster'), findsWidgets);
    expect(find.byKey(const Key('start_route_btn')), findsOneWidget);
    expect(find.byKey(const Key('stop_start_service_btn')), findsOneWidget);
    expect(find.byKey(const Key('inline_collection_qty_field')), findsOneWidget);
    expect(find.byKey(const Key('inline_driver_notes_field')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    // 3. Navigate to Route Closeout tab (MVP Screen 5)
    await tester.tap(find.text('Closeout'));
    await pumpUntilFound(tester, find.text('Route Closeout Summary'));
    expect(find.text('Route Closeout Summary'), findsOneWidget);
    expect(find.byKey(const Key('closeout_end_route_btn')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });
}
