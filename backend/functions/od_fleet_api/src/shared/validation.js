'use strict';

const { ValidationError } = require('../shared/errors');

function requireNonEmptyString(value, fieldName, maxLength = 255) {
  if (typeof value !== 'string' || !value.trim()) {
    throw new ValidationError(`${fieldName} is required and must be a non-empty string`);
  }
  const trimmed = value.trim();
  if (trimmed.length > maxLength) {
    throw new ValidationError(`${fieldName} exceeds maximum length of ${maxLength}`);
  }
  return trimmed;
}

function requireEnum(value, allowedValues, fieldName) {
  if (typeof value !== 'string') {
    throw new ValidationError(`${fieldName} must be one of: ${allowedValues.join(', ')}`);
  }
  const match = allowedValues.find((v) => v.toLowerCase() === value.trim().toLowerCase());
  if (!match) {
    throw new ValidationError(`${fieldName} must be one of: ${allowedValues.join(', ')}`);
  }
  return match;
}

function requirePositiveInt(value, fieldName, { min = 1, max = Number.MAX_SAFE_INTEGER } = {}) {
  const num = Number(value);
  if (!Number.isInteger(num) || num < min || num > max) {
    throw new ValidationError(`${fieldName} must be an integer between ${min} and ${max}`);
  }
  return num;
}

module.exports = {
  requireNonEmptyString,
  requireEnum,
  requirePositiveInt,
};
