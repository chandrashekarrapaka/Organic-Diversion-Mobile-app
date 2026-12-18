'use strict';

const catalyst = require('zcatalyst-sdk-node');
const { createApp } = require('./src/app');

const app = createApp({
  catalystInitializer: (req, res, next) => {
    req.catalystApp = catalyst.initialize(req);
    next();
  },
});

module.exports = app;
