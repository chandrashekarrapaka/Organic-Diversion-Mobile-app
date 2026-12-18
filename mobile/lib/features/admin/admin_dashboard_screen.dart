import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/metric_card.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/fleet_driver.dart';
import '../../models/live_tracking_request.dart';
import '../../models/tracking_config.dart';
import '../../services/api/fleet_api_client.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    super.key,
    required this.apiClient,
  });

  final FleetApiClient apiClient;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  bool _loading = true;
  String? _error;
  List<FleetDriverStatus> _drivers = const [];
  List<TrackingConfigModel> _configs = const [];
  final Map<String, LiveTrackingRequestModel> _liveRequests = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.apiClient.fetchFleetLiveLocations(),
        widget.apiClient.fetchTrackingConfigs(),
      ]);
      if (!mounted) return;
      setState(() {
        _drivers = results[0] as List<FleetDriverStatus>;
        _configs = results[1] as List<TrackingConfigModel>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _triggerLiveTracking(FleetDriverStatus driver, int minutes) async {
    final req = await widget.apiClient.requestLiveTracking(
      driverId: driver.driverId,
      durationMinutes: minutes,
    );
    if (!mounted) return;
    setState(() => _liveRequests[driver.driverId] = req);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Live tracking (${req.status.apiValue}, ${minutes}m) requested for ${driver.driverName}'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const LoadingView(message: 'Loading fleet telemetry (mock)...');
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _loadData);
    }
    if (_drivers.isEmpty) {
      return EmptyView(
        title: 'No Active Fleet Drivers',
        subtitle: 'Assigned drivers will appear here once they check in.',
        icon: Icons.local_shipping_outlined,
        action: FilledButton(onPressed: _loadData, child: const Text('Refresh')),
      );
    }

    final activeCount = _drivers.where((d) => d.driverStatus == 'ACTIVE').length;
    final breakCount = _drivers.where((d) => d.driverStatus == 'ON_BREAK').length;
    final offlineCount = _drivers.where((d) => d.connectivityStatus == 'OFFLINE').length;
    final normalCfg = _configs.isNotEmpty ? _configs.first : null;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Fleet Operations Overview',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Phase 4 Mock Fleet Feed • Ready for Catalyst /api/v1/fleet/live',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.grey.shade700),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 900 ? 4 : constraints.maxWidth >= 560 ? 2 : 1;
              final cardWidth = (constraints.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: cardWidth,
                    child: MetricCard(
                      title: 'Active Drivers',
                      value: '$activeCount',
                      subtitle: '${_drivers.length} total tracked',
                      icon: Icons.local_shipping,
                      accentColor: AppTheme.primaryGreen,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: MetricCard(
                      title: 'On Break',
                      value: '$breakCount',
                      subtitle: 'BREAK profile active',
                      icon: Icons.coffee_outlined,
                      accentColor: AppTheme.warningAmber,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: MetricCard(
                      title: 'Buffered / Offline',
                      value: '$offlineCount',
                      subtitle: 'Local SQLite queue',
                      icon: Icons.cloud_off_outlined,
                      accentColor: Colors.blueGrey,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: MetricCard(
                      title: 'Tracking Policy',
                      value: normalCfg != null ? '${normalCfg.movingCaptureSeconds}s' : '30s',
                      subtitle: normalCfg != null
                          ? 'Live ${normalCfg.liveCaptureSeconds}s / ${normalCfg.maxLiveDurationMinutes}m max'
                          : 'Catalyst defaults',
                      icon: Icons.gps_fixed,
                      accentColor: AppTheme.accentTeal,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          Text(
            'Live Fleet Roster',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          ..._drivers.map((driver) {
            final isBreak = driver.driverStatus == 'ON_BREAK';
            final isOffline = driver.connectivityStatus == 'OFFLINE';
            final liveReq = _liveRequests[driver.driverId];
            final liveRequested = liveReq != null;

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.12),
                          child: const Icon(Icons.person, color: AppTheme.primaryGreen),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                driver.driverName,
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                '${driver.vehicleNo} • ${driver.routeNo} • Updated ${driver.lastUpdatedLabel}',
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.grey.shade700),
                              ),
                            ],
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            StatusBadge(
                              label: isBreak ? 'ON BREAK' : 'ACTIVE',
                              color: isBreak ? AppTheme.warningAmber : AppTheme.primaryGreen,
                            ),
                            StatusBadge(
                              label: liveRequested ? 'LIVE: ${liveReq.status.apiValue.toUpperCase()}' : driver.trackingProfile,
                              color: liveRequested || driver.trackingProfile == 'LIVE_TRACKING'
                                  ? AppTheme.dangerRed
                                  : AppTheme.accentTeal,
                            ),
                            if (isOffline)
                              const StatusBadge(
                                label: 'OFFLINE',
                                color: Colors.blueGrey,
                                icon: Icons.cloud_off,
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Stops: ${driver.stopsCompleted}/${driver.stopsTotal}   •   '
                            'Coords: ${driver.latitude.toStringAsFixed(5)}, ${driver.longitude.toStringAsFixed(5)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () => _triggerLiveTracking(driver, 10),
                          child: const Text('10m Live'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => _triggerLiveTracking(driver, 20),
                          child: const Text('20m Live'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
