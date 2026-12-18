'use strict';

const { ForbiddenError, NotFoundError } = require('../shared/errors');
const { requireNonEmptyString } = require('../shared/validation');

/**
 * Resolves the authenticated driver's assigned Route Day and enriched stops from Zoho Creator.
 * Uses single-pass batch report retrieval + per-request Maps to avoid N+1 Creator API calls,
 * and handles missing/deleted lookup records gracefully.
 */
class RouteService {
  constructor({ creatorClient }) {
    this.creatorClient = creatorClient;
  }

  async _safeGetMap(reportLinkName) {
    try {
      const rows = await this.creatorClient.getRecords(reportLinkName, '');
      const map = new Map();
      for (const r of rows || []) {
        if (r && r.ID) {
          map.set(String(r.ID), r);
        }
      }
      return map;
    } catch (_) {
      return new Map();
    }
  }

  _formatAddress(addr) {
    if (!addr) return '';
    if (typeof addr === 'string') return addr.trim();
    if (addr.zc_display_value) return String(addr.zc_display_value).trim();
    const parts = [
      addr.address_line_1,
      addr.address_line_2,
      addr.district_city,
      addr.state_province,
      addr.postal_code,
    ]
      .map((p) => (p ? String(p).trim() : ''))
      .filter(Boolean);
    return parts.join(', ');
  }

