import '../../models/break_record.dart';
import '../../models/driver_session.dart';
import '../../models/fleet_driver.dart';
import '../../models/gps_point.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../models/tracking_config.dart';
import '../device/device_registration_service.dart';

class AttachmentUploadAuthorization {
  const AttachmentUploadAuthorization({
    required this.bucketName,
    required this.objectKey,
    required this.uploadUrl,
    required this.method,
    required this.requiredHeaders,
    required this.expiresInSeconds,
  });

  final String bucketName;
  final String objectKey;
  final String uploadUrl;
  final String method;
  final Map<String, String> requiredHeaders;
  final int expiresInSeconds;
}

/// Abstract API contract aligned with Catalyst `od_fleet_api` (`/api/v1/*`).
/// Mock development binds [MockFleetApiClient]; Catalyst Development binds `CatalystFleetApiClient`.
abstract class FleetApiClient {
  Future<DeviceRegistrationRecord> registerDevice({
    required String deviceId,
    required String platform,
    String? deviceModel,
    String? appVersion,
    String? pushToken,
  });
  Future<DriverSessionModel> checkInSession({
    required String sessionId,
    required String deviceId,
    required String routeDayId,
    String? vehicleId,
    required double latitude,
    required double longitude,
    DateTime? checkInTime,
  });
  Future<DriverSessionModel> checkOutSession({
    required String sessionId,
    required double latitude,
    required double longitude,
    DateTime? checkOutTime,
  });
  Future<DriverSessionModel?> fetchActiveSession({String? driverId});
  Future<BreakRecord> startBreak({
    required String breakId,
    required String sessionId,
    required BreakType breakType,
    required double latitude,
    required double longitude,
    DateTime? startTime,
    String? notes,
  });
  Future<BreakRecord> endBreak({
    required String breakId,
    required double latitude,
    required double longitude,
    DateTime? endTime,
  });
  Future<List<FleetDriverStatus>> fetchFleetLiveLocations();
  Future<RouteDaySummary> fetchAssignedRouteDay(String driverId);
  Future<List<TrackingConfigModel>> fetchTrackingConfigs();
  Future<LiveTrackingRequestModel> requestLiveTracking({
    required String driverId,
    required int durationMinutes,
  });
  Future<LiveTrackingRequestModel?> fetchPendingLiveTrackingRequest(String driverId);
  Future<LiveTrackingRequestModel> updateLiveTrackingStatus({
    required String requestId,
    required LiveTrackingStatus status,
    String? failureReason,
  });
  Future<GpsBatchUploadResult> uploadGpsBatch({
    required String batchId,
    required String sessionId,
    required String driverId,
    required String deviceId,
    required String routeDayId,
    required List<GpsPoint> points,
  });
  Future<SyncSubmissionResult> submitSyncEvent(SyncOutboxEvent event);
  Future<AttachmentUploadAuthorization> prepareAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String mimeType,
    required int sizeBytes,
    String? issueId,
  });
  Future<void> uploadBytesToAuthorizedUrl({
    required AttachmentUploadAuthorization authorization,
    required List<int> bytes,
  });
  Future<SyncSubmissionResult> completeAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String objectKey,
    String? issueId,
  });
}
