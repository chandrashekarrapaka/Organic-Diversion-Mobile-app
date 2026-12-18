import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/route_stop.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/media/photo_service.dart';
import '../../services/sync/offline_sync_service.dart';
import 'issue_report_screen.dart';
import 'route_map_screen.dart';
import 'stop_detail_screen.dart';

/// MVP Screen 2: Route Stop List with `Start Route` action & Tablet Split View
class AssignedRouteScreen extends StatefulWidget {
  const AssignedRouteScreen({
    super.key,
    required this.driverId,
    required this.syncService,
    required this.locationService,
    this.isDemoMode = false,
    this.photoPicker,
    this.navigationLauncher,
    this.onBackToRoutes,
  });

  final String driverId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final bool isDemoMode;
  final PhotoPickerProvider? photoPicker;
  final StopNavigationLauncher? navigationLauncher;
  final VoidCallback? onBackToRoutes;

  @override
  State<AssignedRouteScreen> createState() => _AssignedRouteScreenState();
}

class _AssignedRouteScreenState extends State<AssignedRouteScreen> {
  String? _selectedStopId;
  bool _startingRoute = false;
  bool _showMapInRightPane = false;

  Color _statusColor(StopStatus status) {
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
        return AppTheme.textSecondary;
    }
  }

  bool _isStopResolved(RouteStopItem s) =>
      s.status == StopStatus.completed ||
      s.status == StopStatus.partiallyCompleted ||
      s.status == StopStatus.deferred;

  RouteStopItem? _findNextEligibleStop(RouteDaySummary route, {String? afterStopId}) {
    final unresolved = route.stops.where((s) => !_isStopResolved(s)).toList();
    if (unresolved.isEmpty) return null;
    if (afterStopId == null) return unresolved.first;
    final currentIdx = route.stops.indexWhere((s) => s.stopId == afterStopId);
    final after = unresolved.where((s) => route.stops.indexOf(s) > currentIdx);
    return after.isNotEmpty ? after.first : unresolved.first;
  }

  void _openMobileStop(RouteDaySummary route, RouteStopItem initialStop) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeContext) => _MobileStopFlowPage(
          driverId: widget.driverId,
          initialStopId: initialStop.stopId,
          syncService: widget.syncService,
          locationService: widget.locationService,
          photoPicker: widget.photoPicker,
          navigationLauncher: widget.navigationLauncher,
        ),
      ),
    );
  }

  Future<void> _startOrResumeRoute(RouteDaySummary route, bool isTabletWide) async {
    setState(() => _startingRoute = true);
    try {
      if (route.routeStatus != 'In Progress' && route.routeStatus != 'Driver Completed') {
        await widget.syncService.recordRouteStarted(widget.driverId);
      }
      final nextStop = _findNextEligibleStop(route) ?? route.stops.first;
      if (!mounted) return;
      if (isTabletWide) {
        setState(() {
          _selectedStopId = nextStop.stopId;
          _showMapInRightPane = false;
        });
      } else {
        _openMobileStop(route, nextStop);
      }
    } finally {
      if (mounted) setState(() => _startingRoute = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.syncService, widget.locationService]),
      builder: (context, _) {
        final route = widget.syncService.routeDay;
        if (widget.syncService.isDownloading && route == null) {
          return const LoadingSkeletonList(itemCount: 5);
        }
        if (widget.syncService.lastDownloadError != null && route == null) {
          return ErrorView(
            message: widget.syncService.lastDownloadError!,
            onRetry: () => widget.syncService.downloadRouteDay(widget.driverId),
          );
        }
        if (route == null || route.stops.isEmpty) {
          return EmptyView(
            title: 'No Route Stops Loaded',
            subtitle: 'Return to Today\'s Routes and refresh to download your stops.',
            action: FilledButton.icon(
              onPressed: () => widget.syncService.downloadRouteDay(widget.driverId),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh Route'),
            ),
          );
        }

        final selectedStop = route.stops.firstWhere(
          (s) => s.stopId == _selectedStopId,
          orElse: () => route.stops.first,
        );
        final isStarted = route.routeStatus == 'In Progress' || route.routeStatus == 'Driver Completed';

        return LayoutBuilder(
          builder: (context, constraints) {
            final isTabletWide = constraints.maxWidth >= 960;

            final stopListColumn = Column(
              children: [
                OfflineBanner(
                  isOffline: widget.syncService.isOffline,
                  pendingSyncCount: widget.syncService.pendingCount + widget.syncService.failedCount,
                ),
                // MVP Header Card
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (widget.onBackToRoutes != null)
                            TextButton.icon(
                              onPressed: widget.onBackToRoutes,
                              icon: const Icon(Icons.arrow_back, size: 18),
                              label: const Text("Today's routes"),
                            ),
                          OutlinedButton.icon(
                            key: const Key('route_open_map_btn'),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => Scaffold(
                                    appBar: AppBar(title: const Text('Route Map')),
                                    body: RouteMapScreen(
                                      driverId: widget.driverId,
                                      syncService: widget.syncService,
                                      locationService: widget.locationService,
                                      isDemoMode: widget.isDemoMode,
                                      photoPicker: widget.photoPicker,
                                      navigationLauncher: widget.navigationLauncher,
                                    ),
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.map_outlined, size: 18),
                            label: const Text('Map'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => IssueReportScreen(
                                    driverId: widget.driverId,
                                    syncService: widget.syncService,
                                    locationService: widget.locationService,
                                    photoPicker: widget.photoPicker,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.report_problem_outlined, size: 18),
                            label: const Text('Report issue'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${route.routeName} · ${route.routeNo}',
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${route.stops.length} stops · Truck ${route.vehicleNo} · ${route.serviceDate}',
                                  style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          StatusBadge(
                            label: '${route.completedCount}/${route.stops.length} Done',
                            color: AppTheme.primaryGreen,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: route.progressFraction,
                          minHeight: 7,
                          backgroundColor: const Color(0xFFE2E8E2),
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: route.stops.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final stop = route.stops[index];
                      final color = _statusColor(stop.status);
                      final isSelected = isTabletWide && stop.stopId == selectedStop.stopId;
                      return Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isSelected ? AppTheme.primaryGreen : AppTheme.borderSubtle,
                            width: isSelected ? 2 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (isTabletWide) {
                              setState(() => _selectedStopId = stop.stopId);
                            } else {
                              _openMobileStop(route, stop);
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 17,
                                  backgroundColor: color.withValues(alpha: 0.14),
                                  child: Text(
                                    '${stop.sequenceNo}',
                                    style: TextStyle(
                                      color: color,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${stop.customerName} — ${stop.siteName}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                      ),
                                      if (stop.address.isNotEmpty)
                                        Text(
                                          stop.address,
                                          style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                StatusBadge(label: stop.status.label, color: color),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                // One Primary Action at bottom: Start Route / Resume Next Stop
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      key: const Key('start_route_btn'),
                      onPressed: _startingRoute ? null : () => _startOrResumeRoute(route, isTabletWide),
                      icon: Icon(isStarted ? Icons.play_arrow_rounded : Icons.play_circle_outline),
                      label: Text(isStarted ? 'Open Next Eligible Stop' : 'Start Route'),
                    ),
                  ),
                ),
              ],
            );

            if (!isTabletWide) return stopListColumn;

            return Row(
              children: [
                SizedBox(width: 410, child: stopListColumn),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        color: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                _showMapInRightPane
                                    ? 'Route Map (${route.stops.length} stops)'
                                    : 'Stop #${selectedStop.sequenceNo} · ${selectedStop.customerName}',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            SegmentedButton<bool>(
                              key: const Key('tablet_right_pane_toggle'),
                              segments: const [
                                ButtonSegment(value: false, icon: Icon(Icons.fact_check_outlined), label: Text('Stop Detail')),
                                ButtonSegment(value: true, icon: Icon(Icons.map_outlined), label: Text('Route Map')),
                              ],
                              selected: {_showMapInRightPane},
                              onSelectionChanged: (sel) => setState(() => _showMapInRightPane = sel.first),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: _showMapInRightPane
                            ? RouteMapScreen(
                                driverId: widget.driverId,
                                syncService: widget.syncService,
                                locationService: widget.locationService,
                                isDemoMode: widget.isDemoMode,
                                initialSelectedStopId: selectedStop.stopId,
                                navigationLauncher: widget.navigationLauncher,
                                onOpenStop: (stop) => setState(() {
                                  _selectedStopId = stop.stopId;
                                  _showMapInRightPane = false;
                                }),
                              )
                            : StopDetailPanel(
                                driverId: widget.driverId,
                                stop: selectedStop,
                                totalStops: route.stops.length,
                                syncService: widget.syncService,
                                locationService: widget.locationService,
                                photoPicker: widget.photoPicker,
                                navigationLauncher: widget.navigationLauncher,
                                onStopResolved: () {
                                  final latestRoute = widget.syncService.routeDay;
                                  if (latestRoute == null) return;
                                  final next = _findNextEligibleStop(
                                    latestRoute,
                                    afterStopId: selectedStop.stopId,
                                  );
                                  if (next != null && mounted) {
                                    setState(() => _selectedStopId = next.stopId);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Advanced to Stop #${next.sequenceNo}: ${next.customerName}')),
                                    );
                                  }
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _MobileStopFlowPage extends StatefulWidget {
  const _MobileStopFlowPage({
    required this.driverId,
    required this.initialStopId,
    required this.syncService,
    required this.locationService,
    this.photoPicker,
    this.navigationLauncher,
  });

  final String driverId;
  final String initialStopId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final PhotoPickerProvider? photoPicker;
  final StopNavigationLauncher? navigationLauncher;

  @override
  State<_MobileStopFlowPage> createState() => _MobileStopFlowPageState();
}

class _MobileStopFlowPageState extends State<_MobileStopFlowPage> {
  late String _currentStopId = widget.initialStopId;

  bool _isStopResolved(RouteStopItem s) =>
      s.status == StopStatus.completed ||
      s.status == StopStatus.partiallyCompleted ||
      s.status == StopStatus.deferred;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.syncService,
      builder: (context, _) {
        final route = widget.syncService.routeDay;
        if (route == null || route.stops.isEmpty) {
          return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
        }
        final stop = route.stops.firstWhere(
          (s) => s.stopId == _currentStopId,
          orElse: () => route.stops.first,
        );
        return Scaffold(
          appBar: AppBar(title: Text('Step ${stop.sequenceNo} of ${route.stops.length}')),
          body: StopDetailPanel(
            driverId: widget.driverId,
            stop: stop,
            totalStops: route.stops.length,
            syncService: widget.syncService,
            locationService: widget.locationService,
            photoPicker: widget.photoPicker,
            navigationLauncher: widget.navigationLauncher,
            onStopResolved: () {
              final latestRoute = widget.syncService.routeDay;
              if (latestRoute == null) return;
              final curIdx = latestRoute.stops.indexWhere((s) => s.stopId == stop.stopId);
              final unresolved = latestRoute.stops.where((s) => !_isStopResolved(s)).toList();
              if (unresolved.isEmpty) {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop(true);
                }
                return;
              }
              final after = unresolved.where((s) => latestRoute.stops.indexOf(s) > curIdx);
              final next = after.isNotEmpty ? after.first : unresolved.first;
              if (mounted) {
                setState(() => _currentStopId = next.stopId);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Moved to Stop #${next.sequenceNo}: ${next.customerName}')),
                );
              }
            },
          ),
        );
      },
    );
  }
}
