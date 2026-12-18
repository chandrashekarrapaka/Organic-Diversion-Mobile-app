import '../../models/route_stop.dart';

/// Clearly separated local DEMO/UAT route dataset matching the approved
/// Development UAT Route Day (`Friday AM 422`, `18-Dec-2026`, Vehicle `422`, 25 stops).
/// Never mixes with live Catalyst API responses.
class DemoRouteData {
  const DemoRouteData._();

  static RouteDaySummary fridayAm422DemoRoute({int version = 1}) {
    const rawStops = <Map<String, Object>>[
      {'id': 'DEMO-STOP-01', 'seq': 1, 'cust': 'Shoprite of Warminster', 'site': 'Shoprite of Warminster #439', 'addr': '942 W Street Road, Warminster, PA, 18974', 'lat': 40.209575, 'lng': -75.108597, 'svc': 'UAT Dummy Service - Shoprite of Warminster #439', 'qty': 4, 'done': true},
      {'id': 'DEMO-STOP-02', 'seq': 2, 'cust': 'Shoprite Supermarkets, Inc', 'site': 'Shoprite of Roosevelt Boulevard #532', 'addr': '11000 Roosevelt Boulevard, Philadelphia, PA, 19116', 'lat': 40.021350, 'lng': -75.140365, 'svc': 'Service - Food Waste Recycling', 'qty': 6, 'done': true},
      {'id': 'DEMO-STOP-03', 'seq': 3, 'cust': 'Wawa, Inc.', 'site': 'Wawa #0252', 'addr': '4371 Richmond Street, Philadelphia, PA, 19137', 'lat': 40.002100, 'lng': -75.084200, 'svc': 'Service - Food Waste Recycling', 'qty': 3},
      {'id': 'DEMO-STOP-04', 'seq': 4, 'cust': 'Wawa, Inc.', 'site': 'Wawa #8013', 'addr': '2535 Aramingo Avenue, Philadelphia, PA, 19135', 'lat': 39.985400, 'lng': -75.111200, 'svc': 'Service - Food Waste Recycling', 'qty': 3},
      {'id': 'DEMO-STOP-05', 'seq': 5, 'cust': "Brown's Super Stores, Inc.", 'site': 'Shoprite of Fox Street #430', 'addr': '3413 Fox Street, Philadelphia, PA, 19129', 'lat': 40.011200, 'lng': -75.164500, 'svc': 'Service - Food Waste Recycling', 'qty': 8, 'instr': 'Use rear receiving dock bay 2.'},
      {'id': 'DEMO-STOP-06', 'seq': 6, 'cust': "Brown's Super Stores, Inc.", 'site': 'Shoprite of Parkside #419', 'addr': '1575 N 52nd Street, Philadelphia, PA, 19131', 'lat': 39.978900, 'lng': -75.224100, 'svc': 'Service - Food Waste Recycling', 'qty': 6},
      {'id': 'DEMO-STOP-07', 'seq': 7, 'cust': "Brown's Super Stores, Inc.", 'site': 'Fresh Grocer of Monument Avenue #456', 'addr': '4160 Monument Avenue, Philadelphia, PA, 19131', 'lat': 40.004600, 'lng': -75.209800, 'svc': 'Service - Food Waste Recycling', 'qty': 5},
      {'id': 'DEMO-STOP-08', 'seq': 8, 'cust': "Brown's Super Stores, Inc.", 'site': 'Shoprite of Roxborough #519', 'addr': '6901 Ridge Avenue, Philadelphia, PA, 19128', 'lat': 40.044200, 'lng': -75.226300, 'svc': 'Service - Food Waste Recycling', 'qty': 6},
      {'id': 'DEMO-STOP-09', 'seq': 9, 'cust': "Brown's Super Stores, Inc.", 'site': 'Fresh Grocer of Wyncote #415', 'addr': '1000 Easton Road, Wyncote, PA, 19095', 'lat': 40.100660, 'lng': -75.153410, 'svc': 'Service - Food Waste Recycling', 'qty': 5, 'gate': 'Enter via loading lane behind Cedarbrook Plaza.'},
      {'id': 'DEMO-STOP-10', 'seq': 10, 'cust': 'Wawa, Inc.', 'site': 'Wawa #8080', 'addr': '8250 Limekiln Pike, Wyncote, PA, 19095', 'lat': 40.081900, 'lng': -75.161400, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-11', 'seq': 11, 'cust': "Brown's Super Stores, Inc.", 'site': 'Shoprite of Cheltenham #426', 'addr': '2385 Cheltenham Avenue, Philadelphia, PA, 19150', 'lat': 40.072400, 'lng': -75.171800, 'svc': 'Service - Food Waste Recycling', 'qty': 7},
      {'id': 'DEMO-STOP-12', 'seq': 12, 'cust': 'Wakefern Food Corp.', 'site': 'Shoprite of Front & Olney #537', 'addr': '101 E Olney Avenue, Philadelphia, PA, 19120', 'lat': 40.036500, 'lng': -75.122800, 'svc': 'Service - Food Waste Recycling', 'qty': 6},
      {'id': 'DEMO-STOP-13', 'seq': 13, 'cust': 'Wakefern Food Corp.', 'site': 'Shoprite of Oxford & Levick #402', 'addr': '6301 Oxford Avenue, Philadelphia, PA, 19111', 'lat': 40.046800, 'lng': -75.084900, 'svc': 'Service - Food Waste Recycling', 'qty': 6},
      {'id': 'DEMO-STOP-14', 'seq': 14, 'cust': 'Wawa, Inc.', 'site': 'Wawa #0115', 'addr': '6460 Bustleton Avenue, Philadelphia, PA, 19149', 'lat': 40.039700, 'lng': -75.063100, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-15', 'seq': 15, 'cust': 'Wawa, Inc.', 'site': 'Wawa #8052', 'addr': '7001 Roosevelt Boulevard, Philadelphia, PA, 19149', 'lat': 40.046200, 'lng': -75.051800, 'svc': 'Service - Food Waste Recycling', 'qty': 3},
      {'id': 'DEMO-STOP-16', 'seq': 16, 'cust': 'SFM, LLC d/b/a Sprouts Farmer Market', 'site': 'Sprouts Farmer Market #854', 'addr': '2327 Cottman Avenue, Philadelphia, PA, 19149', 'lat': 40.048900, 'lng': -75.049300, 'svc': 'Service - Food Waste Recycling', 'qty': 5},
      {'id': 'DEMO-STOP-17', 'seq': 17, 'cust': 'Wawa, Inc.', 'site': 'Wawa #8087', 'addr': '7912 Roosevelt Boulevard, Philadelphia, PA, 19152', 'lat': 40.059800, 'lng': -75.039400, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-18', 'seq': 18, 'cust': 'Wawa, Inc.', 'site': 'Wawa #0108', 'addr': '9456 State Road, Philadelphia, PA, 19114', 'lat': 40.048100, 'lng': -74.996500, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-19', 'seq': 19, 'cust': 'McMenamin Family Shoprite', 'site': 'Shoprite of Morrell Plaza #450', 'addr': '9910 Frankford Avenue, Philadelphia, PA, 19114', 'lat': 40.068900, 'lng': -74.991200, 'svc': 'Service - Food Waste Recycling', 'qty': 6},
      {'id': 'DEMO-STOP-20', 'seq': 20, 'cust': "Mom's Organic Market", 'site': "Mom's Organic Market - Abington", 'addr': '925 Easton Road, Abington, PA, 19001', 'lat': 40.123400, 'lng': -75.118700, 'svc': 'Service - Food Waste Recycling', 'qty': 4},
      {'id': 'DEMO-STOP-21', 'seq': 21, 'cust': 'SFM, LLC d/b/a Sprouts Farmer Market', 'site': 'Sprouts Farmer Market #851', 'addr': '2001 Welsh Road, Dresher, PA, 19025', 'lat': 40.153800, 'lng': -75.158900, 'svc': 'Service - Food Waste Recycling', 'qty': 5},
      {'id': 'DEMO-STOP-22', 'seq': 22, 'cust': 'Wawa, Inc.', 'site': 'Wawa #0149', 'addr': '10 Davidsille Road, Warminster, PA, 18974', 'lat': 40.194500, 'lng': -75.091200, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-23', 'seq': 23, 'cust': 'Wawa, Inc.', 'site': 'Wawa #8055', 'addr': '555 W Street Road, Warminster, PA, 18974', 'lat': 40.205100, 'lng': -75.100400, 'svc': 'Service - Food Waste Recycling', 'qty': 2},
      {'id': 'DEMO-STOP-24', 'seq': 24, 'cust': "McCaffrey's", 'site': "McCaffrey's - Simply Fresh", 'addr': '200 W State Street, Doylestown, PA, 18901', 'lat': 40.310200, 'lng': -75.132800, 'svc': 'Service - Food Waste Recycling', 'qty': 5},
      {'id': 'DEMO-STOP-25', 'seq': 25, 'cust': "McCaffrey's", 'site': "McCaffrey's - New Hope", 'addr': '300 W Bridge Street, New Hope, PA, 18938', 'lat': 40.364100, 'lng': -74.956200, 'svc': 'Service - Food Waste Recycling', 'qty': 5},
    ];

    final stops = rawStops.map((s) {
      final isDone = s['done'] == true;
      final qty = s['qty'] as int;
      return RouteStopItem(
        stopId: s['id'] as String,
        sequenceNo: s['seq'] as int,
        customerName: s['cust'] as String,
        siteName: s['site'] as String,
        address: s['addr'] as String,
        siteLatitude: s['lat'] as double,
        siteLongitude: s['lng'] as double,
        material: 'Organics',
        serviceType: s['svc'] as String,
        containerSummary: '$qty Containers (64G Carts)',
        plannedQuantity: qty,
        status: isDone ? StopStatus.completed : StopStatus.assigned,
        actualQuantity: isDone ? qty : null,
        actualWeightLb: isDone ? qty * 112.5 : null,
        driverInstructions: s['instr'] as String?,
        gateInstructions: s['gate'] as String?,
      );
    }).toList();

    return RouteDaySummary(
      routeDayId: 'DEMO-RD-FRI422',
      routeNo: '5105',
      routeName: 'Friday AM 422',
      serviceDate: '18-Dec-2026',
      vehicleNo: '422',
      helperName: 'DEMO / UAT',
      routeStatus: 'Scheduled',
      routeVersion: version,
      stops: stops,
    );
  }
}
