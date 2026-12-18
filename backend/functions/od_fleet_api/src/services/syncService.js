'use strict';

const { escapeZcqlString } = require('../repositories/catalystStore');
const { ForbiddenError, NotFoundError, ValidationError } = require('../shared/errors');
const { validateLatitude, validateLongitude, validateOptionalAccuracy } = require('../shared/geo');
const { parseUtcTimestamp, toCatalystDateTime, toCreatorDateTime } = require('../shared/time');
const { requireEnum, requireNonEmptyString } = require('../shared/validation');

const SYNC_EVENT_TYPES = [
  'STOP_ARRIVAL',
  'STOP_COMPLETE',
  'STOP_PARTIAL',
  'STOP_DEFER',
  'ISSUE_CREATE',
  'ROUTE_STATUS_UPDATE',
];

class SyncService {
  constructor({ store, creatorClient, deviceService = null, maxRetries = 3 }) {
    this.store = store;
    this.creatorClient = creatorClient;
    this.deviceService = deviceService;
    this.maxRetries = maxRetries;
  }

  async submitEvent(auth, body) {
    const eventId = requireNonEmptyString(body.event_id, 'event_id', 100);
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const eventType = requireEnum(body.event_type, SYNC_EVENT_TYPES, 'event_type');
    const sessionId = body.session_id ? String(body.session_id).trim() : '';
    const routeDayId = body.route_day_id ? String(body.route_day_id).trim() : '';
    const clientDate = parseUtcTimestamp(body.client_timestamp, 'client_timestamp');
    const clientUtc = toCatalystDateTime(clientDate);
    const nowUtc = toCatalystDateTime();
    const driverId = auth.role === 'ADMIN'
      ? String(body.driver_id || auth.driverId || auth.userId || 'ADMIN')
      : requireNonEmptyString(auth.driverId, 'driver_id', 100);

    // Server-side device ownership validation (prevents impersonating another registered device)
    if (auth.role !== 'ADMIN' && this.deviceService) {
      await this.deviceService.validateAuthorizedActiveDevice(driverId, deviceId);
    }

    // Verify Route Day ownership via active DriverSession or Creator Route_Day_Assignments
    if (auth.role !== 'ADMIN' && routeDayId) {
      await this.verifyDriverRouteDayAccess(driverId, routeDayId);
    }

    // Idempotency check in DriverSyncEvents
    const existing = await this.store.findOne(
      'DriverSyncEvents',
      `Event_ID = '${escapeZcqlString(eventId)}'`
    );
    if (existing) {
      if (String(existing.Driver_ID) !== String(driverId) && auth.role !== 'ADMIN') {
        throw new ForbiddenError('Event belongs to another driver');
      }
      if (existing.Processing_Status === 'SYNCED') {
        return {
          event: existing,
          duplicate: true,
          synced: true,
          creator_record_id: existing.Related_Record_ID,
        };
      }
      // Retry previously FAILED event if retry count < maxRetries
      return this.processCreatorSync(existing, body, auth);
    }

    const eventRow = await this.store.insertRow('DriverSyncEvents', {
      Event_ID: eventId,
      Driver_ID: driverId,
      Device_ID: deviceId,
      Session_ID: sessionId,
      Route_Day_ID: routeDayId,
      Event_Type: eventType,
      Client_Timestamp: clientUtc,
      Server_Timestamp: nowUtc,
      Processing_Status: 'PENDING',
      Retry_Count: 0,
      Error_Details: '',
      Related_Record_ID: '',
    });

    return this.processCreatorSync(eventRow, body, auth);
  }

