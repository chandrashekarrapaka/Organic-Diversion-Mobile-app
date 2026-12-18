'use strict';

const crypto = require('crypto');
const { escapeZcqlString } = require('../repositories/catalystStore');
const { ConflictError, ForbiddenError, NotFoundError, ValidationError } = require('../shared/errors');
const { validateLatitude, validateLongitude } = require('../shared/geo');
const { parseUtcTimestamp, toCatalystDateTime } = require('../shared/time');
const { requireEnum, requireNonEmptyString, requirePositiveInt } = require('../shared/validation');

const BREAK_TYPES = ['LUNCH', 'REST', 'FUEL', 'MAINTENANCE', 'OTHER'];

class BreakService {
  constructor(store) {
    this.store = store;
  }

  async startBreak(auth, body) {
    const sessionId = requireNonEmptyString(body.session_id, 'session_id', 100);
    const breakType = requireEnum(body.break_type, BREAK_TYPES, 'break_type');
    const breakId = body.break_id
      ? requireNonEmptyString(body.break_id, 'break_id', 100)
      : crypto.randomUUID();
    const lat = validateLatitude(body.latitude, 'latitude');
    const lng = validateLongitude(body.longitude, 'longitude');
    const startDate = body.start_time ? parseUtcTimestamp(body.start_time, 'start_time') : new Date();
    const startUtc = toCatalystDateTime(startDate);

    // Verify active session & ownership
    const session = await this.store.findOne('DriverSessions', `Session_ID = '${escapeZcqlString(sessionId)}'`);
    if (!session) {
      throw new NotFoundError(`Session ${sessionId} not found`);
    }
    if (auth.role !== 'ADMIN' && String(session.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot start a break on another driver’s session');
    }

    // Idempotent check by Break_ID
    const existingById = await this.store.findOne('BreakRecords', `Break_ID = '${escapeZcqlString(breakId)}'`);
    if (existingById) {
      if (String(existingById.Driver_ID) !== String(session.Driver_ID)) {
        throw new ForbiddenError('Break belongs to another driver');
      }
      return { breakRecord: existingById, duplicate: true };
    }

    if (session.Session_Status !== 'ACTIVE' && session.Session_Status !== 'ON_BREAK') {
      throw new ConflictError(`Cannot start break when session is ${session.Session_Status}`);
    }

    // Prevent overlapping active breaks on this session
    const activeBreaks = await this.store.findMany(
      'BreakRecords',
      `Session_ID = '${escapeZcqlString(sessionId)}' AND Break_Status = 'ACTIVE'`,
      { limit: 5 }
    );
    if (activeBreaks.length > 0) {
      throw new ConflictError('An active break is already in progress for this session', {
        active_break_id: activeBreaks[0].Break_ID,
      });
    }

    const created = await this.store.insertRow('BreakRecords', {
      Break_ID: breakId,
      Session_ID: session.Session_ID,
      Driver_ID: session.Driver_ID,
      Route_Day_ID: session.Route_Day_ID,
      Break_Type: breakType,
      Break_Start_Time: startUtc,
      Start_Latitude: lat,
      Start_Longitude: lng,
      Break_Status: 'ACTIVE',
      Notes: body.notes ? String(body.notes) : '',
    });

    await this.store.updateRow('DriverSessions', {
      ROWID: session.ROWID,
      Session_Status: 'ON_BREAK',
      Modified_Time: toCatalystDateTime(),
    });

    // Keep DriverLatestLocation updated so dashboard sees ON_BREAK + BREAK profile
    const latest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(session.Driver_ID)}'`
    );
    if (latest) {
      await this.store.updateRow('DriverLatestLocation', {
        ROWID: latest.ROWID,
        Driver_Status: 'ON_BREAK',
        Tracking_Profile: 'BREAK',
        Server_Updated_Time: toCatalystDateTime(),
      });
    }

