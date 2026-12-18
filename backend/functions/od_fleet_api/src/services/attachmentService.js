'use strict';

const { escapeZcqlString } = require('../repositories/catalystStore');
const { ForbiddenError, NotFoundError, UpstreamError, ValidationError } = require('../shared/errors');
const { toCatalystDateTime, toCreatorDateTime } = require('../shared/time');
const { requireEnum, requireNonEmptyString, requirePositiveInt } = require('../shared/validation');

const ALLOWED_MIME_TYPES = ['image/jpeg', 'image/png', 'image/webp'];
const EXT_BY_MIME = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};
const SIGNED_URL_EXPIRY_SECONDS = 300;

/**
 * Attachment / photo upload authorization and Creator linking service.
 * Generates short-lived Stratus signed PUT authorizations with server-controlled
 * object keys, verifies uploaded objects via Stratus headObject, and records
 * idempotent Stop_Executions (Event_Type = 'Photo') in Zoho Creator.
 * Never exposes Stratus credentials or permanent public photo URLs.
 */
class AttachmentService {
  constructor({
    stratusConfig,
    catalystApp = null,
    store = null,
    deviceService = null,
    creatorClient = null,
  }) {
    this.bucketName = stratusConfig.bucketName;
    this.maxFileSizeBytes = stratusConfig.maxFileSizeBytes;
    this.catalystApp = catalystApp;
    this.store = store;
    this.deviceService = deviceService;
    this.creatorClient = creatorClient;
  }

  _resolveDriverId(auth, body) {
    if (auth.role === 'ADMIN' && body.driver_id) {
      return requireNonEmptyString(body.driver_id, 'driver_id', 100);
    }
    return requireNonEmptyString(auth.driverId, 'driver_id', 100);
  }

  _getStratusBucket() {
    if (!this.catalystApp || typeof this.catalystApp.stratus !== 'function') {
      throw new UpstreamError(
        'STRATUS_NOT_INITIALIZED',
        'Catalyst Stratus SDK/bucket is not initialized (requires Stratus-enabled zcatalyst-sdk-node)',
        { retryable: false, statusCode: 503 }
      );
    }
    const stratus = this.catalystApp.stratus();
    if (!stratus || typeof stratus.bucket !== 'function') {
      throw new UpstreamError(
        'STRATUS_NOT_INITIALIZED',
        'Catalyst Stratus bucket API is unavailable',
        { retryable: false, statusCode: 503 }
      );
    }
    return stratus.bucket(this.bucketName);
  }

  async _validateOwnershipAndRefs(auth, driverId, deviceId, routeDayId, routeStopId, issueId) {
    if (auth.role !== 'ADMIN' && this.deviceService) {
      await this.deviceService.validateAuthorizedActiveDevice(driverId, deviceId);
    }

    if (this.creatorClient && this.creatorClient.isConfigured()) {
      if (auth.role !== 'ADMIN' && routeDayId) {
        const assignments = await this.creatorClient.getRecords(
          'All_Route_Day_Assignments',
          `Route_Day == ${routeDayId} && Employee == ${driverId} && Status == "Active"`
        );
        if (!assignments || assignments.length === 0) {
          throw new ForbiddenError(`Driver ${driverId} is not assigned to Route Day ${routeDayId}`);
        }
      }

      const stops = await this.creatorClient.getRecords(
        'Route_Stops_Report',
        routeDayId ? `Route_Day == ${routeDayId}` : ''
      );
      if (stops && stops.length > 0 && !stops.some((s) => String(s.ID) === String(routeStopId))) {
        throw new NotFoundError(`Route Stop ${routeStopId} not found`);
      }

      if (issueId) {
        const issues = await this.creatorClient.getRecords('All_Issues', '');
        if (issues && issues.length > 0 && !issues.some((i) => String(i.ID) === String(issueId) || String(i.Client_Event_ID) === String(issueId))) {
          throw new NotFoundError(`Issue ${issueId} not found`);
        }
      }
    }
  }

