enum UserRole {
  admin,
  driver;

  String get label => this == UserRole.admin ? 'Administrator' : 'Driver';
}

class AuthUser {
  const AuthUser({
    required this.userId,
    required this.displayName,
    required this.email,
    required this.role,
    required this.employeeNo,
    this.vehicleNo,
    this.routeNo,
  });

  final String userId;
  final String displayName;
  final String email;
  final UserRole role;
  final String employeeNo;
  final String? vehicleNo;
  final String? routeNo;
}
