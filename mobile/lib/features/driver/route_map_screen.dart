import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/map/road_routing_service.dart';
import '../../services/media/photo_service.dart';
import '../../services/sync/offline_sync_service.dart';
import 'stop_detail_screen.dart';

class RouteMapScreen extends StatefulWidget {
  const RouteMapScreen({
    super.key,
    required this.driverId,
    required this.syncService,
    required this.locationService,
    required this.isDemoMode,
    this.initialSelectedStopId,
    this.onOpenStop,
    this.navigationLauncher,
    this.photoPicker,
    this.routingService,
    this.tileProvider,
  });

  final String driverId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final bool isDemoMode;
  final String? initialSelectedStopId;
  final ValueChanged<RouteStopItem>? onOpenStop;
  final StopNavigationLauncher? navigationLauncher;
  final PhotoPickerProvider? photoPicker;
  final RoadRoutingService? routingService;
  final TileProvider? tileProvider;

  @override
  State<RouteMapScreen> createState() => _RouteMapScreenState();
}

class _RouteMapScreenState extends State<RouteMapScreen> {
  final MapController _mapController = MapController();
  late final StopNavigationLauncher _navigationLauncher =
      widget.navigationLauncher ?? launchNativeStopNavigation;
  late final RoadRoutingService _routingService =
      widget.routingService ?? OsrmRoadRoutingService();

  String? _selectedStopId;
  bool _showStopList = false;
  bool _sheetExpanded = false;
  bool _mapReady = false;
  bool _loadingRoute = false;
  RouteGeometryResult? _routeGeometry;
  String? _lastGeometryKey;

  @override
  void initState() {
    super.initState();
    _selectedStopId = widget.initialSelectedStopId ?? _nextEligibleStopId(widget.syncService.routeDay);
    _refreshRoadGeometry();
  }

