import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/metric_card.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/sync_event.dart';
import '../../services/sync/offline_sync_service.dart';

class SyncCentreScreen extends StatelessWidget {
  const SyncCentreScreen({
    super.key,
    required this.driverId,
    required this.syncService,
  });

  final String driverId;
  final OfflineSyncService syncService;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: syncService,
      builder: (context, _) {
        final events = syncService.outbox.reversed.toList();
        final lastSync = syncService.lastSuccessfulSyncAt;

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sync Centre',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      lastSync != null
                          ? 'Last successful sync: ${lastSync.toLocal().toString().substring(0, 19)}'
                          : 'No completed sync yet in this session',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.grey.shade700),
                    ),
                  ],
                ),
                FilledButton.icon(
                  key: const Key('sync_retry_all_btn'),
                  onPressed: syncService.isOffline || syncService.isSyncing
                      ? null
                      : () => syncService.syncPendingEvents(driverId, forceRetryFailed: true),
                  icon: const Icon(Icons.sync),
                  label: Text(syncService.isSyncing ? 'Syncing...' : 'Sync / Retry Now'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: 220,
                  child: MetricCard(
                    title: 'Pending',
                    value: '${syncService.pendingCount}',
                    icon: Icons.hourglass_top,
                    accentColor: AppTheme.warningAmber,
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: MetricCard(
                    title: 'Synced',
                    value: '${syncService.syncedCount}',
                    icon: Icons.check_circle_outline,
                    accentColor: AppTheme.primaryGreen,
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: MetricCard(
                    title: 'Failed',
                    value: '${syncService.failedCount}',
                    icon: Icons.error_outline,
                    accentColor: AppTheme.dangerRed,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (events.isEmpty)
              const EmptyView(
                title: 'Outbox is Empty',
                subtitle: 'Offline stop arrivals, completions, and issues will appear here.',
                icon: Icons.cloud_done_outlined,
              )
            else
              ...events.map((evt) {
                final color = _statusColor(evt.status);
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: Icon(_statusIcon(evt.status), color: color),
                    title: Text('${evt.eventType.label} • Stop ${evt.routeStopId}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Event ID: ${evt.eventId} • Retries: ${evt.retryCount}'),
                        if (evt.creatorRecordId != null && evt.creatorRecordId!.isNotEmpty)
                          Text('Creator ID: ${evt.creatorRecordId}'),
                        if (evt.lastError != null && evt.lastError!.isNotEmpty)
                          Text(
                            'Error: ${evt.lastError}',
                            style: const TextStyle(color: AppTheme.dangerRed),
                          ),
                      ],
                    ),
                    trailing: StatusBadge(label: evt.status.label, color: color),
                  ),
                );
              }),
          ],
        );
      },
    );
  }

  Color _statusColor(SyncOutboxStatus status) {
    switch (status) {
      case SyncOutboxStatus.synced:
        return AppTheme.primaryGreen;
      case SyncOutboxStatus.failed:
        return AppTheme.dangerRed;
      case SyncOutboxStatus.syncing:
        return AppTheme.accentTeal;
      case SyncOutboxStatus.pending:
        return AppTheme.warningAmber;
    }
  }

  IconData _statusIcon(SyncOutboxStatus status) {
    switch (status) {
      case SyncOutboxStatus.synced:
        return Icons.check_circle;
      case SyncOutboxStatus.failed:
        return Icons.error;
      case SyncOutboxStatus.syncing:
        return Icons.sync;
      case SyncOutboxStatus.pending:
        return Icons.schedule;
    }
  }
}
