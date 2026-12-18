import 'package:flutter/material.dart';
import '../../core/platform/local_file_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/gps_point.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/media/photo_service.dart';
import '../../services/sync/offline_sync_service.dart';

class _IssueCategoryOption {
  const _IssueCategoryOption({
    required this.label,
    required this.apiValue,
    required this.icon,
  });

  final String label;
  final String apiValue;
  final IconData icon;
}

/// MVP Screen 4: Report Issue (mapped cleanly to Catalyst ISSUE_CREATE enums)
class IssueReportScreen extends StatefulWidget {
  const IssueReportScreen({
    super.key,
    required this.driverId,
    required this.syncService,
    required this.locationService,
    this.initialStopId,
    this.photoPicker,
  });

  final String driverId;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final String? initialStopId;
  final PhotoPickerProvider? photoPicker;

  @override
  State<IssueReportScreen> createState() => _IssueReportScreenState();
}

class _IssueReportScreenState extends State<IssueReportScreen> {
  static const List<_IssueCategoryOption> _categories = [
    _IssueCategoryOption(
      label: 'Contaminated load',
      apiValue: 'Contamination',
      icon: Icons.warning_amber_outlined,
    ),
    _IssueCategoryOption(
      label: 'Bins not out',
      apiValue: 'Not Present',
      icon: Icons.delete_outline,
    ),
    _IssueCategoryOption(
      label: 'No access',
      apiValue: 'Access',
      icon: Icons.lock_outline,
    ),
    _IssueCategoryOption(
      label: 'Frozen material',
      apiValue: 'Equipment',
      icon: Icons.ac_unit_outlined,
    ),
    _IssueCategoryOption(
      label: 'Overflow',
      apiValue: 'Other',
      icon: Icons.layers_outlined,
    ),
    _IssueCategoryOption(
      label: 'Other',
      apiValue: 'Other',
      icon: Icons.more_horiz,
    ),
  ];

