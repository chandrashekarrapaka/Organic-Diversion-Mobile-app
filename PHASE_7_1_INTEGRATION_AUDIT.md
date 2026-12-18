# Phase 7.1 — Stop Execution Integration Contract Audit

**Date:** 2026-12-09  
**Scope:** End-to-end contract audit of Phase 7 Flutter implementation (`mobile/`) against Catalyst backend (`backend/functions/od_fleet_api/`) and Zoho Creator (`development` schema in `DATA_MAPPING.md`).  
**Constraints Observed:** Zero code edits, zero schema/Creator changes, zero deployments, and no Phase 8 work started.

---

## 1. Event-by-Event Support Matrix

Trace path: `StopDetailPanel` → `OfflineSyncService` (`offline_sync_service.dart`) → SQLite `sync_outbox` (`offline_store.dart`) → `FleetApiClient.submitSyncEvent` (`fleet_api_client.dart`, currently bound to `MockFleetApiClient`) → future `POST /api/v1/sync/events` (`syncRoutes.js`) → `SyncService.submitEvent` (`syncService.js`) → `CreatorClient` (`creatorClient.js`).

| Event Type | Local SQLite & Outbox | Mock API (`MockFleetApiClient`) | Catalyst Backend (`syncService.js`) | Creator Schema (`DATA_MAPPING.md`) | Overall Status | Key Contract Gaps |
|---|---|---|---|---|---|---|
| **`STOP_ARRIVAL`** | Supported (`route_stops`, `stop_execution_history`, `sync_outbox`) | Supported (returns `CR-UAT-*`) | Supported (`Stop_Executions` `Start` + `Route_Stops` `Arrived` / `Start_Time`) | Supported (`Client_Event_ID`, `Latitude`, `Longitude`, `GPS_Accuracy_Meters`, `Arrival_Timestamp`) | **Partially Supported** | No live `CatalystFleetApiClient`; `payloadJson` omits top-level `device_id` required by `syncService.js`; `gps_unavailable_reason` has no Creator column. |
| **`STOP_COMPLETE`** | Supported (`actualQuantity`, `notPresentQuantity`, `leftBehindQuantity`, `actualWeightLb`, `driverNotes`) | Supported | Supported (`Stop_Executions` `Finish` + `Route_Stops` `Completed` / `End_Time`) | Supported (`Stop_Executions.Actual_Weight_LB` / `Actual_Container_Quantity`; `Route_Stops.Not_Present_Quantity` / `Left_Behind_Quantity`) | **Partially Supported** | No live `CatalystFleetApiClient`; `syncService.js` does **not** forward `not_present_quantity` or `left_behind_quantity` to `Route_Stops`. |
| **`STOP_PARTIAL`** | Supported | Supported | Supported (`Stop_Executions` `Finish` + `Route_Stops` `Partially Completed`) | Supported (`Route_Stops.Status` includes `Partially Completed`) | **Partially Supported** | Same as `STOP_COMPLETE`: `not_present_quantity` / `left_behind_quantity` dropped in `syncService.js`; no live API client. |
| **`STOP_DEFER`** | Supported (`Deferred`, `deferReason`, `driverNotes`, `stop_execution_history`) | Supported | **Unsupported** (`SYNC_EVENT_TYPES` rejects `STOP_DEFER`) | Partial (`Route_Stops.Status` has `Deferred`; `Stop_Executions.Event_Type` has `Note`; no dedicated `Defer_Reason` field) | **Unsupported (Backend)** | `syncService.js` must add `STOP_DEFER` → `Route_Stops.Status = 'Deferred'` + `Driver_Notes` (and optionally `Stop_Executions` `Note`). |
| **`ISSUE_CREATE`** | Supported (`issues`, `stop_execution_history`, `sync_outbox`) | Supported | Supported (`Issues` + `All_Issues` dedup by `Client_Event_ID`) | Supported (`Issues.Client_Event_ID`, `Reported_By`, `Left_Behind`) | **Partially Supported** | No live `CatalystFleetApiClient`; attached photos (`Issues.Photo`) are queued separately and not linked to the created Issue. |

### Idempotency & Retry Assessment
- **Mobile:** Generates unique `eventId` per mutation, persists in `sync_outbox`, retries up to `maxRetries = 3` with exponential backoff `min(60, 2^retryCount)`s, and stops retrying when `retryable == false`.
- **Catalyst:** `DriverSyncEvents` deduplicates on `Event_ID` (`Processing_Status === 'SYNCED'` returns `duplicate: true` with `200`). `syncService.js` also queries Creator `All_Executions` and `All_Issues` by `Client_Event_ID` before calling `addRecord`. `/api/v1/sync/events/:eventId/retry` enforces `Retry_Count < 3`.

---

## 2. Photo Upload Lifecycle (`PHOTO_UPLOAD`)

1. **Implemented Locally (Flutter):**
   - `ImagePickerPhotoProvider` (`photo_service.dart`) validates `<= 10 MB` (`image/jpeg`, `image/png`, `image/webp`) and copies the file to persistent app documents storage (`stop_photos/`).
   - `OfflineSyncService.queueStopPhoto` generates `clientEventId` (`PHOTO-*`) and deterministic Stratus object key `stops/<routeStopId>/<driverId>/<clientEventId>.<ext>` for bucket `od-driver-attachments`, inserts into SQLite `stop_photos`, logs `stop_execution_history`, and enqueues `PHOTO_UPLOAD` in `sync_outbox`.
   - **Restart & Failure Survival:** Verified in `phase7_stop_execution_test.dart` — failed uploads remain in `stop_photos` (`upload_status = 'failed'`) and `sync_outbox`, local file stays on disk, and retries reuse the same `clientEventId` and `objectKey`.
