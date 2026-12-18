class DriverSessionModel {
  const DriverSessionModel({
    required this.sessionId,
    required this.driverId,
    required this.deviceId,
    required this.routeDayId,
    required this.vehicleId,
    required this.status,
    required this.checkInTime,
    this.checkOutTime,
    this.checkInLatitude,
    this.checkInLongitude,
    this.checkOutLatitude,
    this.checkOutLongitude,
  });

  final String sessionId;
  final String driverId;
  final String deviceId;
  final String routeDayId;
  final String vehicleId;
  final String status; // ACTIVE, ON_BREAK, COMPLETED
  final DateTime checkInTime;
  final DateTime? checkOutTime;
  final double? checkInLatitude;
  final double? checkInLongitude;
  final double? checkOutLatitude;
  final double? checkOutLongitude;
}