  @override
  void didUpdateWidget(covariant RouteMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSelectedStopId != null &&
        widget.initialSelectedStopId != oldWidget.initialSelectedStopId) {
      _selectedStopId = widget.initialSelectedStopId;
      _refreshRoadGeometry();
    }
  }

  bool _isStopResolved(RouteStopItem s) =>
      s.status == StopStatus.completed ||
      s.status == StopStatus.partiallyCompleted ||
      s.status == StopStatus.deferred;

  String? _nextEligibleStopId(RouteDaySummary? route, {String? afterStopId}) {
    if (route == null || route.stops.isEmpty) return null;
    final unresolved = route.stops.where((s) => !_isStopResolved(s)).toList();
    if (unresolved.isEmpty) return route.stops.first.stopId;
    if (afterStopId != null) {
      final idx = route.stops.indexWhere((s) => s.stopId == afterStopId);
      final after = unresolved.where((s) => route.stops.indexOf(s) > idx);
      if (after.isNotEmpty) return after.first.stopId;
    }
    return unresolved.first.stopId;
  }

  Future<void> _refreshRoadGeometry() async {
    final route = widget.syncService.routeDay;
    if (route == null || route.stops.isEmpty) return;
    final destId = _selectedStopId ?? _nextEligibleStopId(route);
    final driverPt = widget.locationService.latestPoint;
    final key = '${route.routeDayId}:${route.routeVersion}:$destId:${driverPt?.latitude.toStringAsFixed(4)},${driverPt?.longitude.toStringAsFixed(4)}';
    if (key == _lastGeometryKey) return;
    _lastGeometryKey = key;

    if (mounted) setState(() => _loadingRoute = true);
    final result = await _routingService.fetchRouteGeometry(
      orderedStops: route.stops,
      currentDestinationStopId: destId,
      driverLocation: driverPt != null ? LatLng(driverPt.latitude, driverPt.longitude) : null,
    );
    if (!mounted) return;
    setState(() {
      _routeGeometry = result;
      _loadingRoute = false;
    });
  }

  void _selectStop(RouteStopItem stop, {bool moveCamera = true}) {
    setState(() {
      _selectedStopId = stop.stopId;
      _showStopList = false;
    });
    _refreshRoadGeometry();
    if (moveCamera && _mapReady && stop.siteLatitude != null && stop.siteLongitude != null) {
      _mapController.move(LatLng(stop.siteLatitude!, stop.siteLongitude!), 13.5);
    }
  }

  void _fitAllStops(RouteDaySummary route) {
    if (!_mapReady) return;
    final pts = <LatLng>[
      for (final s in route.stops)
        if (s.siteLatitude != null && s.siteLongitude != null)
          LatLng(s.siteLatitude!, s.siteLongitude!),
    ];
    final driverPt = widget.locationService.latestPoint;
    if (driverPt != null) {
      pts.add(LatLng(driverPt.latitude, driverPt.longitude));
    }
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _mapController.move(pts.first, 13.0);
      return;
    }
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(pts),
        padding: const EdgeInsets.all(42),
      ),
    );
  }

  Future<void> _navigateToStop(RouteStopItem stop) async {
    // External navigation preserves _selectedStopId and never marks arrived/completed.
    final launched = await _navigationLauncher(stop);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open external maps application.')),
      );
    }
  }

  Color _markerColor(StopStatus status, {required bool hasIssue, required bool isCurrent}) {
    if (hasIssue && status != StopStatus.completed && status != StopStatus.deferred) {
      return AppTheme.dangerRed;
    }
    switch (status) {
      case StopStatus.completed:
        return AppTheme.completedGreen;
      case StopStatus.partiallyCompleted:
        return AppTheme.warningAmber;
      case StopStatus.deferred:
        return AppTheme.dangerRed;
      case StopStatus.arrived:
        return AppTheme.accentTeal;
      case StopStatus.assigned:
      case StopStatus.enRoute:
        return isCurrent ? const Color(0xFF1D4ED8) : AppTheme.primaryNavy;
    }
  }

  Set<String> _stopsWithIssues() {
    return widget.syncService.outbox
        .where((e) => e.eventType == SyncEventType.issueCreate && e.routeStopId.isNotEmpty)
        .map((e) => e.routeStopId)
        .toSet();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.syncService, widget.locationService]),
      builder: (context, _) {
        final route = widget.syncService.routeDay;
        if (route == null || route.stops.isEmpty) {
          return const EmptyView(
            title: 'No Route Map Available',
            subtitle: 'Download your assigned route to view stop markers.',
            icon: Icons.map_outlined,
          );
        }

        final nextEligibleId = _nextEligibleStopId(route);
        final selectedStop = route.stops.firstWhere(
          (s) => s.stopId == _selectedStopId,
          orElse: () => route.stops.firstWhere(
            (s) => s.stopId == nextEligibleId,
            orElse: () => route.stops.first,
          ),
        );
        final issueStopIds = _stopsWithIssues();
        final validStops = route.stops
            .where((s) => s.siteLatitude != null && s.siteLongitude != null)
            .toList();
        final missingStops = route.stops
            .where((s) => s.siteLatitude == null || s.siteLongitude == null)
            .toList();
        final driverPt = widget.locationService.latestPoint;
        final initialCenter = validStops.isNotEmpty
            ? LatLng(validStops.first.siteLatitude!, validStops.first.siteLongitude!)
            : const LatLng(40.0895, -75.1489);

        final isRouteStarted =
            route.routeStatus == 'In Progress' || route.routeStatus == 'Driver Completed';

        Widget buildMapWidget() {
          final polylines = <Polyline>[];
          if (_routeGeometry != null && _routeGeometry!.isRoadGeometry) {
            if (_routeGeometry!.fullRoutePoints.isNotEmpty) {
              polylines.add(
                Polyline(
                  points: _routeGeometry!.fullRoutePoints,
                  color: AppTheme.primaryNavy.withValues(alpha: 0.72),
                  strokeWidth: 4.5,
                ),
              );
            }
            if (_routeGeometry!.currentSegmentPoints.isNotEmpty) {
              polylines.add(
                Polyline(
                  points: _routeGeometry!.currentSegmentPoints,
                  color: AppTheme.accentTeal,
                  strokeWidth: 6.5,
                ),
              );
            }
          }

          final markers = <Marker>[
            for (final stop in validStops)
              Marker(
                point: LatLng(stop.siteLatitude!, stop.siteLongitude!),
                width: stop.stopId == selectedStop.stopId ? 44 : 36,
                height: stop.stopId == selectedStop.stopId ? 44 : 36,
                child: GestureDetector(
                  key: ValueKey('map_marker_${stop.stopId}'),
                  onTap: () => _selectStop(stop, moveCamera: false),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: stop.stopId == selectedStop.stopId ? 40 : 32,
                        height: stop.stopId == selectedStop.stopId ? 40 : 32,
                        decoration: BoxDecoration(
                          color: _markerColor(
                            stop.status,
                            hasIssue: issueStopIds.contains(stop.stopId),
                            isCurrent: stop.stopId == nextEligibleId,
                          ),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: stop.stopId == selectedStop.stopId
                                ? Colors.amberAccent
                                : (stop.stopId == nextEligibleId ? Colors.lightBlueAccent : Colors.white),
                            width: stop.stopId == selectedStop.stopId ? 3.5 : 2,
                          ),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${stop.sequenceNo}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (issueStopIds.contains(stop.stopId))
                        Positioned(
                          right: -2,
                          top: -2,
                          child: Container(
                            width: 13,
                            height: 13,
                            decoration: BoxDecoration(
                              color: AppTheme.dangerRed,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            alignment: Alignment.center,
                            child: const Text(
                              '!',
                              style: TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w900),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (driverPt != null)
              Marker(
                key: const Key('map_driver_location_marker'),
                point: LatLng(driverPt.latitude, driverPt.longitude),
                width: 34,
                height: 34,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.blue.shade700,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 5)],
                  ),
                  child: const Icon(Icons.navigation, color: Colors.white, size: 17),
                ),
              ),
          ];

          return Stack(
            children: [
              FlutterMap(
                key: const Key('flutter_geo_map'),
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: initialCenter,
                  initialZoom: 11.2,
                  onMapReady: () {
                    _mapReady = true;
                    _fitAllStops(route);
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.organicdiversion.fleet',
                    tileProvider: widget.tileProvider ??
                        NetworkTileProvider(
                          cachingProvider: const DisabledMapCachingProvider(),
                        ),
                  ),
                  if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
                  MarkerLayer(markers: markers),
                ],
              ),
              // Top-left road routing & missing coordinate status pills
              Positioned(
                left: 10,
                top: 10,
                right: 60,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Container(
                      key: const Key('map_routing_status_pill'),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _routeGeometry?.isRoadGeometry == true ? Icons.alt_route : Icons.info_outline,
                            size: 15,
                            color: _routeGeometry?.isRoadGeometry == true
                                ? AppTheme.primaryGreen
                                : AppTheme.warningAmber,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _loadingRoute
                                  ? 'Loading road route...'
                                  : (_routeGeometry?.providerLabel ?? 'OSRM Driving Route'),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (missingStops.isNotEmpty)
                      Container(
                        key: const Key('map_missing_coords_pill'),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF8E1).withValues(alpha: 0.96),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Text(
                          '${missingStops.length} stop(s) missing GPS coords (address nav ready)',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // Right-side map controls: Fit Route, Zoom In/Out
              Positioned(
                right: 10,
                top: 10,
                child: Column(
                  children: [
                    IconButton.filledTonal(
                      key: const Key('map_fit_route_btn'),
                      tooltip: 'Fit Full Route',
                      onPressed: () => _fitAllStops(route),
                      icon: const Icon(Icons.fit_screen_outlined, size: 19),
                    ),
                    const SizedBox(height: 6),
                    IconButton.filledTonal(
                      tooltip: 'Zoom In',
                      onPressed: () {
                        if (!_mapReady) return;
                        _mapController.move(
                          _mapController.camera.center,
                          (_mapController.camera.zoom + 1).clamp(3.0, 18.0),
                        );
                      },
                      icon: const Icon(Icons.add, size: 19),
                    ),
                    const SizedBox(height: 4),
                    IconButton.filledTonal(
                      tooltip: 'Zoom Out',
                      onPressed: () {
                        if (!_mapReady) return;
                        _mapController.move(
                          _mapController.camera.center,
                          (_mapController.camera.zoom - 1).clamp(3.0, 18.0),
                        );
                      },
                      icon: const Icon(Icons.remove, size: 19),
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        Widget buildStopListView() {
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: route.stops.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, idx) {
              final stop = route.stops[idx];
              final hasIssue = issueStopIds.contains(stop.stopId);
              final color = _markerColor(
                stop.status,
                hasIssue: hasIssue,
                isCurrent: stop.stopId == nextEligibleId,
              );
              final isSelected = stop.stopId == selectedStop.stopId;
              final hasCoords = stop.siteLatitude != null && stop.siteLongitude != null;
              return Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: isSelected ? AppTheme.primaryGreen : AppTheme.borderSubtle,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: ListTile(
                  key: ValueKey('map_list_stop_${stop.stopId}'),
                  leading: CircleAvatar(
                    backgroundColor: color.withValues(alpha: 0.14),
                    child: Text(
                      '${stop.sequenceNo}',
                      style: TextStyle(color: color, fontWeight: FontWeight.w800),
                    ),
                  ),
                  title: Text(
                    '${stop.customerName} — ${stop.siteName}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    hasCoords ? stop.address : '${stop.address} (No map coordinates — address nav)',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: hasCoords ? AppTheme.textSecondary : AppTheme.warningAmber,
                    ),
                  ),
                  trailing: StatusBadge(label: stop.status.label, color: color),
                  onTap: () => _selectStop(stop),
                ),
              );
            },
          );
        }

        Widget buildSelectedStopDetailPanel({required bool compactHeader}) {
          final hasCoords = selectedStop.siteLatitude != null && selectedStop.siteLongitude != null;
          return Column(
            mainAxisSize: compactHeader && !_sheetExpanded ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Stop #${selectedStop.sequenceNo} of ${route.stops.length} · ${selectedStop.customerName}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusBadge(
                          label: selectedStop.status.label,
                          color: _markerColor(
                            selectedStop.status,
                            hasIssue: issueStopIds.contains(selectedStop.stopId),
                            isCurrent: selectedStop.stopId == nextEligibleId,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${selectedStop.siteName} · ${selectedStop.address}',
                      style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hasCoords
                          ? 'ID: ${selectedStop.stopId} · ${selectedStop.siteLatitude!.toStringAsFixed(5)}, ${selectedStop.siteLongitude!.toStringAsFixed(5)}'
                          : 'ID: ${selectedStop.stopId} · Map coordinates missing (address navigation)',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: hasCoords ? AppTheme.textSecondary : AppTheme.warningAmber,
                        fontWeight: hasCoords ? FontWeight.w500 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (!isRouteStarted)
                          FilledButton.icon(
                            key: const Key('map_start_route_btn'),
                            onPressed: () async {
                              await widget.syncService.recordRouteStarted(widget.driverId);
                              final nextId = _nextEligibleStopId(widget.syncService.routeDay);
                              if (nextId != null && mounted) {
                                final nextStop = widget.syncService.routeDay!.stops.firstWhere(
                                  (s) => s.stopId == nextId,
                                  orElse: () => selectedStop,
                                );
                                _selectStop(nextStop);
                              }
                            },
                            icon: const Icon(Icons.play_circle_outline, size: 18),
                            label: const Text('Start Route'),
                          ),
                        OutlinedButton.icon(
                          key: const Key('map_navigate_btn'),
                          onPressed: () => _navigateToStop(selectedStop),
                          icon: const Icon(Icons.directions_outlined, size: 18),
                          label: const Text('Navigate'),
                        ),
                        if (compactHeader)
                          FilledButton.tonalIcon(
                            key: const Key('map_sheet_expand_btn'),
                            onPressed: () => setState(() => _sheetExpanded = !_sheetExpanded),
                            icon: Icon(_sheetExpanded ? Icons.expand_more : Icons.expand_less, size: 18),
                            label: Text(_sheetExpanded ? 'Collapse' : 'Execute Stop'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (!compactHeader || _sheetExpanded)
                Expanded(
                  child: StopDetailPanel(
                    driverId: widget.driverId,
                    stop: selectedStop,
                    totalStops: route.stops.length,
                    syncService: widget.syncService,
                    locationService: widget.locationService,
                    photoPicker: widget.photoPicker,
                    navigationLauncher: widget.navigationLauncher,
                    onStopResolved: () {
                      final latest = widget.syncService.routeDay;
                      if (latest == null) return;
                      final nextId = _nextEligibleStopId(latest, afterStopId: selectedStop.stopId);
                      if (nextId != null && mounted) {
                        final nextStop = latest.stops.firstWhere(
                          (s) => s.stopId == nextId,
                          orElse: () => latest.stops.first,
                        );
                        _selectStop(nextStop);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Next destination: Stop #${nextStop.sequenceNo} (${nextStop.customerName})'),
                          ),
                        );
                      }
                    },
                  ),
                ),
            ],
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final isLandscapeSplit = constraints.maxWidth >= 960;
            final isCompact = constraints.maxWidth < 600;

            return Column(
              children: [
                // Map Header Bar
                Container(
                  color: Colors.white,
                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 10 : 14, vertical: 8),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${route.routeName} · ${route.completedCount}/${route.stops.length} Done',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryNavy,
                            ),
                          ),
                          Text(
                            driverPt != null
                                ? 'Driver GPS: ${driverPt.latitude.toStringAsFixed(4)}, ${driverPt.longitude.toStringAsFixed(4)}'
                                : 'Vehicle ${route.vehicleNo} · ${validStops.length}/${route.stops.length} stops mapped',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusBadge(
                            label: 'GPS ${widget.locationService.activeProfile.name}',
                            color: driverPt != null ? AppTheme.accentTeal : AppTheme.warningAmber,
                          ),
                          OutlinedButton.icon(
                            key: const Key('map_list_toggle_btn'),
                            onPressed: () => setState(() => _showStopList = !_showStopList),
                            icon: Icon(_showStopList ? Icons.map_outlined : Icons.list, size: 18),
                            label: Text(_showStopList ? (isLandscapeSplit ? 'Next Stop' : 'Map') : 'Stops (${route.stops.length})'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: isLandscapeSplit
                      ? Row(
                          children: [
                            // 66% Geographical Map on left
                            Expanded(flex: 2, child: buildMapWidget()),
                            const VerticalDivider(width: 1),
                            // 34% Next-Stop Details & Execution OR Stop List on right
                            Expanded(
                              flex: 1,
                              child: _showStopList
                                  ? buildStopListView()
                                  : buildSelectedStopDetailPanel(compactHeader: false),
                            ),
                          ],
                        )
                      : (_showStopList
                          ? buildStopListView()
                          : Column(
                              children: [
                                Expanded(
                                  flex: _sheetExpanded ? 4 : 6,
                                  child: buildMapWidget(),
                                ),
                                if (_sheetExpanded)
                                  Expanded(
                                    flex: 6,
                                    child: SizedBox(
                                      key: const Key('mobile_stop_bottom_sheet'),
                                      width: double.infinity,
                                      child: buildSelectedStopDetailPanel(compactHeader: true),
                                    ),
                                  )
                                else
                                  SizedBox(
                                    key: const Key('mobile_stop_bottom_sheet'),
                                    width: double.infinity,
                                    child: buildSelectedStopDetailPanel(compactHeader: true),
                                  ),
                              ],
                            )),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
