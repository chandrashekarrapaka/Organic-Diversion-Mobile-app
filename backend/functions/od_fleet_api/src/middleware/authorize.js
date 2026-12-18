'use strict';

const { ForbiddenError } = require('../shared/errors');

function requireAdmin(req, res, next) {
  if (!req.auth || req.auth.role !== 'ADMIN') {
    return next(new ForbiddenError('Administrator or Dispatcher privileges required'));
  }
  return next();
}

function requireDriverOrAdmin(req, res, next) {
  if (!req.auth || (!req.auth.driverId && req.auth.role !== 'ADMIN')) {
    return next(new ForbiddenError('Driver or Administrator privileges required'));
  }
  return next();
}

function assertDriverOwnership(req, targetDriverId) {
  if (req.auth.role === 'ADMIN') {
    return;
  }
  if (!req.auth.driverId || String(req.auth.driverId) !== String(targetDriverId)) {
    throw new ForbiddenError('Drivers cannot access or modify another driver’s records');
  }
}

module.exports = {
  requireAdmin,
  requireDriverOrAdmin,
  assertDriverOwnership,
};
