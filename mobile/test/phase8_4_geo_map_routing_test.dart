import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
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
import 'package:od_fleet_app/services/map/road_routing_service.dart';
import 'package:od_fleet_app/services/storage/memory_offline_store.dart';
import 'package:od_fleet_app/services/sync/offline_sync_service.dart';

class _BlankTileProvider extends TileProvider {
  // 1x1 transparent PNG
  static final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
}

class _FakeRoadRoutingService implements RoadRoutingService {
  @override
  Future<RouteGeometryResult> fetchRouteGeometry({
    required List<RouteStopItem> orderedStops,
    String? currentDestinationStopId,
    LatLng? driverLocation,
  }) async {
    final valid = orderedStops
        .where((s) => s.siteLatitude != null && s.siteLongitude != null)
        .toList();
    final missing = orderedStops
        .where((s) => s.siteLatitude == null || s.siteLongitude == null)
        .map((s) => s.stopId)
        .toList();
    final full = valid.map((s) => LatLng(s.siteLatitude!, s.siteLongitude!)).toList();
    final destIdx = valid.indexWhere((s) => s.stopId == currentDestinationStopId);
    final seg = destIdx > 0
        ? [
            LatLng(valid[destIdx - 1].siteLatitude!, valid[destIdx - 1].siteLongitude!),
            LatLng(valid[destIdx].siteLatitude!, valid[destIdx].siteLongitude!),
          ]
        : const <LatLng>[];
    return RouteGeometryResult(
      fullRoutePoints: full,
      currentSegmentPoints: seg,
      isRoadGeometry: true,
      providerLabel: 'OSRM Driving Route',
      missingCoordinateStopIds: missing,
    );
  }
}

class _NoopBg implements BackgroundLocationController {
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

class _TestLoc implements LocationProvider {
  @override
  Future<LocationAccessState> checkAndRequestPermission() async => LocationAccessState.granted;

