# Phase 7.4 — Stop Execution, Issues and Attachments Report

**Date:** 2026-12-15  
**Environment:** Zoho Catalyst `Project-Rainfall` (`Development`) & Zoho Creator `organicdiversionllc` / `organic-diversion` (`development`)  
**Status:** **COMPLETE (AUTOMATED VERIFIED; LIVE WRITE UAT & PHYSICAL CAMERA PENDING)**

---

## 1. Stop Execution Lifecycle & Business Validation (Tasks 7.4.1 – 7.4.2)

- **States supported end-to-end (Flutter → Catalyst `syncService.js` → Creator `Stop_Executions` & `Route_Stops`):**
  - `Planned`, `Arrived` (`STOP_ARRIVAL`), `Completed` (`STOP_COMPLETE`), `Partially Completed` (`STOP_PARTIAL`), `Deferred` (`STOP_DEFER`), plus `ROUTE_STATUS_UPDATE` (`Driver Completed`).
- **Captured fields:** arrival GPS (`latitude`, `longitude`, `accuracy`), arrival/completion timestamps, `actual_quantity`, `not_present_quantity`, `left_behind_quantity`, `actual_weight_lb`, `driver_notes`, and `session_id`.
- **Validation & Guards:**
  - Non-negative quantity validation in Flutter and Catalyst.
  - Deferred stops preserve original stop sequence and local `stop_execution_history`.
  - Office-controlled `Office Closed` status on `All_Route_Days` cannot be overwritten by `ROUTE_STATUS_UPDATE` (enforced in `syncService.js` and tested in backend `H1`).
  - Idempotency via `Client_Event_ID` and `DriverSyncEvents.Event_ID` prevents duplicate Creator records on retry.

---

## 2. Issue Reporting with GPS & Photo Linking (Task 7.4.3)

- **Files updated in Phase 7.4:**
  - `mobile/lib/services/sync/offline_sync_service.dart`: `reportIssue` now accepts and forwards optional `latitude`, `longitude`, `accuracyMeters`, and `sessionId` in the `ISSUE_CREATE` outbox payload, and returns the generated `eventId`.
  - `mobile/lib/features/driver/stop_detail_screen.dart`: `_showIssueDialog` attaches current GPS evidence when available and passes the returned `issueId` to `queueStopPhoto` so uploaded issue photos link to `Issues.Stratus_Object_Key`.
- Backend `syncService.js` maps `ISSUE_CREATE` to Creator `Issues` (`Issue_Type`, `Description`, `Latitude`, `Longitude`, `Reported_At`, `Route_Day`, `Route_Stop`, `Employee`, `Client_Event_ID`).

---

## 3. Private Stratus Photo Upload Lifecycle (Task 7.4.4)

- **Bucket:** `od-driver-attachments` (`Authenticated` permission template, encryption enabled, private — no public access).
- **7-step lifecycle:**
  1. Capture/store photo in app-private storage (`stop_photos` SQLite table + `PHOTO_UPLOAD` outbox event).
  2. `POST /api/v1/attachments/prepare-upload` validates user, registered device ownership, MIME type (`image/jpeg`, `image/png`, `image/webp`), extension, and size (<= 10 MB), generating a server-controlled object key and short-lived Stratus signed `PUT` URL (`zcatalyst-sdk-node` `^3.4.0`).
  3. Flutter uploads bytes directly to Stratus via signed `PUT` (zero Stratus/OAuth credentials on device).
  4. `POST /api/v1/attachments/complete` verifies object presence/ownership via `headObject` and links `Stop_Executions.Stratus_Object_Key`, `Stop_Executions.Attachment_MIME_Type`, or `Issues.Stratus_Object_Key`.
  5. Local photo file is retained until final server confirmation and never deleted on failed upload or Creator linking failure.

---

## 4. Verification Results (Tasks 7.4.5 – 7.4.6)

- **Backend `npm test`:** `17/17` passed (`F1`, `H1`, `I1` cover stop execution, deferral, quantities, `Office Closed` guard, issue creation, Stratus signed `PUT`, `headObject`, Creator linking, and retry).
- **Flutter `flutter test`:** Covers arrival GPS capture, complete/partial/defer flows, quantity validation, photo persistence across restart, 7-step Stratus upload lifecycle, and issue GPS + `issueId` photo linking (`phase7_stop_execution_test.dart`, `phase7_2b_sync_contract_test.dart`, `phase7_2c_photo_upload_test.dart`).
- **Pending:** Physical tablet camera capture and live write UAT creating test `Stop_Executions` / `Issues` records in Creator `development`.
