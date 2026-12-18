'use strict';

const crypto = require('crypto');
const { escapeZcqlString } = require('../repositories/catalystStore');
const { ConflictError, ForbiddenError, NotFoundError, ValidationError } = require('../shared/errors');
const { addMinutes, parseUtcTimestamp, toCatalystDateTime } = require('../shared/time');
const { requireNonEmptyString, requirePositiveInt } = require('../shared/validation');

const LIVE_STATES = ['Requested', 'Acknowledged', 'Active', 'Completed', 'Expired', 'Failed'];
const ALLOWED_DURATIONS = [10, 20];

class LiveTrackingService {
  constructor({ store, trackingConfigService }) {
    this.store = store;
    this.trackingConfigService = trackingConfigService;
  }

  async createRequest(auth, body) {
    const driverId = requireNonEmptyString(body.driver_id, 'driver_id', 100);
    const durationMinutes = requirePositiveInt(body.duration_minutes, 'duration_minutes', { min: 10, max: 20 });
    if (!ALLOWED_DURATIONS.includes(durationMinutes)) {
      throw new ValidationError('duration_minutes must be 10 or 20');
    }

    const liveCfg = await this.trackingConfigService.getActiveConfigByProfile('LIVE_TRACKING');
    const maxAllowed = Number(liveCfg.Maximum_Live_Duration_Minutes || 20);
    if (durationMinutes > maxAllowed) {
      throw new ValidationError(`Requested duration exceeds maximum allowed (${maxAllowed} minutes)`);
    }

    const now = new Date();
    await this.expireStaleRequestsForDriver(driverId, now);

    // Prevent overlapping active/pending live tracking requests for the same driver
    const existing = await this.store.findMany(
      'LiveTrackingRequests',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Request_Status IN ('Requested', 'Acknowledged', 'Active')`,
      { limit: 5 }
    );
    if (existing.length > 0) {
      throw new ConflictError('Driver already has an active or pending live tracking request', {
        request_id: existing[0].Request_ID,
        status: existing[0].Request_Status,
      });
    }

    const requestId = body.request_id
      ? requireNonEmptyString(body.request_id, 'request_id', 100)
      : crypto.randomUUID();
    const requestTime = toCatalystDateTime(now);
    const expiryTime = toCatalystDateTime(addMinutes(now, durationMinutes));

    const created = await this.store.insertRow('LiveTrackingRequests', {
      Request_ID: requestId,
      Driver_ID: driverId,
      Requested_By: auth.email,
      Requested_Duration_Minutes: durationMinutes,
      Request_Time: requestTime,
      Expiry_Time: expiryTime,
      Request_Status: 'Requested',
    });

    return created;
  }

  async getPendingForDriver(driverId, now = new Date()) {
    await this.expireStaleRequestsForDriver(driverId, now);
    const rows = await this.store.findMany(
      'LiveTrackingRequests',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Request_Status IN ('Requested', 'Acknowledged', 'Active')`,
      { limit: 1, orderBy: 'Request_Time DESC' }
    );
    return rows[0] || null;
  }

  async acknowledgeRequest(auth, requestId) {
    const reqRow = await this.getOwnedRequest(auth, requestId);
    const now = new Date();
    if (parseUtcTimestamp(reqRow.Expiry_Time, 'Expiry_Time') <= now) {
      return this.markExpired(reqRow);
    }
    if (reqRow.Request_Status === 'Acknowledged' || reqRow.Request_Status === 'Active') {
      return reqRow;
    }
    if (reqRow.Request_Status !== 'Requested') {
      throw new ConflictError(`Cannot acknowledge request in status ${reqRow.Request_Status}`);
    }
    const updated = await this.store.updateRow('LiveTrackingRequests', {
      ROWID: reqRow.ROWID,
      Request_Status: 'Acknowledged',
      Device_Acknowledgement_Time: toCatalystDateTime(now),
    });
    return { ...reqRow, ...updated };
  }

