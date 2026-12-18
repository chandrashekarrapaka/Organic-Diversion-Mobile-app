class TrackingConfigModel {
  const TrackingConfigModel({
    required this.profileName,
    required this.configVersion,
    required this.movingCaptureSeconds,
    required this.stationaryCaptureSeconds,
    required this.breakCaptureSeconds,
    required this.normalUploadSeconds,
    required this.liveCaptureSeconds,
    required this.liveUploadSeconds,
    required this.maxLiveDurationMinutes,
    required this.geofenceRadiusMeters,
    required this.gpsAccuracyThresholdMeters,
  });

  final String profileName;
  final int configVersion;
  final int movingCaptureSeconds;
  final int stationaryCaptureSeconds;
  final int breakCaptureSeconds;
  final int normalUploadSeconds;
  final int liveCaptureSeconds;
  final int liveUploadSeconds;
  final int maxLiveDurationMinutes;
  final int geofenceRadiusMeters;
  final int gpsAccuracyThresholdMeters;
}
