'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createRouteRoutes({ routeService }) {
  const router = express.Router();

  router.get('/routes/assigned', async (req, res, next) => {
    try {
      const route = await routeService.getAssignedRouteDay(req.auth, req.query.driver_id || null);
      return sendSuccess(res, route);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createRouteRoutes };
