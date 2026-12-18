'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createDeviceRoutes({ deviceService }) {
  const router = express.Router();

  router.post('/devices/register', async (req, res, next) => {
    try {
      const result = await deviceService.registerDevice(req.auth, req.body || {});
      return sendSuccess(res, result, result.registered ? 201 : 200);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/devices/:deviceId', async (req, res, next) => {
    try {
      const device = await deviceService.getDevice(req.auth, req.params.deviceId);
      return sendSuccess(res, device);
    } catch (err) {
      return next(err);
    }
  });

  router.patch('/devices/:deviceId/heartbeat', async (req, res, next) => {
    try {
      const device = await deviceService.updateDeviceHeartbeat(req.auth, req.params.deviceId, req.body || {});
      return sendSuccess(res, device);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/devices/:deviceId/deactivate', async (req, res, next) => {
    try {
      const device = await deviceService.deactivateDevice(req.auth, req.params.deviceId);
      return sendSuccess(res, device);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createDeviceRoutes };