  async prepareUpload(auth, body) {
    if (body.object_key !== undefined || body.storage_path !== undefined) {
      throw new ValidationError('Client-supplied object_key or storage_path is not permitted');
    }

    const driverId = this._resolveDriverId(auth, body);
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const clientEventId = requireNonEmptyString(body.client_event_id, 'client_event_id', 100);
    const routeStopId = requireNonEmptyString(body.route_stop_id, 'route_stop_id', 100);
    const routeDayId = body.route_day_id ? String(body.route_day_id).trim() : '';
    const issueId = body.issue_id ? String(body.issue_id).trim() : '';
    const mimeType = requireEnum(body.mime_type, ALLOWED_MIME_TYPES, 'mime_type').toLowerCase();
    const ext = EXT_BY_MIME[mimeType];

    if (body.file_extension !== undefined) {
      const providedExt = String(body.file_extension).trim().toLowerCase().replace(/^\./, '');
      const validExts = ext === 'jpg' ? ['jpg', 'jpeg'] : [ext];
      if (!validExts.includes(providedExt)) {
        throw new ValidationError(`file_extension .${providedExt} does not match mime_type ${mimeType}`);
      }
    }

    const sizeBytes = requirePositiveInt(body.size_bytes, 'size_bytes', {
      min: 1,
      max: this.maxFileSizeBytes,
    });

    await this._validateOwnershipAndRefs(auth, driverId, deviceId, routeDayId, routeStopId, issueId);

    const objectKey = `stops/${routeStopId}/${driverId}/${clientEventId}.${ext}`;
    const bucket = this._getStratusBucket();

    let uploadUrl;
    try {
      const signed = await bucket.generatePreSignedUrl(objectKey, 'PUT', {
        expiryIn: String(SIGNED_URL_EXPIRY_SECONDS),
      });
      uploadUrl = typeof signed === 'string' ? signed : signed?.signature || signed?.url || signed?.signed_url;
    } catch (err) {
      throw new UpstreamError('STRATUS_SIGNING_FAILED', `Failed to generate Stratus upload URL: ${err.message}`, {
        retryable: true,
        statusCode: 502,
      });
    }

    if (!uploadUrl) {
      throw new UpstreamError('STRATUS_SIGNING_FAILED', 'Stratus SDK did not return a signed upload URL', {
        retryable: false,
        statusCode: 502,
      });
    }

    return {
      bucket_name: this.bucketName,
      object_key: objectKey,
      mime_type: mimeType,
      size_bytes: sizeBytes,
      upload_url: uploadUrl,
      method: 'PUT',
      expires_in_seconds: SIGNED_URL_EXPIRY_SECONDS,
      required_headers: {
        'Content-Type': mimeType,
      },
    };
  }

