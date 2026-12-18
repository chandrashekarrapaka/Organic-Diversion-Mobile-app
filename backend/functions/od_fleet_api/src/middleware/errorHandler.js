'use strict';

const { sendError } = require('../shared/response');

function errorHandler(err, req, res, next) {
  if (res.headersSent) {
    return next(err);
  }
  // Never leak stack traces, OAuth secrets, or internal tokens in API responses
  return sendError(res, err);
}

module.exports = { errorHandler };
