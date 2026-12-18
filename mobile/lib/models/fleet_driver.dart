class FleetDriverStatus {
  const FleetDriverStatus({
    required this.driverId,
    required this.driverName,
    required this.vehicleNo,
    required this.routeNo,
    required this.driverStatus,
    required this.trackingProfile,
    required this.connectivityStatus,
    required this.stopsCompleted,
    required this.stopsTotal,
    required this.lastUpdatedLabel,
    required this.latitude,
    required this.longitude,
  });

  final String driverId;
  final String driverName;
  final String vehicleNo;
  final String routeNo;
  final String driverStatus; // ACTIVE, ON_BREAK, OFFLINE
  final String trackingProfile; // NORMAL, BREAK, LIVE_TRACKING
  final String connectivityStatus; // ONLINE, OFFLINE
  final int stopsCompleted;
  final int stopsTotal;
  final String lastUpdatedLabel;
  final double latitude;
  final double longitude;
}