  async completeUpload(auth, body) {
    const driverId = this._resolveDriverId(auth, body);
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const clientEventId = requireNonEmptyString(body.client_event_id, 'client_event_id', 100);
    const routeStopId = requireNonEmptyString(body.route_stop_id, 'route_stop_id', 100);
    const routeDayId = body.route_day_id ? String(body.route_day_id).trim() : '';
    const objectKey = requireNonEmptyString(body.object_key, 'object_key', 300);
    const issueId = body.issue_id ? String(body.issue_id).trim() : '';

    const expectedPrefix = `stops/${routeStopId}/${driverId}/`;
    if (!objectKey.startsWith(expectedPrefix) || objectKey.includes('..')) {
      throw new ForbiddenError('Object key does not belong to the authenticated driver and stop');
    }

    if (auth.role !== 'ADMIN' && this.deviceService) {
      await this.deviceService.validateAuthorizedActiveDevice(driverId, deviceId);
    }

    // Idempotency check in DriverSyncEvents
    let existingSync = null;
    if (this.store) {
      existingSync = await this.store.findOne(
        'DriverSyncEvents',
        `Event_ID = '${escapeZcqlString(clientEventId)}'`
      );
      if (existingSync) {
        if (String(existingSync.Driver_ID) !== String(driverId) && auth.role !== 'ADMIN') {
          throw new ForbiddenError('Attachment event belongs to another driver');
        }
        if (existingSync.Processing_Status === 'SYNCED') {
          return {
            verified: true,
            synced: true,
            duplicate: true,
            object_key: objectKey,
            creator_record_id: existingSync.Related_Record_ID,
          };
        }
      }
    }

    // Verify object exists in Stratus bucket before linking in Creator
    const bucket = this._getStratusBucket();
    let exists = false;
    let objectMeta = null;
    try {
      exists = await bucket.headObject(objectKey, { throwErr: false });
      if (exists && typeof bucket.object === 'function') {
        objectMeta = await bucket.object(objectKey).getDetails();
      }
    } catch (err) {
      throw new UpstreamError('STRATUS_OBJECT_NOT_FOUND', `Uploaded object verification failed in Stratus: ${err.message}`, {
        retryable: true,
        statusCode: 502,
      });
    }

    if (!exists) {
      throw new UpstreamError('STRATUS_OBJECT_NOT_FOUND', 'Uploaded object not found in Stratus', {
        retryable: true,
        statusCode: 502,
      });
    }

    const verifiedSize = objectMeta ? Number(objectMeta.size ?? 0) : 1;
    if (verifiedSize <= 0) {
      throw new UpstreamError('STRATUS_OBJECT_EMPTY', 'Uploaded Stratus object is empty or missing', {
        retryable: false,
        statusCode: 422,
      });
    }

    const nowUtc = toCatalystDateTime();
    if (this.store && !existingSync) {
      existingSync = await this.store.insertRow('DriverSyncEvents', {
        Event_ID: clientEventId,
        Driver_ID: driverId,
        Device_ID: deviceId,
        Session_ID: body.session_id ? String(body.session_id).trim() : '',
        Route_Day_ID: routeDayId,
        Event_Type: 'PHOTO_UPLOAD',
        Client_Timestamp: nowUtc,
        Server_Timestamp: nowUtc,
        Processing_Status: 'PENDING',
        Retry_Count: 0,
        Error_Details: '',
        Related_Record_ID: '',
      });
    }

    // Link attachment in Creator Stop_Executions (Event_Type = 'Photo') with zero public URLs
    try {
      let creatorId = '';
      if (this.creatorClient && this.creatorClient.isConfigured()) {
        const existingExec = await this.creatorClient.getRecords(
          'All_Executions',
          `Client_Event_ID == "${clientEventId}"`
        );
        if (existingExec.length > 0) {
          creatorId = String(existingExec[0].ID);
        } else {
          const mimeType = String(objectMeta?.content_type || body.mime_type || '').slice(0, 255);
          const noteRef = issueId
            ? `Private Stratus attachment (${this.bucketName}): ${objectKey} [Issue: ${issueId}]`
            : `Private Stratus attachment (${this.bucketName}): ${objectKey}`;
          const execData = {
            Event_Type: 'Photo',
            Event_Time: toCreatorDateTime(),
            Route_Stop: routeStopId,
            Recorded_By: auth.employeeName || driverId,
            Device_ID: deviceId,
            Offline_Batch_ID: body.session_id ? String(body.session_id).trim() : '',
            Sync_Status: 'Synced',
            Client_Event_ID: clientEventId,
            Stratus_Object_Key: objectKey,
            Driver_Notes: noteRef,
          };
          if (mimeType) execData.Attachment_MIME_Type = mimeType;
          const created = await this.creatorClient.addRecord('Stop_Executions', execData);
          creatorId = String(created.ID || created?.data?.ID || '');

          if (issueId) {
            const matchedIssues = await this.creatorClient.getRecords(
              'All_Issues',
              `Client_Event_ID == "${issueId}"`
            );
            const targetIssueId = matchedIssues.length > 0 ? matchedIssues[0].ID : issueId;
            await this.creatorClient.updateRecordById('All_Issues', String(targetIssueId), {
              Stratus_Object_Key: objectKey,
            });
          }
        }
      }

      if (this.store && existingSync) {
        await this.store.updateRow('DriverSyncEvents', {
          ROWID: existingSync.ROWID,
          Processing_Status: 'SYNCED',
          Related_Record_ID: creatorId,
          Error_Details: '',
          Server_Timestamp: toCatalystDateTime(),
        });
      }

      return {
        verified: true,
        synced: true,
        duplicate: false,
        object_key: objectKey,
        creator_record_id: creatorId,
      };
    } catch (err) {
      if (this.store && existingSync) {
        await this.store.updateRow('DriverSyncEvents', {
          ROWID: existingSync.ROWID,
          Processing_Status: 'FAILED',
          Retry_Count: Number(existingSync.Retry_Count || 0) + 1,
          Error_Details: String(err.message || 'Creator linking failed').slice(0, 2000),
          Server_Timestamp: toCatalystDateTime(),
        });
      }
      return {
        verified: true,
        synced: false,
        duplicate: false,
        retryable: err.retryable !== undefined ? Boolean(err.retryable) : true,
        object_key: objectKey,
        error: err.message,
      };
    }
  }
}

module.exports = { AttachmentService, ALLOWED_MIME_TYPES, SIGNED_URL_EXPIRY_SECONDS };
