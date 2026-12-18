import '../../models/break_record.dart';
import '../../models/driver_session.dart';
import '../../models/gps_point.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../models/stop_photo.dart';
import '../../models/sync_event.dart';
import '../../models/tracking_config.dart';
import '../../models/user_session.dart';
import 'offline_store.dart';

/// In-memory [OfflineStore] fallback used only on Flutter Web previews where
/// native SQLite (`sqflite`) is unavailable. Android/iOS continue using SQLite.
class MemoryOfflineStore implements OfflineStore {
  final Map<String, RouteDaySummary> _routesByDriver = {};
  final Map<String, List<LocalIssueRecord>> _issuesByStop = {};
  final List<SyncOutboxEvent> _outbox = [];
  final Map<String, String> _metadata = {};
  final Map<String, DriverSessionModel> _sessionsByDriver = {};
  final Map<String, List<BreakRecord>> _breaksBySession = {};
  final List<GpsPoint> _gpsPoints = [];
  List<TrackingConfigModel> _configs = [];
  final Map<String, LiveTrackingRequestModel> _liveRequestsByDriver = {};
  final Map<String, List<StopPhotoAttachment>> _photosByStop = {};
  final Map<String, List<StopExecutionHistoryEntry>> _historyByStop = {};

  @override
  Future<void> saveDriverProfile(AuthUser user) async {}

  @override
  Future<void> saveRouteDayWithVersionMerge(String driverId, RouteDaySummary route) async {
    _routesByDriver[driverId] = route;
  }

  @override
  Future<RouteDaySummary?> loadRouteDay(String driverId) async => _routesByDriver[driverId];

  @override
  Future<void> updateStopExecution({
    required String stopId,
    required String routeDayId,
    required StopStatus status,
    int? actualQuantity,
    int? notPresentQuantity,
    int? leftBehindQuantity,
    double? actualWeightLb,
    String? driverNotes,
    String? deferReason,
    DateTime? arrivedAt,
    DateTime? completedAt,
    double? arrivalLatitude,
    double? arrivalLongitude,
    double? arrivalAccuracyMeters,
  }) async {
    for (final entry in _routesByDriver.entries) {
      final route = entry.value;
      if (route.routeDayId != routeDayId) continue;
      final updatedStops = route.stops.map((s) {
        if (s.stopId != stopId) return s;
        return s.copyWith(
          status: status,
          actualQuantity: actualQuantity,
          notPresentQuantity: notPresentQuantity,
          leftBehindQuantity: leftBehindQuantity,
          actualWeightLb: actualWeightLb,
          driverNotes: driverNotes,
          deferReason: deferReason,
          arrivedAt: arrivedAt,
          completedAt: completedAt,
          arrivalLatitude: arrivalLatitude,
          arrivalLongitude: arrivalLongitude,
          arrivalAccuracyMeters: arrivalAccuracyMeters,
        );
      }).toList();
      _routesByDriver[entry.key] = RouteDaySummary(
        routeDayId: route.routeDayId,
        routeNo: route.routeNo,
        routeName: route.routeName,
        serviceDate: route.serviceDate,
        vehicleNo: route.vehicleNo,
        helperName: route.helperName,
        stops: updatedStops,
        routeVersion: route.routeVersion,
        downloadedAt: route.downloadedAt,
        routeStatus: route.routeStatus,
      );
    }
  }

  @override
  Future<void> insertIssue(LocalIssueRecord issue) async {
    _issuesByStop.putIfAbsent(issue.routeStopId, () => []).insert(0, issue);
  }

  @override
  Future<List<LocalIssueRecord>> listIssuesForStop(String stopId) async =>
      List.unmodifiable(_issuesByStop[stopId] ?? const []);

  @override
  Future<void> enqueueOutboxEvent(SyncOutboxEvent event) async {
    _outbox.removeWhere((e) => e.eventId == event.eventId);
    _outbox.add(event);
  }

  @override
  Future<List<SyncOutboxEvent>> listOutboxEvents(String driverId) async =>
      _outbox.where((e) => e.driverId == driverId).toList();

  @override
  Future<void> updateOutboxEvent(SyncOutboxEvent event) async {
    final idx = _outbox.indexWhere((e) => e.eventId == event.eventId);
    if (idx >= 0) {
      _outbox[idx] = event;
    }
  }

  @override
  Future<int> countUnsyncedEvents(String driverId) async => _outbox
      .where((e) =>
          e.driverId == driverId &&
          (e.status == SyncOutboxStatus.pending ||
              e.status == SyncOutboxStatus.syncing ||
              e.status == SyncOutboxStatus.failed))
      .length;

