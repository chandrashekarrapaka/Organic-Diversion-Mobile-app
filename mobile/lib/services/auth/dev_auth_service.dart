import '../../core/config/app_config.dart';
import '../../core/config/dev_auth_config.dart';
import '../../models/user_session.dart';
import 'auth_service.dart';

/// Temporary development-only authentication service using static credentials.
class DevAuthService extends AuthService {
  AuthUser? _currentUser;

  @override
  AuthUser? get currentUser => _currentUser;

  @override
  Future<AuthUser> signIn({
    required String email,
    required String password,
  }) async {
    if (!AppConfig.enableDevAuth) {
      throw const AuthException('Development login is disabled in production builds.');
    }

    await Future<void>.delayed(const Duration(milliseconds: 250));
    final normalized = email.trim().toLowerCase();

    if (normalized == DevAuthConfig.adminAccount.email &&
        password == DevAuthConfig.adminAccount.password) {
      _currentUser = DevAuthConfig.adminAccount.user;
      notifyListeners();
      return _currentUser!;
    }

    if (normalized == DevAuthConfig.driverAccount.email &&
        password == DevAuthConfig.driverAccount.password) {
      _currentUser = DevAuthConfig.driverAccount.user;
      notifyListeners();
      return _currentUser!;
    }

    throw const AuthException('Invalid development credentials. Use the Admin or Driver dev account.');
  }

  @override
  Future<void> signOut() async {
    _currentUser = null;
    notifyListeners();
  }
}
