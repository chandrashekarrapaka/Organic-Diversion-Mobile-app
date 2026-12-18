import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/route_stop.dart';

class RouteGeometryResult {
  const RouteGeometryResult({
    required this.fullRoutePoints,
    required this.currentSegmentPoints,
    required this.isRoadGeometry,
    required this.providerLabel,
    required this.missingCoordinateStopIds,
    this.errorMessage,
  });

  final List<LatLng> fullRoutePoints;
  final List<LatLng> currentSegmentPoints;
  final bool isRoadGeometry;
  final String providerLabel;
  final List<String> missingCoordinateStopIds;
  final String? errorMessage;
}

abstract class RoadRoutingService {
  Future<RouteGeometryResult> fetchRouteGeometry({
    required List<RouteStopItem> orderedStops,
    String? currentDestinationStopId,
    LatLng? driverLocation,
  });
}

/// Road-based routing using OSRM Driving API (`router.project-osrm.org`) for Development/Demo.
/// Preserves the exact configured Route Stop sequence without reordering.
/// Never fabricates coordinates and never labels straight-line fallbacks as road routing.
class OsrmRoadRoutingService implements RoadRoutingService {
  OsrmRoadRoutingService({
    http.Client? httpClient,
    this.baseUrl = 'https://router.project-osrm.org',
    this.timeout = const Duration(seconds: 8),
  }) : _httpClient = httpClient ?? http.Client();

  final http.Client _httpClient;
  final String baseUrl;
  final Duration timeout;

  @override
  Future<RouteGeometryResult> fetchRouteGeometry({
    required List<RouteStopItem> orderedStops,
    String? currentDestinationStopId,
    LatLng? driverLocation,
  }) async {
    final missingIds = <String>[];
    final validStops = <RouteStopItem>[];
    for (final stop in orderedStops) {
      if (stop.siteLatitude != null && stop.siteLongitude != null) {
        validStops.add(stop);
      } else {
        missingIds.add(stop.stopId);
      }
    }

    if (validStops.length < 2) {
      return RouteGeometryResult(
        fullRoutePoints: const [],
        currentSegmentPoints: const [],
        isRoadGeometry: false,
        providerLabel: 'Insufficient coordinates for road routing',
        missingCoordinateStopIds: missingIds,
      );
    }

    try {
      final fullPoints = await _requestOsrmPolyline(
        validStops.map((s) => LatLng(s.siteLatitude!, s.siteLongitude!)).toList(),
      );

      List<LatLng> segmentPoints = const [];
      if (currentDestinationStopId != null) {
        final destIdx = validStops.indexWhere((s) => s.stopId == currentDestinationStopId);
        if (destIdx >= 0) {
          final dest = LatLng(
            validStops[destIdx].siteLatitude!,
            validStops[destIdx].siteLongitude!,
          );
          final origin = driverLocation ??
              (destIdx > 0
                  ? LatLng(
                      validStops[destIdx - 1].siteLatitude!,
                      validStops[destIdx - 1].siteLongitude!,
                    )
                  : null);
          if (origin != null) {
            try {
              segmentPoints = await _requestOsrmPolyline([origin, dest]);
            } catch (_) {
              segmentPoints = const [];
            }
          }
        }
      }

      return RouteGeometryResult(
        fullRoutePoints: fullPoints,
        currentSegmentPoints: segmentPoints,
        isRoadGeometry: true,
        providerLabel: 'OSRM Driving Route',
        missingCoordinateStopIds: missingIds,
      );
    } catch (e) {
      return RouteGeometryResult(
        fullRoutePoints: const [],
        currentSegmentPoints: const [],
        isRoadGeometry: false,
        providerLabel: 'Road routing unavailable (check network)',
        missingCoordinateStopIds: missingIds,
        errorMessage: e.toString(),
      );
    }
  }

  Future<List<LatLng>> _requestOsrmPolyline(List<LatLng> waypoints) async {
    final coords = waypoints.map((p) => '${p.longitude},${p.latitude}').join(';');
    final uri = Uri.parse(
      '$baseUrl/route/v1/driving/$coords?overview=full&geometries=geojson&steps=false',
    );
    final res = await _httpClient.get(uri).timeout(timeout);
    if (res.statusCode != 200) {
      throw StateError('OSRM HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (decoded['code'] != 'Ok') {
      throw StateError('OSRM error: ${decoded['code']}');
    }
    final routes = decoded['routes'] as List<dynamic>? ?? const [];
    if (routes.isEmpty) {
      throw StateError('OSRM returned no routes');
    }
    final geometry = (routes.first as Map<String, dynamic>)['geometry'] as Map<String, dynamic>;
    final rawCoords = geometry['coordinates'] as List<dynamic>? ?? const [];
    return rawCoords.map((pair) {
      final list = pair as List<dynamic>;
      return LatLng((list[1] as num).toDouble(), (list[0] as num).toDouble());
    }).toList();
  }
}
