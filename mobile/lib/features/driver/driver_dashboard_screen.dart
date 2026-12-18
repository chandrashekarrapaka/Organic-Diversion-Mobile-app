import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/break_record.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../services/location/break_management_service.dart';
import '../../services/location/live_tracking_service.dart';
import '../../services/location/location_provider.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/media/photo_service.dart';
import '../../services/sync/offline_sync_service.dart';
import 'stop_detail_screen.dart';

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({
    super.key,
    required this.driverId,
    required this.syncService,
    required this.locationService,
    required this.breakService,
    required this.liveTrackingService,
    this.photoPicker,
    this.navigationLauncher,
  });

  final String driverId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final BreakManagementService breakService;
  final LiveTrackingClientService liveTrackingService;
  final PhotoPickerProvider? photoPicker;
  final StopNavigationLauncher? navigationLauncher;

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  String? _selectedStopId;

  Future<void> _toggleShift(RouteDaySummary route) async {
    if (widget.locationService.activeSession == null) {
      await widget.locationService.checkIn(
        driverId: widget.driverId,
        routeDayId: route.routeDayId,
        vehicleId: route.vehicleNo,
      );
      final sess = widget.locationService.activeSession;
      if (sess != null) {
        await widget.breakService.loadForSession(sess.sessionId);
      }
    } else {
      if (widget.breakService.isOnBreak) {
        await widget.breakService.endBreak();
      }
      await widget.locationService.checkOut();
    }
  }

  Future<void> _showBreakDialog() async {
    BreakType selectedType = BreakType.lunch;
    final notesCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Start Break'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<BreakType>(
                  initialValue: selectedType,
                  decoration: const InputDecoration(labelText: 'Break Type'),
                  items: BreakType.values
                      .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setLocal(() => selectedType = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(labelText: 'Notes (Optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm_start_break_btn'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Start Break'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await widget.breakService.startBreak(
        breakType: selectedType,
        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
      );
    }
  }

  Future<void> _showBreakHistoryDialog() async {
    final history = widget.breakService.history;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Break History'),
        content: SizedBox(
          width: 420,
          child: history.isEmpty
              ? const Text('No breaks recorded in this session.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: history.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final b = history[i];
                    final dur = b.durationSeconds != null
                        ? '${(b.durationSeconds! / 60).floor()}m ${b.durationSeconds! % 60}s'
                        : 'Active';
                    return ListTile(
                      dense: true,
                      title: Text('${b.breakType.label} (${b.status})'),
                      subtitle: Text('Started: ${b.startTime.toLocal().toString().substring(0, 19)}'),
                      trailing: Text(dur, style: const TextStyle(fontWeight: FontWeight.w600)),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final merged = Listenable.merge([
      widget.syncService,
      widget.locationService,
      widget.breakService,
      widget.liveTrackingService,
    ]);

    return ListenableBuilder(
      listenable: merged,
      builder: (context, _) {
        final route = widget.syncService.routeDay;
        if (route == null || route.stops.isEmpty) {
          return EmptyView(
            title: 'No Downloaded Route',
            subtitle: 'Download your assigned Route Day to begin offline execution.',
            icon: Icons.route_outlined,
            action: FilledButton(
              onPressed: () => widget.syncService.downloadRouteDay(widget.driverId),
              child: const Text('Download Route'),
            ),
          );
        }

        final selectedStop = route.stops.firstWhere(
          (s) => s.stopId == _selectedStopId,
          orElse: () => route.stops.first,
        );

        return Column(
          children: [
            OfflineBanner(
              isOffline: widget.syncService.isOffline,
              pendingSyncCount: widget.syncService.pendingCount + widget.syncService.failedCount,
            ),
            _buildPermissionOrTrackingBanner(context),
            _buildLiveTrackingBanner(context),
            if (widget.syncService.versionUpdateNotice != null)
              Container(
                width: double.infinity,
                color: const Color(0xFFE8F5E9),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  widget.syncService.versionUpdateNotice!,
                  style: const TextStyle(color: AppTheme.primaryGreen, fontWeight: FontWeight.w600),
                ),
              ),
            _buildShiftHeader(context, route),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 760) {
                    return Row(
                      children: [
                        SizedBox(width: 380, child: _buildStopList(route, selectedStop, pushOnTap: false)),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: StopDetailPanel(
                            driverId: widget.driverId,
                            stop: selectedStop,
                            syncService: widget.syncService,
                            locationService: widget.locationService,
                            photoPicker: widget.photoPicker,
                            navigationLauncher: widget.navigationLauncher,
                          ),
                        ),
                      ],
                    );
                  }
                  return _buildStopList(route, selectedStop, pushOnTap: true);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPermissionOrTrackingBanner(BuildContext context) {
    final perm = widget.locationService.permissionState;
    if (perm != LocationAccessState.granted) {
      final msg = perm == LocationAccessState.serviceDisabled
          ? 'Location services are disabled. Enable device GPS to track routes.'
          : 'Location permission is ${perm.name}. Grant location access in device settings.';
      return Container(
        width: double.infinity,
        color: const Color(0xFFFFEBEE),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.location_off, color: AppTheme.dangerRed, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(msg, style: const TextStyle(color: AppTheme.dangerRed, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
    }

    if (widget.locationService.isTracking) {
      final profile = widget.locationService.activeProfile.label;
      final interval = widget.locationService.activeCaptureIntervalSeconds;
      final buffered = widget.locationService.pendingPointsCount;
      return Container(
        width: double.infinity,
        color: const Color(0xFFE0F2F1),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
        child: Row(
          children: [
            const Icon(Icons.gps_fixed, color: AppTheme.accentTeal, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'GPS Tracking Active • $profile (${interval}s capture) • $buffered buffered point(s)',
                style: const TextStyle(color: AppTheme.accentTeal, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildLiveTrackingBanner(BuildContext context) {
    final req = widget.liveTrackingService.currentRequest;
    if (req == null ||
        req.status == LiveTrackingStatus.completed ||
        req.status == LiveTrackingStatus.expired ||
        req.status == LiveTrackingStatus.failed) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF8E1),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Icon(Icons.sensors, color: AppTheme.warningAmber, size: 18),
          Text(
            'Dispatcher Live Tracking (${req.durationMinutes}m) — Status: ${req.status.apiValue}',
            style: const TextStyle(color: Color(0xFFE65100), fontWeight: FontWeight.w600),
          ),
          if (req.status == LiveTrackingStatus.requested)
            OutlinedButton(
              key: const Key('live_ack_btn'),
              onPressed: () => widget.liveTrackingService.acknowledge(),
              child: const Text('Acknowledge'),
            ),
          if (req.status == LiveTrackingStatus.requested || req.status == LiveTrackingStatus.acknowledged)
            FilledButton(
              key: const Key('live_activate_btn'),
              onPressed: () => widget.liveTrackingService.activate(),
              child: const Text('Activate Live'),
            ),
          if (req.status == LiveTrackingStatus.active)
            OutlinedButton(
              key: const Key('live_complete_btn'),
              onPressed: () => widget.liveTrackingService.complete(),
              child: const Text('Complete Live'),
            ),
        ],
      ),
    );
  }

  Widget _buildShiftHeader(BuildContext context, RouteDaySummary route) {
    final checkedIn = widget.locationService.activeSession != null;
    final onBreak = widget.breakService.isOnBreak;
    final activeBreak = widget.breakService.activeBreak;
    final downloadedStr = route.downloadedAt != null
        ? route.downloadedAt!.toLocal().toString().substring(0, 19)
        : 'Unknown';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      color: Colors.white,
      child: Wrap(
        spacing: 14,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${route.routeNo} — ${route.routeName} (v${route.routeVersion})',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                'Date: ${route.serviceDate} • Vehicle: ${route.vehicleNo} • '
                '${route.completedCount} done, ${route.deferredCount} deferred, ${route.remainingCount} remaining • '
                'Downloaded: $downloadedStr',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: 360,
                child: LinearProgressIndicator(
                  value: route.progressFraction,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusBadge(
                label: onBreak ? 'ON BREAK (${activeBreak?.breakType.label ?? ''})' : (checkedIn ? 'SHIFT ACTIVE' : 'READY'),
                color: onBreak ? AppTheme.warningAmber : (checkedIn ? AppTheme.primaryGreen : Colors.blueGrey),
              ),
              FilledButton.icon(
                key: const Key('driver_checkin_btn'),
                onPressed: () => _toggleShift(route),
                icon: Icon(checkedIn ? Icons.stop_circle_outlined : Icons.play_arrow_rounded),
                label: Text(checkedIn ? 'Check Out' : 'Check In'),
              ),
              OutlinedButton.icon(
                key: const Key('driver_break_btn'),
                onPressed: checkedIn
                    ? () => onBreak ? widget.breakService.endBreak() : _showBreakDialog()
                    : null,
                icon: const Icon(Icons.coffee_outlined),
                label: Text(onBreak ? 'End Break' : 'Start Break'),
              ),
              if (checkedIn)
                TextButton(
                  onPressed: _showBreakHistoryDialog,
                  child: const Text('Breaks'),
                ),
              OutlinedButton.icon(
                key: const Key('driver_download_route_btn'),
                onPressed: widget.syncService.isOffline
                    ? null
                    : () => widget.syncService.downloadRouteDay(widget.driverId),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Refresh Route'),
              ),
              if (route.isDriverRouteComplete && checkedIn)
                FilledButton.tonalIcon(
                  key: const Key('driver_complete_route_btn'),
                  onPressed: () => widget.syncService.recordDriverRouteComplete(widget.driverId),
                  icon: const Icon(Icons.flag_outlined),
                  label: const Text('Submit Driver Route'),
                ),
              FilterChip(
                key: const Key('driver_offline_toggle'),
                label: const Text('Simulate Offline'),
                selected: widget.syncService.isOffline,
                onSelected: (v) {
                  widget.syncService.setOffline(v, driverId: widget.driverId);
                  widget.locationService.setOffline(v, driverId: widget.driverId);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStopList(RouteDaySummary route, RouteStopItem selectedStop, {required bool pushOnTap}) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: route.stops.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final stop = route.stops[index];
        final isSelected = selectedStop.stopId == stop.stopId;
        final statusColor = _statusColor(stop.status);

        return Card(
          color: isSelected ? AppTheme.primaryGreen.withValues(alpha: 0.06) : Colors.white,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: CircleAvatar(
              backgroundColor: statusColor.withValues(alpha: 0.14),
              child: Text(
                '${stop.sequenceNo}',
                style: TextStyle(color: statusColor, fontWeight: FontWeight.w700),
              ),
            ),
            title: Text(stop.customerName, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${stop.siteName}\n${stop.containerSummary} • ${stop.material}'),
            isThreeLine: true,
            trailing: StatusBadge(label: stop.status.label, color: statusColor),
            onTap: () {
              setState(() => _selectedStopId = stop.stopId);
              if (pushOnTap) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: Text('Stop #${stop.sequenceNo}')),
                      body: StopDetailPanel(
                        driverId: widget.driverId,
                        stop: stop,
                        syncService: widget.syncService,
                        locationService: widget.locationService,
                        photoPicker: widget.photoPicker,
                        navigationLauncher: widget.navigationLauncher,
                      ),
                    ),
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }

  Color _statusColor(StopStatus status) {
    switch (status) {
      case StopStatus.completed:
        return AppTheme.primaryGreen;
      case StopStatus.partiallyCompleted:
      case StopStatus.deferred:
        return AppTheme.warningAmber;
      case StopStatus.enRoute:
      case StopStatus.arrived:
        return AppTheme.accentTeal;
      case StopStatus.assigned:
        return Colors.blueGrey;
    }
  }
}
