import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

enum LocationAccessState {
  granted,
  denied,
  deniedForever,
  serviceDisabled,
}

class LocationReading {
  const LocationReading({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.timestamp,
    this.speed,
    this.heading,
  });

  final double latitude;
  final double longitude;
  final double accuracy;
  final DateTime timestamp;
  final double? speed;
  final double? heading;
}

/// Abstract hardware location provider so tests can simulate permissions & GPS readings.
abstract class LocationProvider {
  Future<LocationAccessState> checkAndRequestPermission();
  Future<LocationReading> getCurrentReading();
}

class GeolocatorLocationProvider implements LocationProvider {
  @override
  Future<LocationAccessState> checkAndRequestPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationAccessState.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      return LocationAccessState.denied;
    }
    if (permission == LocationPermission.deniedForever) {
      return LocationAccessState.deniedForever;
    }
    return LocationAccessState.granted;
  }

  LocationSettings buildPlatformLocationSettings({
    int intervalSeconds = 30,
    int distanceFilterMeters = 10,
  }) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilterMeters,
        intervalDuration: Duration(seconds: intervalSeconds),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Organic Diversion Tracking Active',
          notificationText: 'Recording route GPS telemetry for your active shift.',
          enableWakeLock: true,
        ),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: distanceFilterMeters,
        allowBackgroundLocationUpdates: true,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterMeters,
    );
  }

  @override
  Future<LocationReading> getCurrentReading() async {
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: buildPlatformLocationSettings(),
    );
    return LocationReading(
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracy: pos.accuracy,
      speed: pos.speed >= 0 ? pos.speed : null,
      heading: pos.heading >= 0 ? pos.heading : null,
      timestamp: pos.timestamp.toUtc(),
    );
  }
}
