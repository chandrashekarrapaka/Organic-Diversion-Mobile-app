import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/route_stop.dart';
import '../../models/user_session.dart';
import '../../services/location/break_management_service.dart';
import '../../services/location/live_tracking_service.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/sync/offline_sync_service.dart';

/// MVP Screen 1: Today's Routes & Driver Check-In
class DriverHomeScreen extends StatelessWidget {
  const DriverHomeScreen({
    super.key,
    required this.user,
    required this.syncService,
    required this.locationService,
    required this.breakService,
    required this.liveTrackingService,
    required this.isDemoMode,
    required this.onOpenRoute,
    required this.onOpenMap,
    required this.onOpenBreak,
    required this.onOpenIssue,
    required this.onOpenCloseout,
    required this.onToggleShift,
  });

  final AuthUser user;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final BreakManagementService breakService;
  final LiveTrackingClientService liveTrackingService;
  final bool isDemoMode;
  final VoidCallback onOpenRoute;
  final VoidCallback onOpenMap;
  final VoidCallback onOpenBreak;
  final VoidCallback onOpenIssue;
  final VoidCallback onOpenCloseout;
  final Future<void> Function(RouteDaySummary route) onToggleShift;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        syncService,
        locationService,
        breakService,
        liveTrackingService,
      ]),
      builder: (context, _) {
        final route = syncService.routeDay;
        if (syncService.isDownloading && route == null) {
          return const LoadingSkeletonList(itemCount: 3);
        }
        if (syncService.lastDownloadError != null && route == null) {
          return ErrorView(
            message: syncService.lastDownloadError!,
            onRetry: () => syncService.downloadRouteDay(user.userId),
          );
        }
        if (route == null) {
          return EmptyView(
            title: 'No Assigned Routes',
            subtitle: 'No routes are currently assigned to ${user.displayName}.',
            icon: Icons.route_outlined,
            action: FilledButton.icon(
              onPressed: () => syncService.downloadRouteDay(user.userId),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh Routes'),
            ),
          );
        }

        final isCheckedIn = locationService.activeSession != null;

        return Column(
          children: [
            OfflineBanner(
              isOffline: syncService.isOffline,
              pendingSyncCount: syncService.pendingCount + syncService.failedCount,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Header Row matching MVP Screenshot 1
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Today's routes",
                              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.textPrimary,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Signed in as ${user.displayName} · ${route.serviceDate}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 13.5,
                              ),
                            ),
                            if (isCheckedIn) ...[
                              const SizedBox(height: 6),
                              const StatusBadge(
                                label: 'SHIFT ACTIVE',
                                color: AppTheme.completedGreen,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        key: const Key('driver_checkin_btn'),
                        onPressed: () => onToggleShift(route),
                        icon: Icon(isCheckedIn ? Icons.logout : Icons.login),
                        label: Text(isCheckedIn ? 'Check out' : 'Check in'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Assigned Routes Card matching MVP Screenshot 1
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Assigned routes',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Only routes assigned to the authenticated driver are shown.',
                            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 14),
                          InkWell(
                            key: const Key('assigned_route_card'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: onOpenRoute,
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 52,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      route.routeNo,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryGreen,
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
                                          route.routeName,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15.5,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Truck ${route.vehicleNo} · ${route.stops.length} stops · ${route.completedCount} completed',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        StatusBadge(
                                          label: route.routeStatus,
                                          color: route.routeStatus == 'In Progress' ||
                                                  route.routeStatus == 'Driver Completed'
                                              ? AppTheme.completedGreen
                                              : AppTheme.primaryGreen,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(Icons.chevron_right, color: AppTheme.textSecondary),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Compact Secondary Actions Row (Map, Break, Issue, Closeout)
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('home_open_map_btn'),
                        onPressed: onOpenMap,
                        icon: const Icon(Icons.map_outlined),
                        label: const Text('Route Map'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onOpenBreak,
                        icon: const Icon(Icons.coffee_outlined),
                        label: Text(breakService.isOnBreak ? 'On Break' : 'Break'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onOpenIssue,
                        icon: const Icon(Icons.report_problem_outlined),
                        label: const Text('Report Issue'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onOpenCloseout,
                        icon: const Icon(Icons.assignment_turned_in_outlined),
                        label: const Text('Route Summary'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => syncService.downloadRouteDay(user.userId),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Live Attendance & GPS Telemetry Card
                  _AttendanceTelemetryCard(
                    userId: user.userId,
                    locationService: locationService,
                    isCheckedIn: isCheckedIn,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AttendanceTelemetryCard extends StatefulWidget {
  const _AttendanceTelemetryCard({
    required this.userId,
    required this.locationService,
    required this.isCheckedIn,
  });

  final String userId;
  final LocationTrackingService locationService;
  final bool isCheckedIn;

  @override
  State<_AttendanceTelemetryCard> createState() =>
      _AttendanceTelemetryCardState();
}

class _AttendanceTelemetryCardState extends State<_AttendanceTelemetryCard> {
  bool _syncingGps = false;

  Future<void> _syncGpsNow() async {
    if (_syncingGps) return;
    setState(() => _syncingGps = true);
    try {
      await widget.locationService.capturePointOnce();
      final result = await widget.locationService.flushPendingBatches(
        widget.userId,
      );
      if (!mounted) return;
      final msg = result != null && result.accepted
          ? 'GPS synced (batch ${result.batchId})'
          : widget.locationService.latestPoint != null
              ? 'GPS captured locally (pending upload: ${widget.locationService.pendingPointsCount})'
              : 'No GPS fix available (${widget.locationService.permissionState.name})';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
    } finally {
      if (mounted) setState(() => _syncingGps = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.locationService.activeSession;
    final point = widget.locationService.latestPoint;
    final profile = widget.locationService.activeProfile;
    final permission = widget.locationService.permissionState;

    return Card(
      key: const Key('home_gps_status_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Attendance & Live GPS',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                StatusBadge(
                  label: profile.apiValue,
                  color: widget.isCheckedIn
                      ? AppTheme.completedGreen
                      : AppTheme.textSecondary,
                ),
                if (widget.isCheckedIn)
                  StatusBadge(
                    label: widget.locationService.isSessionConfirmed
                        ? 'SERVER CONFIRMED'
                        : 'PENDING SYNC',
                    color: widget.locationService.isSessionConfirmed
                        ? AppTheme.accentTeal
                        : AppTheme.warningAmber,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              session == null
                  ? 'Session: Not checked in'
                  : 'Session: ${session.sessionId} (${session.status})',
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              point == null
                  ? 'GPS: No fix captured yet (permission: ${permission.name})'
                  : 'GPS: ${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)} '
                      '(±${point.accuracy.toStringAsFixed(0)}m) · '
                      '${point.capturedAt.toUtc().toIso8601String().substring(11, 19)} UTC',
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Buffered GPS points: ${widget.locationService.pendingPointsCount}',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
            if (widget.isCheckedIn) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('home_sync_gps_btn'),
                onPressed: _syncingGps ? null : _syncGpsNow,
                icon: _syncingGps
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 18),
                label: Text(_syncingGps ? 'Syncing GPS...' : 'Sync GPS Now'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
