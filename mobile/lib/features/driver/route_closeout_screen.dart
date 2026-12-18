import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/metric_card.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/sync/offline_sync_service.dart';

class RouteCloseoutScreen extends StatelessWidget {
  const RouteCloseoutScreen({
    super.key,
    required this.driverId,
    required this.syncService,
    required this.locationService,
    required this.onOpenSyncCentre,
    required this.onAttemptCheckoutAndSignOut,
  });

  final String driverId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final VoidCallback onOpenSyncCentre;
  final Future<void> Function() onAttemptCheckoutAndSignOut;

  Future<void> _confirmEndRoute(BuildContext context) async {
    final route = syncService.routeDay;
    if (route == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End Route & Driver Checkout'),
        content: Text(
          'This marks your driver route (${route.routeName}) complete locally/in outbox '
          'and ends your active GPS shift. Office closeout remains separate in Creator.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm End Route'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await syncService.recordDriverRouteComplete(driverId);
    if (locationService.activeSession != null) {
      await locationService.checkOut();
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Driver route completion recorded in outbox.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([syncService, locationService]),
      builder: (context, _) {
        final route = syncService.routeDay;
        if (route == null) {
          return const EmptyView(
            title: 'No Route to Close Out',
            subtitle: 'Download an assigned route first.',
            icon: Icons.assignment_outlined,
          );
        }

        final issueEvents = syncService.outbox
            .where((e) => e.eventType == SyncEventType.issueCreate)
            .toList();
        final issuesCount = issueEvents.length;
        final partialCount = route.stops.where((s) => s.status == StopStatus.partiallyCompleted).length;
        final pendingStopsCount = route.stops.where((s) =>
            s.status == StopStatus.assigned ||
            s.status == StopStatus.enRoute ||
            s.status == StopStatus.arrived).length;
        final unsyncedCount = syncService.pendingCount + syncService.failedCount;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Route Closeout Summary',
                                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryNavy,
                                    ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${route.routeName} · Vehicle ${route.vehicleNo} · ${route.serviceDate}',
                                style: const TextStyle(color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        StatusBadge(
                          label: route.routeStatus,
                          color: AppTheme.primaryNavy,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    LinearProgressIndicator(
                      value: route.progressFraction,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(999),
                      backgroundColor: const Color(0xFFE2E8F0),
                      color: AppTheme.completedGreen,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 780 ? 3 : 2;
                final width = (constraints.maxWidth - (cols - 1) * 12) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Total Stops',
                        value: '${route.stops.length}',
                        icon: Icons.format_list_numbered,
                        accentColor: AppTheme.primaryNavy,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Completed',
                        value: '${route.completedCount}',
                        icon: Icons.check_circle_outline,
                        accentColor: AppTheme.completedGreen,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Partial',
                        value: '$partialCount',
                        icon: Icons.timelapse,
                        accentColor: AppTheme.warningAmber,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Deferred',
                        value: '${route.deferredCount}',
                        icon: Icons.pause_circle_outline,
                        accentColor: AppTheme.dangerRed,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Pending Stops',
                        value: '$pendingStopsCount',
                        icon: Icons.pending_actions_outlined,
                        accentColor: AppTheme.primaryNavy,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Issues Reported',
                        value: '$issuesCount',
                        icon: Icons.report_problem_outlined,
                        accentColor: AppTheme.dangerRed,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: MetricCard(
                        title: 'Pending Sync',
                        value: '$unsyncedCount',
                        icon: Icons.sync,
                        accentColor: unsyncedCount == 0 ? AppTheme.completedGreen : AppTheme.warningAmber,
                      ),
                    ),
                  ],
                );
              },
            ),
            if (issueEvents.isNotEmpty) ...[
              const SizedBox(height: 16),
              Card(
                key: const Key('closeout_issues_card'),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reported Issues (${issueEvents.length})',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      ...issueEvents.map((e) {
                        Map<String, dynamic> decoded = const {};
                        try {
                          decoded = jsonDecode(e.payloadJson) as Map<String, dynamic>;
                        } catch (_) {}
                        final issueType = decoded['issue_type']?.toString() ?? 'Issue';
                        final desc = decoded['description']?.toString() ?? '';
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.report_problem_outlined, color: AppTheme.dangerRed),
                          title: Text('$issueType · Stop ${e.routeStopId}'),
                          subtitle: Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: StatusBadge(label: e.status.label, color: AppTheme.primaryGreen),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const Key('closeout_end_route_btn'),
                      onPressed: () => _confirmEndRoute(context),
                      icon: const Icon(Icons.flag_outlined),
                      label: const Text('End Route / Driver Checkout'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: onOpenSyncCentre,
                      icon: const Icon(Icons.sync),
                      label: Text('Open Sync Centre ($unsyncedCount pending)'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: onAttemptCheckoutAndSignOut,
                      icon: const Icon(Icons.logout),
                      label: const Text('Sign Out'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
