enum LiveTrackingStatus {
  requested('Requested'),
  acknowledged('Acknowledged'),
  active('Active'),
  completed('Completed'),
  expired('Expired'),
  failed('Failed');

  const LiveTrackingStatus(this.apiValue);
  final String apiValue;

  static LiveTrackingStatus fromApi(String val) {
    return LiveTrackingStatus.values.firstWhere(
      (s) => s.apiValue.toLowerCase() == val.toLowerCase(),
      orElse: () => LiveTrackingStatus.requested,
    );
  }
}

class LiveTrackingRequestModel {
  const LiveTrackingRequestModel({
    required this.requestId,
    required this.driverId,
    required this.requestedBy,
    required this.durationMinutes,
    required this.requestTime,
    required this.expiryTime,
    required this.status,
    this.ackTime,
    this.activationTime,
    this.completionTime,
    this.failureReason,
  });

  final String requestId;
  final String driverId;
  final String requestedBy;
  final int durationMinutes;
  final DateTime requestTime;
  final DateTime expiryTime;
  final LiveTrackingStatus status;
  final DateTime? ackTime;
  final DateTime? activationTime;
  final DateTime? completionTime;
  final String? failureReason;

  bool isExpiredAt(DateTime now) => !expiryTime.isAfter(now);

  LiveTrackingRequestModel copyWith({
    LiveTrackingStatus? status,
    DateTime? ackTime,
    DateTime? activationTime,
    DateTime? completionTime,
    String? failureReason,
  }) {
    return LiveTrackingRequestModel(
      requestId: requestId,
      driverId: driverId,
      requestedBy: requestedBy,
      durationMinutes: durationMinutes,
      requestTime: requestTime,
      expiryTime: expiryTime,
      status: status ?? this.status,
      ackTime: ackTime ?? this.ackTime,
      activationTime: activationTime ?? this.activationTime,
      completionTime: completionTime ?? this.completionTime,
      failureReason: failureReason ?? this.failureReason,
    );
  }
}
