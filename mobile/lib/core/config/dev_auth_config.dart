import '../../models/user_session.dart';

/// DEVELOPMENT-ONLY static credentials for Phase 4 UI & navigation testing.
///
/// SECURITY: Never use these credentials in production. This file is gated by
/// [AppConfig.enableDevAuth] and will be replaced by Catalyst Authentication.
class DevAuthConfig {
  const DevAuthConfig._();

  static const DevAccount adminAccount = DevAccount(
    email: 'dev-admin@organicdiversion.local',
    password: 'DevAdmin!2026',
    user: AuthUser(
      userId: 'DEV-ADM-001',
      displayName: 'UAT Fleet Admin',
      email: 'dev-admin@organicdiversion.local',
      role: UserRole.admin,
      employeeNo: 'ADMIN-001',
    ),
  );

  static const DevAccount driverAccount = DevAccount(
    email: 'dev-driver@organicdiversion.local',
    password: 'DevDriver!2026',
    user: AuthUser(
      userId: 'DEV-DRV-326',
      displayName: 'DEMO Driver 326',
      email: 'dev-driver@organicdiversion.local',
      role: UserRole.driver,
      employeeNo: 'DEMO-EMP-326',
      vehicleNo: 'DEMO-TRUCK-326',
      routeNo: 'UAT-ROUTE-326',
    ),
  );
}

class DevAccount {
  const DevAccount({
    required this.email,
    required this.password,
    required this.user,
  });

  final String email;
  final String password;
  final AuthUser user;
}
