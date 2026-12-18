'use strict';

const { escapeZcqlString } = require('../repositories/catalystStore');
const { NotFoundError, ForbiddenError } = require('../shared/errors');
const { toCatalystDateTime } = require('../shared/time');
const { requireNonEmptyString, requireEnum } = require('../shared/validation');

const PLATFORMS = ['ANDROID', 'IPADOS'];
const REG_STATUSES = ['ACTIVE', 'DEACTIVATED'];

class DeviceService {
  constructor(store) {
    this.store = store;
  }

  async registerDevice(auth, body) {
    const deviceId = requireNonEmptyString(body.device_id, 'device_id', 100);
    const platform = requireEnum(body.device_platform, PLATFORMS, 'device_platform');
    const driverId = auth.role === 'ADMIN' && body.driver_id
      ? requireNonEmptyString(body.driver_id, 'driver_id', 100)
      : requireNonEmptyString(auth.driverId, 'driver_id', 100);

    const now = toCatalystDateTime();
    const existing = await this.store.findOne(
      'DeviceRegistrations',
      `Device_ID = '${escapeZcqlString(deviceId)}'`
    );

    if (existing) {
      if (auth.role !== 'ADMIN' && String(existing.Driver_ID) !== String(driverId)) {
        throw new ForbiddenError('Device is already registered to another driver');
      }
      const updated = await this.store.updateRow('DeviceRegistrations', {
        ROWID: existing.ROWID,
        Driver_ID: driverId,
        Device_Platform: platform,
        Device_Model: body.device_model || existing.Device_Model || '',
        App_Version: body.app_version || existing.App_Version || '',
        Push_Token: body.push_token !== undefined ? (body.push_token || '') : (existing.Push_Token || ''),
        Registration_Status: 'ACTIVE',
        Last_Seen: now,
      });
      return { ...existing, ...updated, registered: false };
    }

    const inserted = await this.store.insertRow('DeviceRegistrations', {
      Device_ID: deviceId,
      Driver_ID: driverId,
      Device_Platform: platform,
      Device_Model: body.device_model ? String(body.device_model).slice(0, 150) : '',
      App_Version: body.app_version ? String(body.app_version).slice(0, 50) : '',
      Push_Token: body.push_token ? String(body.push_token) : '',
      Registration_Status: 'ACTIVE',
      Last_Seen: now,
      Registered_Time: now,
    });
    return { ...inserted, registered: true };
  }

  async getDevice(auth, deviceId) {
    const id = requireNonEmptyString(deviceId, 'device_id', 100);
    const device = await this.store.findOne('DeviceRegistrations', `Device_ID = '${escapeZcqlString(id)}'`);
    if (!device) {
      throw new NotFoundError(`Device ${id} not found`);
    }
    if (auth.role !== 'ADMIN' && String(device.Driver_ID) !== String(auth.driverId)) {
      throw new ForbiddenError('Cannot access another driver’s device');
    }
    return device;
  }

  async updateDeviceHeartbeat(auth, deviceId, body) {
    const device = await this.getDevice(auth, deviceId);
    const now = toCatalystDateTime();
    const patch = { ROWID: device.ROWID, Last_Seen: now };
    if (body.app_version !== undefined) patch.App_Version = String(body.app_version).slice(0, 50);
    if (body.push_token !== undefined) patch.Push_Token = String(body.push_token || '');
    const updated = await this.store.updateRow('DeviceRegistrations', patch);
    return { ...device, ...updated };
  }

  async deactivateDevice(auth, deviceId) {
    const device = await this.getDevice(auth, deviceId);
    const updated = await this.store.updateRow('DeviceRegistrations', {
      ROWID: device.ROWID,
      Registration_Status: 'DEACTIVATED',
      Last_Seen: toCatalystDateTime(),
    });
    return { ...device, ...updated };
  }

  async validateAuthorizedActiveDevice(driverId, deviceId) {
    const id = requireNonEmptyString(deviceId, 'device_id', 100);
    const device = await this.store.findOne('DeviceRegistrations', `Device_ID = '${escapeZcqlString(id)}'`);
    if (!device) {
      throw new ForbiddenError(`Device ${id} is not registered`);
    }
    if (String(device.Driver_ID) !== String(driverId)) {
      throw new ForbiddenError(`Device ${id} is not owned by driver ${driverId}`);
    }
    if (device.Registration_Status !== 'ACTIVE') {
      throw new ForbiddenError(`Device ${id} is ${device.Registration_Status}`);
    }
    return device;
  }
}

module.exports = { DeviceService, PLATFORMS, REG_STATUSES };