  async retryFailedEvent(auth, eventId, body = {}) {
    const id = requireNonEmptyString(eventId, 'event_id', 100);
    const existing = await this.store.findOne('DriverSyncEvents', `Event_ID = '${escapeZcqlString(id)}'`);
    if (!existing) {
      throw new NotFoundError(`Sync event ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(existing.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot retry another driver’s sync event');
    }
    if (existing.Processing_Status === 'SYNCED') {
      return {
        event: existing,
        duplicate: true,
        synced: true,
        creator_record_id: existing.Related_Record_ID,
      };
    }
    if (Number(existing.Retry_Count || 0) >= this.maxRetries) {
      throw new ValidationError(`Maximum retry limit (${this.maxRetries}) reached for event ${id}`);
    }
    return this.processCreatorSync(existing, body, auth);
  }

  async getEventStatus(auth, eventId) {
    const id = requireNonEmptyString(eventId, 'event_id', 100);
    const existing = await this.store.findOne('DriverSyncEvents', `Event_ID = '${escapeZcqlString(id)}'`);
    if (!existing) {
      throw new NotFoundError(`Sync event ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(existing.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s sync event');
    }
    return existing;
  }

  async processCreatorSync(eventRow, body, auth) {
    try {
      const creatorId = await this.dispatchToCreator(eventRow, body, auth);
      const updated = await this.store.updateRow('DriverSyncEvents', {
        ROWID: eventRow.ROWID,
        Processing_Status: 'SYNCED',
        Related_Record_ID: String(creatorId || ''),
        Error_Details: '',
        Server_Timestamp: toCatalystDateTime(),
      });
      return {
        event: { ...eventRow, ...updated },
        duplicate: false,
        synced: true,
        creator_record_id: String(creatorId || ''),
      };
    } catch (err) {
      const isRetryable = err.retryable !== undefined ? Boolean(err.retryable) : true;
      const nextRetry = isRetryable ? Number(eventRow.Retry_Count || 0) + 1 : this.maxRetries;
      const updated = await this.store.updateRow('DriverSyncEvents', {
        ROWID: eventRow.ROWID,
        Processing_Status: 'FAILED',
        Retry_Count: nextRetry,
        Error_Details: String(err.message || 'Creator sync failed').slice(0, 2000),
        Server_Timestamp: toCatalystDateTime(),
      });
      return {
        event: { ...eventRow, ...updated },
        duplicate: false,
        synced: false,
        retryable: isRetryable,
        error: err.message,
      };
    }
  }

  async dispatchToCreator(eventRow, body, auth) {
    const eventType = eventRow.Event_Type;
    const eventTimeCreator = toCreatorDateTime(parseUtcTimestamp(eventRow.Client_Timestamp, 'Client_Timestamp'));
    const recordedBy = auth.employeeName || eventRow.Driver_ID;

    if (
      eventType === 'STOP_ARRIVAL' ||
      eventType === 'STOP_COMPLETE' ||
      eventType === 'STOP_PARTIAL' ||
      eventType === 'STOP_DEFER'
    ) {
      const routeStopId = requireNonEmptyString(body.route_stop_id, 'route_stop_id', 100);

      // Check Creator Stop_Executions by Client_Event_ID first to guarantee zero duplicates
      const existingExec = await this.creatorClient.getRecords(
        'All_Executions',
        `Client_Event_ID == "${eventRow.Event_ID}"`
      );
      if (existingExec.length > 0) {
        return existingExec[0].ID;
      }

      const lat = (body.latitude !== undefined && body.latitude !== null)
        ? validateLatitude(body.latitude, 'latitude')
        : null;
      const lng = (body.longitude !== undefined && body.longitude !== null)
        ? validateLongitude(body.longitude, 'longitude')
        : null;
      const acc = validateOptionalAccuracy(body.accuracy, 'accuracy');

      const creatorEventType = eventType === 'STOP_ARRIVAL'
        ? 'Start'
        : eventType === 'STOP_DEFER'
          ? 'Note'
          : 'Finish';

      const deferReason = body.defer_reason ? String(body.defer_reason).trim() : '';
      const resolvedNotes = body.driver_notes !== undefined
        ? String(body.driver_notes)
        : deferReason;

      const execPayload = {
        Event_Type: creatorEventType,
        Event_Time: eventTimeCreator,
        Route_Stop: routeStopId,
        Recorded_By: recordedBy,
        Device_ID: eventRow.Device_ID,
        Offline_Batch_ID: body.offline_batch_id || eventRow.Session_ID || '',
        Sync_Status: 'Synced',
        Client_Event_ID: eventRow.Event_ID,
      };
      if (lat !== null) execPayload.Latitude = formatCreatorCoordinate(lat, 'latitude');
      if (lng !== null) execPayload.Longitude = formatCreatorCoordinate(lng, 'longitude');
      if (acc !== null) execPayload.GPS_Accuracy_Meters = acc;
      if (eventType === 'STOP_ARRIVAL') {
        execPayload.Arrival_Timestamp = eventTimeCreator;
      } else if (eventType === 'STOP_COMPLETE' || eventType === 'STOP_PARTIAL') {
        execPayload.Completion_Timestamp = eventTimeCreator;
      }
      if (body.actual_weight_lb !== undefined && body.actual_weight_lb !== null) {
        const weight = Number(body.actual_weight_lb);
        if (Number.isNaN(weight) || weight < 0) {
          throw new ValidationError('actual_weight_lb must be a non-negative number');
        }
        execPayload.Actual_Weight_LB = weight;
      }
      if (body.actual_container_quantity !== undefined && body.actual_container_quantity !== null) {
        const qty = Number(body.actual_container_quantity);
        if (!Number.isInteger(qty) || qty < 0) {
          throw new ValidationError('actual_container_quantity must be a non-negative integer');
        }
        execPayload.Actual_Container_Quantity = qty;
      }
      if (resolvedNotes) execPayload.Driver_Notes = resolvedNotes;

      const createdExec = await this.creatorClient.addRecord('Stop_Executions', execPayload);

      // Update Route_Stops status, timestamps & Creator quantity fields
      const stopPatch = {
        Status: eventType === 'STOP_ARRIVAL'
          ? 'Arrived'
          : eventType === 'STOP_PARTIAL'
            ? 'Partially Completed'
            : eventType === 'STOP_DEFER'
              ? 'Deferred'
              : 'Completed',
      };
      if (eventType === 'STOP_ARRIVAL') {
        stopPatch.Start_Time = eventTimeCreator;
      } else if (eventType === 'STOP_COMPLETE' || eventType === 'STOP_PARTIAL') {
        stopPatch.End_Time = eventTimeCreator;
      }
      if (body.not_present_quantity !== undefined && body.not_present_quantity !== null) {
        const notPresent = Number(body.not_present_quantity);
        if (!Number.isInteger(notPresent) || notPresent < 0) {
          throw new ValidationError('not_present_quantity must be a non-negative integer');
        }
        stopPatch.Not_Present_Quantity = notPresent;
      }
      if (body.left_behind_quantity !== undefined && body.left_behind_quantity !== null) {
        const leftBehind = Number(body.left_behind_quantity);
        if (!Number.isInteger(leftBehind) || leftBehind < 0) {
          throw new ValidationError('left_behind_quantity must be a non-negative integer');
        }
        stopPatch.Left_Behind_Quantity = leftBehind;
      }
      if (resolvedNotes) stopPatch.Driver_Notes = resolvedNotes;
      await this.creatorClient.updateRecordById('Route_Stops_Report', routeStopId, stopPatch);

      return createdExec.ID || createdExec?.data?.ID || '';
    }

    if (eventType === 'ISSUE_CREATE') {
      const routeStopId = requireNonEmptyString(body.route_stop_id, 'route_stop_id', 100);
      const issueType = requireEnum(
        body.issue_type,
        ['Contamination', 'Access', 'Not Present', 'Equipment', 'Other'],
        'issue_type'
      );
      const description = requireNonEmptyString(body.description, 'description', 10000);

      const existingIssue = await this.creatorClient.getRecords(
        'All_Issues',
        `Client_Event_ID == "${eventRow.Event_ID}"`
      );
      if (existingIssue.length > 0) {
        return existingIssue[0].ID;
      }

      const issuePayload = {
        Route_Stop: routeStopId,
        Issue_Type: issueType,
        Description: description,
        Left_Behind: Boolean(body.left_behind),
        Resolution_Status: 'Open',
        Notification_Status: 'Not Required',
        Client_Event_ID: eventRow.Event_ID,
        Reported_By: recordedBy,
      };
      if (body.stratus_object_key) {
        issuePayload.Stratus_Object_Key = String(body.stratus_object_key).slice(0, 255);
      }
      const createdIssue = await this.creatorClient.addRecord('Issues', issuePayload);

      return createdIssue.ID || createdIssue?.data?.ID || '';
    }

    if (eventType === 'ROUTE_STATUS_UPDATE') {
      const routeDayId = requireNonEmptyString(body.route_day_id || eventRow.Route_Day_ID, 'route_day_id', 100);
      const status = requireEnum(
        body.status,
        ['Scheduled', 'Dispatched', 'In Progress', 'Driver Completed'],
        'status'
      );
      const existingRoute = await this.creatorClient.getRecordById('All_Route_Days', routeDayId);
      if (!existingRoute) {
        throw new NotFoundError(`Route Day ${routeDayId} not found in Creator`);
      }
      if (existingRoute.Status === 'Office Closed') {
        throw new ValidationError('Route Day is already Office Closed and cannot be overwritten');
      }
      const patch = { Status: status };
      if (status === 'In Progress') patch.Started_At = eventTimeCreator;
      if (status === 'Driver Completed') patch.Completed_At = eventTimeCreator;
      await this.creatorClient.updateRecordById('All_Route_Days', routeDayId, patch);
      return routeDayId;
    }

    throw new ValidationError(`Unsupported event_type: ${eventType}`);
  }

  async verifyDriverRouteDayAccess(driverId, routeDayId) {
    const activeSess = await this.store.findOne(
      'DriverSessions',
      `Driver_ID = '${escapeZcqlString(driverId)}' AND Route_Day_ID = '${escapeZcqlString(routeDayId)}'`
    );
    if (activeSess) return;

    if (this.creatorClient.isConfigured()) {
      const assignments = await this.creatorClient.getRecords(
        'All_Route_Day_Assignments',
        `Route_Day == ${routeDayId} && Employee == ${driverId} && Status == "Active"`
      );
      if (assignments.length > 0) return;
    }

    throw new ForbiddenError(`Driver ${driverId} is not assigned to Route Day ${routeDayId}`);
  }
}

function formatCreatorCoordinate(value, fieldName, maxChar = 10) {
  const num = Number(value);
  if (!Number.isFinite(num)) {
    throw new ValidationError(`${fieldName} must be a valid finite coordinate`);
  }
  for (const decimals of [6, 5, 4]) {
    const rounded = Number(num.toFixed(decimals));
    const str = String(rounded);
    if (str.length <= maxChar) {
      return rounded;
    }
  }
  throw new ValidationError(`${fieldName} cannot fit within Creator max_char=${maxChar} constraint`);
}

module.exports = { SyncService, SYNC_EVENT_TYPES, formatCreatorCoordinate };
