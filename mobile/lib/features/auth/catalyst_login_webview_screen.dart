import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/config/app_config.dart';

class CatalystWebAuthResult {
  const CatalystWebAuthResult({required this.sessionCookie});
  final String sessionCookie;
}

/// Interactive Catalyst Embedded Authentication WebView (`/__catalyst/auth/login`).
/// Never intercepts passwords; captures only the authenticated Catalyst session cookie
/// once Zoho Catalyst redirects to the authenticated app origin.
class CatalystLoginWebViewScreen extends StatefulWidget {
  const CatalystLoginWebViewScreen({super.key});

  @override
  State<CatalystLoginWebViewScreen> createState() => _CatalystLoginWebViewScreenState();
}

class _CatalystLoginWebViewScreenState extends State<CatalystLoginWebViewScreen> {
  late final WebViewController _controller;
  bool _isLoading = true;
  bool _completed = false;

  Uri get _loginUri => Uri.parse('${AppConfig.catalystBaseUrl}/__catalyst/auth/login');

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (url) async {
            if (mounted) setState(() => _isLoading = false);
            await _checkForCatalystSession(url);
          },
        ),
      )
      ..loadRequest(_loginUri);
  }

  Future<void> _checkForCatalystSession(String url) async {
    if (_completed) return;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host != Uri.parse(AppConfig.catalystBaseUrl).host) return;
    if (uri.path.contains('/__catalyst/auth/login')) return;

    String cookieStr = '';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        const channel = MethodChannel('com.organicdiversion.od_fleet_app/auth_cookies');
        final nativeCookies = await channel.invokeMethod<String>('getCookies', {
          'url': AppConfig.catalystBaseUrl,
        });
        cookieStr = (nativeCookies ?? '').trim();
      } catch (_) {
        cookieStr = '';
      }
    }
    if (cookieStr.isEmpty) {
      final rawCookie = await _controller.runJavaScriptReturningResult('document.cookie');
      cookieStr = rawCookie.toString().trim();
      if (cookieStr.startsWith('"') && cookieStr.endsWith('"')) {
        try {
          cookieStr = (jsonDecode(cookieStr) as String).trim();
        } catch (_) {
          cookieStr = cookieStr.substring(1, cookieStr.length - 1).trim();
        }
      }
    }
    if (cookieStr.isNotEmpty && mounted) {
      _completed = true;
      Navigator.of(context).pop(CatalystWebAuthResult(sessionCookie: cookieStr));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zoho Catalyst Sign In'),
        actions: [
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
        ],
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
