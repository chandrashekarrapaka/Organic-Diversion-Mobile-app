enum BreakType {
  lunch('LUNCH', 'Lunch'),
  rest('REST', 'Rest'),
  fuel('FUEL', 'Fuel'),
  maintenance('MAINTENANCE', 'Maintenance'),
  other('OTHER', 'Other');

  const BreakType(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static BreakType fromApi(String val) {
    return BreakType.values.firstWhere(
      (b) => b.apiValue.toLowerCase() == val.toLowerCase(),
      orElse: () => BreakType.other,
    );
  }
}

class BreakRecord {
  const BreakRecord({
    required this.breakId,
    required this.sessionId,
    required this.driverId,
    required this.breakType,
    required this.startTime,
    required this.status,
    this.endTime,
    this.startLatitude,
    this.startLongitude,
    this.endLatitude,
    this.endLongitude,
    this.durationSeconds,
    this.notes,
  });

  final String breakId;
  final String sessionId;
  final String driverId;
  final BreakType breakType;
  final DateTime startTime;
  final DateTime? endTime;
  final double? startLatitude;
  final double? startLongitude;
  final double? endLatitude;
  final double? endLongitude;
  final int? durationSeconds;
  final String status; // ACTIVE, ENDED
  final String? notes;

  Duration activeDurationAt(DateTime now) {
    final end = endTime ?? now;
    return end.difference(startTime);
  }
}
