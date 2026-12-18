import 'dart:convert';
import '../../core/platform/local_file_helper.dart';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../models/route_stop.dart';
import '../../models/stop_photo.dart';
import '../../models/sync_event.dart';
import '../../models/user_session.dart';
import '../api/api_exception.dart';
import '../api/fleet_api_client.dart';
import '../device/device_registration_service.dart';
import '../media/photo_service.dart';
import '../storage/offline_store.dart';

/// Coordinates offline route downloads, durable outbox queueing, and bounded-backoff sync.
class OfflineSyncService extends ChangeNotifier {
  OfflineSyncService({
    required OfflineStore store,
    required FleetApiClient apiClient,
    this.maxRetries = 3,
  })  : _store = store,
        _apiClient = apiClient;

  final OfflineStore _store;
  final FleetApiClient _apiClient;
  final int maxRetries;

  int _idSeq = 0;
  bool _isOffline = false;
  bool _isSyncing = false;
  RouteDaySummary? _routeDay;
  List<SyncOutboxEvent> _outbox = const [];
  DateTime? _lastSuccessfulSyncAt;
  String? _versionUpdateNotice;
  String _registeredDeviceId = 'UNREGISTERED_DEVICE';
  bool _isDownloading = false;
  String? _lastDownloadError;

  bool get isOffline => _isOffline;
  bool get isSyncing => _isSyncing;
  bool get isDownloading => _isDownloading;
  String? get lastDownloadError => _lastDownloadError;
  RouteDaySummary? get routeDay => _routeDay;
  List<SyncOutboxEvent> get outbox => _outbox;
  DateTime? get lastSuccessfulSyncAt => _lastSuccessfulSyncAt;
  String? get versionUpdateNotice => _versionUpdateNotice;
  String get registeredDeviceId => _registeredDeviceId;

  void setRegisteredDeviceId(String deviceId) {
    if (deviceId.trim().isNotEmpty) {
      _registeredDeviceId = deviceId.trim();
      notifyListeners();
    }
  }

  int get pendingCount =>
      _outbox.where((e) => e.status == SyncOutboxStatus.pending || e.status == SyncOutboxStatus.syncing).length;
  int get failedCount => _outbox.where((e) => e.status == SyncOutboxStatus.failed).length;
  int get syncedCount => _outbox.where((e) => e.status == SyncOutboxStatus.synced).length;
  bool get hasUnsyncedWork => pendingCount > 0 || failedCount > 0;

  void setOffline(bool offline, {String? driverId}) {
    _isOffline = offline;
    notifyListeners();
    if (!offline && driverId != null) {
      syncPendingEvents(driverId);
    }
  }

  Future<RouteDaySummary?> _loadRouteDayWithStatus(String driverId) async {
    final loaded = await _store.loadRouteDay(driverId);
    if (loaded == null) return null;
    final savedStatus = await _store.getMetadata('route_status_${loaded.routeDayId}');
    if (savedStatus == null || savedStatus.isEmpty || savedStatus == loaded.routeStatus) {
      return loaded;
    }
    return RouteDaySummary(
      routeDayId: loaded.routeDayId,
      routeNo: loaded.routeNo,
      routeName: loaded.routeName,
      serviceDate: loaded.serviceDate,
      vehicleNo: loaded.vehicleNo,
      helperName: loaded.helperName,
      stops: loaded.stops,
      routeVersion: loaded.routeVersion,
      downloadedAt: loaded.downloadedAt,
      routeStatus: savedStatus,
    );
  }

  Future<void> initializeDriverState(AuthUser user) async {
    await _store.saveDriverProfile(user);
    _routeDay = await _loadRouteDayWithStatus(user.userId);
    _outbox = await _store.listOutboxEvents(user.userId);
    final lastSyncStr = await _store.getMetadata('last_successful_sync_at_${user.userId}');
    _lastSuccessfulSyncAt = lastSyncStr != null ? DateTime.tryParse(lastSyncStr) : null;
    final storedDeviceId = await _store.getMetadata('registered_device_id');
    if (storedDeviceId != null && storedDeviceId.isNotEmpty) {
      _registeredDeviceId = storedDeviceId;
    }
    notifyListeners();
  }

