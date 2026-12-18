'use strict';

const express = require('express');
const { requireAdmin } = require('../middleware/authorize');
const { sendSuccess } = require('../shared/response');

function createLocationRoutes({ locationService }) {
  const router = express.Router();

  router.post('/telemetry/gps-batch', async (req, res, next) => {
    try {
      const result = await locationService.uploadGpsBatch(req.auth, req.body || {});
      return sendSuccess(res, result, result.duplicate ? 200 : 201);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/telemetry/heartbeat', async (req, res, next) => {
    try {
      const result = await locationService.updateHeartbeat(req.auth, req.body || {});
      return sendSuccess(res, result);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/telemetry/latest', async (req, res, next) => {
    try {
      const result = await locationService.getLatestLocation(req.auth, req.query.driver_id);
      return sendSuccess(res, result);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/telemetry/history', async (req, res, next) => {
    try {
      const rows = await locationService.getLocationHistory(req.auth, {
        driverId: req.query.driver_id,
        sessionId: req.query.session_id,
        fromTime: req.query.from,
        toTime: req.query.to,
        offset: req.query.offset,
        limit: req.query.limit,
      });
      return sendSuccess(res, rows, 200, { count: rows.length });
    } catch (err) {
      return next(err);
    }
  });

  router.get('/fleet/live', requireAdmin, async (req, res, next) => {
    try {
      const rows = await locationService.getFleetLatestLocations();
      return sendSuccess(res, rows, 200, { count: rows.length });
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createLocationRoutes };
