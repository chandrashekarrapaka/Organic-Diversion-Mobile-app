import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../models/tracking_config.dart';
import '../../models/user_session.dart';
import 'auth_service.dart';
import 'secure_session_storage.dart';

/// Holds the active Catalyst Embedded Auth session (token and/or cookie)
/// backed by [SecureSessionStorage], and clears it on logout or HTTP 401.
class CatalystSessionManager {
  CatalystSessionManager({SecureSessionStorage? storage}) : _storage = storage;

  final SecureSessionStorage? _storage;
  String? _accessToken;
  String? _sessionCookie;
  DateTime? _expiresAt;
  void Function()? onSessionExpired;

  String? get accessToken => _accessToken;
  String? get sessionCookie => _sessionCookie;
  DateTime? get expiresAt => _expiresAt;

  bool get hasValidToken {
    final hasToken = _accessToken != null && _accessToken!.isNotEmpty;
    final hasCookie = _sessionCookie != null && _sessionCookie!.isNotEmpty;
    if (!hasToken && !hasCookie) return false;
    if (_expiresAt != null && !DateTime.now().toUtc().isBefore(_expiresAt!)) {
      return false;
    }
    return true;
  }

  Future<bool> restoreFromStorage() async {
    if (_storage == null) return false;
    final stored = await _storage.readSession();
    if (stored == null || !stored.hasCredentials) return false;
    if (stored.expiresAt != null && !DateTime.now().toUtc().isBefore(stored.expiresAt!)) {
      await _storage.clearSession();
      return false;
    }
    _accessToken = stored.accessToken;
    _sessionCookie = stored.sessionCookie;
    _expiresAt = stored.expiresAt;
    return true;
  }

  void setSession({
    String? accessToken,
    String? sessionCookie,
    DateTime? expiresAt,
  }) {
    _accessToken = accessToken;
    _sessionCookie = sessionCookie;
    _expiresAt = expiresAt;
    if (_storage != null) {
      unawaited(
        _storage.saveSession(
          StoredCatalystSession(
            accessToken: accessToken,
            sessionCookie: sessionCookie,
            expiresAt: expiresAt,
          ),
        ),
      );
    }
  }

  void clear() {
    _accessToken = null;
    _sessionCookie = null;
    _expiresAt = null;
    if (_storage != null) {
      unawaited(_storage.clearSession());
    }
  }

  void markExpired() {
    clear();
    onSessionExpired?.call();
  }
}

class CatalystMeResponse {
  const CatalystMeResponse({
    required this.user,
    required this.trackingConfigs,
  });

  final AuthUser user;
  final List<TrackingConfigModel> trackingConfigs;
}

typedef CatalystMeFetcher = Future<CatalystMeResponse> Function();

/// Catalyst Embedded Authentication adapter behind [AuthService].
///
/// Zoho Catalyst Embedded Auth authenticates users via Zoho's hosted/embedded
/// sign-in flow (`/__catalyst/auth/login`) and issues a session cookie/token;
/// raw passwords are never sent directly to custom endpoints and no OAuth secrets
/// are stored in Flutter.
class CatalystAuthService extends AuthService {
  CatalystAuthService({
    required CatalystSessionManager sessionManager,
    required CatalystMeFetcher fetchMe,
  })  : _sessionManager = sessionManager,
        _fetchMe = fetchMe {
    _sessionManager.onSessionExpired = () {
      if (_currentUser != null) {
        _currentUser = null;
        notifyListeners();
      }
    };
  }

  final CatalystSessionManager _sessionManager;
  final CatalystMeFetcher _fetchMe;
  AuthUser? _currentUser;

  @override
  AuthUser? get currentUser => _currentUser;

  Future<AuthUser?> restoreSession() async {
    final restored = await _sessionManager.restoreFromStorage();
    if (!restored) {
      if (!kIsWeb) return null;
      // On Flutter Web, Catalyst Embedded Auth sets an HttpOnly browser cookie;
      // probe /api/v1/me once so returning from /__catalyst/auth/login logs in automatically.
      _sessionManager.setSession(sessionCookie: 'BROWSER_SESSION');
    }
    try {
      final me = await _fetchMe();
      _currentUser = me.user;
      notifyListeners();
      return me.user;
    } catch (_) {
      _sessionManager.clear();
      return null;
    }
  }

  Future<AuthUser> authenticateWithToken({
    required String accessToken,
    DateTime? expiresAt,
  }) {
    return authenticateWithSession(accessToken: accessToken, expiresAt: expiresAt);
  }

  Future<AuthUser> authenticateWithSession({
    String? accessToken,
    String? sessionCookie,
    DateTime? expiresAt,
  }) async {
    final trimmedToken = accessToken?.trim();
    final trimmedCookie = sessionCookie?.trim();
    if ((trimmedToken == null || trimmedToken.isEmpty) &&
        (trimmedCookie == null || trimmedCookie.isEmpty)) {
      throw const AuthException('Catalyst session credentials are empty.');
    }
    _sessionManager.setSession(
      accessToken: trimmedToken,
      sessionCookie: trimmedCookie,
      expiresAt: expiresAt,
    );
    try {
      final me = await _fetchMe();
      _currentUser = me.user;
      notifyListeners();
      return me.user;
    } catch (e) {
      _sessionManager.clear();
      throw AuthException('Catalyst authentication failed: $e');
    }
  }

  @override
  Future<AuthUser> signIn({
    required String email,
    required String password,
  }) async {
    throw const AuthException(
      'Catalyst Embedded Authentication requires interactive Zoho sign-in via WebView.',
    );
  }

  @override
  Future<void> signOut() async {
    _sessionManager.clear();
    _currentUser = null;
    notifyListeners();
  }
}