  @override
  Future<void> setMetadata(String key, String value) async {
    _metadata[key] = value;
  }

  @override
  Future<String?> getMetadata(String key) async => _metadata[key];

  @override
  Future<void> saveDriverSession(DriverSessionModel session) async {
    if (session.status == 'COMPLETED') {
      _sessionsByDriver.remove(session.driverId);
    } else {
      _sessionsByDriver[session.driverId] = session;
    }
  }

  @override
  Future<DriverSessionModel?> loadActiveSession(String driverId) async =>
      _sessionsByDriver[driverId];

  @override
  Future<void> saveBreakRecord(BreakRecord brk) async {
    final list = _breaksBySession.putIfAbsent(brk.sessionId, () => []);
    list.removeWhere((b) => b.breakId == brk.breakId);
    list.insert(0, brk);
  }

  @override
  Future<List<BreakRecord>> listBreaksForSession(String sessionId) async =>
      List.unmodifiable(_breaksBySession[sessionId] ?? const []);

  @override
  Future<void> insertGpsPoint(GpsPoint point) async {
    _gpsPoints.add(point);
  }

  @override
  Future<List<GpsPoint>> listPendingGpsPoints(String driverId, {int limit = 200}) async =>
      _gpsPoints.where((p) => p.driverId == driverId).take(limit).toList();

  @override
  Future<void> markGpsPointsUploaded(List<String> pointIds, String batchId) async {
    _gpsPoints.removeWhere((p) => pointIds.contains(p.pointId));
  }

  @override
  Future<void> saveTrackingConfigs(List<TrackingConfigModel> configs) async {
    _configs = List.of(configs);
  }

  @override
  Future<List<TrackingConfigModel>> loadTrackingConfigs() async => List.unmodifiable(_configs);

  @override
  Future<void> saveLiveTrackingRequest(LiveTrackingRequestModel req) async {
    _liveRequestsByDriver[req.driverId] = req;
  }

  @override
  Future<LiveTrackingRequestModel?> loadActiveLiveTrackingRequest(String driverId) async =>
      _liveRequestsByDriver[driverId];

  @override
  Future<void> updateIssueSyncStatus(String clientEventId, SyncOutboxStatus status) async {
    for (final list in _issuesByStop.values) {
      for (var i = 0; i < list.length; i++) {
        if (list[i].clientEventId == clientEventId) {
          final old = list[i];
          list[i] = LocalIssueRecord(
            issueId: old.issueId,
            routeDayId: old.routeDayId,
            routeStopId: old.routeStopId,
            issueType: old.issueType,
            description: old.description,
            leftBehind: old.leftBehind,
            createdAt: old.createdAt,
            clientEventId: old.clientEventId,
            syncStatus: status,
          );
        }
      }
    }
  }

  @override
  Future<void> insertStopPhoto(StopPhotoAttachment photo) async {
    _photosByStop.putIfAbsent(photo.routeStopId, () => []).insert(0, photo);
  }

  @override
  Future<List<StopPhotoAttachment>> listPhotosForStop(String stopId) async =>
      List.unmodifiable(_photosByStop[stopId] ?? const []);

  @override
  Future<void> deleteStopPhoto(String photoId) async {
    for (final list in _photosByStop.values) {
      list.removeWhere((p) => p.photoId == photoId);
    }
  }

  @override
  Future<void> updateStopPhotoStatus(
    String clientEventId,
    SyncOutboxStatus status, {
    String? lastError,
  }) async {
    for (final list in _photosByStop.values) {
      for (var i = 0; i < list.length; i++) {
        if (list[i].clientEventId == clientEventId) {
          list[i] = list[i].copyWith(uploadStatus: status, lastError: lastError);
        }
      }
    }
  }

  @override
  Future<void> insertStopHistory(StopExecutionHistoryEntry entry) async {
    _historyByStop.putIfAbsent(entry.routeStopId, () => []).insert(0, entry);
  }

  @override
  Future<List<StopExecutionHistoryEntry>> listStopHistory(String stopId) async =>
      List.unmodifiable(_historyByStop[stopId] ?? const []);

  @override
  Future<List<LocalIssueRecord>> listIssuesForDriver(String driverId) async {
    final all = <LocalIssueRecord>[];
    for (final list in _issuesByStop.values) {
      all.addAll(list);
    }
    all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List.unmodifiable(all);
  }

  @override
  Future<void> clearDriverLocalData(String driverId) async {
    _routesByDriver.remove(driverId);
    _outbox.removeWhere((e) => e.driverId == driverId);
    _issuesByStop.clear();
    _photosByStop.clear();
    _historyByStop.clear();
  }
}
