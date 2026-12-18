# Phase 5 — Offline Route Download & Synchronization Report

**Date:** 2026-12-08  
**Project:** Organic Diversion – Driver & Fleet Operations (`mobile/`)  
**Phase 5 Status:** **COMPLETE** (`flutter analyze` 0 errors/warnings; `flutter test` 4/4 PASS)

---

## 1. Local SQLite Persistence (`sqflite` + `path`)

Implemented [local_database.dart](mobile/lib/services/storage/local_database.dart) (`od_fleet_offline.db`, version `1`) and [offline_store.dart](mobile/lib/services/storage/offline_store.dart) with 7 tables:
- `driver_profiles` — cached driver identity, vehicle, and default route
- `route_days` — downloaded Route Day metadata, `route_version`, and `downloaded_at`
- `route_stops` — ordered stops, instructions, status, actual quantities, weights, and notes
- `stop_execution_drafts` — stop execution drafts & completed state
- `issues` — offline issue records linked to `client_event_id` and `route_stop_id`
- `sync_outbox` — durable outbox (`event_id` PK, `event_type`, `payload_json`, `status`, `retry_count`, `last_error`, `creator_record_id`, `synced_at`, `next_retry_at`)
- `sync_metadata` — `last_successful_sync_at` persistence

**Concurrency Fix Verified:** Added a singleton `_openFuture` guard in `LocalDatabase.database` so concurrent callers never race to open multiple SQLite handles.

---

## 2. Route Download, Version Merge & Durable Outbox

Implemented [offline_sync_service.dart](mobile/lib/services/sync/offline_sync_service.dart) and [sync_event.dart](mobile/lib/models/sync_event.dart):
- **Offline Reopen & Restart Survival:** Routes, stops, drafts, issues, and pending outbox items are persisted in SQLite and reloaded on startup without internet.
- **Route Version Conflict Handling:** When `downloadRouteDay` receives a newer `routeVersion`, unstarted stops update cleanly while stops with local execution progress (`Arrived`, `Completed`, `Partially Completed`) are preserved.
- **Outbox & Retry Policy:**
  - Unique client-generated `eventId` per mutation (`STOP_ARRIVAL`, `STOP_COMPLETE`, `STOP_PARTIAL`, `ISSUE_CREATE`).
  - States: `pending`, `syncing`, `synced`, `failed`.
  - Bounded exponential backoff (`min(60s, 2^retryCount)` up to `maxRetries = 3`) for retryable failures; non-retryable validation errors transition immediately to `failed` with `lastError` preserved.
  - Idempotent submission via `FleetApiClient.submitSyncEvent` (`MockFleetApiClient` used in Phase 5; no fake production calls).

---

## 3. Sync Centre & Logout Guard

- **Sync Centre ([sync_centre_screen.dart](mobile/lib/features/driver/sync_centre_screen.dart)):** Displays `Pending`, `Synced`, and `Failed` counts, last successful sync timestamp, event details, Creator record IDs, failure reasons, and manual **Sync / Retry Now** action.
- **Logout Guard ([driver_shell.dart](mobile/lib/features/driver/driver_shell.dart)):** Prevents sign-out whenever `sync_outbox` contains `pending`, `syncing`, or `failed` rows, showing an explanatory dialog with a direct **Open Sync Centre** action.

---

## 4. Verification Results

- **`flutter analyze`:** `0` errors, `0` warnings.
- **`flutter test`:** **4/4 PASSED**:
  - `mobile/test/offline_sync_test.dart`: Verified against real file-backed SQLite (`sqflite_common_ffi`) — route download, offline reopen, DB close/reopen restart survival, transient failure + retry, duplicate submission prevention, route version merge preserving offline progress, validation error handling, and logout guard.
  - `mobile/test/widget_test.dart`: Verified Admin login/logout, Driver offline stop arrival blocking logout → reconnect/sync → logout succeeding, and invalid credentials error state.

---

## 5. Constraints Honored

- Development environment only; Catalyst was **not** deployed.
- Creator and Catalyst schemas were **not** modified.
- Background GPS tracking and break automation (Phase 6) were **not** started.
