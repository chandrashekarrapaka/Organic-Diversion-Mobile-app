'use strict';

const crypto = require('crypto');
const { escapeZcqlString } = require('../repositories/catalystStore');
const { ConflictError, ForbiddenError, NotFoundError, ValidationError } = require('../shared/errors');
const { validateLatitude, validateLongitude } = require('../shared/geo');
const { parseUtcTimestamp, toCatalystDateTime } = require('../shared/time');
const { requireNonEmptyString, requirePositiveInt } = require('../shared/validation');

class SessionService {
  constructor({ store, deviceService, creatorClient }) {
    this.store = store;
    this.deviceService = deviceService;
    this.creatorClient = creatorClient;
  }

  async checkIn(auth, body) {
    const driverId = requireNonEmptyString(auth.driverId || body.driver_id, 'driver_id', 100);
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const routeDayId = requireNonEmptyString(body.route_day_id, 'route_day_id', 100);
    const sessionId = body.session_id
      ? requireNonEmptyString(body.session_id, 'session_id', 100)
      : crypto.randomUUID();
    const vehicleId = body.vehicle_id ? String(body.vehicle_id).trim() : '';

    const lat = validateLatitude(body.latitude, 'latitude');
    const lng = validateLongitude(body.longitude, 'longitude');
    const checkInDate = body.check_in_time
      ? parseUtcTimestamp(body.check_in_time, 'check_in_time')
      : new Date();
    const checkInUtc = toCatalystDateTime(checkInDate);
    const nowUtc = toCatalystDateTime();

    // Idempotent check by Session_ID
    const existingById = await this.store.findOne(
      'DriverSessions',
      `Session_ID = '${escapeZcqlString(sessionId)}'`
    );
    if (existingById) {
      if (String(existingById.Driver_ID) !== String(driverId)) {
        throw new ForbiddenError('Session belongs to another driver');
      }
      return { session: existingById, duplicate: true };
    }

    // 1 & 2. Validate registered & active device owned by driver
    await this.deviceService.validateAuthorizedActiveDevice(driverId, deviceId);

    // 6. Prevent duplicate active sessions for the same driver
    const activeSessions = await this.store.findMany(
      'DriverSessions',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Session_Status IN ('ACTIVE', 'ON_BREAK')`,
      { limit: 10 }
    );
    if (activeSessions.length > 0) {
      throw new ConflictError('Driver already has an active session', {
        active_session_id: activeSessions[0].Session_ID,
      });
    }

    // 3, 4, 5. Validate Route Day, active assignment & assigned vehicle in Creator
    if (this.creatorClient.isConfigured()) {
      const routeDay = await this.creatorClient.getRecordById('All_Route_Days', routeDayId);
      if (!routeDay) {
        throw new NotFoundError(`Route Day ${routeDayId} not found in Zoho Creator`);
      }

      const assignments = await this.creatorClient.getRecords(
        'All_Route_Day_Assignments',
        `Route_Day == ${routeDayId} && Employee == ${driverId} && Status == "Active"`
      );
      if (!assignments.length) {
        throw new ForbiddenError(`Driver ${driverId} does not have an active assignment for Route Day ${routeDayId}`);
      }

      const assignedVehicleId = assignments[0].Vehicle?.ID ? String(assignments[0].Vehicle.ID) : '';
      if (vehicleId && assignedVehicleId && vehicleId !== assignedVehicleId) {
        throw new ForbiddenError(`Vehicle ${vehicleId} does not match assigned vehicle ${assignedVehicleId}`);
      }
    }

    // Create Catalyst session (never duplicated to Creator)
    const created = await this.store.insertRow('DriverSessions', {
      Session_ID: sessionId,
      Driver_ID: driverId,
      Device_ID: deviceId,
      Route_Day_ID: routeDayId,
      Vehicle_ID: vehicleId,
      Check_In_Time: checkInUtc,
      Check_In_Latitude: lat,
      Check_In_Longitude: lng,
      Session_Status: 'ACTIVE',
      Created_Time: nowUtc,
      Modified_Time: nowUtc,
    });

    return { session: created, duplicate: false };
  }

  async checkOut(auth, body) {
    const sessionId = requireNonEmptyString(body.session_id, 'session_id', 100);
    const session = await this.getSessionById(auth, sessionId);

    if (session.Session_Status === 'COMPLETED') {
      return { session, duplicate: true };
    }

    const lat = validateLatitude(body.latitude, 'latitude');
    const lng = validateLongitude(body.longitude, 'longitude');
    const checkOutDate = body.check_out_time
      ? parseUtcTimestamp(body.check_out_time, 'check_out_time')
      : new Date();
    if (checkOutDate < parseUtcTimestamp(session.Check_In_Time, 'Check_In_Time')) {
      throw new ValidationError('check_out_time cannot be earlier than check_in_time');
    }

    const checkOutUtc = toCatalystDateTime(checkOutDate);
    const nowUtc = toCatalystDateTime();

    const updated = await this.store.updateRow('DriverSessions', {
      ROWID: session.ROWID,
      Check_Out_Time: checkOutUtc,
      Check_Out_Latitude: lat,
      Check_Out_Longitude: lng,
      Session_Status: 'COMPLETED',
      Modified_Time: nowUtc,
    });

    return { session: { ...session, ...updated }, duplicate: false };
  }

  async getActiveSession(auth, targetDriverId) {
    const driverId = targetDriverId || auth.driverId;
    if (!driverId) {
      throw new ValidationError('driver_id is required');
    }
    if (auth.role !== 'ADMIN' && String(driverId) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s active session');
    }
    const rows = await this.store.findMany(
      'DriverSessions',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Session_Status IN ('ACTIVE', 'ON_BREAK')`,
      { limit: 1 }
    );
    return rows[0] || null;
  }

  async getSessionById(auth, sessionId) {
    const id = requireNonEmptyString(sessionId, 'session_id', 100);
    const session = await this.store.findOne('DriverSessions', `Session_ID = '${escapeZcqlString(id)}'`);
    if (!session) {
      throw new NotFoundError(`Session ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(session.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s session');
    }
    return session;
  }

  async getSessionHistory(auth, { driverId, offset = 0, limit = 50 }) {
    const targetDriverId = auth.role === 'ADMIN' && driverId ? driverId : auth.driverId;
    if (!targetDriverId && auth.role !== 'ADMIN') {
      throw new ForbiddenError('Driver identity required');
    }
    const safeLimit = requirePositiveInt(limit, 'limit', { min: 1, max: 300 });
    const safeOffset = Number(offset) >= 0 ? Number(offset) : 0;
    const where = targetDriverId ? `Driver_ID = '${escapeZcqlString(targetDriverId)}'` : '';
    return this.store.findMany('DriverSessions', where, {
      offset: safeOffset,
      limit: safeLimit,
      orderBy: 'Check_In_Time DESC',
    });
  }
}

module.exports = { SessionService };