  async activateRequest(auth, requestId) {
    const reqRow = await this.getOwnedRequest(auth, requestId);
    const now = new Date();
    if (parseUtcTimestamp(reqRow.Expiry_Time, 'Expiry_Time') <= now) {
      return this.markExpired(reqRow);
    }
    if (reqRow.Request_Status === 'Active') {
      return reqRow;
    }
    if (!['Requested', 'Acknowledged'].includes(reqRow.Request_Status)) {
      throw new ConflictError(`Cannot activate request in status ${reqRow.Request_Status}`);
    }
    const nowUtc = toCatalystDateTime(now);
    const patch = {
      ROWID: reqRow.ROWID,
      Request_Status: 'Active',
      Activation_Time: nowUtc,
    };
    if (!reqRow.Device_Acknowledgement_Time) {
      patch.Device_Acknowledgement_Time = nowUtc;
    }
    const updated = await this.store.updateRow('LiveTrackingRequests', patch);

    const latest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(reqRow.Driver_ID)}'`
    );
    if (latest) {
      await this.store.updateRow('DriverLatestLocation', {
        ROWID: latest.ROWID,
        Tracking_Profile: 'LIVE_TRACKING',
        Server_Updated_Time: nowUtc,
      });
    }

    return { ...reqRow, ...updated };
  }

  async completeOrFailRequest(auth, requestId, { status, failureReason = '' }) {
    const reqRow = await this.getOwnedRequest(auth, requestId);
    if (!['Completed', 'Failed'].includes(status)) {
      throw new ValidationError('status must be Completed or Failed');
    }
    if (['Completed', 'Expired', 'Failed'].includes(reqRow.Request_Status)) {
      return reqRow;
    }
    const nowUtc = toCatalystDateTime();
    const updated = await this.store.updateRow('LiveTrackingRequests', {
      ROWID: reqRow.ROWID,
      Request_Status: status,
      Completion_Time: nowUtc,
      Failure_Reason: status === 'Failed' ? String(failureReason || 'Device reported failure') : '',
    });
    await this.revertDriverProfileToNormal(reqRow.Driver_ID);
    return { ...reqRow, ...updated };
  }

  async expireStaleRequestsForDriver(driverId, now = new Date()) {
    const candidates = await this.store.findMany(
      'LiveTrackingRequests',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Request_Status IN ('Requested', 'Acknowledged', 'Active')`,
      { limit: 20 }
    );
    for (const row of candidates) {
      if (parseUtcTimestamp(row.Expiry_Time, 'Expiry_Time') <= now) {
        await this.markExpired(row);
      }
    }
  }

  async markExpired(row) {
    const nowUtc = toCatalystDateTime();
    const updated = await this.store.updateRow('LiveTrackingRequests', {
      ROWID: row.ROWID,
      Request_Status: 'Expired',
      Completion_Time: nowUtc,
    });
    await this.revertDriverProfileToNormal(row.Driver_ID);
    return { ...row, ...updated };
  }

  async revertDriverProfileToNormal(driverId) {
    const latest = await this.store.findOne(
      'DriverLatestLocation',
      `Driver_ID = '${escapeZcqlString(driverId)}'`
    );
    if (latest && latest.Tracking_Profile === 'LIVE_TRACKING') {
      const nextProfile = latest.Driver_Status === 'ON_BREAK' ? 'BREAK' : 'NORMAL';
      await this.store.updateRow('DriverLatestLocation', {
        ROWID: latest.ROWID,
        Tracking_Profile: nextProfile,
        Server_Updated_Time: toCatalystDateTime(),
      });
    }
  }

  async getOwnedRequest(auth, requestId) {
    const id = requireNonEmptyString(requestId, 'request_id', 100);
    const row = await this.store.findOne('LiveTrackingRequests', `Request_ID = '${escapeZcqlString(id)}'`);
    if (!row) {
      throw new NotFoundError(`LiveTrackingRequest ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(row.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s live tracking request');
    }
    return row;
  }
}

module.exports = { LiveTrackingService, LIVE_STATES, ALLOWED_DURATIONS };
