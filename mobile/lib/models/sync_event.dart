enum SyncOutboxStatus {
  pending('pending', 'Pending'),
  syncing('syncing', 'Syncing'),
  synced('synced', 'Synced'),
  failed('failed', 'Failed');

  const SyncOutboxStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static SyncOutboxStatus fromDb(String val) {
    return SyncOutboxStatus.values.firstWhere(
      (s) => s.dbValue == val,
      orElse: () => SyncOutboxStatus.pending,
    );
  }
}

enum SyncEventType {
  stopArrival('STOP_ARRIVAL', 'Stop Arrival'),
  stopComplete('STOP_COMPLETE', 'Stop Completed'),
  stopPartial('STOP_PARTIAL', 'Stop Partially Completed'),
  stopDefer('STOP_DEFER', 'Stop Deferred'),
  issueCreate('ISSUE_CREATE', 'Issue Reported'),
  photoUpload('PHOTO_UPLOAD', 'Photo Upload'),
  routeStatusUpdate('ROUTE_STATUS_UPDATE', 'Route Status Update'),
  sessionCheckIn('SESSION_CHECKIN', 'Shift Check-In'),
  sessionCheckOut('SESSION_CHECKOUT', 'Shift Check-Out'),
  breakStart('BREAK_START', 'Break Started'),
  breakEnd('BREAK_END', 'Break Ended'),
  liveTrackingUpdate('LIVE_TRACKING_UPDATE', 'Live Tracking Update');

  const SyncEventType(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static SyncEventType fromApi(String val) {
    return SyncEventType.values.firstWhere(
      (t) => t.apiValue == val,
      orElse: () => SyncEventType.stopArrival,
    );
  }
}

class SyncOutboxEvent {
  const SyncOutboxEvent({
    required this.eventId,
    required this.driverId,
    required this.routeDayId,
    required this.routeStopId,
    required this.eventType,
    required this.payloadJson,
    required this.createdAt,
    required this.status,
    this.retryCount = 0,
    this.lastError,
    this.creatorRecordId,
    this.syncedAt,
    this.nextRetryAt,
  });

  final String eventId;
  final String driverId;
  final String routeDayId;
  final String routeStopId;
  final SyncEventType eventType;
  final String payloadJson;
  final DateTime createdAt;
  final SyncOutboxStatus status;
  final int retryCount;
  final String? lastError;
  final String? creatorRecordId;
  final DateTime? syncedAt;
  final DateTime? nextRetryAt;
}

class LocalIssueRecord {
  const LocalIssueRecord({
    required this.issueId,
    required this.clientEventId,
    required this.routeStopId,
    required this.routeDayId,
    required this.issueType,
    required this.description,
    required this.leftBehind,
    required this.createdAt,
    required this.syncStatus,
  });

  final String issueId;
  final String clientEventId;
  final String routeStopId;
  final String routeDayId;
  final String issueType;
  final String description;
  final bool leftBehind;
  final DateTime createdAt;
  final SyncOutboxStatus syncStatus;
}

class SyncSubmissionResult {
  const SyncSubmissionResult({
    required this.synced,
    this.duplicate = false,
    this.creatorRecordId,
    this.errorMessage,
    this.retryable = true,
  });

  final bool synced;
  final bool duplicate;
  final String? creatorRecordId;
  final String? errorMessage;
  final bool retryable;
}
