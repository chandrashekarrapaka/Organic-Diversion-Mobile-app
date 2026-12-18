'use strict';

const express = require('express');
const { requireAdmin } = require('../middleware/authorize');
const { sendSuccess } = require('../shared/response');

function createLiveTrackingRoutes({ liveTrackingService }) {
  const router = express.Router();

  router.post('/admin/live-tracking-requests', requireAdmin, async (req, res, next) => {
    try {
      const created = await liveTrackingService.createRequest(req.auth, req.body || {});
      return sendSuccess(res, created, 201);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/live-tracking/pending', async (req, res, next) => {
    try {
      const driverId = req.auth.role === 'ADMIN' && req.query.driver_id
        ? req.query.driver_id
        : req.auth.driverId;
      const pending = await liveTrackingService.getPendingForDriver(driverId);
      return sendSuccess(res, pending);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/live-tracking/:requestId/acknowledge', async (req, res, next) => {
    try {
      const updated = await liveTrackingService.acknowledgeRequest(req.auth, req.params.requestId);
      return sendSuccess(res, updated);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/live-tracking/:requestId/activate', async (req, res, next) => {
    try {
      const updated = await liveTrackingService.activateRequest(req.auth, req.params.requestId);
      return sendSuccess(res, updated);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/live-tracking/:requestId/complete', async (req, res, next) => {
    try {
      const updated = await liveTrackingService.completeOrFailRequest(req.auth, req.params.requestId, {
        status: req.body?.status || 'Completed',
        failureReason: req.body?.failure_reason || '',
      });
      return sendSuccess(res, updated);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createLiveTrackingRoutes };
