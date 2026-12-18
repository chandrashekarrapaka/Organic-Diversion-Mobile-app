# Phase 6 — Technical Audit Report (Pre-Sign-Off)

**Date:** 2026-12-08  
**Scope:** Code-level audit of Phase 6 GPS Tracking, Break Management, and Live Tracking in `mobile/`.  
**Audit Method:** Direct inspection of source files, dependencies, platform manifests, and automated test execution.

---

## 1. Files & Dependencies Inspected

- `mobile/pubspec.yaml`: `geolocator: ^14.2.0`, `sqflite: ^2.4.6`, `path: ^1.9.1`, `sqflite_common_ffi: ^2.4.7`
- `mobile/android/app/src/main/AndroidManifest.xml`
- `mobile/ios/Runner/Info.plist`
- `mobile/lib/services/location/location_provider.dart`
- `mobile/lib/services/location/location_tracking_service.dart`
- `mobile/lib/services/location/break_management_service.dart`
- `mobile/lib/services/location/live_tracking_service.dart`
- `mobile/lib/services/storage/local_database.dart` & `offline_store.dart`
- `mobile/lib/features/driver/driver_dashboard_screen.dart` & `driver_shell.dart`
- `mobile/lib/features/admin/admin_dashboard_screen.dart`

---

## 2. Confirmed Working Behaviour (Code & Automated Tests)

1. **Tracking Lifecycle:**
   - `LocationTrackingService.checkIn()` is idempotent (re-calling while active returns the existing `DriverSessionModel` without creating duplicate sessions or timers).
   - `LocationTrackingService.checkOut()` stops capture/upload timers, sets `isTracking = false`, marks session `COMPLETED`, and flushes pending GPS batches when online.
2. **Configurable Tracking Frequencies (`TrackingConfig`):**
   - `NORMAL`: `30s` moving (`speed >= 1.0 m/s`), `120s` stationary (`speed < 1.0 m/s`), `300s` batch upload.
   - `BREAK`: `300s` capture, `300s` upload (GPS continues at reduced frequency during breaks).
   - `LIVE_TRACKING`: `10s` capture, `30s` upload (per Catalyst `TrackingConfig` schema `Live_Capture_Seconds` / `Live_Upload_Seconds`).
   - `_restartTimers()` always calls `_stopTimers()` first, preventing duplicate `Timer.periodic` instances.
3. **Break Management & Recovery:**
   - Supports `Lunch`, `Rest`, `Fuel`, `Maintenance`, `Other`.
   - Enforces max 1 active break per session, switches tracking profile to `BREAK` on start and back to `NORMAL` on end, persists to SQLite `break_records`, queues `BREAK_START` / `BREAK_END` into `sync_outbox`, and recovers active break state on app restart.
4. **Live Tracking Lifecycle:**
   - Supports all 6 states: `Requested`, `Acknowledged`, `Active`, `Completed`, `Expired`, `Failed`.
   - Expired requests (`!expiryTime.isAfter(now)`) are marked `Expired` and throw `StateError` if activation is attempted.
   - Completing, expiring, or failing a live tracking request reverts the driver back to `NORMAL` tracking.
5. **Permission & Offline Resilience:**
   - Revoked permissions or disabled location services mid-session cleanly stop timers (`isTracking = false`) and display a red warning banner in `DriverDashboardScreen`.
   - Offline GPS points persist in SQLite `gps_points_buffer` across DB close/reopen and flush idempotently (`batch_id`) upon reconnection.

---

## 3. Defects Fixed During This Audit

1. **Moving ↔ Stationary Timer Restart (`location_tracking_service.dart`):** `capturePointOnce()` previously updated `_lastSpeedMoving` without restarting `_captureTimer` when speed crossed `1.0 m/s` in `NORMAL` mode. Fixed so `_restartTimers()` triggers when `wasMoving != _lastSpeedMoving`.
2. **Explicit Failure Transition (`live_tracking_service.dart`):** Added `LiveTrackingClientService.fail(String reason)` so `LiveTrackingStatus.failed` with `failureReason` and `NORMAL` fallback is cleanly supported and tested.

---

## 4. Missing Implementation / Configuration (Resolved in Final Corrections)

