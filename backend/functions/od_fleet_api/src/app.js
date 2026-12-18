'use strict';

const express = require('express');
const { loadEnvConfig } = require('./config/env');
const { CatalystStore } = require('./repositories/catalystStore');
const { CreatorClient } = require('./repositories/creatorClient');
const { createAuthMiddleware } = require('./middleware/auth');
const { errorHandler } = require('./middleware/errorHandler');
const { DeviceService } = require('./services/deviceService');
const { TrackingConfigService } = require('./services/trackingConfigService');
const { SessionService } = require('./services/sessionService');
const { BreakService } = require('./services/breakService');
const { LiveTrackingService } = require('./services/liveTrackingService');
const { LocationService } = require('./services/locationService');
const { SyncService } = require('./services/syncService');
const { RouteService } = require('./services/routeService');
const { AttachmentService } = require('./services/attachmentService');
const { createAuthRoutes } = require('./routes/authRoutes');
const { createDeviceRoutes } = require('./routes/deviceRoutes');
const { createSessionRoutes } = require('./routes/sessionRoutes');
const { createBreakRoutes } = require('./routes/breakRoutes');
const { createLocationRoutes } = require('./routes/locationRoutes');
const { createConfigRoutes } = require('./routes/configRoutes');
const { createLiveTrackingRoutes } = require('./routes/liveTrackingRoutes');
const { createRouteRoutes } = require('./routes/routeRoutes');
const { createSyncRoutes } = require('./routes/syncRoutes');
const { createAttachmentRoutes } = require('./routes/attachmentRoutes');
const { sendSuccess } = require('./shared/response');
const { NotFoundError } = require('./shared/errors');

function createApp({
  envConfig = loadEnvConfig(),
  storeFactory = null,
  creatorClient = null,
  authResolver = null,
  catalystInitializer = null,
} = {}) {
  const app = express();
  app.use(express.json({ limit: '2mb' }));

  // Public health endpoint (no secrets exposed)
  app.get('/health', (req, res) => {
    return sendSuccess(res, {
      service: 'od_fleet_api',
      environment: envConfig.nodeEnv,
      creator_oauth_configured: Boolean(creatorClient ? creatorClient.isConfigured() : envConfig.creator.refreshToken),
    });
  });

  // Attach Catalyst SDK per request when running inside Catalyst
  if (catalystInitializer) {
    app.use(catalystInitializer);
  }

  const resolvedCreator = creatorClient || new CreatorClient(envConfig.creator, envConfig.sync);
  const authenticate = createAuthMiddleware({
    envConfig,
    creatorClient: resolvedCreator,
    authResolver,
  });

  // Build per-request services using either CatalystStore(req.catalystApp) or injected storeFactory
  app.use('/api/v1', authenticate, (req, res, next) => {
    const store = storeFactory ? storeFactory(req) : new CatalystStore(req.catalystApp);
    const deviceService = new DeviceService(store);
    const trackingConfigService = new TrackingConfigService(store);
    const liveTrackingService = new LiveTrackingService({ store, trackingConfigService });
    const sessionService = new SessionService({
      store,
      deviceService,
      creatorClient: resolvedCreator,
    });
    const breakService = new BreakService(store);
    const locationService = new LocationService({
      store,
      trackingConfigService,
      liveTrackingService,
    });
    const syncService = new SyncService({
      store,
      creatorClient: resolvedCreator,
      deviceService,
      maxRetries: envConfig.sync.maxCreatorRetries,
    });
    const routeService = new RouteService({ creatorClient: resolvedCreator });
    const attachmentService = new AttachmentService({
      stratusConfig: envConfig.stratus,
      catalystApp: req.catalystApp || null,
      store,
      deviceService,
      creatorClient: resolvedCreator,
    });

    const apiRouter = express.Router();
    apiRouter.use(createAuthRoutes({ trackingConfigService }));
    apiRouter.use(createDeviceRoutes({ deviceService }));
    apiRouter.use(createSessionRoutes({ sessionService }));
    apiRouter.use(createBreakRoutes({ breakService }));
    apiRouter.use(createLocationRoutes({ locationService }));
    apiRouter.use(createConfigRoutes({ trackingConfigService }));
    apiRouter.use(createLiveTrackingRoutes({ liveTrackingService }));
    apiRouter.use(createRouteRoutes({ routeService }));
    apiRouter.use(createSyncRoutes({ syncService }));
    apiRouter.use(createAttachmentRoutes({ attachmentService }));

    return apiRouter(req, res, next);
  });

  app.use((req, res, next) => {
    next(new NotFoundError(`Route not found: ${req.method} ${req.originalUrl}`));
  });

  app.use(errorHandler);
  return app;
}

module.exports = { createApp };
