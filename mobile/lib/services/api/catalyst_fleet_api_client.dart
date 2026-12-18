import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../models/break_record.dart';
import '../../models/driver_session.dart';
import '../../models/fleet_driver.dart';
import '../../models/gps_point.dart';
import '../../models/live_tracking_request.dart';
import '../../models/route_stop.dart';
import '../../models/sync_event.dart';
import '../../models/tracking_config.dart';
import '../../models/user_session.dart';
import '../auth/catalyst_auth_service.dart';
import '../device/device_registration_service.dart';
import 'http_client_factory.dart';
import 'api_exception.dart';
import 'fleet_api_client.dart';

/// Production-ready HTTP client for Catalyst `od_fleet_api` (`/api/v1/*`).
/// Handles Embedded Auth session headers, 401 session expiration, timeouts,
/// network offline detection, and structured Catalyst error envelopes.
class CatalystFleetApiClient implements FleetApiClient {
  CatalystFleetApiClient({
    required CatalystSessionManager sessionManager,
    String? baseUrl,
    String? apiPrefix,
    http.Client? httpClient,
    Duration? timeout,
    String Function()? deviceIdProvider,
  })  : _sessionManager = sessionManager,
        _baseUrl = (baseUrl ?? AppConfig.catalystBaseUrl).replaceAll(RegExp(r'/+$'), ''),
        _apiPrefix = _normalizePrefix(apiPrefix ?? AppConfig.catalystApiPrefix),
        _httpClient = httpClient ?? createPlatformHttpClient(),
        _timeout = timeout ?? AppConfig.requestTimeout,
        _deviceIdProvider = deviceIdProvider;

  final CatalystSessionManager _sessionManager;
  final String _baseUrl;
  final String _apiPrefix;
  final http.Client _httpClient;
  final Duration _timeout;
  final String Function()? _deviceIdProvider;

  static String _normalizePrefix(String prefix) {
    final trimmed = prefix.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }

  Uri _buildUri(String path, [Map<String, String>? query]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$_baseUrl$_apiPrefix$normalizedPath');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    bool requireAuth = true,
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };

    if (requireAuth) {
      if (!_sessionManager.hasValidToken) {
        _sessionManager.markExpired();
        throw const CatalystApiException(
          code: 'SESSION_EXPIRED',
          message: 'Catalyst authentication session is missing or expired.',
          statusCode: 401,
        );
      }
      if (_sessionManager.accessToken != null && _sessionManager.accessToken!.isNotEmpty) {
        headers['Authorization'] = 'Zoho-oauthtoken ${_sessionManager.accessToken}';
      }
      if (_sessionManager.sessionCookie != null && _sessionManager.sessionCookie!.isNotEmpty) {
        headers['Cookie'] = _sessionManager.sessionCookie!;
      }
    }

    final uri = _buildUri(path, query);
    final encodedBody = body != null ? jsonEncode(body) : null;

    http.Response response;
    try {
      switch (method) {
        case 'GET':
          response = await _httpClient.get(uri, headers: headers).timeout(_timeout);
          break;
        case 'POST':
          response = await _httpClient.post(uri, headers: headers, body: encodedBody).timeout(_timeout);
          break;
        case 'PUT':
          response = await _httpClient.put(uri, headers: headers, body: encodedBody).timeout(_timeout);
          break;
        case 'PATCH':
          response = await _httpClient.patch(uri, headers: headers, body: encodedBody).timeout(_timeout);
          break;
        default:
          throw ArgumentError('Unsupported HTTP method: $method');
      }
    } on TimeoutException {
      throw const CatalystApiException(
        code: 'TIMEOUT',
        message: 'Request to Catalyst backend timed out.',
        retryable: true,
      );
    } on http.ClientException catch (e) {
      throw CatalystApiException(
        code: 'NETWORK_OFFLINE',
        message: 'Network request failed: ${e.message}',
        retryable: true,
      );
    } catch (e) {
      if (e.toString().contains('SocketException')) {
        throw CatalystApiException(
          code: 'NETWORK_OFFLINE',
          message: 'No network connectivity to Catalyst backend: $e',
          retryable: true,
        );
      }
      rethrow;
    }