    return { breakRecord: created, duplicate: false };
  }

  async endBreak(auth, body) {
    const breakId = requireNonEmptyString(body.break_id, 'break_id', 100);
    const brk = await this.store.findOne('BreakRecords', `Break_ID = '${escapeZcqlString(breakId)}'`);
    if (!brk) {
      throw new NotFoundError(`Break ${breakId} not found`);
    }
    if (auth.role !== 'ADMIN' && String(brk.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot end another driver’s break');
    }

    if (brk.Break_Status === 'ENDED') {
      return { breakRecord: brk, duplicate: true };
    }

    const lat = validateLatitude(body.latitude, 'latitude');
    const lng = validateLongitude(body.longitude, 'longitude');
    const endDate = body.end_time ? parseUtcTimestamp(body.end_time, 'end_time') : new Date();
    const startDate = parseUtcTimestamp(brk.Break_Start_Time, 'Break_Start_Time');

    if (endDate < startDate) {
      throw new ValidationError('end_time cannot be earlier than break_start_time');
    }

    const durationSec = Math.max(0, Math.round((endDate.getTime() - startDate.getTime()) / 1000));
    const updated = await this.store.updateRow('BreakRecords', {
      ROWID: brk.ROWID,
      Break_End_Time: toCatalystDateTime(endDate),
      End_Latitude: lat,
      End_Longitude: lng,
      Duration_Seconds: durationSec,
      Break_Status: 'ENDED',
      Notes: body.notes !== undefined ? String(body.notes) : brk.Notes,
    });

    const session = await this.store.findOne(
      'DriverSessions',
      `Session_ID = '${escapeZcqlString(brk.Session_ID)}'`
    );
    if (session && session.Session_Status === 'ON_BREAK') {
      await this.store.updateRow('DriverSessions', {
        ROWID: session.ROWID,
        Session_Status: 'ACTIVE',
        Modified_Time: toCatalystDateTime(),
      });
    }

    const latest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(brk.Driver_ID)}'`
    );
    if (latest) {
      await this.store.updateRow('DriverLatestLocation', {
        ROWID: latest.ROWID,
        Driver_Status: 'ACTIVE',
        Tracking_Profile: 'NORMAL',
        Server_Updated_Time: toCatalystDateTime(),
      });
    }

    return { breakRecord: { ...brk, ...updated }, duplicate: false };
  }

  async getActiveBreak(auth, sessionId) {
    const id = requireNonEmptyString(sessionId, 'session_id', 100);
    const session = await this.store.findOne('DriverSessions', `Session_ID = '${escapeZcqlString(id)}'`);
    if (!session) {
      throw new NotFoundError(`Session ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(session.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s break');
    }
    const rows = await this.store.findMany(
      'BreakRecords',
      `Session_ID = '${escapeZcqlString(id)}' AND Break_Status = 'ACTIVE'`,
      { limit: 1 }
    );
    return rows[0] || null;
  }

  async getBreakHistory(auth, { sessionId, driverId, offset = 0, limit = 50 }) {
    const safeLimit = requirePositiveInt(limit, 'limit', { min: 1, max: 300 });
    const safeOffset = Number(offset) >= 0 ? Number(offset) : 0;

    if (sessionId) {
      const session = await this.store.findOne('DriverSessions', `Session_ID = '${escapeZcqlString(sessionId)}'`);
      if (!session) throw new NotFoundError(`Session ${sessionId} not found`);
      if (auth.role !== 'ADMIN' && String(session.Driver_ID) !== String(auth.driverId)) {
        throw new ForbiddenError('Cannot access another driver’s break history');
      }
      return this.store.findMany('BreakRecords', `Session_ID = '${escapeZcqlString(sessionId)}'`, {
        offset: safeOffset,
        limit: safeLimit,
        orderBy: 'Break_Start_Time DESC',
      });
    }

    const targetDriverId = auth.role === 'ADMIN' && driverId ? driverId : auth.driverId;
    if (!targetDriverId && auth.role !== 'ADMIN') {
      throw new ForbiddenError('Driver identity required');
    }
    const where = targetDriverId ? `Driver_ID = '${escapeZcqlString(targetDriverId)}'` : '';
    return this.store.findMany('BreakRecords', where, {
      offset: safeOffset,
      limit: safeLimit,
      orderBy: 'Break_Start_Time DESC',
    });
  }
}

module.exports = { BreakService, BREAK_TYPES };
