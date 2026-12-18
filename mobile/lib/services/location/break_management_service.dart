import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../models/break_record.dart';
import '../../models/sync_event.dart';
import '../api/fleet_api_client.dart';
import '../storage/offline_store.dart';
import 'location_tracking_service.dart';

/// Manages driver breaks (Lunch, Rest, Fuel, Maintenance, Other) with SQLite persistence,
/// single-active-break enforcement, BREAK GPS profile switching, and Catalyst/outbox sync.
class BreakManagementService extends ChangeNotifier {
  BreakManagementService({
    required OfflineStore store,
    required LocationTrackingService locationTrackingService,
    FleetApiClient? apiClient,
  })  : _store = store,
        _locationService = locationTrackingService,
        _apiClient = apiClient;

  final OfflineStore _store;
  final LocationTrackingService _locationService;
  final FleetApiClient? _apiClient;

  BreakRecord? _activeBreak;
  List<BreakRecord> _history = const [];
  int _seq = 0;

  BreakRecord? get activeBreak => _activeBreak;
  List<BreakRecord> get history => _history;
  bool get isOnBreak => _activeBreak != null && _activeBreak!.status == 'ACTIVE';

  Future<void> loadForSession(String sessionId) async {
    final rows = await _store.listBreaksForSession(sessionId);
    _history = rows;
    final activeList = rows.where((b) => b.status == 'ACTIVE').toList();
    _activeBreak = activeList.isNotEmpty ? activeList.first : null;
    await _locationService.setBreakActive(_activeBreak != null);
    notifyListeners();
  }

  Future<BreakRecord> startBreak({
    required BreakType breakType,
    String? notes,
  }) async {
    final session = _locationService.activeSession;
    if (session == null) {
      throw StateError('Cannot start a break without an active driver session');
    }
    if (isOnBreak) {
      throw StateError('An active break is already in progress for this session');
    }

    final now = DateTime.now().toUtc();
    final pt = _locationService.latestPoint;
    final brk = BreakRecord(
      breakId: 'BRK-${now.microsecondsSinceEpoch}-${++_seq}',
      sessionId: session.sessionId,
      driverId: session.driverId,
      breakType: breakType,
      startTime: now,
      startLatitude: pt?.latitude,
      startLongitude: pt?.longitude,
      status: 'ACTIVE',
      notes: notes,
    );

    await _store.saveBreakRecord(brk);
    final lat = pt?.latitude ?? session.checkInLatitude;
    final lng = pt?.longitude ?? session.checkInLongitude;
    var synced = false;
    if (_apiClient != null && !_locationService.isOffline && lat != null && lng != null) {
      try {
        await _apiClient.startBreak(
          breakId: brk.breakId,
          sessionId: session.sessionId,
          breakType: breakType,
          latitude: lat,
          longitude: lng,
          startTime: now,
          notes: notes,
        );
        synced = true;
      } catch (_) {}
    }

    await _store.enqueueOutboxEvent(
      SyncOutboxEvent(
        eventId: 'EVT-BRK-START-${brk.breakId}',
        driverId: session.driverId,
        routeDayId: session.routeDayId,
        routeStopId: '',
        eventType: SyncEventType.breakStart,
        payloadJson: jsonEncode({
          'break_id': brk.breakId,
          'session_id': session.sessionId,
          'break_type': breakType.apiValue,
          'start_time': now.toIso8601String(),
          'latitude': ?lat,
          'longitude': ?lng,
          'notes': ?notes,
        }),
        createdAt: now,
        status: synced ? SyncOutboxStatus.synced : SyncOutboxStatus.pending,
      ),
    );

    await _locationService.setBreakActive(true);
    _activeBreak = brk;
    _history = await _store.listBreaksForSession(session.sessionId);
    notifyListeners();
    return brk;
  }

  Future<BreakRecord> endBreak() async {
    final current = _activeBreak;
    final session = _locationService.activeSession;
    if (current == null || session == null) {
      throw StateError('No active break to end');
    }

    final now = DateTime.now().toUtc();
    final pt = _locationService.latestPoint;
    final durationSec = maxZero(now.difference(current.startTime).inSeconds);

    final ended = BreakRecord(
      breakId: current.breakId,
      sessionId: current.sessionId,
      driverId: current.driverId,
      breakType: current.breakType,
      startTime: current.startTime,
      endTime: now,
      startLatitude: current.startLatitude,
      startLongitude: current.startLongitude,
      endLatitude: pt?.latitude,
      endLongitude: pt?.longitude,
      durationSeconds: durationSec,
      status: 'ENDED',
      notes: current.notes,
    );

    await _store.saveBreakRecord(ended);
    final lat = pt?.latitude ?? session.checkInLatitude;
    final lng = pt?.longitude ?? session.checkInLongitude;
    var synced = false;
    if (_apiClient != null && !_locationService.isOffline && lat != null && lng != null) {
      try {
        await _apiClient.endBreak(
          breakId: ended.breakId,
          latitude: lat,
          longitude: lng,
          endTime: now,
        );
        synced = true;
      } catch (_) {}
    }

    await _store.enqueueOutboxEvent(
      SyncOutboxEvent(
        eventId: 'EVT-BRK-END-${ended.breakId}',
        driverId: session.driverId,
        routeDayId: session.routeDayId,
        routeStopId: '',
        eventType: SyncEventType.breakEnd,
        payloadJson: jsonEncode({
          'break_id': ended.breakId,
          'end_time': now.toIso8601String(),
          'duration_seconds': durationSec,
          'latitude': ?lat,
          'longitude': ?lng,
        }),
        createdAt: now,
        status: synced ? SyncOutboxStatus.synced : SyncOutboxStatus.pending,
      ),
    );

    await _locationService.setBreakActive(false);
    _activeBreak = null;
    _history = await _store.listBreaksForSession(session.sessionId);
    notifyListeners();
    return ended;
  }

  Future<void> syncPendingBreaks(String driverId) async {
    if (_apiClient == null || _locationService.isOffline) return;
    final outbox = await _store.listOutboxEvents(driverId);
    for (final evt in outbox) {
      if (evt.status == SyncOutboxStatus.synced) continue;
      if (evt.eventType != SyncEventType.breakStart && evt.eventType != SyncEventType.breakEnd) continue;
      try {
        final payload = jsonDecode(evt.payloadJson) as Map<String, dynamic>;
        final lat = (payload['latitude'] as num?)?.toDouble();
        final lng = (payload['longitude'] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        if (evt.eventType == SyncEventType.breakStart) {
          await _apiClient.startBreak(
            breakId: payload['break_id'] as String,
            sessionId: payload['session_id'] as String,
            breakType: BreakType.fromApi((payload['break_type'] ?? 'OTHER').toString()),
            latitude: lat,
            longitude: lng,
            startTime: DateTime.tryParse((payload['start_time'] ?? '').toString()),
            notes: payload['notes']?.toString(),
          );
        } else {
          await _apiClient.endBreak(
            breakId: payload['break_id'] as String,
            latitude: lat,
            longitude: lng,
            endTime: DateTime.tryParse((payload['end_time'] ?? '').toString()),
          );
        }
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
            nextRetryAt: evt.nextRetryAt,
            lastError: null,
          ),
        );
      } catch (_) {
        // Keep pending for next retry
      }
    }
  }

  int maxZero(int v) => v < 0 ? 0 : v;
}
