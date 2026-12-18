import 'package:flutter/foundation.dart';

enum ApiEnvironmentMode {
  mockDevelopment('mock', 'Mock Development'),
  catalystDevelopment('catalyst_dev', 'Catalyst Development'),
  productionReserved('production', 'Production (Reserved)');

  const ApiEnvironmentMode(this.envValue, this.label);
  final String envValue;
  final String label;

  static ApiEnvironmentMode fromEnv(String value) {
    return ApiEnvironmentMode.values.firstWhere(
      (m) => m.envValue == value.trim().toLowerCase(),
      orElse: () => ApiEnvironmentMode.mockDevelopment,
    );
  }
}

/// Environment configuration for the Organic Diversion tablet app.
/// Never stores OAuth secrets or Creator credentials.
class AppConfig {
  const AppConfig._();

  static const String appName = 'Organic Diversion Fleet';

  static const String environment = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  static const String apiModeRaw = String.fromEnvironment(
    'OD_API_MODE',
    defaultValue: 'mock',
  );

  static const bool useClientDemo = bool.fromEnvironment(
    'OD_CLIENT_DEMO',
    defaultValue: false,
  );

  static ApiEnvironmentMode get apiMode {
    if (environment == 'production') {
      return ApiEnvironmentMode.productionReserved;
    }
    return ApiEnvironmentMode.fromEnv(apiModeRaw);
  }

  /// Configurable Catalyst Development base URL.
  /// On Flutter Web, defaults to same-origin ('') when served via local dev proxy.
  static const String _catalystBaseUrlRaw = String.fromEnvironment(
    'CATALYST_BASE_URL',
    defaultValue: 'https://project-rainfall-950513011.development.catalystserverless.com',
  );

  static String get catalystBaseUrl =>
      kIsWeb && _catalystBaseUrlRaw == 'https://project-rainfall-950513011.development.catalystserverless.com'
          ? ''
          : _catalystBaseUrlRaw;

  /// Catalyst Advanced I/O function mount prefix for `od_fleet_api`.
  static const String catalystApiPrefix = String.fromEnvironment(
    'CATALYST_API_PREFIX',
    defaultValue: '/server/od_fleet_api',
  );

  static const Duration requestTimeout = Duration(seconds: 20);

  /// Temporary dev-only login is strictly disabled in release/production builds.
  static bool get enableDevAuth => !kReleaseMode && environment != 'production';

  static bool get useMockApi => apiMode == ApiEnvironmentMode.mockDevelopment;
}
