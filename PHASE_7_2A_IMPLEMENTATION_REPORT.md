# Phase 7.2A — Flutter to Catalyst API Integration Report

**Date:** 2026-12-09  
**Project:** Organic Diversion – Driver & Fleet Operations (`mobile/`)  
**Status:** **COMPLETE (19/19 Automated Tests PASS with Fake HTTP; Live Catalyst Deployment & Interactive Auth Pending)**

---

## 1. Files Created and Modified

- **Created:**
  - `mobile/lib/services/api/api_exception.dart` — `CatalystApiException` structured HTTP/auth/network error model.
  - `mobile/lib/services/api/catalyst_fleet_api_client.dart` — `CatalystFleetApiClient` implementing `FleetApiClient` + Catalyst session, break, heartbeat, health, `/me`, device, and attachment endpoints over `package:http`.
  - `mobile/lib/services/auth/catalyst_auth_service.dart` — `CatalystSessionManager` and `CatalystAuthService` (`AuthService` adapter with 401 session-expiry handling).
  - `mobile/lib/services/device/device_registration_service.dart` — `DeviceRegistrationService` and `DeviceRegistrationRecord` for persistent tablet registration.
  - `mobile/test/phase7_2a_catalyst_api_test.dart` — 5 automated tests using `MockClient` (`package:http/testing.dart`) and `sqflite_common_ffi`.
- **Modified:**
  - `mobile/pubspec.yaml` — Added `http: ^1.6.0`.
  - `mobile/lib/core/config/app_config.dart` — Added `ApiEnvironmentMode` (`mockDevelopment`, `catalystDevelopment`, `productionReserved`), `apiMode`, `useMockApi`, `catalystApiPrefix`, and `requestTimeout`.
  - `mobile/lib/services/api/fleet_api_client.dart` & `mock_fleet_api_client.dart` — Added `registerDevice(...)` contract & mock support.
  - `mobile/lib/services/sync/offline_sync_service.dart` — Added `registeredDeviceId`, `ensureDeviceRegistered(...)`, and automatic `device_id` injection into outbox payloads.
  - `mobile/lib/features/driver/driver_shell.dart` — Calls `ensureDeviceRegistered` during driver bootstrap.
  - `mobile/lib/app.dart` — Binds `MockFleetApiClient` in `mockDevelopment` mode and `CatalystFleetApiClient` in `catalystDevelopment` mode.

---

## 2. Authentication Approach

- **Zero Secrets in Mobile:** No Creator OAuth credentials, Catalyst client secrets, or static production tokens are stored in Flutter.
- **Catalyst Embedded Authentication:** `CatalystAuthService` implements `AuthService` using `CatalystSessionManager` + `GET /api/v1/me` to resolve Catalyst users (`ADMIN` / `DRIVER`) and active `TrackingConfig`.
- **Expired / Unauthorized Handling:** Pre-expired local tokens fail fast (`SESSION_EXPIRED`); HTTP `401` clears `CatalystSessionManager`, invokes `onSessionExpired`, and signs out `CatalystAuthService` so `AppRouter` returns to login.
- **Dev Mode Preserved:** `DevAuthService` and `MockFleetApiClient` remain intact for `OD_API_MODE=mock` (default) and automated testing.

---

## 3. API Endpoint Mapping & Recorded Contract Mismatches

| Domain | Catalyst Endpoint | Flutter Method (`CatalystFleetApiClient`) | Notes / Mismatches |
|---|---|---|---|
| Health & Me | `GET /health`, `GET /api/v1/me` | `checkHealth()`, `fetchCurrentUserAndConfigs()` | Aligned |
| Devices | `POST /api/v1/devices/register` | `registerDevice(...)` | Aligned; server enforces driver ownership (`403`) |
| Sessions & Breaks | `POST /api/v1/sessions/check-in`, `check-out`, `/breaks/start`, `end` | `checkInSession()`, `checkOutSession()`, `startBreak()`, `endBreak()` | Aligned |
| Config & Fleet | `GET /api/v1/config/tracking`, `GET /api/v1/fleet/live` | `fetchTrackingConfigs()`, `fetchFleetLiveLocations()` | `fleet/live` returns `DriverLatestLocation` rows (counts default to `0` until enriched) |
| Telemetry | `POST /api/v1/telemetry/gps-batch`, `heartbeat` | `uploadGpsBatch(...)`, `sendTelemetryHeartbeat(...)` | Aligned |
| Live Tracking | `GET /api/v1/live-tracking/pending`, `POST .../:id/{acknowledge,activate,complete}`, `POST /api/v1/admin/live-tracking-requests` | `fetchPendingLiveTrackingRequest()`, `updateLiveTrackingStatus()`, `requestLiveTracking()` | Aligned |
| Sync | `POST /api/v1/sync/events` | `submitSyncEvent(...)` | Top-level `device_id` injected; backend gaps for `STOP_DEFER`, `PHOTO_UPLOAD`, `not_present_quantity`, `left_behind_quantity` remain recorded from Phase 7.1 |
| Attachments | `POST /api/v1/attachments/prepare-upload` | `prepareAttachmentUpload(...)` | Aligned; Stratus signed PUT URL issuance pending on backend |
| Route Download | *(Missing on `od_fleet_api`)* | `fetchAssignedRouteDay(...)` | **Contract Mismatch:** `od_fleet_api` does not yet expose an assigned Route Day GET endpoint; throws `CatalystApiException(ENDPOINT_NOT_AVAILABLE, 501)` |

---

## 4. Device Registration Implementation

- `DeviceRegistrationService` generates and persists a stable tablet ID in SQLite `sync_metadata` (`registered_device_id`) so it survives app restarts.
- `DriverShell._bootstrapDriver()` calls `syncService.ensureDeviceRegistered(driverId)`, registering the device with `/api/v1/devices/register` when online and embedding `device_id` into every `sync_outbox` event payload.
- Server-side ownership conflicts (`403 FORBIDDEN`) propagate cleanly without bypassing validation.

---

## 5. Verification Results (Fake HTTP & Local SQLite)

- **`flutter analyze`:** **PASS** (`0` errors, `0` warnings; 54 informational lints).
- **`flutter test`:** **19/19 PASS** (`offline_sync_test.dart`, `phase6_tracking_test.dart`, `phase7_stop_execution_test.dart`, `phase7_2a_catalyst_api_test.dart`, and `widget_test.dart`).
- *Note:* All Phase 7.2A HTTP tests use `MockClient` (`package:http/testing.dart`). Live integration against Catalyst Development was **not** executed because `od_fleet_api` deployment is still paused.

---

## 6. Remaining Interactive Setup & Deployment Requirements

1. **Catalyst CLI Deployment:** Run `catalyst login --dc us` and `catalyst deploy` in `backend/` with Creator OAuth env vars configured.
2. **Interactive Catalyst Embedded Auth UI:** Configure the Catalyst Embedded Auth WebView / OAuth PKCE redirect flow in Flutter to obtain live user session tokens interactively.
3. **Phase 7.2B / 7.2C Backend Alignment:** Add assigned Route Day endpoint, `STOP_DEFER` / `not_present_quantity` / `left_behind_quantity` support in `syncService.js`, and Stratus signed PUT URL generation in `attachmentService.js`.
