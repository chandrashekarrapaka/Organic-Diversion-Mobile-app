'use strict';

function sendSuccess(res, data, statusCode = 200, meta = undefined) {
  const payload = { status: 'success', data };
  if (meta !== undefined) {
    payload.meta = meta;
  }
  return res.status(statusCode).json(payload);
}

function sendError(res, err) {
  const statusCode = err.statusCode || 500;
  const code = err.code || 'INTERNAL_ERROR';
  const message = statusCode >= 500 && !err.statusCode
    ? 'An unexpected internal error occurred'
    : err.message;

  const errorBody = {
    code,
    message,
    retryable: Boolean(err.retryable),
  };
  if (err.details !== undefined) {
    errorBody.details = err.details;
  }

  return res.status(statusCode).json({
    status: 'error',
    error: errorBody,
  });
}

module.exports = { sendSuccess, sendError };
