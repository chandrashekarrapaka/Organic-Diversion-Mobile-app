'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createSessionRoutes({ sessionService }) {
  const router = express.Router();

  router.post('/sessions/check-in', async (req, res, next) => {
    try {
      const result = await sessionService.checkIn(req.auth, req.body || {});
      return sendSuccess(res, result, result.duplicate ? 200 : 201);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/sessions/check-out', async (req, res, next) => {
    try {
      const result = await sessionService.checkOut(req.auth, req.body || {});
      return sendSuccess(res, result, 200);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/sessions/active', async (req, res, next) => {
    try {
      const session = await sessionService.getActiveSession(req.auth, req.query.driver_id);
      return sendSuccess(res, session);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/sessions/history', async (req, res, next) => {
    try {
      const rows = await sessionService.getSessionHistory(req.auth, {
        driverId: req.query.driver_id,
        offset: req.query.offset,
        limit: req.query.limit,
      });
      return sendSuccess(res, rows, 200, { count: rows.length });
    } catch (err) {
      return next(err);
    }
  });

  router.get('/sessions/:sessionId', async (req, res, next) => {
    try {
      const session = await sessionService.getSessionById(req.auth, req.params.sessionId);
      return sendSuccess(res, session);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createSessionRoutes };