    Map<String, dynamic> decoded = {};
    if (response.body.isNotEmpty) {
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) {
          decoded = raw;
        }
      } catch (_) {
        // Non-JSON response handled below
      }
    }

    if (response.statusCode == 401) {
      _sessionManager.markExpired();
      final errObj = decoded['error'] as Map<String, dynamic>?;
      throw CatalystApiException(
        code: errObj?['code'] as String? ?? 'UNAUTHORIZED',
        message: errObj?['message'] as String? ?? 'Catalyst session expired or unauthorized.',
        statusCode: 401,
        retryable: false,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300 || decoded['status'] == 'error') {
      final errObj = decoded['error'] as Map<String, dynamic>?;
      throw CatalystApiException(
        code: errObj?['code'] as String? ?? 'HTTP_${response.statusCode}',
        message: errObj?['message'] as String? ?? 'Catalyst API request failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
        retryable: (errObj?['retryable'] as bool?) ?? (response.statusCode >= 500 || response.statusCode == 429),
        details: errObj?['details'] as Map<String, dynamic>?,
      );
    }

    return decoded;
  }

  Future<Map<String, dynamic>> checkHealth() async {
    final res = await _request('GET', '/health', requireAuth: false);
    return (res['data'] as Map<String, dynamic>?) ?? {};
  }

  Future<CatalystMeResponse> fetchCurrentUserAndConfigs() async {
    final res = await _request('GET', '/api/v1/me');
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final userMap = (data['user'] as Map<String, dynamic>?) ?? {};
    final roleStr = (userMap['role'] as String? ?? 'DRIVER').toUpperCase();
    final user = AuthUser(
      userId: (userMap['driverId'] as String?) ?? (userMap['userId'] as String? ?? ''),
      email: userMap['email'] as String? ?? '',
      displayName: userMap['employeeName'] as String? ?? userMap['email'] as String? ?? '',
      role: roleStr == 'ADMIN' ? UserRole.admin : UserRole.driver,
      employeeNo: userMap['userId'] as String? ?? '',
    );
    final rawConfigs = (data['tracking_configs'] as List<dynamic>?) ?? const [];
    final configs = rawConfigs
        .whereType<Map<String, dynamic>>()
        .map(_parseTrackingConfig)
        .toList();
    return CatalystMeResponse(user: user, trackingConfigs: configs);
  }

  @override
  Future<DeviceRegistrationRecord> registerDevice({
    required String deviceId,
    required String platform,
    String? deviceModel,
    String? appVersion,
    String? pushToken,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/devices/register',
      body: {
        'device_id': deviceId,
        'device_platform': platform,
        if (deviceModel != null) 'device_model': deviceModel,
        if (appVersion != null) 'app_version': appVersion,
        if (pushToken != null) 'push_token': pushToken,
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    return DeviceRegistrationRecord(
      deviceId: data['Device_ID'] as String? ?? deviceId,
      driverId: data['Driver_ID']?.toString() ?? '',
      platform: data['Device_Platform'] as String? ?? platform,
      registrationStatus: data['Registration_Status'] as String? ?? 'ACTIVE',
    );
  }

  @override
  Future<DriverSessionModel> checkInSession({
    required String sessionId,
    required String deviceId,
    required String routeDayId,
    String? vehicleId,
    required double latitude,
    required double longitude,
    DateTime? checkInTime,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/sessions/check-in',
      body: {
        'session_id': sessionId,
        'device_id': deviceId,
        'route_day_id': routeDayId,
        if (vehicleId != null && vehicleId.isNotEmpty) 'vehicle_id': vehicleId,
        'latitude': latitude,
        'longitude': longitude,
        if (checkInTime != null) 'check_in_time': checkInTime.toUtc().toIso8601String(),
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final sessionMap = (data['session'] as Map<String, dynamic>?) ?? data;
    return _parseSession(sessionMap);
  }

  @override
  Future<DriverSessionModel> checkOutSession({
    required String sessionId,
    required double latitude,
    required double longitude,
    DateTime? checkOutTime,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/sessions/check-out',
      body: {
        'session_id': sessionId,
        'latitude': latitude,
        'longitude': longitude,
        if (checkOutTime != null) 'check_out_time': checkOutTime.toUtc().toIso8601String(),
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final sessionMap = (data['session'] as Map<String, dynamic>?) ?? data;
    return _parseSession(sessionMap);
  }

  @override
  Future<DriverSessionModel?> fetchActiveSession({String? driverId}) async {
    final query = driverId != null && driverId.isNotEmpty
        ? '?driver_id=${Uri.encodeQueryComponent(driverId)}'
        : '';
    final res = await _request('GET', '/api/v1/sessions/active$query');
    final data = res['data'];
    if (data == null || data is! Map<String, dynamic> || data.isEmpty) {
      return null;
    }
    return _parseSession(data);
  }

  @override
  Future<BreakRecord> startBreak({
    required String breakId,
    required String sessionId,
    required BreakType breakType,
    required double latitude,
    required double longitude,
    DateTime? startTime,
    String? notes,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/breaks/start',
      body: {
        'break_id': breakId,
        'session_id': sessionId,
        'break_type': breakType.apiValue,
        'latitude': latitude,
        'longitude': longitude,
        if (startTime != null) 'start_time': startTime.toUtc().toIso8601String(),
        if (notes != null) 'notes': notes,
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final brkMap = (data['breakRecord'] as Map<String, dynamic>?) ?? data;
    return _parseBreak(brkMap);
  }

  @override
  Future<BreakRecord> endBreak({
    required String breakId,
    required double latitude,
    required double longitude,
    DateTime? endTime,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/breaks/end',
      body: {
        'break_id': breakId,
        'latitude': latitude,
        'longitude': longitude,
        if (endTime != null) 'end_time': endTime.toUtc().toIso8601String(),
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final brkMap = (data['breakRecord'] as Map<String, dynamic>?) ?? data;
    return _parseBreak(brkMap);
  }

  DateTime _parseCatalystUtc(dynamic raw, {DateTime? fallback}) {
    final str = raw?.toString().trim() ?? '';
    if (str.isEmpty) return fallback ?? DateTime.now().toUtc();
    final iso = str.contains('T') ? str : '${str.replaceFirst(' ', 'T')}Z';
    return DateTime.tryParse(iso)?.toUtc() ?? fallback ?? DateTime.now().toUtc();
  }

  DriverSessionModel _parseSession(Map<String, dynamic> m) {
    return DriverSessionModel(
      sessionId: (m['Session_ID'] ?? m['session_id'] ?? '').toString(),
      driverId: (m['Driver_ID'] ?? m['driver_id'] ?? '').toString(),
      deviceId: (m['Device_ID'] ?? m['device_id'] ?? '').toString(),
      routeDayId: (m['Route_Day_ID'] ?? m['route_day_id'] ?? '').toString(),
      vehicleId: (m['Vehicle_ID'] ?? m['vehicle_id'] ?? '').toString(),
      status: (m['Session_Status'] ?? m['status'] ?? 'ACTIVE').toString(),
      checkInTime: _parseCatalystUtc(m['Check_In_Time'] ?? m['check_in_time']),
      checkOutTime: (m['Check_Out_Time'] ?? m['check_out_time']) != null &&
              (m['Check_Out_Time'] ?? m['check_out_time']).toString().isNotEmpty
          ? _parseCatalystUtc(m['Check_Out_Time'] ?? m['check_out_time'])
          : null,
      checkInLatitude: (m['Check_In_Latitude'] as num?)?.toDouble(),
      checkInLongitude: (m['Check_In_Longitude'] as num?)?.toDouble(),
      checkOutLatitude: (m['Check_Out_Latitude'] as num?)?.toDouble(),
      checkOutLongitude: (m['Check_Out_Longitude'] as num?)?.toDouble(),
    );
  }

  BreakRecord _parseBreak(Map<String, dynamic> m) {
    return BreakRecord(
      breakId: (m['Break_ID'] ?? m['break_id'] ?? '').toString(),
      sessionId: (m['Session_ID'] ?? m['session_id'] ?? '').toString(),
      driverId: (m['Driver_ID'] ?? m['driver_id'] ?? '').toString(),
      breakType: BreakType.fromApi((m['Break_Type'] ?? m['break_type'] ?? 'OTHER').toString()),
      startTime: _parseCatalystUtc(m['Break_Start_Time'] ?? m['start_time']),
      endTime: (m['Break_End_Time'] ?? m['end_time']) != null &&
              (m['Break_End_Time'] ?? m['end_time']).toString().isNotEmpty
          ? _parseCatalystUtc(m['Break_End_Time'] ?? m['end_time'])
          : null,
      startLatitude: (m['Start_Latitude'] as num?)?.toDouble(),
      startLongitude: (m['Start_Longitude'] as num?)?.toDouble(),
      endLatitude: (m['End_Latitude'] as num?)?.toDouble(),
      endLongitude: (m['End_Longitude'] as num?)?.toDouble(),
      durationSeconds: int.tryParse((m['Duration_Seconds'] ?? '').toString()),
      status: (m['Break_Status'] ?? m['status'] ?? 'ACTIVE').toString(),
      notes: m['Notes']?.toString(),
    );
  }

  Future<Map<String, dynamic>> sendTelemetryHeartbeat({
    required String sessionId,
    required String deviceId,
    required String connectivityStatus,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/telemetry/heartbeat',
      body: {
        'session_id': sessionId,
        'device_id': deviceId,
        'connectivity_status': connectivityStatus,
      },
    );
    return (res['data'] as Map<String, dynamic>?) ?? {};
  }

  @override
  Future<AttachmentUploadAuthorization> prepareAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String mimeType,
    required int sizeBytes,
    String? issueId,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/attachments/prepare-upload',
      body: {
        'client_event_id': clientEventId,
        'device_id': deviceId,
        'route_day_id': routeDayId,
        'route_stop_id': routeStopId,
        'mime_type': mimeType,
        'size_bytes': sizeBytes,
        if (issueId != null) 'issue_id': issueId,
      },
    );
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final rawHeaders = (data['required_headers'] as Map<String, dynamic>?) ?? const {};
    return AttachmentUploadAuthorization(
      bucketName: data['bucket_name']?.toString() ?? 'od-driver-attachments',
      objectKey: data['object_key']?.toString() ?? '',
      uploadUrl: data['upload_url']?.toString() ?? '',
      method: data['method']?.toString() ?? 'PUT',
      requiredHeaders: rawHeaders.map((k, v) => MapEntry(k, v.toString())),
      expiresInSeconds: (data['expires_in_seconds'] as num?)?.toInt() ?? 300,
    );
  }

  @override
  Future<void> uploadBytesToAuthorizedUrl({
    required AttachmentUploadAuthorization authorization,
    required List<int> bytes,
  }) async {
    final uri = Uri.parse(authorization.uploadUrl);
    http.Response response;
    try {
      response = await _httpClient
          .put(uri, headers: authorization.requiredHeaders, body: bytes)
          .timeout(_timeout);
    } on TimeoutException {
      throw const CatalystApiException(
        code: 'TIMEOUT',
        message: 'Stratus photo upload timed out.',
        retryable: true,
      );
    } on http.ClientException catch (e) {
      throw CatalystApiException(
        code: 'NETWORK_OFFLINE',
        message: 'HTTP error during Stratus upload: ${e.message}',
        retryable: true,
      );
    } catch (e) {
      if (e.toString().contains('SocketException')) {
        throw CatalystApiException(
          code: 'NETWORK_OFFLINE',
          message: 'Network error during Stratus upload: $e',
          retryable: true,
        );
      }
      rethrow;
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw CatalystApiException(
        code: 'UPLOAD_AUTH_EXPIRED',
        message: 'Stratus upload authorization expired or rejected (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
        retryable: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CatalystApiException(
        code: 'STRATUS_UPLOAD_FAILED',
        message: 'Stratus upload failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
        retryable: response.statusCode >= 500 || response.statusCode == 429,
      );
    }
  }

  @override
  Future<SyncSubmissionResult> completeAttachmentUpload({
    required String clientEventId,
    required String deviceId,
    required String routeDayId,
    required String routeStopId,
    required String objectKey,
    String? issueId,
  }) async {
    try {
      final res = await _request(
        'POST',
        '/api/v1/attachments/complete',
        body: {
          'client_event_id': clientEventId,
          'device_id': deviceId,
          'route_day_id': routeDayId,
          'route_stop_id': routeStopId,
          'object_key': objectKey,
          if (issueId != null) 'issue_id': issueId,
        },
      );
      final data = (res['data'] as Map<String, dynamic>?) ?? {};
      return SyncSubmissionResult(
        synced: data['synced'] == true,
        duplicate: data['duplicate'] == true,
        creatorRecordId: data['creator_record_id']?.toString(),
        errorMessage: data['error']?.toString(),
        retryable: (data['retryable'] as bool?) ?? (data['synced'] != true),
      );
    } on CatalystApiException catch (e) {
      return SyncSubmissionResult(
        synced: false,
        retryable: e.retryable,
        errorMessage: '${e.code}: ${e.message}',
      );
    }
  }

  @override
  Future<List<FleetDriverStatus>> fetchFleetLiveLocations() async {
    final res = await _request('GET', '/api/v1/fleet/live');
    final rows = (res['data'] as List<dynamic>?) ?? const [];
    return rows.whereType<Map<String, dynamic>>().map((r) {
      return FleetDriverStatus(
        driverId: r['Driver_ID']?.toString() ?? '',
        driverName: r['Driver_ID']?.toString() ?? 'Driver',
        vehicleNo: r['Vehicle_ID']?.toString() ?? '',
        routeNo: r['Route_Day_ID']?.toString() ?? '',
        driverStatus: r['Driver_Status']?.toString() ?? 'ACTIVE',
        trackingProfile: r['Tracking_Profile']?.toString() ?? 'NORMAL',
        connectivityStatus: r['Connectivity_Status']?.toString() ?? 'ONLINE',
        stopsCompleted: 0,
        stopsTotal: 0,
        lastUpdatedLabel: r['Server_Updated_Time']?.toString() ?? '',
        latitude: double.tryParse(r['Latitude_Precise']?.toString() ?? r['Latitude']?.toString() ?? '') ?? 0.0,
        longitude: double.tryParse(r['Longitude_Precise']?.toString() ?? r['Longitude']?.toString() ?? '') ?? 0.0,
      );
    }).toList();
  }

  @override
  Future<RouteDaySummary> fetchAssignedRouteDay(String driverId) async {
    final res = await _request('GET', '/api/v1/routes/assigned');
    final data = (res['data'] as Map<String, dynamic>?) ?? {};
    final rawStops = (data['stops'] as List<dynamic>?) ?? const [];
    final stops = rawStops.whereType<Map<String, dynamic>>().map((s) {
      final statusStr = s['status']?.toString() ?? 'Assigned';
      final status = StopStatus.values.firstWhere(
        (v) => v.label == statusStr,
        orElse: () => StopStatus.assigned,
      );
      return RouteStopItem(
        stopId: s['stop_id']?.toString() ?? '',
        sequenceNo: (s['sequence_no'] as num?)?.toInt() ?? 0,
        customerName: s['customer_name']?.toString() ?? 'Customer',
        siteName: s['site_name']?.toString() ?? 'Site',
        address: s['address']?.toString() ?? '',
        material: s['material']?.toString() ?? 'Organics',
        serviceType: s['service_type']?.toString(),
        siteLatitude: (s['site_latitude'] as num?)?.toDouble(),
        siteLongitude: (s['site_longitude'] as num?)?.toDouble(),
        containerSummary: s['container_summary']?.toString() ?? '',
        plannedQuantity: (s['planned_quantity'] as num?)?.toInt() ?? 0,
        status: status,
        driverInstructions: s['driver_instructions']?.toString(),
        gateInstructions: s['gate_instructions']?.toString(),
        actualQuantity: (s['actual_quantity'] as num?)?.toInt(),
        notPresentQuantity: (s['not_present_quantity'] as num?)?.toInt(),
        leftBehindQuantity: (s['left_behind_quantity'] as num?)?.toInt(),
        driverNotes: s['driver_notes']?.toString(),
      );
    }).toList();

    return RouteDaySummary(
      routeDayId: data['route_day_id']?.toString() ?? '',
      routeNo: data['route_number']?.toString() ?? data['route_no']?.toString() ?? '',
      routeName: data['route_name']?.toString() ?? '',
      serviceDate: data['service_date']?.toString() ?? '',
      vehicleNo: data['vehicle_number']?.toString() ?? data['vehicle_no']?.toString() ?? '',
      helperName: data['helper_name']?.toString() ?? '',
      routeStatus: data['route_status']?.toString() ?? 'Dispatched',
      routeVersion: (data['route_version'] as num?)?.toInt() ?? 1,
      downloadedAt: DateTime.now().toUtc(),
      stops: stops,
    );
  }

  @override
  Future<List<TrackingConfigModel>> fetchTrackingConfigs() async {
    final res = await _request('GET', '/api/v1/config/tracking');
    final rows = (res['data'] as List<dynamic>?) ?? const [];
    return rows.whereType<Map<String, dynamic>>().map(_parseTrackingConfig).toList();
  }

  @override
  Future<LiveTrackingRequestModel> requestLiveTracking({
    required String driverId,
    required int durationMinutes,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/admin/live-tracking-requests',
      body: {'driver_id': driverId, 'duration_minutes': durationMinutes},
    );
    return _parseLiveTracking((res['data'] as Map<String, dynamic>?) ?? {});
  }

  @override
  Future<LiveTrackingRequestModel?> fetchPendingLiveTrackingRequest(String driverId) async {
    final res = await _request(
      'GET',
      '/api/v1/live-tracking/pending',
      query: {'driver_id': driverId},
    );
    final data = res['data'];
    if (data is! Map<String, dynamic>) return null;
    return _parseLiveTracking(data);
  }

  @override
  Future<LiveTrackingRequestModel> updateLiveTrackingStatus({
    required String requestId,
    required LiveTrackingStatus status,
    String? failureReason,
  }) async {
    final String action;
    switch (status) {
      case LiveTrackingStatus.acknowledged:
        action = 'acknowledge';
        break;
      case LiveTrackingStatus.active:
        action = 'activate';
        break;
      case LiveTrackingStatus.completed:
      case LiveTrackingStatus.expired:
      case LiveTrackingStatus.failed:
        action = 'complete';
        break;
      case LiveTrackingStatus.requested:
        action = 'acknowledge';
        break;
    }
    final res = await _request(
      'POST',
      '/api/v1/live-tracking/$requestId/$action',
      body: {
        'status': status.apiValue,
        if (failureReason != null) 'failure_reason': failureReason,
      },
    );
    return _parseLiveTracking((res['data'] as Map<String, dynamic>?) ?? {});
  }

  @override
  Future<GpsBatchUploadResult> uploadGpsBatch({
    required String batchId,
    required String sessionId,
    required String driverId,
    required String deviceId,
    required String routeDayId,
    required List<GpsPoint> points,
  }) async {
    try {
      final res = await _request(
        'POST',
        '/api/v1/telemetry/gps-batch',
        body: {
          'batch_id': batchId,
          'session_id': sessionId,
          'driver_id': driverId,
          'device_id': deviceId,
          'route_day_id': routeDayId,
          'points': points
              .map(
                (p) => {
                  'latitude': p.latitude,
                  'longitude': p.longitude,
                  'accuracy': p.accuracy,
                  'speed': p.speed,
                  'heading': p.heading,
                  'battery_pct': p.batteryPct,
                  'network_status': p.networkStatus,
                  'tracking_profile': p.trackingProfile.apiValue,
                  'captured_at': p.capturedAt.toUtc().toIso8601String(),
                },
              )
              .toList(),
        },
      );
      final data = (res['data'] as Map<String, dynamic>?) ?? {};
      return GpsBatchUploadResult(
        batchId: batchId,
        accepted: true,
        duplicate: data['duplicate'] == true,
      );
    } on CatalystApiException catch (e) {
      if (e.isUnauthorized) rethrow;
      return GpsBatchUploadResult(
        batchId: batchId,
        accepted: false,
        errorMessage: '${e.code}: ${e.message}',
      );
    }
  }

  @override
  Future<SyncSubmissionResult> submitSyncEvent(SyncOutboxEvent event) async {
    final decodedPayload = jsonDecode(event.payloadJson);
    final payloadMap = decodedPayload is Map<String, dynamic>
        ? Map<String, dynamic>.from(decodedPayload)
        : <String, dynamic>{};

    final body = <String, Object?>{
      ...payloadMap,
      'event_id': event.eventId,
      'driver_id': event.driverId,
      'route_day_id': event.routeDayId,
      'route_stop_id': event.routeStopId,
      'event_type': event.eventType.apiValue,
      'device_id': payloadMap['device_id'] ?? _deviceIdProvider?.call() ?? 'UNREGISTERED_DEVICE',
      'client_timestamp': payloadMap['client_timestamp'] ?? event.createdAt.toUtc().toIso8601String(),
    };

    try {
      final res = await _request('POST', '/api/v1/sync/events', body: body);
      final data = (res['data'] as Map<String, dynamic>?) ?? {};
      return SyncSubmissionResult(
        synced: data['synced'] == true,
        duplicate: data['duplicate'] == true,
        creatorRecordId: data['creator_record_id']?.toString(),
        errorMessage: data['error']?.toString(),
        retryable: (data['retryable'] as bool?) ?? (data['synced'] != true),
      );
    } on CatalystApiException catch (e) {
      if (e.isUnauthorized) {
        return SyncSubmissionResult(
          synced: false,
          retryable: false,
          errorMessage: 'UNAUTHORIZED: ${e.message}',
        );
      }
      return SyncSubmissionResult(
        synced: false,
        retryable: e.retryable,
        errorMessage: '${e.code}: ${e.message}',
      );
    }
  }

  TrackingConfigModel _parseTrackingConfig(Map<String, dynamic> m) {
    int toInt(Object? v, int fallback) => int.tryParse(v?.toString() ?? '') ?? fallback;
    return TrackingConfigModel(
      profileName: m['Profile_Name']?.toString() ?? 'NORMAL',
      configVersion: toInt(m['Config_Version'], 1),
      movingCaptureSeconds: toInt(m['Moving_Capture_Seconds'], 30),
      stationaryCaptureSeconds: toInt(m['Stationary_Capture_Seconds'], 120),
      breakCaptureSeconds: toInt(m['Break_Capture_Seconds'], 300),
      normalUploadSeconds: toInt(m['Normal_Upload_Seconds'], 300),
      liveCaptureSeconds: toInt(m['Live_Capture_Seconds'], 10),
      liveUploadSeconds: toInt(m['Live_Upload_Seconds'], 30),
      maxLiveDurationMinutes: toInt(m['Maximum_Live_Duration_Minutes'], 20),
      geofenceRadiusMeters: toInt(m['Geofence_Radius_Meters'], 100),
      gpsAccuracyThresholdMeters: toInt(m['GPS_Accuracy_Threshold_Meters'], 50),
    );
  }

  LiveTrackingRequestModel _parseLiveTracking(Map<String, dynamic> m) {
    DateTime parseTime(Object? v) =>
        DateTime.tryParse(v?.toString() ?? '')?.toUtc() ?? DateTime.now().toUtc();
    return LiveTrackingRequestModel(
      requestId: m['Request_ID']?.toString() ?? '',
      driverId: m['Driver_ID']?.toString() ?? '',
      requestedBy: m['Requested_By']?.toString() ?? '',
      durationMinutes: int.tryParse(m['Requested_Duration_Minutes']?.toString() ?? '') ?? 10,
      requestTime: parseTime(m['Request_Time']),
      expiryTime: parseTime(m['Expiry_Time']),
      status: LiveTrackingStatus.fromApi(m['Request_Status']?.toString() ?? 'Requested'),
      ackTime: m['Device_Acknowledgement_Time'] != null ? parseTime(m['Device_Acknowledgement_Time']) : null,
      activationTime: m['Activation_Time'] != null ? parseTime(m['Activation_Time']) : null,
      completionTime: m['Completion_Time'] != null ? parseTime(m['Completion_Time']) : null,
      failureReason: m['Failure_Reason']?.toString(),
    );
  }
}
