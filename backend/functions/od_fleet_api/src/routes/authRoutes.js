'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createAuthRoutes({ trackingConfigService }) {
  const router = express.Router();

  router.get('/me', async (req, res, next) => {
    try {
      const configs = await trackingConfigService.getActiveConfigs();
      return sendSuccess(res, {
        user: req.auth,
        tracking_configs: configs,
      });
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createAuthRoutes };
