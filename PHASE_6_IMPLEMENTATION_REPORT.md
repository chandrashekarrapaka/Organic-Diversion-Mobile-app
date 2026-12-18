# Phase 6 — GPS Tracking, Break Management & Live Tracking Report

**Date:** 2026-12-08  
**Project:** Organic Diversion – Driver & Fleet Operations (`mobile/`)  
**Phase 6 Status:** **COMPLETE (Local Automated & Mock API Verified; Physical-Device & Live Catalyst Pending)**

---

## 1. Platform Permissions & Privacy Configuration

- **Android (`mobile/android/app/src/main/AndroidManifest.xml`):** Added `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, and `POST_NOTIFICATIONS`.
- **iOS/iPadOS (`mobile/ios/Runner/Info.plist`):** Added `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, and `UIBackgroundModes` (`location`, `fetch`).
- **Package Added:** `geolocator` (`14.2.0`) wrapped behind [location_provider.dart](mobile/lib/services/location/location_provider.dart) (`LocationProvider` / `GeolocatorLocationProvider`) for clean permission handling (`granted`, `denied`, `deniedForever`, `serviceDisabled`) and testability.
- **Transparency:** `DriverDashboardScreen` displays a live **GPS Tracking Active** banner (profile, capture interval, buffered points) or a clear red warning banner when permissions are denied or location services are disabled.

---

## 2. SQLite Schema v2 & Implemented Services

Upgraded [local_database.dart](mobile/lib/services/storage/local_database.dart) (`version: 2`) and [offline_store.dart](mobile/lib/services/storage/offline_store.dart) with 5 new tables: `driver_sessions`, `break_records`, `gps_points_buffer`, `tracking_configs`, and `live_tracking_requests`.

- **GPS Tracking ([location_tracking_service.dart](mobile/lib/services/location/location_tracking_service.dart)):**
  - Starts tracking on `checkIn()`, stops on `checkOut()`.
  - Uses `TrackingConfig` intervals (`NORMAL` 30s moving / 120s stationary / 300s upload; `BREAK` 300s; `LIVE_TRACKING` 10s capture / 30s upload), with dev defaults only when cache/remote config is unavailable.
  - Buffers full-precision points locally in `gps_points_buffer` across restarts and uploads compact batches via `FleetApiClient.uploadGpsBatch` with idempotent `batch_id`s and bounded retry/backoff.
- **Break Management ([break_management_service.dart](mobile/lib/services/location/break_management_service.dart)):**
  - Supports `Lunch`, `Rest`, `Fuel`, `Maintenance`, and `Other`.
  - Enforces max 1 active break per session, switches tracking profile to `BREAK` during breaks, queues `BREAK_START` / `BREAK_END` in `sync_outbox`, and recovers active breaks on restart.
- **Live Tracking Requests ([live_tracking_service.dart](mobile/lib/services/location/live_tracking_service.dart)):**
  - Supports `Requested` → `Acknowledged` → `Active` → `Completed` / `Expired` / `Failed`.
  - Admin UI ([admin_dashboard_screen.dart](mobile/lib/features/admin/admin_dashboard_screen.dart)) triggers 10m / 20m requests; Driver UI ([driver_dashboard_screen.dart](mobile/lib/features/driver/driver_dashboard_screen.dart)) acknowledges/activates/completes them.
  - Expired requests are automatically marked `Expired` and cannot be activated.

---

## 3. Verification Matrix (Clear Separation)

| Verification Scope | Status | Details |
|---|---|---|
| **`flutter analyze`** | **PASS** | `0` errors, `0` warnings. |
| **Automated Tests (`flutter test`)** | **8/8 PASS** | [phase6_tracking_test.dart](mobile/test/phase6_tracking_test.dart) (4), [offline_sync_test.dart](mobile/test/offline_sync_test.dart) (1), [widget_test.dart](mobile/test/widget_test.dart) (3) using file-backed `sqflite_common_ffi` and `FakeLocationProvider`. |
| **Mock API Tests (`MockFleetApiClient`)** | **PASS** | Verified GPS batch upload, duplicate `batch_id` prevention, and live tracking request state transitions. *(Note: Mock data does not represent live real-time fleet tracking.)* |
| **Physical-Device Background GPS** | **PENDING** | Background GPS execution during screen-off / Doze mode on physical Android tablets and cellular iPads cannot be verified on this Windows host until Android SDK / Xcode builds are run on physical hardware. |
| **Live Catalyst Integration** | **PENDING** | Live `/api/v1/telemetry/gps-batch`, `/api/v1/breaks/*`, and `/api/v1/live-tracking/*` integration remains paused until Catalyst deployment & OAuth setup resume. |
