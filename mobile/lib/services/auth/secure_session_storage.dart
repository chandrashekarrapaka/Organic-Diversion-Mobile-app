import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class StoredCatalystSession {
  const StoredCatalystSession({
    this.accessToken,
    this.sessionCookie,
    this.expiresAt,
  });

  final String? accessToken;
  final String? sessionCookie;
  final DateTime? expiresAt;

  bool get hasCredentials =>
      (accessToken != null && accessToken!.isNotEmpty) ||
      (sessionCookie != null && sessionCookie!.isNotEmpty);
}

abstract class SecureSessionStorage {
  Future<void> saveSession(StoredCatalystSession session);
  Future<StoredCatalystSession?> readSession();
  Future<void> clearSession();
}

/// Persists Catalyst session tokens/cookies in OS secure storage
/// (Android Keystore / iOS Keychain). Never logs credential values.
class FlutterSecureSessionStorage implements SecureSessionStorage {
  FlutterSecureSessionStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _sessionKey = 'od_catalyst_auth_session_v1';

  @override
  Future<void> saveSession(StoredCatalystSession session) async {
    final payload = jsonEncode({
      if (session.accessToken != null) 'access_token': session.accessToken,
      if (session.sessionCookie != null) 'session_cookie': session.sessionCookie,
      if (session.expiresAt != null) 'expires_at': session.expiresAt!.toUtc().toIso8601String(),
    });
    await _storage.write(key: _sessionKey, value: payload);
  }

  @override
  Future<StoredCatalystSession?> readSession() async {
    final raw = await _storage.read(key: _sessionKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return StoredCatalystSession(
        accessToken: decoded['access_token'] as String?,
        sessionCookie: decoded['session_cookie'] as String?,
        expiresAt: decoded['expires_at'] != null
            ? DateTime.tryParse(decoded['expires_at'] as String)
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearSession() async {
    await _storage.delete(key: _sessionKey);
  }
}

class InMemorySecureSessionStorage implements SecureSessionStorage {
  StoredCatalystSession? _stored;

  @override
  Future<void> saveSession(StoredCatalystSession session) async {
    _stored = session;
  }

  @override
  Future<StoredCatalystSession?> readSession() async => _stored;

  @override
  Future<void> clearSession() async {
    _stored = null;
  }
}
