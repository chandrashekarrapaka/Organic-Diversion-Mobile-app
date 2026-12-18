import '../../core/platform/local_file_helper.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/route_stop.dart';
import '../../models/stop_photo.dart';
import '../../models/sync_event.dart';
import '../../services/location/location_provider.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/media/photo_service.dart';
import '../../services/sync/offline_sync_service.dart';
import 'issue_report_screen.dart';

class StopDetailPanel extends StatefulWidget {
  const StopDetailPanel({
    super.key,
    required this.driverId,
    required this.stop,
    required this.syncService,
    required this.locationService,
    this.totalStops,
    this.onStopResolved,
    PhotoPickerProvider? photoPicker,
    StopNavigationLauncher? navigationLauncher,
  })  : _photoPicker = photoPicker,
        _navigationLauncher = navigationLauncher;

  final String driverId;
  final RouteStopItem stop;
  final int? totalStops;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final VoidCallback? onStopResolved;
  final PhotoPickerProvider? _photoPicker;
  final StopNavigationLauncher? _navigationLauncher;

  @override
  State<StopDetailPanel> createState() => _StopDetailPanelState();
}

class _StopDetailPanelState extends State<StopDetailPanel> {
  late final PhotoPickerProvider _photoPicker = widget._photoPicker ?? ImagePickerPhotoProvider();
  late final StopNavigationLauncher _navigationLauncher = widget._navigationLauncher ?? launchNativeStopNavigation;

  List<LocalIssueRecord> _issues = const [];
  List<StopPhotoAttachment> _photos = const [];
  List<StopExecutionHistoryEntry> _history = const [];
  bool _serviceStarted = false;
  late final TextEditingController _inlineQtyCtrl = TextEditingController(
    text: widget.syncService.getStopDraft(widget.stop.stopId)?.qty ??
        '${widget.stop.actualQuantity ?? widget.stop.plannedQuantity}',
  );
  late final TextEditingController _inlineNotesCtrl = TextEditingController(
    text: widget.syncService.getStopDraft(widget.stop.stopId)?.notes ??
        (widget.stop.driverNotes ?? ''),
  );

  void _saveDraft() {
    widget.syncService.saveStopDraft(
      widget.stop.stopId,
      qty: _inlineQtyCtrl.text,
      notes: _inlineNotesCtrl.text,
    );
  }

  @override
  void dispose() {
    _inlineQtyCtrl.removeListener(_saveDraft);
    _inlineNotesCtrl.removeListener(_saveDraft);
    _inlineQtyCtrl.dispose();
    _inlineNotesCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _inlineQtyCtrl.addListener(_saveDraft);
    _inlineNotesCtrl.addListener(_saveDraft);
    _loadStopArtifacts();
  }