  Future<String> ensureDeviceRegistered(String driverId) async {
    final regService = DeviceRegistrationService(store: _store, apiClient: _apiClient);
    final deviceId = await regService.getOrCreateDeviceId();
    _registeredDeviceId = deviceId;
    if (!_isOffline) {
      final record = await regService.ensureRegistered(driverId: driverId);
      _registeredDeviceId = record.deviceId;
    }
    notifyListeners();
    return _registeredDeviceId;
  }

  Future<void> downloadRouteDay(String driverId) async {
    if (_isOffline) {
      _routeDay = await _loadRouteDayWithStatus(driverId);
      notifyListeners();
      return;
    }

    _isDownloading = true;
    _lastDownloadError = null;
    notifyListeners();

    try {
      final previousVersion = _routeDay?.routeVersion;
      final remote = await _apiClient.fetchAssignedRouteDay(driverId);
      await _store.saveRouteDayWithVersionMerge(driverId, remote);
      _routeDay = await _loadRouteDayWithStatus(driverId);

      if (previousVersion != null && remote.routeVersion > previousVersion) {
        _versionUpdateNotice = 'Route updated to version ${remote.routeVersion}. Offline progress preserved.';
      } else {
        _versionUpdateNotice = null;
      }
    } catch (e) {
      _lastDownloadError = e.toString();
    } finally {
      _isDownloading = false;
      notifyListeners();
    }
  }

  final Map<String, ({String qty, String notes})> _stopDrafts = {};

  void saveStopDraft(String stopId, {required String qty, required String notes}) {
    _stopDrafts[stopId] = (qty: qty, notes: notes);
  }

  ({String qty, String notes})? getStopDraft(String stopId) => _stopDrafts[stopId];

  Future<List<LocalIssueRecord>> listIssuesForStop(String stopId) =>
      _store.listIssuesForStop(stopId);

  Future<List<LocalIssueRecord>> listIssuesForDriver(String driverId) =>
      _store.listIssuesForDriver(driverId);

  Future<void> resetDemoData(String driverId) async {
    final prevRouteId = _routeDay?.routeDayId;
    await _store.clearDriverLocalData(driverId);
    if (prevRouteId != null) {
      await _store.setMetadata('route_status_$prevRouteId', 'Scheduled');
    }
    _outbox = [];
    _routeDay = null;
    _versionUpdateNotice = null;
    _lastDownloadError = null;
    notifyListeners();
    await downloadRouteDay(driverId);
  }

  Future<List<StopPhotoAttachment>> listPhotosForStop(String stopId) =>
      _store.listPhotosForStop(stopId);

  Future<List<StopExecutionHistoryEntry>> listHistoryForStop(String stopId) =>
      _store.listStopHistory(stopId);

  Future<void> recordStopArrival({
    required String driverId,
    required RouteStopItem stop,
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    String? sessionId,
    String? gpsUnavailableReason,
    DateTime? arrivalTime,
  }) async {
    final routeDayId = _routeDay?.routeDayId ?? 'UAT-RD-326';
    final now = (arrivalTime ?? DateTime.now()).toUtc();
    final eventId = _nextEventId(SyncEventType.stopArrival.apiValue);

    await _store.updateStopExecution(
      stopId: stop.stopId,
      routeDayId: routeDayId,
      status: StopStatus.arrived,
      arrivedAt: now,
      arrivalLatitude: latitude,
      arrivalLongitude: longitude,
      arrivalAccuracyMeters: accuracyMeters,
    );

    final gpsSummary = (latitude != null && longitude != null)
        ? 'GPS: ${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}'
            '${accuracyMeters != null ? ' (±${accuracyMeters.toStringAsFixed(1)}m)' : ''}'
        : 'GPS unavailable${gpsUnavailableReason != null ? ': $gpsUnavailableReason' : ''}';

    await _store.insertStopHistory(
      StopExecutionHistoryEntry(
        historyId: 'HIST-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        driverId: driverId,
        sessionId: sessionId,
        eventType: SyncEventType.stopArrival.apiValue,
        statusAfter: StopStatus.arrived.label,
        summary: 'Arrived at stop • $gpsSummary',
        latitude: latitude,
        longitude: longitude,
        accuracyMeters: accuracyMeters,
        createdAt: now,
      ),
    );

    final payload = <String, Object?>{
      'route_stop_id': stop.stopId,
      'status': StopStatus.arrived.label,
      'session_id': sessionId,
      'client_timestamp': now.toIso8601String(),
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (accuracyMeters != null) 'accuracy': accuracyMeters,
      if (gpsUnavailableReason != null) 'gps_unavailable_reason': gpsUnavailableReason,
    };

    await _enqueueEvent(
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: stop.stopId,
      eventType: SyncEventType.stopArrival,
      explicitEventId: eventId,
      payload: payload,
    );
    _routeDay = await _loadRouteDayWithStatus(driverId);
    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
  }

