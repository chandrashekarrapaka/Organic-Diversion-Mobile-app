'use strict';

const { escapeZcqlString } = require('../repositories/catalystStore');
const { NotFoundError, ValidationError } = require('../shared/errors');
const { toCatalystDateTime } = require('../shared/time');
const { requireEnum, requirePositiveInt } = require('../shared/validation');

const PROFILES = ['NORMAL', 'BREAK', 'LIVE_TRACKING'];

class TrackingConfigService {
  constructor(store) {
    this.store = store;
  }

  async getActiveConfigs() {
    const rows = await this.store.findMany('TrackingConfig', 'Is_Active = true', { limit: 50 });
    return rows;
  }

  async getActiveConfigByProfile(profileName) {
    const profile = requireEnum(profileName, PROFILES, 'profile_name');
    const row = await this.store.findOne(
      'TrackingConfig',
      `Profile_Name = '${escapeZcqlString(profile)}' AND Is_Active = true`
    );
    if (!row) {
      throw new NotFoundError(`No active TrackingConfig found for profile ${profile}`);
    }
    return row;
  }

  async updateProfileConfig(profileName, body) {
    const profile = requireEnum(profileName, PROFILES, 'profile_name');
    const current = await this.store.findOne(
      'TrackingConfig',
      `Profile_Name = '${escapeZcqlString(profile)}' AND Is_Active = true`
    );

    const nextVersion = current ? Number(current.Config_Version || 0) + 1 : 1;
    const merged = {
      Moving_Capture_Seconds: requirePositiveInt(
        body.moving_capture_seconds ?? current?.Moving_Capture_Seconds,
        'moving_capture_seconds',
        { min: 5, max: 3600 }
      ),
      Stationary_Capture_Seconds: requirePositiveInt(
        body.stationary_capture_seconds ?? current?.Stationary_Capture_Seconds,
        'stationary_capture_seconds',
        { min: 5, max: 3600 }
      ),
      Break_Capture_Seconds: requirePositiveInt(
        body.break_capture_seconds ?? current?.Break_Capture_Seconds,
        'break_capture_seconds',
        { min: 10, max: 3600 }
      ),
      Normal_Upload_Seconds: requirePositiveInt(
        body.normal_upload_seconds ?? current?.Normal_Upload_Seconds,
        'normal_upload_seconds',
        { min: 10, max: 7200 }
      ),
      Dispatcher_Refresh_Seconds: requirePositiveInt(
        body.dispatcher_refresh_seconds ?? current?.Dispatcher_Refresh_Seconds,
        'dispatcher_refresh_seconds',
        { min: 5, max: 600 }
      ),
      Live_Capture_Seconds: requirePositiveInt(
        body.live_capture_seconds ?? current?.Live_Capture_Seconds,
        'live_capture_seconds',
        { min: 5, max: 300 }
      ),
      Live_Upload_Seconds: requirePositiveInt(
        body.live_upload_seconds ?? current?.Live_Upload_Seconds,
        'live_upload_seconds',
        { min: 5, max: 300 }
      ),
      Maximum_Live_Duration_Minutes: requirePositiveInt(
        body.maximum_live_duration_minutes ?? current?.Maximum_Live_Duration_Minutes,
        'maximum_live_duration_minutes',
        { min: 5, max: 120 }
      ),
      Geofence_Radius_Meters: requirePositiveInt(
        body.geofence_radius_meters ?? current?.Geofence_Radius_Meters,
        'geofence_radius_meters',
        { min: 10, max: 5000 }
      ),
      GPS_Accuracy_Threshold_Meters: requirePositiveInt(
        body.gps_accuracy_threshold_meters ?? current?.GPS_Accuracy_Threshold_Meters,
        'gps_accuracy_threshold_meters',
        { min: 5, max: 1000 }
      ),
      Raw_GPS_Retention_Days: requirePositiveInt(
        body.raw_gps_retention_days ?? current?.Raw_GPS_Retention_Days,
        'raw_gps_retention_days',
        { min: 1, max: 3650 }
      ),
      Aggregated_History_Retention_Days: requirePositiveInt(
        body.aggregated_history_retention_days ?? current?.Aggregated_History_Retention_Days,
        'aggregated_history_retention_days',
        { min: 1, max: 3650 }
      ),
    };

    if (merged.Aggregated_History_Retention_Days < merged.Raw_GPS_Retention_Days) {
      throw new ValidationError('aggregated_history_retention_days must be >= raw_gps_retention_days');
    }

    const now = toCatalystDateTime();
    // Deactivate all currently active rows for this profile to enforce single active config
    const activeRows = await this.store.findMany(
      'TrackingConfig',
      `Profile_Name = '${escapeZcqlString(profile)}' AND Is_Active = true`,
      { limit: 50 }
    );
    for (const row of activeRows) {
      await this.store.updateRow('TrackingConfig', {
        ROWID: row.ROWID,
        Is_Active: false,
        Modified_Time: now,
      });
    }

    const created = await this.store.insertRow('TrackingConfig', {
      Config_ID: `CFG-${profile}-V${nextVersion}`,
      Profile_Name: profile,
      Config_Version: nextVersion,
      ...merged,
      Is_Active: true,
      Effective_From: now,
      Modified_Time: now,
    });

    return created;
  }
}

module.exports = { TrackingConfigService, PROFILES };