  @override
  Future<LocationReading> getCurrentReading() async => LocationReading(
        latitude: 40.209575,
        longitude: -75.108597,
        accuracy: 5.0,
        speed: 5.0,
        timestamp: DateTime.now().toUtc(),
      );
}

void main() {
  const testDriver = AuthUser(
    userId: 'DRV-422',
    email: 'chandur00003@gmail.com',
    displayName: 'Javier Morales',
    role: UserRole.driver,
    employeeNo: '5002620000000118162',
    vehicleNo: '422',
    routeNo: '5105',
  );

  test('OsrmRoadRoutingService preserves stop sequence, handles missing coords, and handles offline errors', () async {
    final requestedUrls = <String>[];
    final mockHttp = MockClient((req) async {
      requestedUrls.add(req.url.toString());
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [
            {
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  [-75.108597, 40.209575],
                  [-75.120000, 40.150000],
                  [-75.140365, 40.021350],
                ],
              },
            },
          ],
        }),
        200,
      );
    });

    final service = OsrmRoadRoutingService(httpClient: mockHttp);
    const stops = [
      RouteStopItem(
        stopId: 'S1',
        sequenceNo: 1,
        customerName: 'A',
        siteName: 'Site A',
        address: 'Addr A',
        material: 'Organics',
        containerSummary: '4 Carts',
        plannedQuantity: 4,
        status: StopStatus.completed,
        siteLatitude: 40.209575,
        siteLongitude: -75.108597,
      ),
      RouteStopItem(
        stopId: 'S2',
        sequenceNo: 2,
        customerName: 'B',
        siteName: 'Site B (Missing Coords)',
        address: 'Addr B',
        material: 'Organics',
        containerSummary: '2 Carts',
        plannedQuantity: 2,
        status: StopStatus.assigned,
      ),
      RouteStopItem(
        stopId: 'S3',
        sequenceNo: 3,
        customerName: 'C',
        siteName: 'Site C',
        address: 'Addr C',
        material: 'Organics',
        containerSummary: '3 Carts',
        plannedQuantity: 3,
        status: StopStatus.assigned,
        siteLatitude: 40.021350,
        siteLongitude: -75.140365,
      ),
    ];

    final res = await service.fetchRouteGeometry(
      orderedStops: stops,
      currentDestinationStopId: 'S3',
    );

    expect(res.isRoadGeometry, isTrue);
    expect(res.missingCoordinateStopIds, ['S2']);
    expect(res.fullRoutePoints.length, 3);
    expect(res.currentSegmentPoints.length, 3);
    // Sequence preserved: S1 (-75.108597,40.209575) -> S3 (-75.140365,40.02135)
    expect(requestedUrls.first, contains('-75.108597,40.209575;-75.140365,40.02135'));

    // Offline / failure must set isRoadGeometry = false
    final failingService = OsrmRoadRoutingService(
      httpClient: MockClient((_) async => http.Response('error', 503)),
    );
    final failRes = await failingService.fetchRouteGeometry(orderedStops: stops);
    expect(failRes.isRoadGeometry, isFalse);
    expect(failRes.fullRoutePoints, isEmpty);
  });

  for (final size in const [
    Size(375, 667),
    Size(390, 844),
    Size(768, 1024),
    Size(1024, 768),
    Size(1440, 900),
  ]) {
    testWidgets('RouteMapScreen renders map-first layout without overflow at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final store = MemoryOfflineStore();
      final api = MockFleetApiClient(useClientDemoRoute: true);
      final sync = OfflineSyncService(store: store, apiClient: api);
      final loc = LocationTrackingService(
        store: store,
        apiClient: api,
        locationProvider: _TestLoc(),
        backgroundController: _NoopBg(),
        enableTimers: false,
      );
      await store.saveRouteDayWithVersionMerge(
        testDriver.userId,
        DemoRouteData.fridayAm422DemoRoute(),
      );
      await sync.initializeDriverState(testDriver);
      await loc.checkIn(driverId: testDriver.userId, routeDayId: 'DEMO-RD-FRI422', vehicleId: '422');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteMapScreen(
              driverId: testDriver.userId,
              syncService: sync,
              locationService: loc,
              isDemoMode: true,
              routingService: _FakeRoadRoutingService(),
              tileProvider: _BlankTileProvider(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('flutter_geo_map')), findsOneWidget);
      expect(find.byKey(const Key('map_driver_location_marker')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('RouteMapScreen: 1:1 markers, missing coords, Navigate preservation, and integrated Finish -> Next Stop auto-advance', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = MemoryOfflineStore();
    final api = MockFleetApiClient(useClientDemoRoute: true);
    final sync = OfflineSyncService(store: store, apiClient: api);
    final loc = LocationTrackingService(
      store: store,
      apiClient: api,
      locationProvider: _TestLoc(),
      backgroundController: _NoopBg(),
      enableTimers: false,
    );

    final demoRoute = DemoRouteData.fridayAm422DemoRoute();
    final stopsWithMissing9 = List<RouteStopItem>.from(demoRoute.stops);
    // Match real Creator audit: Stop #9 missing coordinates
    stopsWithMissing9[8] = RouteStopItem(
      stopId: stopsWithMissing9[8].stopId,
      sequenceNo: stopsWithMissing9[8].sequenceNo,
      customerName: stopsWithMissing9[8].customerName,
      siteName: stopsWithMissing9[8].siteName,
      address: stopsWithMissing9[8].address,
      material: stopsWithMissing9[8].material,
      containerSummary: stopsWithMissing9[8].containerSummary,
      plannedQuantity: stopsWithMissing9[8].plannedQuantity,
      status: stopsWithMissing9[8].status,
    );

    await store.saveRouteDayWithVersionMerge(
      testDriver.userId,
      RouteDaySummary(
        routeDayId: demoRoute.routeDayId,
        routeNo: demoRoute.routeNo,
        routeName: demoRoute.routeName,
        serviceDate: demoRoute.serviceDate,
        vehicleNo: demoRoute.vehicleNo,
        helperName: demoRoute.helperName,
        stops: stopsWithMissing9,
      ),
    );
    await sync.initializeDriverState(testDriver);
    await loc.checkIn(driverId: testDriver.userId, routeDayId: 'DEMO-RD-FRI422', vehicleId: '422');

    RouteStopItem? navigatedStop;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RouteMapScreen(
            driverId: testDriver.userId,
            syncService: sync,
            locationService: loc,
            isDemoMode: true,
            routingService: _FakeRoadRoutingService(),
            tileProvider: _BlankTileProvider(),
            navigationLauncher: (stop) async {
              navigatedStop = stop;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Missing coordinate pill shows 1 stop missing GPS coords
    expect(find.byKey(const Key('map_missing_coords_pill')), findsOneWidget);
    expect(find.textContaining('1 stop(s) missing GPS coords'), findsOneWidget);

    // 24 valid stops have map markers; Stop #3 (first unresolved) is auto-selected
    expect(find.textContaining('Stop #3 of 25'), findsOneWidget);
    expect(find.byKey(const Key('map_marker_DEMO-STOP-03')), findsOneWidget);
    expect(find.byKey(const Key('map_marker_DEMO-STOP-09')), findsNothing);

    // Navigate on Stop #3 preserves stopId and does NOT mark arrived/completed
    await tester.tap(find.byKey(const Key('map_navigate_btn')));
    await tester.pumpAndSettle();
    expect(navigatedStop?.stopId, 'DEMO-STOP-03');
    expect(sync.routeDay!.stops[2].status, StopStatus.assigned);

    // Start Route -> Arrive -> Start Stop -> Finish Stop -> Auto-advances to Stop #4 on Map!
    await tester.tap(find.byKey(const Key('map_start_route_btn')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('stop_reached_btn')));
    await tester.tap(find.byKey(const Key('stop_reached_btn')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('stop_start_service_btn')));
    await tester.tap(find.byKey(const Key('stop_start_service_btn')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('stop_complete_btn')));
    await tester.tap(find.byKey(const Key('stop_complete_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & Finish'));
    await tester.pumpAndSettle();

    expect(sync.routeDay!.stops[2].status, StopStatus.completed);
    expect(find.textContaining('Stop #4 of 25'), findsOneWidget);
  });
}
