import 'package:flutter/foundation.dart';
import '../../models/user_session.dart';

/// Abstract authentication contract.
/// Phase 4 uses [DevAuthService]; Phase 5+ swaps in CatalystAuthService
/// without changing any UI screens.
abstract class AuthService extends ChangeNotifier {
  AuthUser? get currentUser;
  bool get isAuthenticated => currentUser != null;

  Future<AuthUser> signIn({
    required String email,
    required String password,
  });

  Future<void> signOut();
}

class AuthException implements Exception {
  const AuthException(this.message);
  final String message;

  @override
  String toString() => message;
}
