# Phase 8.7 — Android APK Build, Native GPS & Physical Device UAT Report

**Date:** 2026-12-17  
**Environment:** Development (`OD_API_MODE=catalyst_dev`)  
**Backend Target:** `https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api`  
**Package / Application ID:** `com.organicdiversion.od_fleet_app`  
**App Display Name:** `Organic Diversion Driver`  

---

## 1. Files Changed

### Android & Native Auth / Build Configuration
1. [AndroidManifest.xml](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/android/app/src/main/AndroidManifest.xml)
   - Updated `android:label` from `od_fleet_app` to `Organic Diversion Driver`.
   - Added `xmlns:tools="http://schemas.android.com/tools"` and `tools:replace="android:exported"` on `id.flutter.flutter_background_service.BackgroundService` (`android:exported="false"`, `android:foregroundServiceType="location"`).
   - Added `<uses-permission android:name="android.permission.WAKE_LOCK" />` alongside existing `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `POST_NOTIFICATIONS`, and `RECEIVE_BOOT_COMPLETED`.
2. [build.gradle.kts](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/android/app/build.gradle.kts)
   - Set `compileSdk = 37` (required by `flutter_local_notifications`).
   - Enabled core library desugaring (`isCoreLibraryDesugaringEnabled = true`) and added `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")`.
3. [MainActivity.kt](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/android/app/src/main/kotlin/com/organicdiversion/od_fleet_app/MainActivity.kt)
   - Added `MethodChannel("com.organicdiversion.od_fleet_app/auth_cookies")` (`getCookies`, `clearCookies`) backed by `android.webkit.CookieManager.getInstance()` so `HttpOnly` Zoho Catalyst session cookies are captured after WebView OTP login.
4. [catalyst_login_webview_screen.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/features/auth/catalyst_login_webview_screen.dart)
   - Updated `_checkForCatalystSession(url)` to query `MethodChannel('com.organicdiversion.od_fleet_app/auth_cookies')` on Android before falling back to `document.cookie`, ensuring `HttpOnly` Catalyst Embedded Auth cookies are saved into `SecureSessionStorage` (`flutter_secure_storage`).

### Live Attendance & GPS Visibility (Phase 8.6A/8.7)
5. [driver_home_screen.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/features/driver/driver_home_screen.dart)
   - Added `_AttendanceTelemetryCard` (`home_gps_status_card`) displaying `TrackingProfile`, `SERVER CONFIRMED` / `PENDING SYNC` badge, `Session_ID`, latest GPS coordinates (`lat, lng`, `±accuracy`, UTC timestamp), buffered GPS points count, permission state, and **Sync GPS Now** (`home_sync_gps_btn`).
6. [driver_shell.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/features/driver/driver_shell.dart)
   - Triggered immediate `flushPendingBatches` after server-confirmed check-in in `_toggleShift` so `DriverLatestLocation` and `DriverLocationBatches` populate immediately rather than waiting 300s (`Normal_Upload_Seconds`).

---

## 2. Native Android GPS, Attendance, Break & Offline Architecture

