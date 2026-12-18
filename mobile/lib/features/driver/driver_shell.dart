import 'package:flutter/material.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../models/route_stop.dart';
import '../../models/user_session.dart';
import '../../services/auth/auth_service.dart';
import '../../services/location/break_management_service.dart';
import '../../services/location/live_tracking_service.dart';
import '../../services/location/location_tracking_service.dart';
import '../../services/sync/offline_sync_service.dart';
import 'assigned_route_screen.dart';
import 'break_tracking_screen.dart';
import 'driver_home_screen.dart';
import 'driver_profile_screen.dart';
import 'issue_report_screen.dart';
import 'route_closeout_screen.dart';
import 'route_map_screen.dart';
import 'stop_detail_screen.dart';
import 'sync_centre_screen.dart';

class DriverShell extends StatefulWidget {
  const DriverShell({
    super.key,
    required this.user,
    required this.authService,
    required this.syncService,
    required this.locationService,
    required this.breakService,
    required this.liveTrackingService,
    this.isDemoMode = false,
  });

  final AuthUser user;
  final AuthService authService;
  final OfflineSyncService syncService;
  final LocationTrackingService locationService;
  final BreakManagementService breakService;
  final LiveTrackingClientService liveTrackingService;
  final bool isDemoMode;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _bootstrapDriver();
  }

  Future<void> _bootstrapDriver() async {
    await widget.syncService.initializeDriverState(widget.user);
    final registeredDeviceId = await widget.syncService.ensureDeviceRegistered(widget.user.userId);
    widget.locationService.deviceId = registeredDeviceId;
    if (!widget.syncService.isOffline && widget.syncService.routeDay == null) {
      await widget.syncService.downloadRouteDay(widget.user.userId);
    }
    await widget.locationService.initializeForDriver(widget.user.userId);
    final activeSess = widget.locationService.activeSession;
    if (activeSess != null) {
      await widget.breakService.loadForSession(activeSess.sessionId);
      await widget.breakService.syncPendingBreaks(widget.user.userId);
    }
    await widget.liveTrackingService.loadOrRefresh(widget.user.userId);
  }

  Future<void> _toggleShift(RouteDaySummary route) async {
    if (widget.locationService.activeSession == null) {
      await widget.locationService.checkIn(
        driverId: widget.user.userId,
        routeDayId: route.routeDayId,
        vehicleId: route.vehicleNo,
      );
      final sess = widget.locationService.activeSession;
      if (sess != null) {
        await widget.breakService.loadForSession(sess.sessionId);
        if (widget.locationService.isSessionConfirmed &&
            !widget.locationService.isOffline) {
          await widget.locationService.flushPendingBatches(widget.user.userId);
        }
      }
    } else {
      if (widget.breakService.isOnBreak) {
        await widget.breakService.endBreak();
      }
      await widget.locationService.checkOut();
    }
  }

  void _openSyncCentre() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Sync Centre')),
          body: SyncCentreScreen(
            driverId: widget.user.userId,
            syncService: widget.syncService,
          ),
        ),
      ),
    );
  }

  void _openBreakScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Break & GPS Tracking')),
          body: BreakTrackingScreen(
            driverId: widget.user.userId,
            breakService: widget.breakService,
            locationService: widget.locationService,
            syncService: widget.syncService,
          ),
        ),
      ),
    );
  }

  void _openMapScreen(bool isDemo) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Route Map')),
          body: RouteMapScreen(
            driverId: widget.user.userId,
            syncService: widget.syncService,
            locationService: widget.locationService,
            isDemoMode: isDemo,
            onOpenStop: (stop) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: Text('Stop #${stop.sequenceNo}')),
                    body: StopDetailPanel(
                      driverId: widget.user.userId,
                      stop: stop,
                      syncService: widget.syncService,
                      locationService: widget.locationService,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Driver Profile')),
          body: DriverProfileScreen(
            user: widget.user,
            onAttemptSignOut: _attemptSignOut,
          ),
        ),
      ),
    );
  }

  void _openIssueScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => IssueReportScreen(
          driverId: widget.user.userId,
          syncService: widget.syncService,
          locationService: widget.locationService,
        ),
      ),
    );
  }

  Future<void> _attemptSignOut() async {
    final allowed = await widget.syncService.canSignOut(widget.user.userId);
    if (!mounted) return;

    if (!allowed) {
      final unsynced = widget.syncService.pendingCount + widget.syncService.failedCount;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('logout_blocked_dialog'),
          title: const Text('Unsynced Work Exists'),
          content: Text(
            'Logout is blocked because you have $unsynced unsynced event(s) '
            'in your offline outbox. Please reconnect and sync all pending or failed '
            'items in the Sync Centre before signing out so no route data is lost.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Stay'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                _openSyncCentre();
              },
              child: const Text('Open Sync Centre'),
            ),
          ],
        ),
      );
      return;
    }

    await widget.authService.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = widget.isDemoMode || AppConfig.useClientDemo || AppConfig.useMockApi;
    final envLabel = !AppConfig.useMockApi
        ? 'CATALYST DEV'
        : 'DEMO / MOCK';
    final isCompact = MediaQuery.sizeOf(context).width < 600;

    final pages = [
      DriverHomeScreen(
        user: widget.user,
        syncService: widget.syncService,
        locationService: widget.locationService,
        breakService: widget.breakService,
        liveTrackingService: widget.liveTrackingService,
        isDemoMode: isDemo,
        onOpenRoute: () => setState(() => _selectedIndex = 1),
        onOpenMap: () => _openMapScreen(isDemo),
        onOpenBreak: _openBreakScreen,
        onOpenIssue: _openIssueScreen,
        onOpenCloseout: () => setState(() => _selectedIndex = 2),
        onToggleShift: _toggleShift,
      ),
      AssignedRouteScreen(
        driverId: widget.user.userId,
        syncService: widget.syncService,
        locationService: widget.locationService,
        isDemoMode: isDemo,
        onBackToRoutes: () => setState(() => _selectedIndex = 0),
      ),
      RouteCloseoutScreen(
        driverId: widget.user.userId,
        syncService: widget.syncService,
        locationService: widget.locationService,
        onOpenSyncCentre: _openSyncCentre,
        onAttemptCheckoutAndSignOut: _attemptSignOut,
      ),
    ];

    return ListenableBuilder(
      listenable: widget.syncService,
      builder: (context, _) {
        final unsynced = widget.syncService.pendingCount + widget.syncService.failedCount;
        final isOffline = widget.syncService.isOffline;

        return Scaffold(
          appBar: AppBar(
            titleSpacing: isCompact ? 10 : 16,
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.recycling, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    isCompact ? 'OD Fleet' : 'Organic Diversion',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!isCompact) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: (!AppConfig.useMockApi ? AppTheme.primaryGreen : AppTheme.warningAmber)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      envLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: !AppConfig.useMockApi ? AppTheme.primaryGreen : AppTheme.warningAmber,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              IconButton(
                key: const Key('driver_offline_toggle'),
                tooltip: isOffline ? 'Go Online' : 'Simulate Offline',
                onPressed: () {
                  final nextOffline = !isOffline;
                  widget.syncService.setOffline(nextOffline, driverId: widget.user.userId);
                  widget.locationService.setOffline(nextOffline);
                  if (!nextOffline) {
                    widget.breakService.syncPendingBreaks(widget.user.userId);
                  }
                },
                icon: Icon(
                  isOffline ? Icons.cloud_off : Icons.cloud_done_outlined,
                  color: isOffline ? AppTheme.warningAmber : AppTheme.completedGreen,
                ),
              ),
              IconButton(
                tooltip: 'Break & Tracking',
                onPressed: _openBreakScreen,
                icon: const Icon(Icons.coffee_outlined),
              ),
              IconButton(
                key: const Key('driver_sync_centre_btn'),
                tooltip: 'Sync Centre',
                onPressed: _openSyncCentre,
                icon: Badge(
                  isLabelVisible: unsynced > 0,
                  label: Text('$unsynced'),
                  child: const Icon(Icons.sync),
                ),
              ),
              IconButton(
                key: const Key('driver_profile_btn'),
                tooltip: 'Driver Profile',
                onPressed: _openProfile,
                icon: const Icon(Icons.person_outline),
              ),
              if (isCompact)
                IconButton(
                  key: const Key('driver_logout_button'),
                  tooltip: 'Sign Out',
                  onPressed: _attemptSignOut,
                  icon: const Icon(Icons.logout),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton.icon(
                    key: const Key('driver_logout_button'),
                    onPressed: _attemptSignOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign Out'),
                  ),
                ),
            ],
          ),
          body: Column(
            children: [
              if (AppConfig.useMockApi)
                Container(
                  key: const Key('demo_mode_banner'),
                  width: double.infinity,
                  color: const Color(0xFFFFF8E1),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.science_outlined, size: 16, color: Color(0xFFB45309)),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'DEMO MODE — LOCAL DATA ONLY',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('reset_demo_btn'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        ),
                        onPressed: () async {
                          await widget.syncService.resetDemoData(widget.user.userId);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Demo route reset to initial 25 stops.')),
                          );
                        },
                        icon: const Icon(Icons.restart_alt, size: 16),
                        label: const Text('Reset Demo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ),
              Expanded(child: pages[_selectedIndex]),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (i) => setState(() => _selectedIndex = i),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: "Today's Routes",
              ),
              NavigationDestination(
                icon: Icon(Icons.route_outlined),
                selectedIcon: Icon(Icons.route),
                label: 'Route',
              ),
              NavigationDestination(
                icon: Icon(Icons.assignment_turned_in_outlined),
                selectedIcon: Icon(Icons.assignment_turned_in),
                label: 'Closeout',
              ),
            ],
          ),
        );
      },
    );
  }
}
