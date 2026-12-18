'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createBreakRoutes({ breakService }) {
  const router = express.Router();

  router.post('/breaks/start', async (req, res, next) => {
    try {
      const result = await breakService.startBreak(req.auth, req.body || {});
      return sendSuccess(res, result, result.duplicate ? 200 : 201);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/breaks/end', async (req, res, next) => {
    try {
      const result = await breakService.endBreak(req.auth, req.body || {});
      return sendSuccess(res, result, 200);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/breaks/active', async (req, res, next) => {
    try {
      const brk = await breakService.getActiveBreak(req.auth, req.query.session_id);
      return sendSuccess(res, brk);
    } catch (err) {
      return next(err);
    }
  });

  router.get('/breaks/history', async (req, res, next) => {
    try {
      const rows = await breakService.getBreakHistory(req.auth, {
        sessionId: req.query.session_id,
        driverId: req.query.driver_id,
        offset: req.query.offset,
        limit: req.query.limit,
      });
      return sendSuccess(res, rows, 200, { count: rows.length });
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createBreakRoutes };
