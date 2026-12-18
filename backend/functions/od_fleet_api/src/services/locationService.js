'use strict';

const crypto = require('crypto');
const { escapeZcqlString } = require('../repositories/catalystStore');
const { ForbiddenError, NotFoundError, ValidationError } = require('../shared/errors');
const {
  toPreciseCoordString,
  validateLatitude,
  validateLongitude,
  validateOptionalAccuracy,
} = require('../shared/geo');
const { parseUtcTimestamp, toCatalystDateTime } = require('../shared/time');
const { requireNonEmptyString, requirePositiveInt } = require('../shared/validation');

const MAX_BATCH_POINTS = 500;

class LocationService {
  constructor({ store, trackingConfigService, liveTrackingService }) {
    this.store = store;
    this.trackingConfigService = trackingConfigService;
    this.liveTrackingService = liveTrackingService;
  }

  async uploadGpsBatch(auth, body) {
    const sessionId = requireNonEmptyString(body.session_id, 'session_id', 100);
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const batchId = body.batch_id
      ? requireNonEmptyString(body.batch_id, 'batch_id', 100)
      : crypto.randomUUID();

    if (!Array.isArray(body.points) || body.points.length === 0) {
      throw new ValidationError('points must be a non-empty array');
    }
    if (body.points.length > MAX_BATCH_POINTS) {
      throw new ValidationError(`points cannot exceed ${MAX_BATCH_POINTS} per batch`);
    }

    // Verify session & ownership
    const session = await this.store.findOne('DriverSessions', `Session_ID = '${escapeZcqlString(sessionId)}'`);
    if (!session) {
      throw new NotFoundError(`Session ${sessionId} not found`);
    }
    if (auth.role !== 'ADMIN' && String(session.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot upload GPS data for another driver’s session');
    }
    if (String(session.Device_ID) !== String(deviceId)) {
      throw new ForbiddenError('Device does not match active session device');
    }

    // Idempotent duplicate batch check
    const existingBatch = await this.store.findOne(
      'DriverLocationBatches',
      `Batch_ID = '${escapeZcqlString(batchId)}'`
    );
    if (existingBatch) {
      const activeOverride = await this.liveTrackingService.getPendingForDriver(session.Driver_ID);
      return {
        batch_id: existingBatch.Batch_ID,
        duplicate: true,
        point_count: Number(existingBatch.Point_Count),
        live_tracking_request: activeOverride,
      };
    }

    // Validate and normalize every point, preserving original timestamps and precision
    const normalizedPoints = body.points.map((pt, idx) => {
      const lat = validateLatitude(pt.latitude ?? pt.lat, `points[${idx}].latitude`);
      const lng = validateLongitude(pt.longitude ?? pt.lng, `points[${idx}].longitude`);
      const tsDate = parseUtcTimestamp(pt.timestamp ?? pt.ts, `points[${idx}].timestamp`);
      const acc = validateOptionalAccuracy(pt.accuracy ?? pt.acc, `points[${idx}].accuracy`);
      const spd = pt.speed !== undefined || pt.spd !== undefined ? Number(pt.speed ?? pt.spd) : null;
      const hdg = pt.heading !== undefined || pt.hdg !== undefined ? Number(pt.heading ?? pt.hdg) : null;
      if (spd !== null && (Number.isNaN(spd) || spd < 0)) {
        throw new ValidationError(`points[${idx}].speed must be a non-negative number`);
      }
      if (hdg !== null && (Number.isNaN(hdg) || hdg < 0 || hdg > 360)) {
        throw new ValidationError(`points[${idx}].heading must be between 0 and 360`);
      }
      return {
        lat,
        lng,
        ts: tsDate.toISOString(),
        tsMs: tsDate.getTime(),
        acc,
        spd,
        hdg,
      };
    });

    // Sort chronologically to find batch start/end and newest point (handles out-of-order points)
    const sorted = [...normalizedPoints].sort((a, b) => a.tsMs - b.tsMs);
    const batchStartUtc = toCatalystDateTime(new Date(sorted[0].tsMs));
    const batchEndUtc = toCatalystDateTime(new Date(sorted[sorted.length - 1].tsMs));
    const newestPoint = sorted[sorted.length - 1];
    const nowUtc = toCatalystDateTime();

    const compactPoints = sorted.map(({ lat, lng, ts, acc, spd, hdg }) => {
      const entry = { lat, lng, ts };
      if (acc !== null) entry.acc = acc;
      if (spd !== null) entry.spd = spd;
      if (hdg !== null) entry.hdg = hdg;
      return entry;
    });

    await this.store.insertRow('DriverLocationBatches', {
      Batch_ID: batchId,
      Session_ID: session.Session_ID,
      Driver_ID: session.Driver_ID,
      Device_ID: deviceId,
      Route_Day_ID: session.Route_Day_ID,
      Batch_Start_Time: batchStartUtc,
      Batch_End_Time: batchEndUtc,
      Point_Count: compactPoints.length,
      Location_Points_JSON: JSON.stringify(compactPoints),
      Upload_Time: nowUtc,
      Processing_Status: 'PROCESSED',
      Created_Time: nowUtc,
    });

    // Check active live tracking override (auto-expires stale requests)
    const activeOverride = await this.liveTrackingService.getPendingForDriver(session.Driver_ID);
    const activeProfile =
      activeOverride && activeOverride.Request_Status === 'Active'
        ? 'LIVE_TRACKING'
        : session.Session_Status === 'ON_BREAK'
          ? 'BREAK'
          : 'NORMAL';

    // Upsert DriverLatestLocation ONLY if incoming newest point is newer than stored Location_Timestamp
    const currentLatest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(session.Driver_ID)}'`
    );
    let latestUpdated = false;

