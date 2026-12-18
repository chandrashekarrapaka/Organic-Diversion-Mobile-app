import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'core/config/app_config.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'services/api/catalyst_fleet_api_client.dart';
import 'services/api/fleet_api_client.dart';
import 'services/api/mock_fleet_api_client.dart';
import 'services/auth/auth_service.dart';
import 'services/auth/catalyst_auth_service.dart';
import 'services/auth/dev_auth_service.dart';
import 'services/auth/secure_session_storage.dart';
import 'services/location/background_location_service.dart';
import 'services/location/break_management_service.dart';
import 'services/location/live_tracking_service.dart';
import 'services/location/location_provider.dart';
import 'services/location/location_tracking_service.dart';
import 'services/storage/local_database.dart';
import 'services/storage/memory_offline_store.dart';
import 'services/storage/offline_store.dart';
import 'services/sync/offline_sync_service.dart';

class OrganicDiversionApp extends StatefulWidget {
  const OrganicDiversionApp({
    super.key,
    this.authService,
    this.apiClient,
    this.syncService,
    this.localDatabase,
    this.locationProvider,
    this.backgroundController,
    this.enableGpsTimers = true,
  });

  final AuthService? authService;
  final FleetApiClient? apiClient;
  final OfflineSyncService? syncService;
  final LocalDatabase? localDatabase;
  final LocationProvider? locationProvider;
  final BackgroundLocationController? backgroundController;
  final bool enableGpsTimers;

  @override
  State<OrganicDiversionApp> createState() => _OrganicDiversionAppState();
}

class _OrganicDiversionAppState extends State<OrganicDiversionApp> {
  final CatalystSessionManager _catalystSessionManager = CatalystSessionManager(
    storage: FlutterSecureSessionStorage(),
  );
  late final FleetApiClient _apiClient = widget.apiClient ??
      (AppConfig.useMockApi
          ? MockFleetApiClient(useClientDemoRoute: true)
          : CatalystFleetApiClient(
              sessionManager: _catalystSessionManager,
              deviceIdProvider: () => _syncService.registeredDeviceId,
            ));
  late final AuthService _authService = widget.authService ??
      (AppConfig.useMockApi
          ? DevAuthService()
          : CatalystAuthService(
              sessionManager: _catalystSessionManager,
              fetchMe: () => (_apiClient as CatalystFleetApiClient).fetchCurrentUserAndConfigs(),
            ));

  @override
  void initState() {
    super.initState();
    final auth = _authService;
    if (auth is CatalystAuthService) {
      auth.restoreSession();
    }
  }
  late final LocalDatabase _localDb = widget.localDatabase ?? LocalDatabase();
  late final OfflineStore _store = kIsWeb && widget.localDatabase == null
      ? MemoryOfflineStore()
      : OfflineStore(_localDb);
  late final OfflineSyncService _syncService = widget.syncService ??
      OfflineSyncService(
        store: _store,
        apiClient: _apiClient,
      );
  late final LocationTrackingService _locationService = LocationTrackingService(
    store: _store,
    apiClient: _apiClient,
    locationProvider: widget.locationProvider ?? GeolocatorLocationProvider(),
    backgroundController: widget.backgroundController,
    enableTimers: widget.enableGpsTimers,
  );
  late final BreakManagementService _breakService = BreakManagementService(
    store: _store,
    locationTrackingService: _locationService,
    apiClient: _apiClient,
  );
  late final LiveTrackingClientService _liveTrackingService = LiveTrackingClientService(
    store: _store,
    apiClient: _apiClient,
    locationTrackingService: _locationService,
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      onGenerateRoute: (_) => MaterialPageRoute(
        builder: (_) => AppRouter(
          authService: _authService,
          apiClient: _apiClient,
          syncService: _syncService,
          locationService: _locationService,
          breakService: _breakService,
          liveTrackingService: _liveTrackingService,
        ),
      ),
      home: AppRouter(
        authService: _authService,
        apiClient: _apiClient,
        syncService: _syncService,
        locationService: _locationService,
        breakService: _breakService,
        liveTrackingService: _liveTrackingService,
      ),
    );
  }
}
