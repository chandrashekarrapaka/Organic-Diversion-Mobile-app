package com.organicdiversion.od_fleet_app

import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.organicdiversion.od_fleet_app/auth_cookies"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success("")
                    } else {
                        val cm = CookieManager.getInstance()
                        cm.flush()
                        result.success(cm.getCookie(url) ?: "")
                    }
                }
                "clearCookies" -> {
                    CookieManager.getInstance().removeAllCookies { cleared ->
                        result.success(cleared)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
