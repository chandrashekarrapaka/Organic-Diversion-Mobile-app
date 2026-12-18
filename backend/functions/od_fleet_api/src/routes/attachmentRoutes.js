'use strict';

const express = require('express');
const { sendSuccess } = require('../shared/response');

function createAttachmentRoutes({ attachmentService }) {
  const router = express.Router();

  router.post('/attachments/prepare-upload', async (req, res, next) => {
    try {
      const result = await attachmentService.prepareUpload(req.auth, req.body || {});
      return sendSuccess(res, result, 200);
    } catch (err) {
      return next(err);
    }
  });

  router.post('/attachments/complete', async (req, res, next) => {
    try {
      const result = await attachmentService.completeUpload(req.auth, req.body || {});
      return sendSuccess(res, result, result.duplicate ? 200 : result.synced ? 201 : 202);
    } catch (err) {
      return next(err);
    }
  });

  return router;
}

module.exports = { createAttachmentRoutes };