  Future<void> recordStopCompletion({
    required String driverId,
    required RouteStopItem stop,
    required bool partial,
    required int actualQuantity,
    int notPresentQuantity = 0,
    int leftBehindQuantity = 0,
    double? actualWeightLb,
    String notes = '',
    String? sessionId,
  }) async {
    final routeDayId = _routeDay?.routeDayId ?? 'UAT-RD-326';
    final nextStatus = partial ? StopStatus.partiallyCompleted : StopStatus.completed;
    final now = DateTime.now().toUtc();
    final eventType = partial ? SyncEventType.stopPartial : SyncEventType.stopComplete;
    final eventId = _nextEventId(eventType.apiValue);

    await _store.updateStopExecution(
      stopId: stop.stopId,
      routeDayId: routeDayId,
      status: nextStatus,
      actualQuantity: actualQuantity,
      notPresentQuantity: notPresentQuantity,
      leftBehindQuantity: leftBehindQuantity,
      actualWeightLb: actualWeightLb,
      driverNotes: notes,
      completedAt: now,
    );

    await _store.insertStopHistory(
      StopExecutionHistoryEntry(
        historyId: 'HIST-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        driverId: driverId,
        sessionId: sessionId,
        eventType: eventType.apiValue,
        statusAfter: nextStatus.label,
        summary: '${nextStatus.label}: $actualQuantity collected'
            '${notPresentQuantity > 0 ? ', $notPresentQuantity not present' : ''}'
            '${leftBehindQuantity > 0 ? ', $leftBehindQuantity left behind' : ''}'
            '${actualWeightLb != null ? ', ${actualWeightLb.toStringAsFixed(1)} lb' : ''}',
        createdAt: now,
      ),
    );

    await _enqueueEvent(
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: stop.stopId,
      eventType: eventType,
      explicitEventId: eventId,
      payload: {
        'route_stop_id': stop.stopId,
        'status': nextStatus.label,
        'session_id': sessionId,
        'actual_container_quantity': actualQuantity,
        'not_present_quantity': notPresentQuantity,
        'left_behind_quantity': leftBehindQuantity,
        if (actualWeightLb != null) 'actual_weight_lb': actualWeightLb,
        'driver_notes': notes,
        'client_timestamp': now.toIso8601String(),
      },
    );
    _routeDay = await _loadRouteDayWithStatus(driverId);
    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
  }

  Future<void> recordStopDefer({
    required String driverId,
    required RouteStopItem stop,
    required String reason,
    String notes = '',
    String? sessionId,
  }) async {
    final routeDayId = _routeDay?.routeDayId ?? 'UAT-RD-326';
    final now = DateTime.now().toUtc();
    final eventId = _nextEventId(SyncEventType.stopDefer.apiValue);
    final combinedNotes = notes.trim().isEmpty ? reason : '$reason — ${notes.trim()}';

    await _store.updateStopExecution(
      stopId: stop.stopId,
      routeDayId: routeDayId,
      status: StopStatus.deferred,
      deferReason: reason,
      driverNotes: combinedNotes,
    );

    await _store.insertStopHistory(
      StopExecutionHistoryEntry(
        historyId: 'HIST-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        driverId: driverId,
        sessionId: sessionId,
        eventType: SyncEventType.stopDefer.apiValue,
        statusAfter: StopStatus.deferred.label,
        summary: 'Deferred: $reason${notes.trim().isNotEmpty ? ' (${notes.trim()})' : ''}',
        createdAt: now,
      ),
    );

    await _enqueueEvent(
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: stop.stopId,
      eventType: SyncEventType.stopDefer,
      explicitEventId: eventId,
      payload: {
        'route_stop_id': stop.stopId,
        'status': StopStatus.deferred.label,
        'defer_reason': reason,
        'driver_notes': combinedNotes,
        'session_id': sessionId,
        'client_timestamp': now.toIso8601String(),
      },
    );
    _routeDay = await _loadRouteDayWithStatus(driverId);
    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
  }

