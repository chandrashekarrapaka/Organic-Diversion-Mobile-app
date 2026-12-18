'use strict';

class AppError extends Error {
  constructor(statusCode, code, message, { retryable = false, details = undefined } = {}) {
    super(message);
    this.name = 'AppError';
    this.statusCode = statusCode;
    this.code = code;
    this.retryable = retryable;
    this.details = details;
  }
}

class ValidationError extends AppError {
  constructor(message, details) {
    super(400, 'VALIDATION_ERROR', message, { retryable: false, details });
  }
}

class UnauthorizedError extends AppError {
  constructor(message = 'Authentication required') {
    super(401, 'UNAUTHORIZED', message, { retryable: false });
  }
}

class ForbiddenError extends AppError {
  constructor(message = 'Access denied') {
    super(403, 'FORBIDDEN', message, { retryable: false });
  }
}

class NotFoundError extends AppError {
  constructor(message = 'Resource not found') {
    super(404, 'NOT_FOUND', message, { retryable: false });
  }
}

class ConflictError extends AppError {
  constructor(message, details) {
    super(409, 'CONFLICT', message, { retryable: false, details });
  }
}

class UpstreamError extends AppError {
  constructor(code, message, { retryable = true, statusCode = 502, details = undefined } = {}) {
    super(statusCode, code, message, { retryable, details });
  }
}

module.exports = {
  AppError,
  ValidationError,
  UnauthorizedError,
  ForbiddenError,
  NotFoundError,
  ConflictError,
  UpstreamError,
};
