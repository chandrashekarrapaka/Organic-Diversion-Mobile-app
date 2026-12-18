import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:od_fleet_app/features/auth/login_screen.dart';
import 'package:od_fleet_app/models/user_session.dart';
import 'package:od_fleet_app/services/api/api_exception.dart';
import 'package:od_fleet_app/services/api/catalyst_fleet_api_client.dart';
import 'package:od_fleet_app/services/auth/catalyst_auth_service.dart';
import 'package:od_fleet_app/services/auth/secure_session_storage.dart';

void main() {
  test('CatalystAuthService + SecureSessionStorage: Admin & Driver /me, role guard 403, 401 expiry, and logout', () async {
    final storage = InMemorySecureSessionStorage();
    final sessionMgr = CatalystSessionManager(storage: storage);

    final mockHttp = MockClient((req) async {
      final cookie = req.headers['Cookie'] ?? '';
      if (cookie.isEmpty) {
        return http.Response(
          jsonEncode({'status': 'error', 'error': {'code': 'UNAUTHORIZED', 'message': 'Missing session'}}),
          401,
        );
      }
      final isAdmin = cookie.contains('admin-cookie');
      if (req.url.path.endsWith('/api/v1/me')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'data': {
              'user': isAdmin
                  ? {
                      'userId': '179945000000025393',
                      'email': 'chandur00005@gmail.com',
                      'role': 'ADMIN',
                      'driverId': null,
                      'employeeName': 'UAT Admin',
                    }
                  : {
                      'userId': '179945000000021383',
                      'email': 'chandur00003@gmail.com',
                      'role': 'DRIVER',
                      'driverId': '5002620000000044002',
                      'employeeName': 'DEMO Driver 326',
                    },
              'tracking_configs': [],
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/v1/fleet/live')) {
        if (!isAdmin) {
          return http.Response(
            jsonEncode({'status': 'error', 'error': {'code': 'FORBIDDEN', 'message': 'Admin role required'}}),
            403,
          );
        }
        return http.Response(jsonEncode({'status': 'success', 'data': []}), 200);
      }
      return http.Response('{}', 404);
    });

    final client = CatalystFleetApiClient(sessionManager: sessionMgr, httpClient: mockHttp);
    final auth = CatalystAuthService(
      sessionManager: sessionMgr,
      fetchMe: client.fetchCurrentUserAndConfigs,
    );

    // 1. Admin login & /api/v1/me role resolution
    final adminUser = await auth.authenticateWithSession(sessionCookie: '_iamadt=admin-cookie');
    expect(adminUser.role, UserRole.admin);
    expect(adminUser.email, 'chandur00005@gmail.com');
    expect((await storage.readSession())?.sessionCookie, '_iamadt=admin-cookie');
    expect(await client.fetchFleetLiveLocations(), isEmpty);

    // 2. Logout clears secure storage
    await auth.signOut();
    expect(auth.isAuthenticated, isFalse);
    expect(await storage.readSession(), isNull);

    // 3. Driver login, Employee mapping, and 403 on admin endpoint
    final driverUser = await auth.authenticateWithSession(sessionCookie: '_iamadt=driver-cookie');
    expect(driverUser.role, UserRole.driver);
    expect(driverUser.userId, '5002620000000044002');
    await expectLater(
      client.fetchFleetLiveLocations(),
      throwsA(isA<CatalystApiException>().having((e) => e.isForbidden, 'isForbidden', isTrue)),
    );

    // 4. Restore session on fresh CatalystAuthService instance
    final restoredMgr = CatalystSessionManager(storage: storage);
    final restoredClient = CatalystFleetApiClient(sessionManager: restoredMgr, httpClient: mockHttp);
    final restoredAuth = CatalystAuthService(
      sessionManager: restoredMgr,
      fetchMe: restoredClient.fetchCurrentUserAndConfigs,
    );
    final restoredUser = await restoredAuth.restoreSession();
    expect(restoredUser?.userId, '5002620000000044002');

    // 5. Clearing cookie simulates 401 session expiration
    restoredMgr.setSession(sessionCookie: '');
    await expectLater(
      restoredClient.fetchTrackingConfigs(),
      throwsA(isA<CatalystApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );
    expect(restoredAuth.isAuthenticated, isFalse);
  });

  testWidgets('LoginScreen displays Zoho Catalyst SSO button when using CatalystAuthService', (tester) async {
    final sessionMgr = CatalystSessionManager();
    final client = CatalystFleetApiClient(
      sessionManager: sessionMgr,
      httpClient: MockClient((_) async => http.Response('{}', 401)),
    );
    final auth = CatalystAuthService(
      sessionManager: sessionMgr,
      fetchMe: client.fetchCurrentUserAndConfigs,
    );

    await tester.pumpWidget(MaterialApp(home: LoginScreen(authService: auth)));
    expect(find.byKey(const Key('catalyst_sso_button')), findsOneWidget);
    expect(find.byKey(const Key('login_email_field')), findsNothing);
  });
}
