import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/break_record.dart';
import '../../services/location/break_management_service.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/sync/offline_sync_service.dart';

class BreakTrackingScreen extends StatefulWidget {
  const BreakTrackingScreen({
    super.key,
    required this.driverId,
    required this.breakService,
    required this.locationService,
    required this.syncService,
  });

  final String driverId;
  final BreakManagementService breakService;
  final LocationTrackingService locationService;
  final OfflineSyncService syncService;

  @override
  State<BreakTrackingScreen> createState() => _BreakTrackingScreenState();
}

class _BreakTrackingScreenState extends State<BreakTrackingScreen> {
  BreakType _selectedType = BreakType.lunch;
  final _notesController = TextEditingController();
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.breakService.isOnBreak) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _notesController.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _startBreak() async {
    if (widget.locationService.activeSession == null) {
      final route = widget.syncService.routeDay;
      if (route != null) {
        await widget.locationService.checkIn(
          driverId: widget.driverId,
          routeDayId: route.routeDayId,
          vehicleId: route.vehicleNo,
        );
        final sess = widget.locationService.activeSession;
        if (sess != null) {
          await widget.breakService.loadForSession(sess.sessionId);
        }
      }
    }
    await widget.breakService.startBreak(
      breakType: _selectedType,
      notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
    );
    _notesController.clear();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.breakService,
        widget.locationService,
        widget.syncService,
      ]),
      builder: (context, _) {
        final activeBreak = widget.breakService.activeBreak;
        final isOnBreak = widget.breakService.isOnBreak;
        final duration = activeBreak != null
            ? DateTime.now().toUtc().difference(activeBreak.startTime.toUtc())
            : Duration.zero;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Break Control Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Driver Break Management',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                        StatusBadge(
                          label: isOnBreak ? 'ON BREAK' : 'WORKING',
                          color: isOnBreak ? AppTheme.warningAmber : AppTheme.completedGreen,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (isOnBreak && activeBreak != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.warningAmber.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.warningAmber.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '${activeBreak.breakType.label} Break Active',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.warningAmber,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _formatDuration(duration),
                              style: const TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryNavy,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => widget.breakService.endBreak(),
                          style: FilledButton.styleFrom(backgroundColor: AppTheme.accentTeal),
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: const Text('End Break & Resume Route'),
                        ),
                      ),
                    ] else ...[
                      DropdownButtonFormField<BreakType>(
                        initialValue: _selectedType,
                        decoration: const InputDecoration(labelText: 'Break Reason'),
                        items: BreakType.values
                            .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedType = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _notesController,
                        decoration: const InputDecoration(
                          labelText: 'Notes (Optional)',
                          hintText: 'Rest area or fuel station details',
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _startBreak,
                          style: FilledButton.styleFrom(backgroundColor: AppTheme.warningAmber),
                          icon: const Icon(Icons.coffee_outlined),
                          label: const Text('Start Break'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // GPS Tracking & Connectivity Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'GPS Tracking & Connectivity',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 12),
                    _InfoRow(
                      label: 'Tracking Profile',
                      value: widget.locationService.activeProfile.name,
                    ),
                    _InfoRow(
                      label: 'Shift Session',
                      value: widget.locationService.activeSession?.sessionId ?? 'Not Checked In',
                    ),
                    _InfoRow(
                      label: 'Buffered GPS Points',
                      value: '${widget.locationService.pendingPointsCount}',
                    ),
                    _InfoRow(
                      label: 'Connectivity',
                      value: widget.syncService.isOffline ? 'Offline (Local SQLite)' : 'Online',
                    ),
                    _InfoRow(
                      label: 'Outbox Sync',
                      value: '${widget.syncService.pendingCount} pending · ${widget.syncService.failedCount} failed',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Break History
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Break History',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    if (widget.breakService.history.isEmpty)
                      const Text(
                        'No breaks recorded during this shift.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      )
                    else
                      ...widget.breakService.history.map(
                        (b) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.history, color: AppTheme.primaryNavy),
                          title: Text(b.breakType.label),
                          subtitle: Text(
                            b.endTime == null
                                ? 'Started ${b.startTime.toLocal()}'
                                : 'Duration: ${b.durationSeconds}s',
                          ),
                          trailing: StatusBadge(
                            label: b.endTime == null ? 'ACTIVE' : 'ENDED',
                            color: b.endTime == null ? AppTheme.warningAmber : AppTheme.completedGreen,
                          ),
                        ),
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

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w500)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primaryNavy)),
        ],
      ),
    );
  }
}
