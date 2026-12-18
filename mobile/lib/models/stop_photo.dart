import 'sync_event.dart';

class StopPhotoAttachment {
  const StopPhotoAttachment({
    required this.photoId,
    required this.clientEventId,
    required this.routeStopId,
    required this.routeDayId,
    required this.driverId,
    required this.localFilePath,
    required this.mimeType,
    required this.sizeBytes,
    required this.bucketName,
    required this.objectKey,
    required this.createdAt,
    required this.uploadStatus,
    this.issueId,
    this.lastError,
  });

  final String photoId;
  final String clientEventId;
  final String routeStopId;
  final String routeDayId;
  final String driverId;
  final String? issueId;
  final String localFilePath;
  final String mimeType;
  final int sizeBytes;
  final String bucketName;
  final String objectKey;
  final DateTime createdAt;
  final SyncOutboxStatus uploadStatus;
  final String? lastError;

  StopPhotoAttachment copyWith({
    SyncOutboxStatus? uploadStatus,
    String? lastError,
  }) {
    return StopPhotoAttachment(
      photoId: photoId,
      clientEventId: clientEventId,
      routeStopId: routeStopId,
      routeDayId: routeDayId,
      driverId: driverId,
      issueId: issueId,
      localFilePath: localFilePath,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      bucketName: bucketName,
      objectKey: objectKey,
      createdAt: createdAt,
      uploadStatus: uploadStatus ?? this.uploadStatus,
      lastError: lastError,
    );
  }
}

class StopExecutionHistoryEntry {
  const StopExecutionHistoryEntry({
    required this.historyId,
    required this.clientEventId,
    required this.routeStopId,
    required this.routeDayId,
    required this.driverId,
    required this.eventType,
    required this.statusAfter,
    required this.summary,
    required this.createdAt,
    this.sessionId,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
  });

  final String historyId;
  final String clientEventId;
  final String routeStopId;
  final String routeDayId;
  final String driverId;
  final String? sessionId;
  final String eventType;
  final String statusAfter;
  final String summary;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final DateTime createdAt;
}
