import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import '../../models/driver_session.dart';
import '../../models/gps_point.dart';
import '../storage/local_database.dart';
import '../storage/offline_store.dart';

/// Abstraction over the OS background location service so [LocationTrackingService]
/// prevents duplicate subscriptions and stays unit-testable without native plugins.
abstract class BackgroundLocationController {
  bool get isServiceRunning;
  Future<void> initialize();
  Future<void> start({
    required DriverSessionModel session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  });
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  });
  Future<void> stop();
}

const String _androidChannelId = 'od_location_tracking';
const int _androidNotificationId = 8801;

/// Production controller backed by `flutter_background_service` (Android Foreground Service
/// with `foregroundServiceType="location"` + iOS `UIBackgroundModes: location`) and
/// `flutter_local_notifications`.
class FlutterBackgroundLocationController implements BackgroundLocationController {
  final FlutterBackgroundService _service = FlutterBackgroundService();
  bool _initialized = false;
  bool _running = false;

  @override
  bool get isServiceRunning => _running;

  @override
  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }

    const channel = AndroidNotificationChannel(
      _androidChannelId,
      'Organic Diversion Route Tracking',
      description: 'Persistent notification while driver shift GPS tracking is active.',
      importance: Importance.low,
    );

    final notifications = FlutterLocalNotificationsPlugin();
    await notifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);

    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: backgroundLocationEntryPoint,
        autoStart: false,
        isForegroundMode: true,
        notificationChannelId: _androidChannelId,
        initialNotificationTitle: 'Organic Diversion Tracking Active',
        initialNotificationContent: 'Capturing shift route telemetry...',
        foregroundServiceNotificationId: _androidNotificationId,
        foregroundServiceTypes: const [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: backgroundLocationEntryPoint,
        onBackground: onIosBackgroundFetch,
      ),
    );
    _initialized = true;
  }

  @override
  Future<void> start({
    required DriverSessionModel session,
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {
    if (_running) return; // Prevent duplicate background services
    await initialize();
    if (!_initialized) {
      _running = true;
      return;
    }
    final alreadyRunning = await _service.isRunning();
    if (!alreadyRunning) {
      await _service.startService();
    }
    _running = true;
    _service.invoke('configure', {
      'session_id': session.sessionId,
      'driver_id': session.driverId,
      'device_id': session.deviceId,
      'route_day_id': session.routeDayId,
      'profile': profile.apiValue,
      'interval_sec': captureIntervalSeconds,
    });
  }

  @override
  Future<void> updateProfile({
    required TrackingProfileType profile,
    required int captureIntervalSeconds,
  }) async {
    if (!_running || !_initialized) return;
    _service.invoke('updateProfile', {
      'profile': profile.apiValue,
      'interval_sec': captureIntervalSeconds,
    });
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    if (_initialized) {
      _service.invoke('stopService');
    }
  }
}

@pragma('vm:entry-point')
Future<bool> onIosBackgroundFetch(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

@pragma('vm:entry-point')
void backgroundLocationEntryPoint(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final localDb = LocalDatabase();
  final store = OfflineStore(localDb);
  StreamSubscription<Position>? positionSub;

  String sessionId = '';
  String driverId = '';
  String deviceId = '';
  String routeDayId = '';
  TrackingProfileType activeProfile = TrackingProfileType.normal;
  int seq = 0;

  Future<void> restartStream(int intervalSec) async {
    await positionSub?.cancel();
    positionSub = null;
    if (sessionId.isEmpty) return;

    final LocationSettings settings;
    if (defaultTargetPlatform == TargetPlatform.android) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
        intervalDuration: Duration(seconds: intervalSec),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 10,
        allowBackgroundLocationUpdates: true,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      );
    } else {
      settings = const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10);
    }

    positionSub = Geolocator.getPositionStream(locationSettings: settings).listen((pos) async {
      final ts = pos.timestamp.toUtc();
      await store.insertGpsPoint(
        GpsPoint(
          pointId: 'BG-${ts.microsecondsSinceEpoch}-${++seq}',
          sessionId: sessionId,
          driverId: driverId,
          deviceId: deviceId,
          routeDayId: routeDayId,
          latitude: pos.latitude,
          longitude: pos.longitude,
          accuracy: pos.accuracy,
          speed: pos.speed >= 0 ? pos.speed : null,
          heading: pos.heading >= 0 ? pos.heading : null,
          trackingProfile: activeProfile,
          capturedAt: ts,
        ),
      );
    });
  }

  service.on('configure').listen((event) async {
    if (event == null) return;
    sessionId = (event['session_id'] as String?) ?? '';
    driverId = (event['driver_id'] as String?) ?? '';
    deviceId = (event['device_id'] as String?) ?? '';
    routeDayId = (event['route_day_id'] as String?) ?? '';
    activeProfile = TrackingProfileType.fromApi((event['profile'] as String?) ?? 'NORMAL');
    final intervalSec = (event['interval_sec'] as int?) ?? 30;
    await restartStream(intervalSec);
  });

  service.on('updateProfile').listen((event) async {
    if (event == null) return;
    activeProfile = TrackingProfileType.fromApi((event['profile'] as String?) ?? 'NORMAL');
    final intervalSec = (event['interval_sec'] as int?) ?? 30;
    await restartStream(intervalSec);
  });

  service.on('stopService').listen((_) async {
    await positionSub?.cancel();
    positionSub = null;
    await localDb.close();
    await service.stopSelf();
  });
}