  @override
  void didUpdateWidget(covariant StopDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stop.stopId != widget.stop.stopId || oldWidget.stop.status != widget.stop.status) {
      if (oldWidget.stop.stopId != widget.stop.stopId) {
        _serviceStarted = false;
        final draft = widget.syncService.getStopDraft(widget.stop.stopId);
        _inlineQtyCtrl.text = draft?.qty ?? '${widget.stop.actualQuantity ?? widget.stop.plannedQuantity}';
        _inlineNotesCtrl.text = draft?.notes ?? (widget.stop.driverNotes ?? '');
      }
      _loadStopArtifacts();
    }
  }

  Future<void> _loadStopArtifacts() async {
    final issues = await widget.syncService.listIssuesForStop(widget.stop.stopId);
    final photos = await widget.syncService.listPhotosForStop(widget.stop.stopId);
    final history = await widget.syncService.listHistoryForStop(widget.stop.stopId);
    if (!mounted) return;
    setState(() {
      _issues = issues;
      _photos = photos;
      _history = history;
    });
  }

  Future<void> _handleArrival() async {
    final point = await widget.locationService.capturePointOnce();
    final sessionId = widget.locationService.activeSession?.sessionId;

    if (point == null) {
      if (!mounted) return;
      final reason = widget.locationService.permissionState == LocationAccessState.serviceDisabled
          ? 'Location services disabled'
          : 'GPS permission unavailable';
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('GPS Unavailable'),
          content: Text(
            '$reason. Arrival will be recorded without coordinates (no coordinates will be fabricated). Continue?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm_arrival_no_gps_btn'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Record Without GPS'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
      await widget.syncService.recordStopArrival(
        driverId: widget.driverId,
        stop: widget.stop,
        sessionId: sessionId,
        gpsUnavailableReason: reason,
      );
      await _loadStopArtifacts();
      return;
    }

    final threshold = widget.locationService.currentConfig.gpsAccuracyThresholdMeters;
    if (point.accuracy > threshold && mounted) {
      final proceedPoor = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Low GPS Accuracy'),
          content: Text(
            'Current GPS accuracy is ±${point.accuracy.toStringAsFixed(1)}m '
            '(threshold: ${threshold}m). You can record this measured reading or cancel to retry.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Retry Later')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use Measured GPS'),
            ),
          ],
        ),
      );
      if (proceedPoor != true) return;
    }

    await widget.syncService.recordStopArrival(
      driverId: widget.driverId,
      stop: widget.stop,
      latitude: point.latitude,
      longitude: point.longitude,
      accuracyMeters: point.accuracy,
      sessionId: sessionId,
    );
    await _loadStopArtifacts();
  }

  Future<void> _handleNavigate() async {
    final launched = await _navigationLauncher(widget.stop);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open external maps application.')),
      );
    }
  }

  Future<void> _showCollectionDialog({required bool partial}) async {
    final stop = widget.stop;
    final qtyCtrl = TextEditingController(
      text: '${stop.actualQuantity ?? (partial ? (stop.plannedQuantity > 1 ? stop.plannedQuantity - 1 : 0) : stop.plannedQuantity)}',
    );
    final notPresentCtrl = TextEditingController(text: '${stop.notPresentQuantity ?? 0}');
    final leftBehindCtrl = TextEditingController(text: '${stop.leftBehindQuantity ?? 0}');
    final weightCtrl = TextEditingController(
      text: stop.actualWeightLb != null ? stop.actualWeightLb!.toStringAsFixed(1) : '',
    );
    final notesCtrl = TextEditingController(text: stop.driverNotes ?? '');
    String? errorMsg;
    String? warningMsg;

    final result = await showDialog<StopQuantityValidationResult>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(partial ? 'Partial Completion — Stop #${stop.sequenceNo}' : 'Complete Stop #${stop.sequenceNo}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Planned: ${stop.plannedQuantity} (${stop.containerSummary})'),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('complete_qty_field'),
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Actual Collected Quantity *'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('complete_not_present_field'),
                          controller: notPresentCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Not-Present Qty'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          key: const Key('complete_left_behind_field'),
                          controller: leftBehindCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Left-Behind Qty'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('complete_weight_field'),
                    controller: weightCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Actual Collected Weight (LB, Optional)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('complete_notes_field'),
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Driver Notes'),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(errorMsg!, style: const TextStyle(color: AppTheme.dangerRed, fontWeight: FontWeight.w600)),
                  ],
                  if (warningMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(warningMsg!, style: const TextStyle(color: AppTheme.warningAmber)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm_complete_btn'),
              onPressed: () {
                final validated = validateStopQuantities(
                  plannedQuantity: stop.plannedQuantity,
                  partial: partial,
                  actualQuantityText: qtyCtrl.text,
                  notPresentQuantityText: notPresentCtrl.text,
                  leftBehindQuantityText: leftBehindCtrl.text,
                  actualWeightText: weightCtrl.text,
                );
                if (!validated.isValid) {
                  setLocal(() {
                    errorMsg = validated.errorMessage;
                    warningMsg = null;
                  });
                  return;
                }
                Navigator.pop(ctx, validated);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (result != null) {
      await widget.syncService.recordStopCompletion(
        driverId: widget.driverId,
        stop: stop,
        partial: partial,
        actualQuantity: result.actualQuantity,
        notPresentQuantity: result.notPresentQuantity,
        leftBehindQuantity: result.leftBehindQuantity,
        actualWeightLb: result.actualWeightLb,
        notes: notesCtrl.text.trim(),
        sessionId: widget.locationService.activeSession?.sessionId,
      );
      await _loadStopArtifacts();
      if (mounted) widget.onStopResolved?.call();
    }
  }

  Future<void> _showDeferDialog() async {
    String reason = 'Customer Closed';
    final notesCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Defer Stop #${widget.stop.sequenceNo}'),
          content: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  key: const Key('defer_reason_dropdown'),
                  initialValue: reason,
                  decoration: const InputDecoration(labelText: 'Defer Reason'),
                  items: const [
                    'Customer Closed',
                    'Blocked Access',
                    'Containers Not Out',
                    'Truck Capacity Full',
                    'Weather / Safety',
                    'Other',
                  ].map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) {
                    if (v != null) setLocal(() => reason = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('defer_notes_field'),
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Driver Notes (Optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm_defer_btn'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Defer Stop'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await widget.syncService.recordStopDefer(
        driverId: widget.driverId,
        stop: widget.stop,
        reason: reason,
        notes: notesCtrl.text.trim(),
        sessionId: widget.locationService.activeSession?.sessionId,
      );
      await _loadStopArtifacts();
      if (mounted) widget.onStopResolved?.call();
    }
  }

  Future<void> _showIssueDialog() async {
    String issueType = 'Contamination';
    final descCtrl = TextEditingController();
    bool leftBehind = false;
    final List<PickedPhotoResult> stagedPhotos = [];
    String? errorText;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Report Issue — Stop #${widget.stop.sequenceNo}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: issueType,
                    decoration: const InputDecoration(labelText: 'Issue Type'),
                    items: const ['Contamination', 'Access', 'Not Present', 'Equipment', 'Other']
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setLocal(() => issueType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('issue_desc_field'),
                    controller: descCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Issue Notes / Description *'),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const Key('issue_left_behind_chk'),
                    value: leftBehind,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Container Left Behind'),
                    onChanged: (v) => setLocal(() => leftBehind = v ?? false),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('issue_camera_btn'),
                        onPressed: () async {
                          final picked = await _photoPicker.pickPhoto(fromCamera: true);
                          if (picked != null) {
                            setLocal(() => stagedPhotos.add(picked));
                          }
                        },
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('Take Photo'),
                      ),
                    ],
                  ),
                  if (stagedPhotos.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: stagedPhotos.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final p = entry.value;
                        return Chip(
                          label: Text('Photo ${idx + 1} (${(p.sizeBytes / 1024).toStringAsFixed(0)} KB)'),
                          onDeleted: () => setLocal(() => stagedPhotos.removeAt(idx)),
                        );
                      }).toList(),
                    ),
                  ],
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(errorText!, style: const TextStyle(color: AppTheme.dangerRed)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm_issue_btn'),
              onPressed: () {
                if (descCtrl.text.trim().isEmpty) {
                  setLocal(() => errorText = 'Please enter issue description notes.');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Submit Issue'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final pt = widget.locationService.latestPoint ?? await widget.locationService.capturePointOnce();
      final issueEventId = await widget.syncService.reportIssue(
        driverId: widget.driverId,
        stop: widget.stop,
        issueType: issueType,
        description: descCtrl.text.trim(),
        leftBehind: leftBehind,
        latitude: pt?.latitude,
        longitude: pt?.longitude,
        accuracyMeters: pt?.accuracy,
        sessionId: widget.locationService.activeSession?.sessionId,
      );
      for (final photo in stagedPhotos) {
        await widget.syncService.queueStopPhoto(
          driverId: widget.driverId,
          stop: widget.stop,
          photo: photo,
          issueId: issueEventId,
        );
      }
      await _loadStopArtifacts();
    }
  }

  Future<void> _confirmInlineFinish(RouteStopItem stop) async {
    if (stop.status == StopStatus.completed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Stop is already completed.')),
      );
      return;
    }

    final validation = validateStopQuantities(
      plannedQuantity: stop.plannedQuantity,
      partial: false,
      actualQuantityText: _inlineQtyCtrl.text,
      notPresentQuantityText: '',
      leftBehindQuantityText: '',
      actualWeightText: '',
    );

    if (!validation.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(validation.errorMessage ?? 'Invalid collection quantity.')),
      );
      return;
    }

    final notes = _inlineNotesCtrl.text.trim().isEmpty ? null : _inlineNotesCtrl.text.trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Finish Stop #${stop.sequenceNo}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${stop.customerName} — ${stop.siteName}'),
            const SizedBox(height: 8),
            Text('Collected quantity: ${validation.actualQuantity}'),
            if (notes != null) Text('Notes: $notes'),
            if (validation.warningMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                validation.warningMessage!,
                style: const TextStyle(color: AppTheme.warningAmber, fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Edit')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm & Finish')),
        ],
      ),
    );

    if (confirmed != true) return;
    await widget.syncService.recordStopCompletion(
      driverId: widget.driverId,
      stop: stop,
      actualQuantity: validation.actualQuantity,
      notPresentQuantity: 0,
      leftBehindQuantity: 0,
      notes: notes ?? '',
      partial: false,
    );
    await _loadStopArtifacts();
    if (!mounted) return;
    final msg = widget.syncService.isOffline
        ? 'Saved locally (Pending Sync) for Stop #${stop.sequenceNo}.'
        : 'Stop #${stop.sequenceNo} finished (${widget.syncService.pendingCount} pending sync).';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    if (widget.onStopResolved != null) {
      widget.onStopResolved!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _captureStandalonePhoto() async {
    final picked = await _photoPicker.pickPhoto(fromCamera: true);
    if (picked == null) return;
    await widget.syncService.queueStopPhoto(
      driverId: widget.driverId,
      stop: widget.stop,
      photo: picked,
    );
    await _loadStopArtifacts();
  }

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final route = widget.syncService.routeDay;
    final checkedIn = widget.locationService.activeSession != null;
    final routeStarted = route == null ||
        route.routeStatus == 'In Progress' ||
        route.routeStatus == 'Driver Completed';
    final isResolved = stop.status == StopStatus.completed ||
        stop.status == StopStatus.partiallyCompleted ||
        stop.status == StopStatus.deferred;
    final hasArrived = stop.status == StopStatus.arrived ||
        stop.arrivedAt != null ||
        _serviceStarted ||
        isResolved;
    final hasStartedService = _serviceStarted || isResolved;

    final canArrive = checkedIn && routeStarted && !isResolved;
    final canStartStop = checkedIn && routeStarted && hasArrived && !hasStartedService && !isResolved;
    final canFinishStop = checkedIn && routeStarted && hasStartedService && !isResolved;
    final canPartialOrDefer = checkedIn && routeStarted && !isResolved;
    final canEditCollection = checkedIn && routeStarted && !isResolved;

    String? guidanceText;
    if (!checkedIn) {
      guidanceText = "Check in on Today's Routes before executing stops.";
    } else if (!routeStarted) {
      guidanceText = 'Tap Start Route on the route screen before arriving at a stop.';
    } else if (isResolved) {
      guidanceText = 'Stop is ${stop.status.label}. You can still report an issue or add a photo.';
    } else if (!hasArrived) {
      guidanceText = 'Tap Arrive at Stop to record arrival before starting service.';
    } else if (!hasStartedService) {
      guidanceText = 'Tap Start Stop before finishing collection.';
    }

    final arriveBtn = FilledButton.icon(
      key: const Key('stop_reached_btn'),
      onPressed: canArrive ? _handleArrival : null,
      icon: const Icon(Icons.location_on_outlined),
      label: Text(hasArrived ? 'Arrived' : 'Arrive at Stop'),
    );
    final startBtn = FilledButton.icon(
      key: const Key('stop_start_service_btn'),
      onPressed: canStartStop
          ? () {
              setState(() => _serviceStarted = true);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Stop started.')),
              );
            }
          : null,
      icon: const Icon(Icons.play_circle_outline),
      label: Text(hasStartedService ? 'In Progress' : 'Start Stop'),
    );
    final finishBtn = FilledButton.icon(
      key: const Key('stop_complete_btn'),
      onPressed: canFinishStop ? () => _confirmInlineFinish(stop) : null,
      icon: const Icon(Icons.check_circle_outline),
      label: const Text('Finish Stop'),
    );

    final Widget primaryCta;
    final List<Widget> secondaryWorkflowBtns;
    if (!hasArrived && !isResolved) {
      primaryCta = arriveBtn;
      secondaryWorkflowBtns = [
        Tooltip(
          message: canStartStop ? 'Start service' : 'Record arrival before starting service.',
          child: OutlinedButton.icon(
            key: const Key('stop_start_service_btn_placeholder'),
            onPressed: null,
            icon: const Icon(Icons.play_circle_outline),
            label: const Text('Start Stop'),
          ),
        ),
        Tooltip(
          message: 'Start the stop before finishing collection.',
          child: OutlinedButton.icon(
            key: const Key('stop_complete_btn_placeholder'),
            onPressed: null,
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Finish Stop'),
          ),
        ),
      ];
    } else if (!hasStartedService && !isResolved) {
      primaryCta = startBtn;
      secondaryWorkflowBtns = [
        OutlinedButton.icon(
          key: const Key('stop_reached_btn'),
          onPressed: canArrive ? _handleArrival : null,
          icon: const Icon(Icons.location_on_outlined),
          label: const Text('Re-record Arrival'),
        ),
        Tooltip(
          message: 'Tap Start Stop before finishing collection.',
          child: OutlinedButton.icon(
            key: const Key('stop_complete_btn'),
            onPressed: null,
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Finish Stop'),
          ),
        ),
      ];
    } else {
      primaryCta = finishBtn;
      secondaryWorkflowBtns = [
        OutlinedButton.icon(
          key: const Key('stop_reached_btn'),
          onPressed: canArrive ? _handleArrival : null,
          icon: const Icon(Icons.location_on_outlined),
          label: const Text('Arrived'),
        ),
        OutlinedButton.icon(
          key: const Key('stop_start_service_btn'),
          onPressed: null,
          icon: const Icon(Icons.play_circle_outline),
          label: Text(hasStartedService ? 'In Progress' : 'Start Stop'),
        ),
      ];
    }
    // Ensure the exact expected keys exist when !hasArrived && !isResolved without duplicate keys
    final List<Widget> normalizedSecondary = !hasArrived && !isResolved
        ? [
            Tooltip(
              message: 'Record arrival before starting service.',
              child: OutlinedButton.icon(
                key: const Key('stop_start_service_btn'),
                onPressed: null,
                icon: const Icon(Icons.play_circle_outline),
                label: const Text('Start Stop'),
              ),
            ),
            Tooltip(
              message: 'Start the stop before finishing collection.',
              child: OutlinedButton.icon(
                key: const Key('stop_complete_btn'),
                onPressed: null,
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Finish Stop'),
              ),
            ),
          ]
        : secondaryWorkflowBtns;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _WorkflowStepper(status: stop.status, serviceStarted: hasStartedService),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Step ${stop.sequenceNo} of ${widget.totalStops ?? route?.stops.length ?? stop.sequenceNo} · ${stop.customerName}',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusBadge(label: stop.status.label, color: _statusColor(stop.status)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${stop.siteName} • ${stop.address}',
                    style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 20,
                    runSpacing: 10,
                    children: [
                      _DetailPair(label: 'Service', value: stop.serviceType ?? 'Organics Collection'),
                      _DetailPair(label: 'Material', value: stop.material),
                      _DetailPair(label: 'Containers', value: stop.containerSummary),
                      _DetailPair(label: 'Planned Qty', value: '${stop.plannedQuantity}'),
                      if (stop.actualQuantity != null)
                        _DetailPair(label: 'Actual Qty', value: '${stop.actualQuantity}'),
                      if (stop.notPresentQuantity != null && stop.notPresentQuantity! > 0)
                        _DetailPair(label: 'Not Present', value: '${stop.notPresentQuantity}'),
                      if (stop.leftBehindQuantity != null && stop.leftBehindQuantity! > 0)
                        _DetailPair(label: 'Left Behind', value: '${stop.leftBehindQuantity}'),
                      if (stop.actualWeightLb != null)
                        _DetailPair(label: 'Actual Weight', value: '${stop.actualWeightLb} lb'),
                    ],
                  ),
                  if (stop.arrivalLatitude != null && stop.arrivalLongitude != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.accentTeal.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Arrival GPS: ${stop.arrivalLatitude!.toStringAsFixed(6)}, '
                        '${stop.arrivalLongitude!.toStringAsFixed(6)} '
                        '(±${stop.arrivalAccuracyMeters?.toStringAsFixed(1) ?? '?'}m)',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                  if (stop.gateInstructions != null || stop.driverInstructions != null || (stop.driverNotes?.isNotEmpty ?? false)) ...[
                    const SizedBox(height: 10),
                    const Divider(),
                    const SizedBox(height: 6),
                    if (stop.gateInstructions != null) Text('Access Instructions: ${stop.gateInstructions}'),
                    if (stop.driverInstructions != null) ...[
                      const SizedBox(height: 4),
                      Text('Driver Instructions: ${stop.driverInstructions}'),
                    ],
                    if (stop.driverNotes != null && stop.driverNotes!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Driver Notes: ${stop.driverNotes}'),
                    ],
                  ],
                  if (guidanceText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('stop_action_guidance'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: (checkedIn && routeStarted)
                            ? const Color(0xFFEFF6FF)
                            : const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (checkedIn && routeStarted)
                              ? const Color(0xFFBFDBFE)
                              : const Color(0xFFFDE68A),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 18,
                            color: (checkedIn && routeStarted)
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFFB45309),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              guidanceText,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: (checkedIn && routeStarted)
                                    ? const Color(0xFF1E3A8A)
                                    : const Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  // Inline Collection Data Entry matching MVP Screenshot 3
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Collection',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            IconButton.outlined(
                              onPressed: canEditCollection
                                  ? () {
                                      final cur = int.tryParse(_inlineQtyCtrl.text.trim()) ?? 0;
                                      if (cur > 0) setState(() => _inlineQtyCtrl.text = '${cur - 1}');
                                    }
                                  : null,
                              icon: const Icon(Icons.remove),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                key: const Key('inline_collection_qty_field'),
                                controller: _inlineQtyCtrl,
                                enabled: canEditCollection,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: InputDecoration(
                                  labelText: 'Collected',
                                  helperText: 'Planned: ${stop.plannedQuantity}',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.outlined(
                              onPressed: canEditCollection
                                  ? () {
                                      final cur = int.tryParse(_inlineQtyCtrl.text.trim()) ?? 0;
                                      setState(() => _inlineQtyCtrl.text = '${cur + 1}');
                                    }
                                  : null,
                              icon: const Icon(Icons.add),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('inline_driver_notes_field'),
                          controller: _inlineNotesCtrl,
                          enabled: canEditCollection,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Driver notes',
                            hintText: 'Optional stop notes...',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Single Prominent Primary Action
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: primaryCta,
                  ),
                  const SizedBox(height: 10),
                  // Secondary Actions
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('stop_navigate_btn'),
                        onPressed: _handleNavigate,
                        icon: const Icon(Icons.directions_outlined, size: 18),
                        label: const Text('Navigate'),
                      ),
                      ...normalizedSecondary,
                      Tooltip(
                        message: canPartialOrDefer ? 'Record partial collection' : (guidanceText ?? 'Unavailable'),
                        child: OutlinedButton.icon(
                          key: const Key('stop_partial_btn'),
                          onPressed: canPartialOrDefer ? () => _showCollectionDialog(partial: true) : null,
                          icon: const Icon(Icons.pie_chart_outline, size: 18),
                          label: const Text('Partial'),
                        ),
                      ),
                      Tooltip(
                        message: canPartialOrDefer ? 'Defer this stop' : (guidanceText ?? 'Unavailable'),
                        child: OutlinedButton.icon(
                          key: const Key('stop_defer_btn'),
                          onPressed: canPartialOrDefer ? _showDeferDialog : null,
                          icon: const Icon(Icons.schedule_outlined, size: 18),
                          label: const Text('Defer Stop'),
                        ),
                      ),
                      Tooltip(
                        message: checkedIn ? 'Report an issue' : 'Check in first to report an issue.',
                        child: OutlinedButton.icon(
                          key: const Key('stop_issue_btn'),
                          onPressed: checkedIn
                              ? () {
                                  Navigator.of(context)
                                      .push(
                                        MaterialPageRoute(
                                          builder: (_) => IssueReportScreen(
                                            driverId: widget.driverId,
                                            syncService: widget.syncService,
                                            locationService: widget.locationService,
                                            initialStopId: stop.stopId,
                                            photoPicker: widget._photoPicker,
                                          ),
                                        ),
                                      )
                                      .then((_) => _loadStopArtifacts());
                                }
                              : null,
                          icon: const Icon(Icons.report_problem_outlined, size: 18),
                          label: const Text('Report Issue'),
                        ),
                      ),
                      Tooltip(
                        message: checkedIn ? 'Attach a photo' : 'Check in first to add a photo.',
                        child: OutlinedButton.icon(
                          key: const Key('stop_add_photo_btn'),
                          onPressed: checkedIn ? _captureStandalonePhoto : null,
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text('Add Photo'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_photos.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Captured Photos (${_photos.length})', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: _photos.map((photo) {
                final exists = localFileExists(photo.localFilePath);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (exists)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: buildLocalPhotoPreview(
                              photo.localFilePath,
                              width: 110,
                              height: 80,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          const Icon(Icons.photo_library_outlined, size: 48),
                        const SizedBox(height: 6),
                        StatusBadge(
                          label: photo.uploadStatus.label,
                          color: _syncColor(photo.uploadStatus),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (_issues.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Reported Issues (${_issues.length})', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._issues.map(
              (issue) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text('${issue.issueType}${issue.leftBehind ? ' • Left Behind' : ''}'),
                  subtitle: Text(issue.description),
                  trailing: StatusBadge(label: issue.syncStatus.label, color: _syncColor(issue.syncStatus)),
                ),
              ),
            ),
          ],
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Execution History (${_history.length})', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._history.map(
              (h) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  title: Text(h.summary),
                  subtitle: Text('${h.eventType} • ${h.createdAt.toLocal().toString().substring(0, 19)}'),
                  trailing: StatusBadge(label: h.statusAfter, color: Colors.blueGrey),
                ),
              ),
            ),
          ],
        ],
      ),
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

  Color _syncColor(SyncOutboxStatus status) {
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
}

