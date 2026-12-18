'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createSyncRoutes({ syncService }) {
  const router = express.Router();

  router.post('/sync/events', async (req, res, next) => {
    try {
      const result = await syncService.submitEvent(req.auth, req.body || {});
      return sendSuccess(res, result, result.duplicate ? 200 : result.synced ? 201 : 202);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/sync/events/:eventId/retry', async (req, res, next) => {
    try {
      const result = await syncService.retryFailedEvent(req.auth, req.params.eventId, req.body || {});
      return sendSuccess(res, result, result.synced ? 200 : 202);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/sync/events/:eventId', async (req, res, next) => {
    try {
      const evt = await syncService.getEventStatus(req.auth, req.params.eventId);
      return sendSuccess(res, evt);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createSyncRoutes };
