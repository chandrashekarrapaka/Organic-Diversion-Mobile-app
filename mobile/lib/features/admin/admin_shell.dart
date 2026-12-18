import 'package:flutter/material.dart';
import '../../core/widgets/state_views.dart';
import '../../models/user_session.dart';
import '../../services/api/fleet_api_client.dart';
import '../../services/auth/auth_service.dart';
import 'admin_dashboard_screen.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({
    super.key,
    required this.user,
    required this.authService,
    required this.apiClient,
  });

  final AuthUser user;
  final AuthService authService;
  final FleetApiClient apiClient;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final destinations = const [
      NavigationRailDestination(
        icon: Icon(Icons.dashboard_outlined),
        selectedIcon: Icon(Icons.dashboard),
        label: Text('Fleet'),
      ),
      NavigationRailDestination(
        icon: Icon(Icons.tune_outlined),
        selectedIcon: Icon(Icons.tune),
        label: Text('Config'),
      ),
    ];

    final pages = [
      AdminDashboardScreen(apiClient: widget.apiClient),
      const EmptyView(
        title: 'Tracking Configuration',
        subtitle: 'Admin interval & retention editor will connect to Catalyst /api/v1/admin/tracking-config in Phase 5.',
        icon: Icons.tune,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth >= 720;
        return Scaffold(
          appBar: AppBar(
            title: Text('Admin Console — ${widget.user.displayName}'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: TextButton.icon(
                  key: const Key('admin_logout_button'),
                  onPressed: () => widget.authService.signOut(),
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign Out'),
                ),
              ),
            ],
          ),
          body: Row(
            children: [
              if (isTablet)
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  labelType: NavigationRailLabelType.all,
                  destinations: destinations,
                ),
              if (isTablet) const VerticalDivider(width: 1),
              Expanded(child: pages[_selectedIndex]),
            ],
          ),
          bottomNavigationBar: isTablet
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  destinations: const [
                    NavigationDestination(icon: Icon(Icons.dashboard), label: 'Fleet'),
                    NavigationDestination(icon: Icon(Icons.tune), label: 'Config'),
                  ],
                ),
        );
      },
    );
  }
}
