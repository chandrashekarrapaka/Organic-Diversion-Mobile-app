enum TrackingProfileType {
  normal('NORMAL', 'Normal'),
  breakMode('BREAK', 'Break'),
  liveTracking('LIVE_TRACKING', 'Live Tracking'),
  stopped('STOPPED', 'Stopped');

  const TrackingProfileType(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static TrackingProfileType fromApi(String val) {
    return TrackingProfileType.values.firstWhere(
      (p) => p.apiValue == val,
      orElse: () => TrackingProfileType.normal,
    );
  }
}

class GpsPoint {
  const GpsPoint({
    required this.pointId,
    required this.sessionId,
    required this.driverId,
    required this.deviceId,
    required this.routeDayId,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.trackingProfile,
    required this.capturedAt,
    this.speed,
    this.heading,
    this.batteryPct,
    this.networkStatus,
    this.batchId,
    this.uploadStatus = 'pending',
  });

  final String pointId;
  final String sessionId;
  final String driverId;
  final String deviceId;
  final String routeDayId;
  final double latitude;
  final double longitude;
  final double accuracy;
  final double? speed;
  final double? heading;
  final int? batteryPct;
  final String? networkStatus;
  final TrackingProfileType trackingProfile;
  final DateTime capturedAt;
  final String? batchId;
  final String uploadStatus; // pending, uploaded, failed

  Map<String, Object?> toBatchJson() {
    final map = <String, Object?>{
      'point_id': pointId,
      'lat': latitude,
      'lng': longitude,
      'ts': capturedAt.toUtc().toIso8601String(),
      'acc': accuracy,
      'profile': trackingProfile.apiValue,
    };
    if (speed != null) map['spd'] = speed;
    if (heading != null) map['hdg'] = heading;
    return map;
  }
}

class GpsBatchUploadResult {
  const GpsBatchUploadResult({
    required this.batchId,
    required this.accepted,
    this.duplicate = false,
    this.errorMessage,
  });

  final String batchId;
  final bool accepted;
  final bool duplicate;
  final String? errorMessage;
}
