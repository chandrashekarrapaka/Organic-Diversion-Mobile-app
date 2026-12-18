# Phase 7.5 — Offline Sync, Reliability and Recovery Report

**Date:** 2026-12-15  
**Scope:** Flutter SQLite Persistence, Durable Outbox, Bounded Retry, Route Reconciliation & Sync Centre  
**Status:** **COMPLETE (AUTOMATED VERIFIED)**

---

## 1. SQLite Offline Storage Audit (Task 7.5.1)

Inspected `mobile/lib/services/storage/local_database.dart` (schema v3) and `mobile/lib/services/storage/offline_store.dart`:
- Persists `driver_profiles`, `route_days`, `route_stops`, `stop_execution_history`, `issues`, `stop_photos`, `sync_outbox`, `sync_metadata`, `driver_sessions`, `break_records`, `gps_points_buffer`, `tracking_configs`, `live_tracking_requests`, and registered `device_id`.
- Reopening the database after simulated app termination restores routes, drafts, photos, breaks, GPS points, and pending/failed outbox events cleanly.

---

## 2. Durable Outbox & Bounded Retry (Tasks 7.5.2 – 7.5.3)

- **Event types:** `STOP_ARRIVAL`, `STOP_COMPLETE`, `STOP_PARTIAL`, `STOP_DEFER`, `ISSUE_CREATE`, `PHOTO_UPLOAD`, `ROUTE_STATUS_UPDATE`.
- Each event carries a unique `event_id`, authenticated `device_id`, `route_day_id`, `route_stop_id` (where applicable), JSON payload, `retry_count`, `next_retry_at`, `status` (`pending`, `syncing`, `synced`, `failed`), and `last_error`.
- **Reliability guarantees verified:**
  - Bounded exponential backoff retry (`maxRetries = 5`) on transient/network errors; permanent HTTP 4xx validation/auth errors and rejected HTTP 202 item responses do not mark events synced.
  - Duplicate prevention via client `event_id` + Catalyst `DriverSyncEvents.Event_ID` + Creator `Client_Event_ID`.
  - Local photos and drafts are never discarded before server confirmation.
  - Logout is blocked (`canSignOut`) while unsynced outbox items exist.

---

## 3. Route Reconciliation & Sync Centre UI (Tasks 7.5.4 – 7.5.5)

- Route refresh preserves locally unsynced stop statuses and execution history while updating server-side changes.
- `SyncCentreScreen` (`mobile/lib/features/driver/sync_centre_screen.dart`) displays pending, syncing, synced, and failed counts, per-item error details, last successful sync timestamp, and manual retry.

---

## 4. Automated Test Results (Task 7.5.6)

- `offline_sync_test.dart`: route download, offline reopen, restart persistence, sync, retry, idempotency, validation error, and logout guard — **PASS**.
- `phase7_2b_sync_contract_test.dart`: `CatalystFleetApiClient` + `OfflineSyncService` for all 6 sync event types, rejected 202 handling, transient retry, dedup, and restart survival — **PASS**.
- `phase7_2c_photo_upload_test.dart`: 7-step photo lifecycle, restart survival, expired auth, Stratus PUT, failed Creator linking, retry, and dedup — **PASS**.
- `phase7_stop_execution_test.dart`: offline execution, photo persistence, issue GPS + `issueId` photo linking — **PASS**.