class _WorkflowStepper extends StatelessWidget {
  const _WorkflowStepper({required this.status, this.serviceStarted = false});
  final StopStatus status;
  final bool serviceStarted;

  @override
  Widget build(BuildContext context) {
    final arrived = status == StopStatus.arrived ||
        serviceStarted ||
        status == StopStatus.completed ||
        status == StopStatus.partiallyCompleted ||
        status == StopStatus.deferred;
    final resolved = status == StopStatus.completed ||
        status == StopStatus.partiallyCompleted ||
        status == StopStatus.deferred;

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _stepPill('1. Route', active: false),
        const Icon(Icons.chevron_right, size: 14),
        _stepPill('2. Arrival', active: arrived, activeColor: AppTheme.accentTeal),
        const Icon(Icons.chevron_right, size: 14),
        _stepPill('3. Start Stop', active: serviceStarted || resolved, activeColor: AppTheme.accentTeal),
        const Icon(Icons.chevron_right, size: 14),
        _stepPill(
          status == StopStatus.deferred ? '4. Deferred' : '4. Complete',
          active: resolved,
          activeColor: AppTheme.primaryGreen,
        ),
      ],
    );
  }

  Widget _stepPill(String label, {required bool active, Color? activeColor}) {
    final bg = active ? (activeColor ?? AppTheme.primaryGreen).withValues(alpha: 0.14) : Colors.grey.shade200;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class _DetailPair extends StatelessWidget {
  const _DetailPair({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.grey.shade600)),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      ],
    );
  }
}
