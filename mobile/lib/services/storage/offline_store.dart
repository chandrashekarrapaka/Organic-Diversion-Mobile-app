import 'package:sqflite/sqflite.dart';
import '../../models/break_record.dart';
import '../../models/driver_session.dart';
import '../../models/gps_point.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../models/stop_photo.dart';
import '../../models/sync_event.dart';
import '../../models/tracking_config.dart';
import '../../models/user_session.dart';
import 'local_database.dart';

/// SQLite repository for offline route data, drafts, issues, and durable outbox.
class OfflineStore {
  OfflineStore(this._localDb);

  final LocalDatabase _localDb;

  Future<void> saveDriverProfile(AuthUser user) async {
    final db = await _localDb.database;
    await db.insert(
      'driver_profiles',
      {
        'driver_id': user.userId,
        'employee_no': user.employeeNo,
        'display_name': user.displayName,
        'email': user.email,
        'vehicle_no': user.vehicleNo,
        'route_no': user.routeNo,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> saveRouteDayWithVersionMerge(String driverId, RouteDaySummary route) async {
    final db = await _localDb.database;
    final nowIso = (route.downloadedAt ?? DateTime.now().toUtc()).toIso8601String();

    await db.transaction((txn) async {
      await txn.insert(
        'route_days',
        {
          'route_day_id': route.routeDayId,
          'driver_id': driverId,
          'route_no': route.routeNo,
          'route_name': route.routeName,
          'service_date': route.serviceDate,
          'vehicle_no': route.vehicleNo,
          'helper_name': route.helperName,
          'route_version': route.routeVersion,
          'downloaded_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final stop in route.stops) {
        final existing = await txn.query(
          'route_stops',
          where: 'stop_id = ?',
          whereArgs: [stop.stopId],
          limit: 1,
        );
        final hasLocalExecution = existing.isNotEmpty &&
            existing.first['status'] != StopStatus.assigned.label &&
            existing.first['status'] != StopStatus.enRoute.label;

        if (hasLocalExecution) {
          // Preserve offline driver execution status & quantities during route version updates
          await txn.update(
            'route_stops',
            {
              'sequence_no': stop.sequenceNo,
              'customer_name': stop.customerName,
              'site_name': stop.siteName,
              'address': stop.address,
              'material': stop.material,
              'container_summary': stop.containerSummary,
              'planned_quantity': stop.plannedQuantity,
              'service_type': stop.serviceType,
              'site_latitude': stop.siteLatitude,
              'site_longitude': stop.siteLongitude,
              'driver_instructions': stop.driverInstructions,
              'gate_instructions': stop.gateInstructions,
              'updated_at': nowIso,
            },
            where: 'stop_id = ?',
            whereArgs: [stop.stopId],
          );
        } else {
          await txn.insert(
            'route_stops',
            {
              'stop_id': stop.stopId,
              'route_day_id': route.routeDayId,
              'sequence_no': stop.sequenceNo,
              'customer_name': stop.customerName,
              'site_name': stop.siteName,
              'address': stop.address,
              'material': stop.material,
              'container_summary': stop.containerSummary,
              'planned_quantity': stop.plannedQuantity,
              'status': stop.status.label,
              'service_type': stop.serviceType,
              'site_latitude': stop.siteLatitude,
              'site_longitude': stop.siteLongitude,
              'driver_instructions': stop.driverInstructions,
              'gate_instructions': stop.gateInstructions,
              'actual_quantity': stop.actualQuantity,
              'not_present_quantity': stop.notPresentQuantity,
              'left_behind_quantity': stop.leftBehindQuantity,
              'actual_weight_lb': stop.actualWeightLb,
              'driver_notes': stop.driverNotes,
              'defer_reason': stop.deferReason,
              'arrived_at': stop.arrivedAt?.toUtc().toIso8601String(),
              'completed_at': stop.completedAt?.toUtc().toIso8601String(),
              'arrival_latitude': stop.arrivalLatitude,
              'arrival_longitude': stop.arrivalLongitude,
              'arrival_accuracy': stop.arrivalAccuracyMeters,
              'updated_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  Future<RouteDaySummary?> loadRouteDay(String driverId) async {
    final db = await _localDb.database;
    final routeRows = await db.query(
      'route_days',
      where: 'driver_id = ?',
      whereArgs: [driverId],
      orderBy: 'downloaded_at DESC',
      limit: 1,
    );
    if (routeRows.isEmpty) return null;

    final r = routeRows.first;
    final routeDayId = r['route_day_id'] as String;
    final stopRows = await db.query(
      'route_stops',
      where: 'route_day_id = ?',
      whereArgs: [routeDayId],
      orderBy: 'sequence_no ASC',
    );

    final stops = stopRows.map((row) {
      final statusStr = row['status'] as String;
      final status = StopStatus.values.firstWhere(
        (s) => s.label == statusStr,
        orElse: () => StopStatus.assigned,
      );
      return RouteStopItem(
        stopId: row['stop_id'] as String,
        sequenceNo: row['sequence_no'] as int,
        customerName: row['customer_name'] as String,
        siteName: row['site_name'] as String,
        address: row['address'] as String,
        material: row['material'] as String,
        containerSummary: row['container_summary'] as String,
        plannedQuantity: row['planned_quantity'] as int,
        status: status,
        serviceType: row['service_type'] as String?,
        siteLatitude: (row['site_latitude'] as num?)?.toDouble(),
        siteLongitude: (row['site_longitude'] as num?)?.toDouble(),
        driverInstructions: row['driver_instructions'] as String?,
        gateInstructions: row['gate_instructions'] as String?,
        actualQuantity: row['actual_quantity'] as int?,
        notPresentQuantity: row['not_present_quantity'] as int?,
        leftBehindQuantity: row['left_behind_quantity'] as int?,
        actualWeightLb: (row['actual_weight_lb'] as num?)?.toDouble(),
        driverNotes: row['driver_notes'] as String?,
        deferReason: row['defer_reason'] as String?,
        arrivedAt: row['arrived_at'] != null ? DateTime.tryParse(row['arrived_at'] as String) : null,
        completedAt: row['completed_at'] != null ? DateTime.tryParse(row['completed_at'] as String) : null,
        arrivalLatitude: (row['arrival_latitude'] as num?)?.toDouble(),
        arrivalLongitude: (row['arrival_longitude'] as num?)?.toDouble(),
        arrivalAccuracyMeters: (row['arrival_accuracy'] as num?)?.toDouble(),
      );
    }).toList();

    return RouteDaySummary(
      routeDayId: routeDayId,
      routeNo: r['route_no'] as String,
      routeName: r['route_name'] as String,
      serviceDate: r['service_date'] as String,
      vehicleNo: r['vehicle_no'] as String,
      helperName: r['helper_name'] as String,
      routeVersion: r['route_version'] as int,
      downloadedAt: DateTime.tryParse(r['downloaded_at'] as String),
      stops: stops,
    );
  }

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
    final db = await _localDb.database;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final patch = <String, Object?>{
        'status': status.label,
        'updated_at': nowIso,
      };
      if (actualQuantity != null) patch['actual_quantity'] = actualQuantity;
      if (notPresentQuantity != null) patch['not_present_quantity'] = notPresentQuantity;
      if (leftBehindQuantity != null) patch['left_behind_quantity'] = leftBehindQuantity;
      if (actualWeightLb != null) patch['actual_weight_lb'] = actualWeightLb;
      if (driverNotes != null) patch['driver_notes'] = driverNotes;
      if (deferReason != null) patch['defer_reason'] = deferReason;
      if (arrivedAt != null) patch['arrived_at'] = arrivedAt.toUtc().toIso8601String();
      if (completedAt != null) patch['completed_at'] = completedAt.toUtc().toIso8601String();
      if (arrivalLatitude != null) patch['arrival_latitude'] = arrivalLatitude;
      if (arrivalLongitude != null) patch['arrival_longitude'] = arrivalLongitude;
      if (arrivalAccuracyMeters != null) patch['arrival_accuracy'] = arrivalAccuracyMeters;

      await txn.update('route_stops', patch, where: 'stop_id = ?', whereArgs: [stopId]);

      await txn.insert(
        'stop_execution_drafts',
        {
          'stop_id': stopId,
          'route_day_id': routeDayId,
          'actual_quantity': actualQuantity,
          'actual_weight_lb': actualWeightLb,
          'driver_notes': driverNotes,
          'status': status.label,
          'updated_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> insertIssue(LocalIssueRecord issue) async {
    final db = await _localDb.database;
    await db.insert(
      'issues',
      {
        'issue_id': issue.issueId,
        'client_event_id': issue.clientEventId,
        'route_stop_id': issue.routeStopId,
        'route_day_id': issue.routeDayId,
        'issue_type': issue.issueType,
        'description': issue.description,
        'left_behind': issue.leftBehind ? 1 : 0,
        'created_at': issue.createdAt.toUtc().toIso8601String(),
        'sync_status': issue.syncStatus.dbValue,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<LocalIssueRecord>> listIssuesForStop(String stopId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'issues',
      where: 'route_stop_id = ?',
      whereArgs: [stopId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      return LocalIssueRecord(
        issueId: r['issue_id'] as String,
        clientEventId: r['client_event_id'] as String,
        routeStopId: r['route_stop_id'] as String,
        routeDayId: r['route_day_id'] as String,
        issueType: r['issue_type'] as String,
        description: r['description'] as String,
        leftBehind: (r['left_behind'] as int) == 1,
        createdAt: DateTime.parse(r['created_at'] as String),
        syncStatus: SyncOutboxStatus.fromDb(r['sync_status'] as String),
      );
    }).toList();
  }

  Future<void> enqueueOutboxEvent(SyncOutboxEvent event) async {
    final db = await _localDb.database;
    await db.insert(
      'sync_outbox',
      {
        'event_id': event.eventId,
        'driver_id': event.driverId,
        'route_day_id': event.routeDayId,
        'route_stop_id': event.routeStopId,
        'event_type': event.eventType.apiValue,
        'payload_json': event.payloadJson,
        'created_at': event.createdAt.toUtc().toIso8601String(),
        'status': event.status.dbValue,
        'retry_count': event.retryCount,
        'last_error': event.lastError,
        'creator_record_id': event.creatorRecordId,
        'synced_at': event.syncedAt?.toUtc().toIso8601String(),
        'next_retry_at': event.nextRetryAt?.toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<SyncOutboxEvent>> listOutboxEvents(String driverId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'sync_outbox',
      where: 'driver_id = ?',
      whereArgs: [driverId],
      orderBy: 'created_at ASC',
    );
    return rows.map(_mapOutboxRow).toList();
  }

  Future<void> updateOutboxEvent(SyncOutboxEvent event) async {
    final db = await _localDb.database;
    await db.update(
      'sync_outbox',
      {
        'status': event.status.dbValue,
        'retry_count': event.retryCount,
        'last_error': event.lastError,
        'creator_record_id': event.creatorRecordId,
        'synced_at': event.syncedAt?.toUtc().toIso8601String(),
        'next_retry_at': event.nextRetryAt?.toUtc().toIso8601String(),
      },
      where: 'event_id = ?',
      whereArgs: [event.eventId],
    );
  }

  Future<int> countUnsyncedEvents(String driverId) async {
    final db = await _localDb.database;
    final res = await db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE driver_id = ? AND status IN ('pending', 'syncing', 'failed')",
      [driverId],
    );
    return (res.first['cnt'] as int?) ?? 0;
  }

  Future<void> setMetadata(String key, String value) async {
    final db = await _localDb.database;
    await db.insert(
      'sync_metadata',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getMetadata(String key) async {
    final db = await _localDb.database;
    final rows = await db.query('sync_metadata', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  SyncOutboxEvent _mapOutboxRow(Map<String, Object?> r) {
    return SyncOutboxEvent(
      eventId: r['event_id'] as String,
      driverId: r['driver_id'] as String,
      routeDayId: r['route_day_id'] as String,
      routeStopId: r['route_stop_id'] as String,
      eventType: SyncEventType.fromApi(r['event_type'] as String),
      payloadJson: r['payload_json'] as String,
      createdAt: DateTime.parse(r['created_at'] as String),
      status: SyncOutboxStatus.fromDb(r['status'] as String),
      retryCount: (r['retry_count'] as int?) ?? 0,
      lastError: r['last_error'] as String?,
      creatorRecordId: r['creator_record_id'] as String?,
      syncedAt: r['synced_at'] != null ? DateTime.tryParse(r['synced_at'] as String) : null,
      nextRetryAt: r['next_retry_at'] != null ? DateTime.tryParse(r['next_retry_at'] as String) : null,
    );
  }

  // --- Phase 6: Sessions, Breaks, GPS Buffer, Configs, Live Tracking ---

  Future<void> saveDriverSession(DriverSessionModel session) async {
    final db = await _localDb.database;
    await db.insert(
      'driver_sessions',
      {
        'session_id': session.sessionId,
        'driver_id': session.driverId,
        'device_id': session.deviceId,
        'route_day_id': session.routeDayId,
        'vehicle_id': session.vehicleId,
        'status': session.status,
        'check_in_time': session.checkInTime.toUtc().toIso8601String(),
        'check_out_time': session.checkOutTime?.toUtc().toIso8601String(),
        'check_in_lat': session.checkInLatitude,
        'check_in_lng': session.checkInLongitude,
        'check_out_lat': session.checkOutLatitude,
        'check_out_lng': session.checkOutLongitude,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<DriverSessionModel?> loadActiveSession(String driverId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'driver_sessions',
      where: "driver_id = ? AND status IN ('ACTIVE', 'ON_BREAK')",
      whereArgs: [driverId],
      orderBy: 'check_in_time DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return DriverSessionModel(
      sessionId: r['session_id'] as String,
      driverId: r['driver_id'] as String,
      deviceId: r['device_id'] as String,
      routeDayId: r['route_day_id'] as String,
      vehicleId: r['vehicle_id'] as String,
      status: r['status'] as String,
      checkInTime: DateTime.parse(r['check_in_time'] as String),
      checkOutTime: r['check_out_time'] != null ? DateTime.tryParse(r['check_out_time'] as String) : null,
      checkInLatitude: (r['check_in_lat'] as num?)?.toDouble(),
      checkInLongitude: (r['check_in_lng'] as num?)?.toDouble(),
      checkOutLatitude: (r['check_out_lat'] as num?)?.toDouble(),
      checkOutLongitude: (r['check_out_lng'] as num?)?.toDouble(),
    );
  }

  Future<void> saveBreakRecord(BreakRecord brk) async {
    final db = await _localDb.database;
    await db.insert(
      'break_records',
      {
        'break_id': brk.breakId,
        'session_id': brk.sessionId,
        'driver_id': brk.driverId,
        'break_type': brk.breakType.apiValue,
        'start_time': brk.startTime.toUtc().toIso8601String(),
        'end_time': brk.endTime?.toUtc().toIso8601String(),
        'start_lat': brk.startLatitude,
        'start_lng': brk.startLongitude,
        'end_lat': brk.endLatitude,
        'end_lng': brk.endLongitude,
        'duration_seconds': brk.durationSeconds,
        'status': brk.status,
        'notes': brk.notes,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<BreakRecord>> listBreaksForSession(String sessionId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'break_records',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'start_time DESC',
    );
    return rows.map((r) {
      return BreakRecord(
        breakId: r['break_id'] as String,
        sessionId: r['session_id'] as String,
        driverId: r['driver_id'] as String,
        breakType: BreakType.fromApi(r['break_type'] as String),
        startTime: DateTime.parse(r['start_time'] as String),
        endTime: r['end_time'] != null ? DateTime.tryParse(r['end_time'] as String) : null,
        startLatitude: (r['start_lat'] as num?)?.toDouble(),
        startLongitude: (r['start_lng'] as num?)?.toDouble(),
        endLatitude: (r['end_lat'] as num?)?.toDouble(),
        endLongitude: (r['end_lng'] as num?)?.toDouble(),
        durationSeconds: r['duration_seconds'] as int?,
        status: r['status'] as String,
        notes: r['notes'] as String?,
      );
    }).toList();
  }

  Future<void> insertGpsPoint(GpsPoint point) async {
    final db = await _localDb.database;
    await db.insert(
      'gps_points_buffer',
      {
        'point_id': point.pointId,
        'session_id': point.sessionId,
        'driver_id': point.driverId,
        'device_id': point.deviceId,
        'route_day_id': point.routeDayId,
        'latitude': point.latitude,
        'longitude': point.longitude,
        'accuracy': point.accuracy,
        'speed': point.speed,
        'heading': point.heading,
        'battery_pct': point.batteryPct,
        'network_status': point.networkStatus,
        'tracking_profile': point.trackingProfile.apiValue,
        'captured_at': point.capturedAt.toUtc().toIso8601String(),
        'batch_id': point.batchId,
        'upload_status': point.uploadStatus,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<GpsPoint>> listPendingGpsPoints(String driverId, {int limit = 200}) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'gps_points_buffer',
      where: "driver_id = ? AND upload_status = 'pending'",
      whereArgs: [driverId],
      orderBy: 'captured_at ASC',
      limit: limit,
    );
    return rows.map((r) {
      return GpsPoint(
        pointId: r['point_id'] as String,
        sessionId: r['session_id'] as String,
        driverId: r['driver_id'] as String,
        deviceId: r['device_id'] as String,
        routeDayId: r['route_day_id'] as String,
        latitude: (r['latitude'] as num).toDouble(),
        longitude: (r['longitude'] as num).toDouble(),
        accuracy: (r['accuracy'] as num).toDouble(),
        speed: (r['speed'] as num?)?.toDouble(),
        heading: (r['heading'] as num?)?.toDouble(),
        batteryPct: r['battery_pct'] as int?,
        networkStatus: r['network_status'] as String?,
        trackingProfile: TrackingProfileType.fromApi(r['tracking_profile'] as String),
        capturedAt: DateTime.parse(r['captured_at'] as String),
        batchId: r['batch_id'] as String?,
        uploadStatus: r['upload_status'] as String,
      );
    }).toList();
  }

  Future<void> markGpsPointsUploaded(List<String> pointIds, String batchId) async {
    if (pointIds.isEmpty) return;
    final db = await _localDb.database;
    final placeholders = List.filled(pointIds.length, '?').join(',');
    await db.rawUpdate(
      "UPDATE gps_points_buffer SET upload_status = 'uploaded', batch_id = ? WHERE point_id IN ($placeholders)",
      [batchId, ...pointIds],
    );
  }

  Future<void> saveTrackingConfigs(List<TrackingConfigModel> configs) async {
    final db = await _localDb.database;
    await db.transaction((txn) async {
      for (final c in configs) {
        await txn.insert(
          'tracking_configs',
          {
            'profile_name': c.profileName,
            'config_version': c.configVersion,
            'moving_capture_seconds': c.movingCaptureSeconds,
            'stationary_capture_seconds': c.stationaryCaptureSeconds,
            'break_capture_seconds': c.breakCaptureSeconds,
            'normal_upload_seconds': c.normalUploadSeconds,
            'live_capture_seconds': c.liveCaptureSeconds,
            'live_upload_seconds': c.liveUploadSeconds,
            'max_live_duration_minutes': c.maxLiveDurationMinutes,
            'geofence_radius_meters': c.geofenceRadiusMeters,
            'gps_accuracy_threshold_meters': c.gpsAccuracyThresholdMeters,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<List<TrackingConfigModel>> loadTrackingConfigs() async {
    final db = await _localDb.database;
    final rows = await db.query('tracking_configs');
    return rows.map((r) {
      return TrackingConfigModel(
        profileName: r['profile_name'] as String,
        configVersion: r['config_version'] as int,
        movingCaptureSeconds: r['moving_capture_seconds'] as int,
        stationaryCaptureSeconds: r['stationary_capture_seconds'] as int,
        breakCaptureSeconds: r['break_capture_seconds'] as int,
        normalUploadSeconds: r['normal_upload_seconds'] as int,
        liveCaptureSeconds: r['live_capture_seconds'] as int,
        liveUploadSeconds: r['live_upload_seconds'] as int,
        maxLiveDurationMinutes: r['max_live_duration_minutes'] as int,
        geofenceRadiusMeters: r['geofence_radius_meters'] as int,
        gpsAccuracyThresholdMeters: r['gps_accuracy_threshold_meters'] as int,
      );
    }).toList();
  }

  Future<void> saveLiveTrackingRequest(LiveTrackingRequestModel req) async {
    final db = await _localDb.database;
    await db.insert(
      'live_tracking_requests',
      {
        'request_id': req.requestId,
        'driver_id': req.driverId,
        'requested_by': req.requestedBy,
        'duration_minutes': req.durationMinutes,
        'request_time': req.requestTime.toUtc().toIso8601String(),
        'expiry_time': req.expiryTime.toUtc().toIso8601String(),
        'status': req.status.apiValue,
        'ack_time': req.ackTime?.toUtc().toIso8601String(),
        'activation_time': req.activationTime?.toUtc().toIso8601String(),
        'completion_time': req.completionTime?.toUtc().toIso8601String(),
        'failure_reason': req.failureReason,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<LiveTrackingRequestModel?> loadActiveLiveTrackingRequest(String driverId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'live_tracking_requests',
      where: "driver_id = ? AND status IN ('Requested', 'Acknowledged', 'Active')",
      whereArgs: [driverId],
      orderBy: 'request_time DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return LiveTrackingRequestModel(
      requestId: r['request_id'] as String,
      driverId: r['driver_id'] as String,
      requestedBy: r['requested_by'] as String,
      durationMinutes: r['duration_minutes'] as int,
      requestTime: DateTime.parse(r['request_time'] as String),
      expiryTime: DateTime.parse(r['expiry_time'] as String),
      status: LiveTrackingStatus.fromApi(r['status'] as String),
      ackTime: r['ack_time'] != null ? DateTime.tryParse(r['ack_time'] as String) : null,
      activationTime: r['activation_time'] != null ? DateTime.tryParse(r['activation_time'] as String) : null,
      completionTime: r['completion_time'] != null ? DateTime.tryParse(r['completion_time'] as String) : null,
      failureReason: r['failure_reason'] as String?,
    );
  }

  Future<void> updateIssueSyncStatus(String clientEventId, SyncOutboxStatus status) async {
    final db = await _localDb.database;
    await db.update(
      'issues',
      {'sync_status': status.dbValue},
      where: 'client_event_id = ?',
      whereArgs: [clientEventId],
    );
  }

  Future<void> insertStopPhoto(StopPhotoAttachment photo) async {
    final db = await _localDb.database;
    await db.insert(
      'stop_photos',
      {
        'photo_id': photo.photoId,
        'client_event_id': photo.clientEventId,
        'route_stop_id': photo.routeStopId,
        'route_day_id': photo.routeDayId,
        'driver_id': photo.driverId,
        'issue_id': photo.issueId,
        'local_file_path': photo.localFilePath,
        'mime_type': photo.mimeType,
        'size_bytes': photo.sizeBytes,
        'bucket_name': photo.bucketName,
        'object_key': photo.objectKey,
        'created_at': photo.createdAt.toUtc().toIso8601String(),
        'upload_status': photo.uploadStatus.dbValue,
        'last_error': photo.lastError,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<StopPhotoAttachment>> listPhotosForStop(String stopId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'stop_photos',
      where: 'route_stop_id = ?',
      whereArgs: [stopId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      return StopPhotoAttachment(
        photoId: r['photo_id'] as String,
        clientEventId: r['client_event_id'] as String,
        routeStopId: r['route_stop_id'] as String,
        routeDayId: r['route_day_id'] as String,
        driverId: r['driver_id'] as String,
        issueId: r['issue_id'] as String?,
        localFilePath: r['local_file_path'] as String,
        mimeType: r['mime_type'] as String,
        sizeBytes: r['size_bytes'] as int,
        bucketName: r['bucket_name'] as String,
        objectKey: r['object_key'] as String,
        createdAt: DateTime.parse(r['created_at'] as String),
        uploadStatus: SyncOutboxStatus.fromDb(r['upload_status'] as String),
        lastError: r['last_error'] as String?,
      );
    }).toList();
  }

  Future<void> deleteStopPhoto(String photoId) async {
    final db = await _localDb.database;
    await db.delete('stop_photos', where: 'photo_id = ?', whereArgs: [photoId]);
  }

  Future<void> updateStopPhotoStatus(
    String clientEventId,
    SyncOutboxStatus status, {
    String? lastError,
  }) async {
    final db = await _localDb.database;
    await db.update(
      'stop_photos',
      {
        'upload_status': status.dbValue,
        'last_error': lastError,
      },
      where: 'client_event_id = ?',
      whereArgs: [clientEventId],
    );
  }

  Future<void> insertStopHistory(StopExecutionHistoryEntry entry) async {
    final db = await _localDb.database;
    await db.insert(
      'stop_execution_history',
      {
        'history_id': entry.historyId,
        'client_event_id': entry.clientEventId,
        'route_stop_id': entry.routeStopId,
        'route_day_id': entry.routeDayId,
        'driver_id': entry.driverId,
        'session_id': entry.sessionId,
        'event_type': entry.eventType,
        'status_after': entry.statusAfter,
        'summary': entry.summary,
        'latitude': entry.latitude,
        'longitude': entry.longitude,
        'accuracy_meters': entry.accuracyMeters,
        'created_at': entry.createdAt.toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<StopExecutionHistoryEntry>> listStopHistory(String stopId) async {
    final db = await _localDb.database;
    final rows = await db.query(
      'stop_execution_history',
      where: 'route_stop_id = ?',
      whereArgs: [stopId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      return StopExecutionHistoryEntry(
        historyId: r['history_id'] as String,
        clientEventId: r['client_event_id'] as String,
        routeStopId: r['route_stop_id'] as String,
        routeDayId: r['route_day_id'] as String,
        driverId: r['driver_id'] as String,
        sessionId: r['session_id'] as String?,
        eventType: r['event_type'] as String,
        statusAfter: r['status_after'] as String,
        summary: r['summary'] as String,
        latitude: (r['latitude'] as num?)?.toDouble(),
        longitude: (r['longitude'] as num?)?.toDouble(),
        accuracyMeters: (r['accuracy_meters'] as num?)?.toDouble(),
        createdAt: DateTime.parse(r['created_at'] as String),
      );
    }).toList();
  }

  Future<List<LocalIssueRecord>> listIssuesForDriver(String driverId) async {
    final db = await _localDb.database;
    final rows = await db.rawQuery(
      'SELECT i.* FROM issues i INNER JOIN route_days r ON i.route_day_id = r.route_day_id WHERE r.driver_id = ? ORDER BY i.created_at DESC',
      [driverId],
    );
    return rows.map((r) {
      return LocalIssueRecord(
        issueId: r['issue_id'] as String,
        clientEventId: r['client_event_id'] as String,
        routeDayId: r['route_day_id'] as String,
        routeStopId: r['route_stop_id'] as String,
        issueType: r['issue_type'] as String,
        description: r['description'] as String,
        leftBehind: (r['left_behind'] as int? ?? 0) == 1,
        createdAt: DateTime.parse(r['created_at'] as String),
        syncStatus: SyncOutboxStatus.fromDb(r['sync_status'] as String),
      );
    }).toList();
  }

  Future<void> clearDriverLocalData(String driverId) async {
    final db = await _localDb.database;
    await db.transaction((txn) async {
      final routes = await txn.query(
        'route_days',
        columns: ['route_day_id'],
        where: 'driver_id = ?',
        whereArgs: [driverId],
      );
      for (final r in routes) {
        final rdId = r['route_day_id'];
        await txn.delete('route_stops', where: 'route_day_id = ?', whereArgs: [rdId]);
        await txn.delete('issues', where: 'route_day_id = ?', whereArgs: [rdId]);
        await txn.delete('stop_photos', where: 'route_day_id = ?', whereArgs: [rdId]);
        await txn.delete('stop_execution_history', where: 'route_day_id = ?', whereArgs: [rdId]);
      }
      await txn.delete('route_days', where: 'driver_id = ?', whereArgs: [driverId]);
      await txn.delete('sync_outbox', where: 'driver_id = ?', whereArgs: [driverId]);
    });
  }
}