  async getAssignedRouteDay(auth, requestedDriverId = null) {
    if (auth.role !== 'ADMIN' && requestedDriverId && String(requestedDriverId) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s assigned route');
    }

    const driverId = auth.role === 'ADMIN' && requestedDriverId
      ? requireNonEmptyString(requestedDriverId, 'driver_id', 100)
      : requireNonEmptyString(auth.driverId, 'driver_id', 100);

    const assignments = await this.creatorClient.getRecords(
      'All_Route_Day_Assignments',
      `Employee == ${driverId} && Status == "Active"`
    );
    if (!assignments || assignments.length === 0) {
      throw new NotFoundError(`No active Route Day assignment found for driver ${driverId}`);
    }

    const driverAssignment = assignments.find((a) => a.Assignment_Role === 'Driver') || assignments[0];
    const helperAssignment = assignments.find((a) => a.Assignment_Role === 'Helper');
    const routeDayId = String(driverAssignment.Route_Day?.ID || driverAssignment.Route_Day || '');
    if (!routeDayId) {
      throw new NotFoundError('Assigned Route Day reference is missing');
    }

    const routeDay = await this.creatorClient.getRecordById('All_Route_Days', routeDayId);
    if (!routeDay) {
      throw new NotFoundError(`Route Day ${routeDayId} not found in Creator`);
    }

    const rawStops = await this.creatorClient.getRecords(
      'Route_Stops_Report',
      `Route_Day == ${routeDayId}`
    );

    const routeId = String(routeDay.Route?.ID || (typeof routeDay.Route === 'string' ? routeDay.Route : '') || '');
    const vehicleId = String(driverAssignment.Vehicle?.ID || (typeof driverAssignment.Vehicle === 'string' ? driverAssignment.Vehicle : '') || '');

    // Determine if any lookup IDs need batch enrichment (avoid unnecessary API calls)
    const needsServiceBatch = (rawStops || []).some((s) => s.Service?.ID || typeof s.Service === 'string');
    const needsSiteBatch = needsServiceBatch || (rawStops || []).some((s) => s.Sites?.ID || s['Service.Site']?.ID);

    const [routesMap, vehiclesMap, servicesMap, sitesMap, customersMap] = await Promise.all([
      routeId ? this._safeGetMap('All_Routes') : Promise.resolve(new Map()),
      vehicleId && !driverAssignment.Vehicle?.Vehicle_No ? this._safeGetMap('All_Vehicles') : Promise.resolve(new Map()),
      needsServiceBatch ? this._safeGetMap('All_Services') : Promise.resolve(new Map()),
      needsSiteBatch ? this._safeGetMap('All_Sites') : Promise.resolve(new Map()),
      needsServiceBatch || needsSiteBatch ? this._safeGetMap('All_Customers') : Promise.resolve(new Map()),
    ]);

    const routeRec = routeId ? routesMap.get(routeId) : null;
    const vehicleRec = vehicleId ? vehiclesMap.get(vehicleId) : null;

    const routeNumber = String(
      routeDay.Route?.Route_No ||
      routeRec?.Route_No ||
      routeDay.Route?.zc_display_value ||
      routeDayId
    );
    const routeName = String(
      routeDay.Route?.Route_Name ||
      routeRec?.Route_Name ||
      routeDay.Route?.zc_display_value ||
      'Assigned Route'
    );
    const vehicleNumber = String(
      driverAssignment.Vehicle?.Vehicle_No ||
      driverAssignment.Vehicle?.zc_display_value ||
      vehicleRec?.Vehicle_No ||
      vehicleId ||
      ''
    );

    const stops = (rawStops || [])
      .map((s) => {
        const svcId = String(s.Service?.ID || (typeof s.Service === 'string' ? s.Service : '') || '');
        const svc = svcId ? servicesMap.get(svcId) : null;

        const siteId = String(
          s.Sites?.ID ||
          s['Service.Site']?.ID ||
          svc?.Site?.ID ||
          (typeof svc?.Site === 'string' ? svc.Site : '') ||
          ''
        );
        const site = siteId ? sitesMap.get(siteId) : null;

        const custId = String(
          s['Service.Customer_NO']?.ID ||
          svc?.Customer_NO?.ID ||
          site?.Customer_Number?.ID ||
          ''
        );
        const cust = custId ? customersMap.get(custId) : null;

        const customerName = String(
          cust?.Customer_Name ||
          s['Service.Customer_NO']?.Customer_Name ||
          s['Service.Customer_NO']?.zc_display_value ||
          svc?.Customer_NO?.zc_display_value ||
          s.Customer_Name ||
          'Customer'
        );

        const siteName = String(
          site?.Site_Name ||
          s.Sites?.Site_Name ||
          s['Service.Site']?.Site_Name ||
          s['Service.Site']?.zc_display_value ||
          s.Site_Name ||
          'Site'
        );

        const address = this._formatAddress(site?.Collection_Address) ||
          this._formatAddress(site?.Site_Address) ||
          this._formatAddress(s['Sites.Collection_Address']) ||
          String(s.Address || '');

        const siteLat = Number(site?.Latitude ?? site?.Collection_Address?.latitude ?? s['Sites.Collection_Address']?.latitude);
        const siteLng = Number(site?.Longitude ?? site?.Collection_Address?.longitude ?? s['Sites.Collection_Address']?.longitude);

        const material = String(
          svc?.Material?.zc_display_value ||
          svc?.Material?.Material_Name ||
          s['Service.Material']?.zc_display_value ||
          s.Material ||
          'Organics'
        );

        const serviceType = svc?.Service_Type_Reference?.zc_display_value ||
          svc?.Service_Description ||
          s.Service_Type ||
          null;

        const plannedQty = Number(s.Planned_Container_Quantity || svc?.Container_Qty || svc?.Planned_Quantity || 0);
        const containerSummary = s.Container_Summary ||
          (svc?.Container_Types?.zc_display_value
            ? `${plannedQty} x ${svc.Container_Types.zc_display_value}`
            : `${plannedQty} Containers`);

        const driverInstructions = (svc?.Driver_Instructions || s['Service.Driver_Instructions'] || s.Driver_Instructions || '').trim() || null;
        const gateInstructions = (site?.Gate_Instructions || s['Sites.Gate_Instructions'] || s.Gate_Instructions || '').trim() || null;
        const driverNotes = (s.Driver_Notes || svc?.Driver_Notes || '').trim() || null;

        return {
          stop_id: String(s.ID || ''),
          sequence_no: Number(s.Sequence_No || 0),
          customer_name: customerName,
          site_name: siteName,
          address,
          site_latitude: !Number.isNaN(siteLat) && siteLat !== 0 ? siteLat : null,
          site_longitude: !Number.isNaN(siteLng) && siteLng !== 0 ? siteLng : null,
          material,
          service_type: serviceType,
          container_summary: containerSummary,
          planned_quantity: plannedQty,
          status: s.Status || 'Assigned',
          driver_instructions: driverInstructions,
          gate_instructions: gateInstructions,
          actual_quantity: s.Actual_Container_Quantity !== undefined && s.Actual_Container_Quantity !== ''
            ? Number(s.Actual_Container_Quantity)
            : null,
          not_present_quantity: s.Not_Present_Quantity !== undefined && s.Not_Present_Quantity !== ''
            ? Number(s.Not_Present_Quantity)
            : null,
          left_behind_quantity: s.Left_Behind_Quantity !== undefined && s.Left_Behind_Quantity !== ''
            ? Number(s.Left_Behind_Quantity)
            : null,
          driver_notes: driverNotes,
        };
      })
      .sort((a, b) => a.sequence_no - b.sequence_no);

    return {
      route_day_id: routeDayId,
      route_id: routeId || null,
      route_number: routeNumber,
      route_no: routeNumber,
      route_name: routeName,
      service_date: routeDay.Service_Date || '',
      vehicle_id: vehicleId || null,
      vehicle_number: vehicleNumber,
      vehicle_no: vehicleNumber,
      helper_name: helperAssignment?.Employee?.Employee_Name || helperAssignment?.Employee?.zc_display_value || '',
      route_status: routeDay.Status || 'Dispatched',
      route_version: Number(routeDay.Route_Version || 1),
      stops,
    };
  }
}

module.exports = { RouteService };