  final _descriptionController = TextEditingController();
  int _selectedCategoryIndex = 0;
  String? _selectedStopId;
  bool _leftBehind = false;
  bool _submitting = false;
  PickedPhotoResult? _attachedPhoto;
  GpsPoint? _gpsReading;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    final stops = widget.syncService.routeDay?.stops ?? [];
    if (widget.initialStopId != null && stops.any((s) => s.stopId == widget.initialStopId)) {
      _selectedStopId = widget.initialStopId;
    } else if (stops.isNotEmpty) {
      _selectedStopId = stops.first.stopId;
    }
    _gpsReading = widget.locationService.latestPoint;
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picker = widget.photoPicker ?? ImagePickerPhotoProvider();
    final photo = await picker.pickPhoto(fromCamera: true);
    if (!mounted || photo == null) return;
    setState(() => _attachedPhoto = photo);
  }

  Future<void> _submit(RouteStopItem stop) async {
    final category = _categories[_selectedCategoryIndex];
    final rawDesc = _descriptionController.text.trim();
    final desc = rawDesc.isEmpty ? category.label : '[${category.label}] $rawDesc';

    setState(() {
      _submitting = true;
      _statusMessage = null;
    });

    try {
      final reading = _gpsReading ?? widget.locationService.latestPoint;
      final issueId = await widget.syncService.reportIssue(
        driverId: widget.driverId,
        stop: stop,
        issueType: category.apiValue,
        description: desc,
        leftBehind: _leftBehind,
        latitude: reading?.latitude,
        longitude: reading?.longitude,
        accuracyMeters: reading?.accuracy,
        sessionId: widget.locationService.activeSession?.sessionId,
      );
      if (_attachedPhoto != null) {
        await widget.syncService.queueStopPhoto(
          driverId: widget.driverId,
          stop: stop,
          issueId: issueId,
          photo: _attachedPhoto!,
        );
      }
      if (!mounted) return;
      _descriptionController.clear();
      setState(() {
        _attachedPhoto = null;
        _leftBehind = false;
        _statusMessage = widget.syncService.isOffline
            ? 'Pending Sync — issue saved offline ($issueId).'
            : 'Issue submitted ($issueId).';
      });
      if (widget.initialStopId != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_statusMessage!)),
        );
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report issue')),
      body: ListenableBuilder(
        listenable: widget.syncService,
        builder: (context, _) {
          final stops = widget.syncService.routeDay?.stops ?? [];
          if (stops.isEmpty) {
            return const Center(
              child: Text('Download a route before reporting a stop issue.'),
            );
          }
          final selectedStop = stops.firstWhere(
            (s) => s.stopId == _selectedStopId,
            orElse: () => stops.first,
          );
          final issueEvents = widget.syncService.outbox
              .where((e) => e.eventType == SyncEventType.issueCreate)
              .toList();

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Stop Context Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Stop context',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: selectedStop.stopId,
                        decoration: const InputDecoration(labelText: 'Customer / Site Stop'),
                        items: stops
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.stopId,
                                child: Text(
                                  '#${s.sequenceNo} · ${s.customerName} — ${s.siteName}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedStopId = v);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // What happened? 6-Card Grid matching MVP Screenshot 4
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'What happened?',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final cols = constraints.maxWidth >= 600 ? 3 : 2;
                          final width = (constraints.maxWidth - (cols - 1) * 10) / cols;
                          return Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (var i = 0; i < _categories.length; i++)
                                SizedBox(
                                  width: width,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => setState(() => _selectedCategoryIndex = i),
                                    child: Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: _selectedCategoryIndex == i
                                            ? AppTheme.primaryGreen.withValues(alpha: 0.08)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _selectedCategoryIndex == i
                                              ? AppTheme.primaryGreen
                                              : AppTheme.borderSubtle,
                                          width: _selectedCategoryIndex == i ? 1.8 : 1,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            _categories[i].icon,
                                            size: 18,
                                            color: _selectedCategoryIndex == i
                                                ? AppTheme.primaryGreen
                                                : AppTheme.textSecondary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              _categories[i].label,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: _selectedCategoryIndex == i
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      SwitchListTile(
                        value: _leftBehind,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Load left behind'),
                        subtitle: const Text('Check if containers could not be collected'),
                        onChanged: (v) => setState(() => _leftBehind = v),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _descriptionController,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Driver notes / description',
                          hintText: 'Add details for dispatch...',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            _gpsReading != null ? Icons.gps_fixed : Icons.gps_off,
                            size: 16,
                            color: _gpsReading != null ? AppTheme.primaryGreen : AppTheme.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _gpsReading != null
                                  ? 'GPS: ${_gpsReading!.latitude.toStringAsFixed(6)}, ${_gpsReading!.longitude.toStringAsFixed(6)}'
                                  : 'GPS unavailable — submitting without fabricated coordinates',
                              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _pickPhoto,
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: Text(_attachedPhoto == null ? 'Add a photo' : 'Replace photo'),
                          ),
                          if (_attachedPhoto != null) ...[
                            Chip(
                              label: Text('Photo (${(_attachedPhoto!.sizeBytes / 1024).ceil()} KB)'),
                              onDeleted: () => setState(() => _attachedPhoto = null),
                            ),
                            if (localFileExists(_attachedPhoto!.localPath))
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: buildLocalPhotoPreview(
                                  _attachedPhoto!.localPath,
                                  width: 52,
                                  height: 52,
                                  fit: BoxFit.cover,
                                ),
                              ),
                          ],
                        ],
                      ),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _statusMessage!,
                          style: const TextStyle(
                            color: AppTheme.primaryGreen,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _submitting ? null : () => _submit(selectedStop),
                          icon: _submitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.check),
                          label: const Text('Submit & continue'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (issueEvents.isNotEmpty) ...[
                const SizedBox(height: 14),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Reported Issues Sync Status',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        ...issueEvents.map(
                          (evt) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.report_problem_outlined, color: AppTheme.dangerRed),
                            title: Text('Stop ${evt.routeStopId} · ${evt.eventId}'),
                            subtitle: Text(evt.lastError ?? evt.createdAt.toLocal().toString()),
                            trailing: StatusBadge(
                              label: evt.status == SyncOutboxStatus.synced
                                  ? 'Synced'
                                  : evt.status == SyncOutboxStatus.failed
                                      ? 'Failed — retry'
                                      : 'Pending sync',
                              color: evt.status == SyncOutboxStatus.synced
                                  ? AppTheme.completedGreen
                                  : evt.status == SyncOutboxStatus.failed
                                      ? AppTheme.dangerRed
                                      : AppTheme.warningAmber,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