- **Native Android Location Provider ([location_provider.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/services/location/location_provider.dart)):** Uses `geolocator` (`AndroidSettings` with `LocationAccuracy.high`, `enableWakeLock: true`, `foregroundNotificationConfig`). Captures full-precision `latitude`, `longitude`, `accuracy`, `speed`, `heading`, and UTC `timestamp`.
- **Android Foreground Background Service ([background_location_service.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/services/location/background_location_service.dart)):** `FlutterBackgroundLocationController` configures `flutter_background_service` with `isForegroundMode: true`, `AndroidForegroundType.location`, notification channel `od_location_tracking` (`flutter_local_notifications`), and `@pragma('vm:entry-point') backgroundLocationEntryPoint` writing points directly into SQLite (`OfflineStore.insertGpsPoint`).
- **Permissions Configured:**
  - `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`
  - `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`
  - `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `WAKE_LOCK`
  - `INTERNET`, `ACCESS_NETWORK_STATE`
- **Attendance ([location_tracking_service.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/services/location/location_tracking_service.dart)):**
  - Check-in creates/confirms a `DriverSessions` record via `POST /api/v1/sessions/check-in` and persists `session_id` in SQLite.
  - Only marks `SERVER CONFIRMED` (`isSessionConfirmed = true`) after Catalyst responds; offline check-ins show `PENDING SYNC` and queue to the durable outbox.
  - Restart/login calls `GET /api/v1/sessions/active` to restore the active session without creating duplicate sessions.
  - Check-out updates the same `session_id` (`POST /api/v1/sessions/check-out`) and stops tracking (`STOPPED`).
- **Break Integration ([break_management_service.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/services/location/break_management_service.dart)):**
  - `Start Break` / `End Break` call `POST /api/v1/breaks/start` and `POST /api/v1/breaks/end` (with `Break_ID` idempotency and offline outbox fallback), transitioning tracking profile `NORMAL` ↔ `BREAK` (while preserving `LIVE_TRACKING` priority if active).
- **Offline Synchronization ([offline_sync_service.dart](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/lib/services/sync/offline_sync_service.dart)):**
  - All stop arrivals, completions, partial completions, deferrals, issues, photo uploads, session events, break events, and GPS points persist in SQLite (`sync_outbox`, `gps_points_buffer`, `stop_photos`) across app restarts and retry with bounded exponential backoff and client-generated `event_id` / `batch_id` idempotency.
- **Android Authentication & Security:**
  - Uses `OD_API_MODE=catalyst_dev` pointing directly to `https://project-rainfall-950513011.development.catalystserverless.com` (no `localhost` or Chrome proxy dependency).
  - No Creator OAuth client secrets or refresh tokens exist in the mobile app.
  - Session cookies are stored via `flutter_secure_storage` (`SecureSessionStorage`) and cleared on logout or HTTP `401`.

---

## 3. Automated Verification Results

| Check | Scope | Result |
| :--- | :--- | :--- |
| Backend `npm test` (`backend/functions/od_fleet_api`) | API A–L2 (auth, sessions, breaks, GPS batches, live tracking, sync, attachments, Creator error/coord validation) | **19/19 passed** |
| Flutter `flutter analyze` (6 modified/audited Android/GPS/auth Dart files) | `catalyst_login_webview_screen.dart`, `driver_home_screen.dart`, `driver_shell.dart`, `location_tracking_service.dart`, `background_location_service.dart`, `location_provider.dart` | **0 errors, 0 warnings** (6 pre-existing `info` lints) |
| Flutter `flutter test -j 1` (`mobile/`) | All unit + widget + offline/sync/GPS/auth/map suites | **44/44 passed** |

> **Important:** Automated tests verified the Dart/SQLite/API contracts and mock/double controllers. **Physical Android device testing has NOT been executed yet** and must be completed manually using the checklist in Section 5.

---

## 4. Development Android APK Build Details

- **Build Command:**
  ```powershell
  cd mobile
  flutter build apk --debug --dart-define=OD_API_MODE=catalyst_dev
  ```
- **Local Toolchain Configured:**
  - Java: OpenJDK Temurin `17.0.21+9`
  - Android SDK (`%LOCALAPPDATA%\Android\Sdk`): `cmdline-tools;latest` (`12.0`), `platform-tools`, `platforms;android-36`, `platforms;android-37.0`, `build-tools;35.0.0`, `build-tools;37.0.0`, `ndk;28.2.13676358`, `cmake;3.22.1`
- **APK File Path:**
  `C:\Users\user\Desktop\Organic Diversion Mobile app\mobile\build\app\outputs\flutter-apk\app-debug.apk`