1. **Android & iOS Background Execution (Resolved):**
   - Added `flutter_background_service` (`5.1.0`) and `flutter_local_notifications` (`23.0.4`).
   - Updated `AndroidManifest.xml` with `RECEIVE_BOOT_COMPLETED` and `<service android:name="id.flutter.flutter_background_service.BackgroundService" android:enabled="true" android:exported="false" android:foregroundServiceType="location" />`.
   - Implemented `FlutterBackgroundLocationController` and `backgroundLocationEntryPoint` (`background_location_service.dart`) to run `Geolocator.getPositionStream` in a background isolate with a persistent notification (`od_location_tracking`), persisting GPS points directly to SQLite (`LocalDatabase`), starting on `checkIn` / `initializeForDriver` and stopping on `checkOut` / permission loss, with a duplicate-start guard.
   - Configured `buildPlatformLocationSettings` (`location_provider.dart`) with `AndroidSettings` (`ForegroundNotificationConfig`) and `AppleSettings(allowBackgroundLocationUpdates: true, pauseLocationUpdatesAutomatically: false, showBackgroundLocationIndicator: true)`.
   - *Limitation:* Force-stop / swipe-kill on Android/iOS or OS-level battery termination cannot be guaranteed to keep background tracking alive without user relaunch.
2. **Break + Live Tracking Overlap (Resolved):**
   - Implemented `resolveEffectiveTrackingProfile` (`STOPPED` when checked out -> `LIVE_TRACKING` -> `BREAK` -> `NORMAL`), wired through `BreakManagementService` (`setBreakActive`) and `LiveTrackingClientService` (`setLiveTrackingActive`).
   - Completing, expiring, or failing `LIVE_TRACKING` restores `BREAK` if a break is active, or `NORMAL` otherwise, including after app restart.
3. **Stream-Based Background Capture:**
   - Background isolate uses `Geolocator.getPositionStream` with `distanceFilter: 10` (via `buildPlatformLocationSettings`) rather than fixed-interval `getCurrentPosition` polling alone.

---

## 5. Security & Battery Risks

- **Battery Drain:** Polling `LocationAccuracy.high` every 10s–30s without `distanceFilter` or motion detection increases battery draw during 8–10h shifts.
- **iPadOS Hardware Constraint:** Wi-Fi-only iPads lack GNSS hardware; only Wi-Fi + Cellular iPads or GNSS Android tablets provide accurate route GPS.
- **Store Policy Risk:** Requesting `ACCESS_BACKGROUND_LOCATION` and `NSLocationAlwaysAndWhenInUseUsageDescription` requires prominent in-app disclosure before requesting OS permissions.

---

## 6. Automated Tests Executed & Results

- **`flutter analyze`:** **PASS** (`0` errors, `0` warnings).
- **`flutter test`:** **10/10 PASS** (using `sqflite_common_ffi`, `FakeLocationProvider`, `FakeBackgroundController`, and `MockFleetApiClient`):
  - `offline_sync_test.dart`: **1/1 PASS**
  - `phase6_tracking_test.dart`: **6/6 PASS** (covering check-in/out service lifecycle, duplicate service prevention, duplicate check-in idempotency, mid-session permission revocation, `liveService.fail()` reversion, and tracking profile priority `LIVE_TRACKING` > `BREAK` > `NORMAL` > `STOPPED` including restoration and restart recovery)
  - `widget_test.dart`: **3/3 PASS**

---

## 7. Physical-Device Tests Still Required

*(Not executed; cannot be verified on this Windows host without Android SDK / macOS Xcode / physical tablets.)*
1. 8-hour shift background GPS continuity on Android 14+ tablet with screen locked and Doze mode active.
2. Persistent Android foreground service notification visibility & tap-to-open behavior.
3. Background location continuity on Wi-Fi + Cellular iPadOS with `UIBackgroundModes: location`.
4. Force-close & device-reboot recovery of active shift and break state on physical hardware.

---

## 8. Exact Manual Setup Needed for Android & iOS

- **Android:**
  1. Install Android Studio + Android SDK and run `flutter config --android-sdk <path>`.
  2. In a dedicated background-service task (or `geolocator` `AndroidSettings(foregroundNotificationConfig: ...)` + `flutter_background_service`), declare `<service ... android:foregroundServiceType="location" />` in `AndroidManifest.xml` and configure a persistent notification channel.
- **iOS / iPadOS:**
  1. Build on macOS with Xcode (`ios/Runner.xcworkspace`).
  2. In Xcode **Signing & Capabilities**, enable **Background Modes → Location updates & Background fetch** and configure `AppleSettings(allowBackgroundLocationUpdates: true, pausesLocationUpdatesAutomatically: false)`.
