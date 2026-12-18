enum StopStatus {
  assigned('Assigned'),
  enRoute('En Route'),
  arrived('Arrived'),
  completed('Completed'),
  partiallyCompleted('Partially Completed'),
  deferred('Deferred');

  const StopStatus(this.label);
  final String label;
}

class RouteStopItem {
  const RouteStopItem({
    required this.stopId,
    required this.sequenceNo,
    required this.customerName,
    required this.siteName,
    required this.address,
    required this.material,
    required this.containerSummary,
    required this.plannedQuantity,
    required this.status,
    this.serviceType,
    this.siteLatitude,
    this.siteLongitude,
    this.driverInstructions,
    this.gateInstructions,
    this.actualQuantity,
    this.notPresentQuantity,
    this.leftBehindQuantity,
    this.actualWeightLb,
    this.driverNotes,
    this.deferReason,
    this.arrivedAt,
    this.completedAt,
    this.arrivalLatitude,
    this.arrivalLongitude,
    this.arrivalAccuracyMeters,
  });

  final String stopId;
  final int sequenceNo;
  final String customerName;
  final String siteName;
  final String address;
  final String material;
  final String containerSummary;
  final int plannedQuantity;
  final StopStatus status;
  final String? serviceType;
  final double? siteLatitude;
  final double? siteLongitude;
  final String? driverInstructions;
  final String? gateInstructions;
  final int? actualQuantity;
  final int? notPresentQuantity;
  final int? leftBehindQuantity;
  final double? actualWeightLb;
  final String? driverNotes;
  final String? deferReason;
  final DateTime? arrivedAt;
  final DateTime? completedAt;
  final double? arrivalLatitude;
  final double? arrivalLongitude;
  final double? arrivalAccuracyMeters;

  RouteStopItem copyWith({
    StopStatus? status,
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
  }) {
    return RouteStopItem(
      stopId: stopId,
      sequenceNo: sequenceNo,
      customerName: customerName,
      siteName: siteName,
      address: address,
      material: material,
      containerSummary: containerSummary,
      plannedQuantity: plannedQuantity,
      status: status ?? this.status,
      serviceType: serviceType,
      siteLatitude: siteLatitude,
      siteLongitude: siteLongitude,
      driverInstructions: driverInstructions,
      gateInstructions: gateInstructions,
      actualQuantity: actualQuantity ?? this.actualQuantity,
      notPresentQuantity: notPresentQuantity ?? this.notPresentQuantity,
      leftBehindQuantity: leftBehindQuantity ?? this.leftBehindQuantity,
      actualWeightLb: actualWeightLb ?? this.actualWeightLb,
      driverNotes: driverNotes ?? this.driverNotes,
      deferReason: deferReason ?? this.deferReason,
      arrivedAt: arrivedAt ?? this.arrivedAt,
      completedAt: completedAt ?? this.completedAt,
      arrivalLatitude: arrivalLatitude ?? this.arrivalLatitude,
      arrivalLongitude: arrivalLongitude ?? this.arrivalLongitude,
      arrivalAccuracyMeters: arrivalAccuracyMeters ?? this.arrivalAccuracyMeters,
    );
  }
}

class RouteDaySummary {
  const RouteDaySummary({
    required this.routeDayId,
    required this.routeNo,
    required this.routeName,
    required this.serviceDate,
    required this.vehicleNo,
    required this.helperName,
    required this.stops,
    this.routeVersion = 1,
    this.downloadedAt,
    this.routeStatus = 'Dispatched',
  });

  final String routeDayId;
  final String routeNo;
  final String routeName;
  final String serviceDate;
  final String vehicleNo;
  final String helperName;
  final List<RouteStopItem> stops;
  final int routeVersion;
  final DateTime? downloadedAt;
  final String routeStatus;

  int get completedCount =>
      stops.where((s) => s.status == StopStatus.completed || s.status == StopStatus.partiallyCompleted).length;

  int get deferredCount => stops.where((s) => s.status == StopStatus.deferred).length;

  int get arrivedCount => stops.where((s) => s.status == StopStatus.arrived).length;

  int get resolvedCount => completedCount + deferredCount;

  int get remainingCount => stops.length - resolvedCount;

  double get progressFraction => stops.isEmpty ? 0.0 : resolvedCount / stops.length;

  bool get isDriverRouteComplete => stops.isNotEmpty && remainingCount == 0;
}

class StopQuantityValidationResult {
  const StopQuantityValidationResult({
    this.errorMessage,
    this.warningMessage,
    this.actualQuantity = 0,
    this.notPresentQuantity = 0,
    this.leftBehindQuantity = 0,
    this.actualWeightLb,
  });

  final String? errorMessage;
  final String? warningMessage;
  final int actualQuantity;
  final int notPresentQuantity;
  final int leftBehindQuantity;
  final double? actualWeightLb;

  bool get isValid => errorMessage == null;
}

/// Validates driver-entered stop collection quantities without inventing undocumented hard caps.
StopQuantityValidationResult validateStopQuantities({
  required int plannedQuantity,
  required bool partial,
  required String actualQuantityText,
  required String notPresentQuantityText,
  required String leftBehindQuantityText,
  required String actualWeightText,
}) {
  final actualParsed = int.tryParse(actualQuantityText.trim());
  if (actualParsed == null || actualParsed < 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'Enter a valid non-negative actual container quantity.',
    );
  }

  final notPresentTrimmed = notPresentQuantityText.trim();
  final notPresentParsed = notPresentTrimmed.isEmpty ? 0 : int.tryParse(notPresentTrimmed);
  if (notPresentParsed == null || notPresentParsed < 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'Not-present quantity must be a non-negative whole number.',
    );
  }

  final leftBehindTrimmed = leftBehindQuantityText.trim();
  final leftBehindParsed = leftBehindTrimmed.isEmpty ? 0 : int.tryParse(leftBehindTrimmed);
  if (leftBehindParsed == null || leftBehindParsed < 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'Left-behind quantity must be a non-negative whole number.',
    );
  }

  final weightTrimmed = actualWeightText.trim();
  double? weightParsed;
  if (weightTrimmed.isNotEmpty) {
    weightParsed = double.tryParse(weightTrimmed);
    if (weightParsed == null || weightParsed < 0) {
      return const StopQuantityValidationResult(
        errorMessage: 'Actual collected weight must be a non-negative number.',
      );
    }
  }

  if (actualParsed == 0 && notPresentParsed == 0 && leftBehindParsed == 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'All quantities cannot be 0. Use Defer Stop if no service occurred.',
    );
  }

  if (!partial && plannedQuantity > 0 && actualParsed == 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'Full completion requires at least 1 collected container, or choose Partial / Defer.',
    );
  }

  if (partial && plannedQuantity > 0 && actualParsed >= plannedQuantity && notPresentParsed == 0 && leftBehindParsed == 0) {
    return const StopQuantityValidationResult(
      errorMessage: 'Partial completion requires fewer collected containers than planned or not-present/left-behind counts.',
    );
  }

  final totalAccounted = actualParsed + notPresentParsed + leftBehindParsed;
  String? warning;
  if (plannedQuantity > 0 && totalAccounted > plannedQuantity) {
    warning = 'Total accounted containers ($totalAccounted) exceeds planned ($plannedQuantity). Verify before saving.';
  }

  return StopQuantityValidationResult(
    actualQuantity: actualParsed,
    notPresentQuantity: notPresentParsed,
    leftBehindQuantity: leftBehindParsed,
    actualWeightLb: weightParsed,
    warningMessage: warning,
  );
}