  Future<StopPhotoAttachment> queueStopPhoto({
    required String driverId,
    required RouteStopItem stop,
    required PickedPhotoResult photo,
    String? issueId,
  }) async {
    final routeDayId = _routeDay?.routeDayId ?? 'UAT-RD-326';
    final now = DateTime.now().toUtc();
    final eventId = _nextEventId('PHOTO');
    final ext = photo.mimeType == 'image/png'
        ? 'png'
        : photo.mimeType == 'image/webp'
            ? 'webp'
            : 'jpg';
    final objectKey = 'stops/${stop.stopId}/$driverId/$eventId.$ext';

    final record = StopPhotoAttachment(
      photoId: 'PHO-$eventId',
      clientEventId: eventId,
      routeStopId: stop.stopId,
      routeDayId: routeDayId,
      driverId: driverId,
      issueId: issueId,
      localFilePath: photo.localPath,
      mimeType: photo.mimeType,
      sizeBytes: photo.sizeBytes,
      bucketName: 'od-driver-attachments',
      objectKey: objectKey,
      createdAt: now,
      uploadStatus: SyncOutboxStatus.pending,
    );

    await _store.insertStopPhoto(record);
    await _store.insertStopHistory(
      StopExecutionHistoryEntry(
        historyId: 'HIST-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        driverId: driverId,
        eventType: SyncEventType.photoUpload.apiValue,
        statusAfter: stop.status.label,
        summary: 'Photo attached (${(photo.sizeBytes / 1024).toStringAsFixed(1)} KB)',
        createdAt: now,
      ),
    );

    await _enqueueEvent(
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: stop.stopId,
      eventType: SyncEventType.photoUpload,
      explicitEventId: eventId,
      payload: {
        'route_stop_id': stop.stopId,
        'client_event_id': eventId,
        'mime_type': photo.mimeType,
        'size_bytes': photo.sizeBytes,
        'bucket_name': 'od-driver-attachments',
        'object_key': objectKey,
        'local_file_path': photo.localPath,
        if (issueId != null) 'issue_id': issueId,
        'client_timestamp': now.toIso8601String(),
      },
    );

    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
    return record;
  }

  Future<void> recordRouteStarted(String driverId) async {
    final route = _routeDay;
    if (route == null) return;
    final now = DateTime.now().toUtc();
    _routeDay = RouteDaySummary(
      routeDayId: route.routeDayId,
      routeNo: route.routeNo,
      routeName: route.routeName,
      serviceDate: route.serviceDate,
      vehicleNo: route.vehicleNo,
      helperName: route.helperName,
      stops: route.stops,
      routeVersion: route.routeVersion,
      downloadedAt: route.downloadedAt,
      routeStatus: 'In Progress',
    );
    await _store.saveRouteDayWithVersionMerge(driverId, _routeDay!);
    await _store.setMetadata('route_status_${route.routeDayId}', 'In Progress');
    await _enqueueEvent(
      driverId: driverId,
      routeDayId: route.routeDayId,
      routeStopId: '',
      eventType: SyncEventType.routeStatusUpdate,
      payload: {
        'status': 'In Progress',
        'client_timestamp': now.toIso8601String(),
      },
    );
    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
  }

  Future<void> recordDriverRouteComplete(String driverId) async {
    final route = _routeDay;
    if (route == null || !route.isDriverRouteComplete) {
      throw StateError('All route stops must be completed, partially completed, or deferred first.');
    }
    final now = DateTime.now().toUtc();
    await _store.setMetadata('route_status_${route.routeDayId}', 'Driver Completed');
    await _enqueueEvent(
      driverId: driverId,
      routeDayId: route.routeDayId,
      routeStopId: 'ROUTE',
      eventType: SyncEventType.routeStatusUpdate,
      payload: {
        'route_day_id': route.routeDayId,
        'status': 'Driver Completed',
        'client_timestamp': now.toIso8601String(),
      },
    );
    notifyListeners();
    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
  }

