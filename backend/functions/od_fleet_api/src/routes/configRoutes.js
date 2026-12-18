'use strict';

const express = require('express');
const { requireAdmin } = require('../middleware/authorize');
const { sendSuccess } = require('../shared/response');

function createConfigRoutes({ trackingConfigService }) {
  const router = express.Router();

  router.get('/config/tracking', async (req, res, next) => {
    try {
      if (req.query.profile) {
        const cfg = await trackingConfigService.getActiveConfigByProfile(req.query.profile);
        return sendSuccess(res, cfg);
      }
      const rows = await trackingConfigService.getActiveConfigs();
      return sendSuccess(res, rows, 200, { count: rows.length });
    } catch (err) {
      return next(err);
    }
  });

  router.put('/admin/tracking-config/:profileName', requireAdmin, async (req, res, next) => {
    try {
      const updated = await trackingConfigService.updateProfileConfig(
        req.params.profileName,
        req.body || {}
      );
      return sendSuccess(res, updated);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createConfigRoutes };
