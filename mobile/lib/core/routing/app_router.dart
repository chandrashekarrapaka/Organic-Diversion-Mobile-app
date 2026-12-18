import 'package:flutter/material.dart';
import '../../features/admin/admin_shell.dart';
import '../../features/auth/login_screen.dart';
import '../../features/driver/driver_shell.dart';
import '../../models/user_session.dart';
import '../../services/api/fleet_api_client.dart';
import '../../services/auth/auth_service.dart';
import '../../services/location/break_management_service.dart';
import '../../services/location/live_tracking_service.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/sync/offline_sync_service.dart';

/// Role-based root router listening to [AuthService].
class AppRouter extends StatelessWidget {
  const AppRouter({
    super.key,
    required this.authService,
    required this.apiClient,
    required this.syncService,
    required this.locationService,
    required this.breakService,
    required this.liveTrackingService,
  });

  final AuthService authService;
  final FleetApiClient apiClient;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final BreakManagementService breakService;
  final LiveTrackingClientService liveTrackingService;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: authService,
      builder: (context, _) {
        final user = authService.currentUser;
        if (user == null) {
          return LoginScreen(authService: authService);
        }
        switch (user.role) {
          case UserRole.admin:
            return AdminShell(
              user: user,
              authService: authService,
              apiClient: apiClient,
            );
          case UserRole.driver:
            return DriverShell(
              user: user,
              authService: authService,
              syncService: syncService,
              locationService: locationService,
              breakService: breakService,
              liveTrackingService: liveTrackingService,
            );
        }
      },
    );
  }
}