  Future<String> reportIssue({
    required String driverId,
    required RouteStopItem stop,
    required String issueType,
    required String description,
    required bool leftBehind,
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    String? sessionId,
  }) async {
    final routeDayId = _routeDay?.routeDayId ?? 'UAT-RD-326';
    final eventId = _nextEventId('ISS');
    final now = DateTime.now().toUtc();

    await _store.insertIssue(
      LocalIssueRecord(
        issueId: 'LOC-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        issueType: issueType,
        description: description,
        leftBehind: leftBehind,
        createdAt: now,
        syncStatus: SyncOutboxStatus.pending,
      ),
    );

    await _store.insertStopHistory(
      StopExecutionHistoryEntry(
        historyId: 'HIST-$eventId',
        clientEventId: eventId,
        routeStopId: stop.stopId,
        routeDayId: routeDayId,
        driverId: driverId,
        sessionId: sessionId,
        eventType: SyncEventType.issueCreate.apiValue,
        statusAfter: stop.status.label,
        summary: 'Issue ($issueType)${leftBehind ? ' [Left Behind]' : ''}: $description',
        latitude: latitude,
        longitude: longitude,
        accuracyMeters: accuracyMeters,
        createdAt: now,
      ),
    );

    await _enqueueEvent(
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: stop.stopId,
      eventType: SyncEventType.issueCreate,
      explicitEventId: eventId,
      payload: {
        'route_stop_id': stop.stopId,
        'issue_type': issueType,
        'description': description,
        'left_behind': leftBehind,
        'session_id': sessionId,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyMeters != null) 'accuracy': accuracyMeters,
        'client_timestamp': now.toIso8601String(),
      },
    );