    if (!currentLatest || newestPoint.tsMs >= parseUtcTimestamp(currentLatest.Location_Timestamp, 'Location_Timestamp').getTime()) {
      const latestPayload = {
        Driver_ID: session.Driver_ID,
        Session_ID: session.Session_ID,
        Device_ID: deviceId,
        Route_Day_ID: session.Route_Day_ID,
        Vehicle_ID: session.Vehicle_ID || '',
        Latitude: newestPoint.lat,
        Longitude: newestPoint.lng,
        Latitude_Precise: toPreciseCoordString(newestPoint.lat),
        Longitude_Precise: toPreciseCoordString(newestPoint.lng),
        Accuracy: newestPoint.acc,
        Speed: newestPoint.spd,
        Heading: newestPoint.hdg,
        Location_Timestamp: toCatalystDateTime(new Date(newestPoint.tsMs)),
        Server_Updated_Time: nowUtc,
        Driver_Status: session.Session_Status === 'ON_BREAK' ? 'ON_BREAK' : 'ACTIVE',
        Tracking_Profile: activeProfile,
        Last_Heartbeat: nowUtc,
        Connectivity_Status: 'ONLINE',
      };

      if (currentLatest) {
        await this.store.updateRow('DriverLatestLocation', {
          ROWID: currentLatest.ROWID,
          ...latestPayload,
        });
      } else {
        await this.store.insertRow('DriverLatestLocation', latestPayload);
      }
      latestUpdated = true;
    }

    const configs = await this.trackingConfigService.getActiveConfigs();

    return {
      batch_id: batchId,
      duplicate: false,
      point_count: compactPoints.length,
      latest_location_updated: latestUpdated,
      tracking_profile: activeProfile,
      live_tracking_request: activeOverride,
      configs,
    };
  }

  async updateHeartbeat(auth, body) {
    const driverId = auth.driverId || requireNonEmptyString(body.driver_id, 'driver_id', 100);
    if (auth.role !== 'ADMIN' && String(driverId) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot update heartbeat for another driver');
    }
    const status = body.connectivity_status ? String(body.connectivity_status).toUpperCase() : 'ONLINE';
    const nowUtc = toCatalystDateTime();

    const latest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(driverId)}'`
    );
    if (latest) {
      await this.store.updateRow('DriverLatestLocation', {
        ROWID: latest.ROWID,
        Last_Heartbeat: nowUtc,
        Connectivity_Status: status,
        Server_Updated_Time: nowUtc,
      });
    }

    const pendingLive = await this.liveTrackingService.getPendingForDriver(driverId);
    return {
      driver_id: driverId,
      last_heartbeat: nowUtc,
      connectivity_status: status,
      live_tracking_request: pendingLive,
    };
  }

  async getLatestLocation(auth, driverId) {
    const targetId = driverId || auth.driverId;
    if (!targetId) {
      throw new ValidationError('driver_id is required');
    }
    if (auth.role !== 'ADMIN' && String(targetId) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s location');
    }
    const row = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(targetId)}'`
    );
    if (!row) {
      throw new NotFoundError(`No location recorded for driver ${targetId}`);
    }
    return formatLatestLocation(row);
  }

  async getFleetLatestLocations() {
    // 1 row per driver; respects 300-row ZCQL cap
    const rows = await this.store.findMany('DriverLatestLocation', '', {
      limit: 300,
      orderBy: 'Server_Updated_Time DESC',
    });
    return rows.map(formatLatestLocation);
  }

  async getLocationHistory(auth, { driverId, sessionId, fromTime, toTime, offset = 0, limit = 50 }) {
    const targetDriverId = auth.role === 'ADMIN' && driverId ? driverId : auth.driverId;
    if (!targetDriverId && auth.role !== 'ADMIN') {
      throw new ForbiddenError('Driver identity required');
    }
    if (auth.role !== 'ADMIN' && String(targetDriverId) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s location history');
    }

    const safeLimit = requirePositiveInt(limit, 'limit', { min: 1, max: 300 });
    const safeOffset = Number(offset) >= 0 ? Number(offset) : 0;

    const clauses = [];
    if (targetDriverId) clauses.push(`Driver_ID = '${escapeZcqlString(targetDriverId)}'`);
    if (sessionId) clauses.push(`Session_ID = '${escapeZcqlString(sessionId)}'`);
    if (fromTime) clauses.push(`Batch_Start_Time >= '${escapeZcqlString(toCatalystDateTime(parseUtcTimestamp(fromTime, 'from')))}'`);
    if (toTime) clauses.push(`Batch_End_Time <= '${escapeZcqlString(toCatalystDateTime(parseUtcTimestamp(toTime, 'to')))}'`);

    const batches = await this.store.findMany('DriverLocationBatches', clauses.join(' AND '), {
      offset: safeOffset,
      limit: safeLimit,
      orderBy: 'Batch_Start_Time ASC',
    });

    return batches.map((b) => ({
      batch_id: b.Batch_ID,
      session_id: b.Session_ID,
      driver_id: b.Driver_ID,
      route_day_id: b.Route_Day_ID,
      batch_start_time: b.Batch_Start_Time,
      batch_end_time: b.Batch_End_Time,
      point_count: Number(b.Point_Count),
      points: safeParseJson(b.Location_Points_JSON, []),
    }));
  }
}

function formatLatestLocation(row) {
  return {
    ...row,
    Latitude_Precise: row.Latitude_Precise || String(row.Latitude),
    Longitude_Precise: row.Longitude_Precise || String(row.Longitude),
  };
}

function safeParseJson(str, fallback) {
  try {
    return JSON.parse(str);
  } catch {
    return fallback;
  }
}

module.exports = { LocationService, MAX_BATCH_POINTS };
