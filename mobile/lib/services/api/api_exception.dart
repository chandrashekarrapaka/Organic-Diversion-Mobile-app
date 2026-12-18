/// Structured exception for Catalyst `od_fleet_api` HTTP, auth, and network errors.
class CatalystApiException implements Exception {
  const CatalystApiException({
    required this.code,
    required this.message,
    this.statusCode,
    this.retryable = false,
    this.details,
  });

  final String code;
  final String message;
  final int? statusCode;
  final bool retryable;
  final Map<String, dynamic>? details;

  bool get isUnauthorized => statusCode == 401 || code == 'UNAUTHORIZED' || code == 'SESSION_EXPIRED';
  bool get isForbidden => statusCode == 403 || code == 'FORBIDDEN';
  bool get isNetworkError => code == 'NETWORK_OFFLINE' || code == 'TIMEOUT';

  @override
  String toString() => 'CatalystApiException($code, status=$statusCode): $message';
}