    if (!_isOffline) {
      await syncPendingEvents(driverId);
    }
    return eventId;
  }

  Future<void> syncPendingEvents(String driverId, {bool forceRetryFailed = false}) async {
    if (_isOffline || _isSyncing) return;
    _isSyncing = true;
    notifyListeners();

    try {
      final events = await _store.listOutboxEvents(driverId);
      final now = DateTime.now().toUtc();

      for (final evt in events) {
        final shouldProcess = evt.status == SyncOutboxStatus.pending ||
            (evt.status == SyncOutboxStatus.failed &&
                evt.retryCount < maxRetries &&
                (forceRetryFailed || evt.nextRetryAt == null || !evt.nextRetryAt!.isAfter(now)));

        if (!shouldProcess) continue;

        await _store.updateOutboxEvent(
          SyncOutboxEvent(
            eventId: evt.eventId,
            driverId: evt.driverId,
            routeDayId: evt.routeDayId,
            routeStopId: evt.routeStopId,
            eventType: evt.eventType,
            payloadJson: evt.payloadJson,
            createdAt: evt.createdAt,
            status: SyncOutboxStatus.syncing,
            retryCount: evt.retryCount,
          ),
        );

        final res = evt.eventType == SyncEventType.photoUpload
            ? await _syncPhotoUploadEvent(evt)
            : await _apiClient.submitSyncEvent(evt);
        if (res.synced) {
          final syncedAt = DateTime.now().toUtc();
          await _store.updateOutboxEvent(
            SyncOutboxEvent(
              eventId: evt.eventId,
              driverId: evt.driverId,
              routeDayId: evt.routeDayId,
              routeStopId: evt.routeStopId,
              eventType: evt.eventType,
              payloadJson: evt.payloadJson,
              createdAt: evt.createdAt,
              status: SyncOutboxStatus.synced,
              retryCount: evt.retryCount,
              creatorRecordId: res.creatorRecordId,
              syncedAt: syncedAt,
            ),
          );
          _lastSuccessfulSyncAt = syncedAt;
          await _store.setMetadata('last_successful_sync_at_$driverId', syncedAt.toIso8601String());
          if (evt.eventType == SyncEventType.issueCreate) {
            await _store.updateIssueSyncStatus(evt.eventId, SyncOutboxStatus.synced);
          } else if (evt.eventType == SyncEventType.photoUpload) {
            await _store.updateStopPhotoStatus(evt.eventId, SyncOutboxStatus.synced);
          }
        } else {
          final nextRetryCount = res.retryable ? evt.retryCount + 1 : maxRetries;
          final backoffSec = min(60, pow(2, nextRetryCount).toInt());
          final errMsg = res.errorMessage ?? 'Sync failed';
          await _store.updateOutboxEvent(
            SyncOutboxEvent(
              eventId: evt.eventId,
              driverId: evt.driverId,
              routeDayId: evt.routeDayId,
              routeStopId: evt.routeStopId,
              eventType: evt.eventType,
              payloadJson: evt.payloadJson,
              createdAt: evt.createdAt,
              status: SyncOutboxStatus.failed,
              retryCount: nextRetryCount,
              lastError: errMsg,
              nextRetryAt: res.retryable ? DateTime.now().toUtc().add(Duration(seconds: backoffSec)) : null,
            ),
          );
          if (evt.eventType == SyncEventType.issueCreate) {
            await _store.updateIssueSyncStatus(evt.eventId, SyncOutboxStatus.failed);
          } else if (evt.eventType == SyncEventType.photoUpload) {
            await _store.updateStopPhotoStatus(evt.eventId, SyncOutboxStatus.failed, lastError: errMsg);
          }
        }
      }

      _outbox = await _store.listOutboxEvents(driverId);
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<SyncSubmissionResult> _syncPhotoUploadEvent(SyncOutboxEvent evt) async {
    final decoded = jsonDecode(evt.payloadJson);
    final payload = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    final localPath = payload['local_file_path']?.toString() ?? '';
    if (localPath.isEmpty) {
      return const SyncSubmissionResult(
        synced: false,
        retryable: false,
        errorMessage: 'Missing local_file_path for photo upload',
      );
    }

    final bytes = await readLocalFileBytes(localPath);
    if (bytes == null) {
      return const SyncSubmissionResult(
        synced: false,
        retryable: false,
        errorMessage: 'Local photo file not found on device',
      );
    }
    final deviceId = payload['device_id']?.toString() ?? _registeredDeviceId;
    final mimeType = payload['mime_type']?.toString() ?? 'image/jpeg';
    final issueId = payload['issue_id']?.toString();

    try {
      final authz = await _apiClient.prepareAttachmentUpload(
        clientEventId: evt.eventId,
        deviceId: deviceId,
        routeDayId: evt.routeDayId,
        routeStopId: evt.routeStopId,
        mimeType: mimeType,
        sizeBytes: bytes.length,
        issueId: issueId,
      );

      await _apiClient.uploadBytesToAuthorizedUrl(
        authorization: authz,
        bytes: bytes,
      );

      return await _apiClient.completeAttachmentUpload(
        clientEventId: evt.eventId,
        deviceId: deviceId,
        routeDayId: evt.routeDayId,
        routeStopId: evt.routeStopId,
        objectKey: authz.objectKey,
        issueId: issueId,
      );
    } on CatalystApiException catch (e) {
      return SyncSubmissionResult(
        synced: false,
        retryable: e.retryable,
        errorMessage: '${e.code}: ${e.message}',
      );
    }
  }

  Future<bool> canSignOut(String driverId) async {
    final unsynced = await _store.countUnsyncedEvents(driverId);
    return unsynced == 0;
  }

  Future<void> _enqueueEvent({
    required String driverId,
    required String routeDayId,
    required String routeStopId,
    required SyncEventType eventType,
    required Map<String, Object?> payload,
    String? explicitEventId,
  }) async {
    final enrichedPayload = <String, Object?>{
      ...payload,
      'device_id': payload['device_id'] ?? _registeredDeviceId,
    };
    final evt = SyncOutboxEvent(
      eventId: explicitEventId ?? _nextEventId(eventType.apiValue),
      driverId: driverId,
      routeDayId: routeDayId,
      routeStopId: routeStopId,
      eventType: eventType,
      payloadJson: jsonEncode(enrichedPayload),
      createdAt: DateTime.now().toUtc(),
      status: SyncOutboxStatus.pending,
    );
    await _store.enqueueOutboxEvent(evt);
    _outbox = await _store.listOutboxEvents(driverId);
  }

  String _nextEventId(String prefix) {
    final ts = DateTime.now().toUtc().microsecondsSinceEpoch;
    return '$prefix-$ts-${++_idSeq}';
  }
}