2. **Mocked vs. Pending:**
   - **Mocked:** `MockFleetApiClient.submitSyncEvent` marks `PHOTO_UPLOAD` as `synced` in memory without uploading bytes to Stratus.
   - **Pending on Catalyst (`attachmentService.js`):** `POST /api/v1/attachments/prepare-upload` validates metadata and checks `catalystApp.stratus()`, returning `READY_FOR_STRATUS`, **but does not yet issue a signed Stratus PUT URL**.
   - **Pending on Sync (`syncService.js`):** `PHOTO_UPLOAD` is not in `SYNC_EVENT_TYPES`, and no endpoint links an uploaded Stratus object to `Stop_Executions` (`Event_Type = 'Photo'`) or `Issues.Photo`.

---

## 3. Submit Driver Route Findings

- **Trigger:** **Submit Driver Route** button in `DriverDashboardScreen` (`driver_dashboard_screen.dart`), enabled only when `route.isDriverRouteComplete` (`remainingCount == 0`) and `checkedIn`.
- **Local Persistence:** Calls `OfflineSyncService.recordDriverRouteComplete`, which enqueues `ROUTE_STATUS_UPDATE` (`routeStopId: 'ROUTE'`, `payload: { route_day_id, status: 'Driver Completed', client_timestamp }`) into `sync_outbox`.
  - **Local Gap:** SQLite `route_days` table (`local_database.dart`) has **no `route_status` column**, so local `RouteDaySummary.routeStatus` always defaults to `'Dispatched'` after restart.
- **Catalyst & Creator Contract:** `syncService.js` (`lines 245–257`) accepts `ROUTE_STATUS_UPDATE` with `status` in `['Scheduled', 'Dispatched', 'In Progress', 'Driver Completed']` (excluding `'Office Closed'`, preserving separation from office closeout) and calls `creatorClient.updateRecordById('All_Route_Days', routeDayId, { Status: 'Driver Completed', Completed_At: ... })`.
- **Live Status:** Because `MockFleetApiClient` is active, submitting the route locally does **not** update Creator `Route_Days` until `CatalystFleetApiClient` is implemented and `od_fleet_api` is deployed.

---

## 4. Confirmed vs. Unresolved Quantity Validation Rules

- **Confirmed by Creator Schema (`DATA_MAPPING.md`):**
  - `Route_Stops.Planned_Container_Quantity`, `Not_Present_Quantity`, and `Left_Behind_Quantity` are `NUMBER` fields; `Route_Stops.Actual_Container_Quantity` is a formula field; `Stop_Executions.Actual_Container_Quantity` (`NUMBER`) and `Actual_Weight_LB` (`DECIMAL`) are writable.
  - Rejecting negative numbers and non-numeric inputs in `validateStopQuantities` (`route_stop.dart`) matches these numeric types.
- **Mobile UI Guardrails / Unresolved Business Rules (Not Defined in Creator Schema):**
  1. **Over-Planned Quantities:** Whether `actualQuantity + notPresentQuantity + leftBehindQuantity > plannedQuantity` (extra unscheduled containers) is allowed or requires dispatcher approval is unresolved (currently a non-blocking warning).
  2. **Zero-Collection Guardrails:** Blocking `actual == 0` on Complete (when `planned > 0`) and requiring `actual + notPresent + leftBehind > 0` on Partial are client-side UX guardrails rather than confirmed Creator Deluge rules.
  3. **Mandatory Weight by Material/Service:** Whether `Actual_Weight_LB` is required for certain services/materials is unresolved (currently optional).

---

## 5. Missing Automated Tests

1. **Catalyst Backend (`backend/functions/od_fleet_api/test/api.test.js`):**
   - No test for `ROUTE_STATUS_UPDATE` (`Driver Completed` / `In Progress`).
   - No test for `STOP_DEFER` (unsupported in `syncService.js`).
   - No test verifying `not_present_quantity` / `left_behind_quantity` updates on `Route_Stops`.
   - No test for `POST /api/v1/attachments/prepare-upload` with mocked Stratus signed URL generation.
2. **Flutter (`mobile/test/`):**
   - No widget test driving `StopDetailPanel` dialogs end-to-end (quantity validation error banner, Defer Stop dialog, Issue dialog photo chip removal, Navigate button).
   - No HTTP contract tests for `CatalystFleetApiClient` (not yet written).
3. **Live Integration:** Zero live tests run against deployed Catalyst `od_fleet_api` or Zoho Creator `development` (paused).

---

## 6. Prioritized Blockers Before Phase 8

1. **P0 — Implement `CatalystFleetApiClient` & Deploy `od_fleet_api`:** Required to replace `MockFleetApiClient` and align request envelope (`event_id`, `device_id`, `event_type`, `session_id`, `route_day_id`, `client_timestamp`).
2. **P0 — Extend `syncService.js` for `STOP_DEFER` & `Not_Present_Quantity` / `Left_Behind_Quantity`:** Required so deferred stops and partial container breakdowns persist in Creator `Route_Stops`.
3. **P1 — Complete Stratus Signed-PUT & Creator Photo Linking (`attachmentService.js` + `syncService.js`):** Issue signed PUT URLs from `prepare-upload` and persist photo references on `Stop_Executions` / `Issues`.
4. **P1 — Confirm Unresolved Business Rules:** Over-planned quantities, mandatory weight rules, and whether `Defer_Reason` requires a dedicated Creator field.
5. **P2 — Persist `route_status` in SQLite `route_days` & Add Missing Backend/Widget Tests.**