- **Clickable File Link:**
  [app-debug.apk](file:///c:/Users/user/Desktop/Organic%20Diversion%20Mobile%20app/mobile/build/app/outputs/flutter-apk/app-debug.apk)
- **File Size:** `169,301,540` bytes (`161.46 MB`)
- **SHA-256:** `5FE89B2252E65CC328F80A12939F5F83EDCBDE4DC97BF96E4EEE2B1CD715CAA7`

---

## 5. Physical Android Installation & UAT Guide

### Installation
- **Option 1 (USB + ADB):**
  1. Enable **Developer Options** and **USB Debugging** on the Android phone.
  2. Connect via USB and run:
     ```powershell
     & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" install -r "C:\Users\user\Desktop\Organic Diversion Mobile app\mobile\build\app\outputs\flutter-apk\app-debug.apk"
     ```
- **Option 2 (Direct File Transfer):**
  1. Copy `app-debug.apk` to the phone's `Downloads` folder.
  2. Tap `app-debug.apk` on the phone, allow **Install unknown apps** if prompted, and install **Organic Diversion Driver**.

### Physical-Device UAT Checklist (Manual Execution Required)
- **A. Install APK:** Confirm **Organic Diversion Driver** installs and opens on the Android device, showing the **CATALYST DEV** environment indicator.
- **B. Driver Login:** Tap **Sign in with Zoho Catalyst**, complete email OTP login for `chandur00003@gmail.com` (Javier Morales), and confirm **Today's routes** loads `Friday AM 422` (`Vehicle 422`, `25 stops`).
- **C. Check In (`DriverSessions`):** Tap **Check in**. Verify **SHIFT ACTIVE**, `SERVER CONFIRMED`, and a valid `Session_ID` appear. Confirm the `DriverSessions` row exists in Catalyst Development.
- **D. Location Permissions:** Grant **Allow all the time** (or **While using the app** first, then **Allow all the time** in App Info → Permissions → Location) and allow Notifications so the foreground tracking notification is visible.
- **E. Live Movement & GPS (`DriverLatestLocation` / `DriverLocationBatches`):** Walk/drive briefly with the phone, verify coordinates/accuracy/UTC timestamp update on **Attendance & Live GPS** and **Route Map**, and confirm `DriverLatestLocation` + `DriverLocationBatches` update in Catalyst.
- **F. Background GPS (App Minimized):** Press Home to minimize the app for 2–3 minutes while moving; verify the persistent notification remains visible and new GPS points arrive in Catalyst.
- **G. Screen Locked GPS:** Lock the phone screen for 2–3 minutes while moving; unlock and verify foreground notification persisted and new GPS points were buffered/uploaded.
- **H. Break Management (`BreakRecords`):** Start a break (`Lunch`/`Rest`), confirm profile switches to `breakMode`, then end the break and verify the `BreakRecords` row with duration in Catalyst and profile returning to `normal`.
- **I. Route Stop Execution (Creator Sync):** Open a UAT stop, tap **Start Route** → **Arrive at Stop** → **Start Stop**, enter collection quantity & notes, finish the stop, and confirm the `Stop_Executions` record in Zoho Creator Development.
- **J. Offline Event Capture:** Enable Airplane Mode / disable Wi‑Fi + mobile data, execute a stop or report an issue, and verify the outbox shows pending items without losing local data.
- **K. Network Restoration & Sync:** Re-enable internet and verify pending GPS batches and outbox items automatically synchronize (or via **Sync Centre**) with no duplicate records.
- **L. Check Out:** Tap **Check out**. Confirm **SHIFT ACTIVE** clears, foreground tracking notification stops, and the same `DriverSessions` row in Catalyst updates to `COMPLETED` with UTC `Check_Out_Time`.
- **M. App Restart & Session Recovery:** While checked in (or after checking out), force-close from Recents and reopen the app; confirm an active session is restored cleanly without creating duplicates, and a checked-out session remains closed.

---

## 6. Remaining Limitations & OEM Notes
1. **Battery Optimization / OEM Restrictions:** On Android (especially Xiaomi/MIUI, Samsung OneUI, Oppo/Vivo, OnePlus), aggressive battery savers may throttle background services unless **Organic Diversion Driver** is set to **Unrestricted** under *Settings → Apps → Organic Diversion Driver → Battery*.
2. **Force-Stop Behaviour:** If a user explicitly presses **Force stop** in Android Settings, Android stops all background services and suppresses scheduled/boot receivers until the user manually reopens the app.
3. **Physical-Device Verification Pending:** Physical Android UAT (Steps A–M) has not yet been run on hardware.
