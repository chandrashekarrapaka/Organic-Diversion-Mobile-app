'use strict';

const { ValidationError } = require('./errors');

function validateLatitude(lat, fieldName = 'latitude') {
  const num = Number(lat);
  if (lat === null || lat === undefined || lat === '' || Number.isNaN(num) || num < -90 || num > 90) {
    throw new ValidationError(`${fieldName} must be a valid number between -90 and 90`);
  }
  return num;
}

function validateLongitude(lng, fieldName = 'longitude') {
  const num = Number(lng);
  if (lng === null || lng === undefined || lng === '' || Number.isNaN(num) || num < -180 || num > 180) {
    throw new ValidationError(`${fieldName} must be a valid number between -180 and 180`);
  }
  return num;
}

function validateOptionalAccuracy(acc, fieldName = 'accuracy') {
  if (acc === null || acc === undefined || acc === '') {
    return null;
  }
  const num = Number(acc);
  if (Number.isNaN(num) || num < 0 || num > 100000) {
    throw new ValidationError(`${fieldName} must be a non-negative number`);
  }
  return num;
}

function toPreciseCoordString(value) {
  return Number(value).toString();
}

module.exports = {
  validateLatitude,
  validateLongitude,
  validateOptionalAccuracy,
  toPreciseCoordString,
};
