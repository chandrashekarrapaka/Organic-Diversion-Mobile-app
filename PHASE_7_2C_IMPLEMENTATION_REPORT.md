# Phase 7.2C — Secure Photo Upload and Creator Attachment Integration Report

**Date:** 2026-12-09  
**Project:** Organic Diversion (`mobile/` + `backend/functions/od_fleet_api/`)  
**Status:** **COMPLETE (Backend 15/15 PASS; Flutter 23/23 PASS with Fake Stratus/HTTP; Live Stratus SDK Upgrade & Deployment Pending)**

---

## 1. Upload Architecture & 7-Step Lifecycle

1. **Offline Capture:** `ImagePickerPhotoProvider` copies the photo into persistent app documents storage (`stop_photos/`) and `OfflineSyncService.queueStopPhoto` records metadata in SQLite `stop_photos` and `sync_outbox` (`PHOTO_UPLOAD`).
2. **Read Local Bytes:** `OfflineSyncService._syncPhotoUploadEvent` reads bytes from `local_file_path` (if missing locally, fails permanently without retrying).
3. **Upload Authorization:** Calls `POST /api/v1/attachments/prepare-upload` via `CatalystFleetApiClient.prepareAttachmentUpload`.
4. **Direct Stratus Upload:** Calls `PUT <upload_url>` with `required_headers` (`Content-Type`) and raw bytes (**without** forwarding Catalyst `Authorization` headers).
5. **Upload Verification:** Calls `POST /api/v1/attachments/complete`, where Catalyst verifies object existence and non-zero size in `od-driver-attachments` via `bucket.headObject(objectKey)`.
6. **Creator Linking:** Catalyst records an idempotent `Stop_Executions` (`Event_Type: 'Photo'`, `Client_Event_ID`) entry referencing the private Stratus object key.
7. **Final Confirmation:** Flutter marks `stop_photos` and `sync_outbox` as `synced` **only after** `/attachments/complete` returns `synced: true`. Local photos are never deleted before confirmed completion.

---

## 2. Catalyst Authorization & Stratus Storage Implementation

- **Existing Bucket Reused:** `od-driver-attachments` (private, encrypted; no new bucket created).
- **Authorization (`AttachmentService.prepareUpload`):**
  - Authenticates user (`req.auth`), validates device ownership (`deviceService.validateAuthorizedActiveDevice`), validates Route Day assignment (`All_Route_Day_Assignments`), stop existence (`Route_Stops_Report`), and optional issue existence (`All_Issues`).
  - Validates MIME (`image/jpeg`, `image/png`, `image/webp`), matching `file_extension`, and size (`1..10 MB`).
  - Rejects any client-supplied `object_key` or `storage_path` (`400 VALIDATION_ERROR`).
  - Generates server-controlled key `stops/<routeStopId>/<driverId>/<clientEventId>.<ext>` and issues a short-lived (`300s`) `PUT` signed URL via `bucket.generateSignedUrl(...)`.
- **SDK Note Observed:** Local `node_modules/zcatalyst-sdk-node` is `2.5.1` (which exposes `filestore()` but not `stratus()`). Before live Catalyst deployment, `zcatalyst-sdk-node` in `backend/functions/od_fleet_api/package.json` must be upgraded to a Stratus-enabled version.

---

## 3. Creator Linking Strategy & Unresolved Schema Requirements

- **Implemented Using Existing Schema:** `AttachmentService.completeUpload` checks `All_Executions` by `Client_Event_ID` and creates `Stop_Executions` (`Event_Type = 'Photo'`, `Route_Stop`, `Device_ID`, `Sync_Status = 'Synced'`, `Driver_Notes = 'Private Stratus attachment (od-driver-attachments): <objectKey>'`).
- **Unresolved Creator Schema Requirements (No Creator Changes Made):**
  1. `Stop_Executions` does not have a dedicated `Stratus_Object_Key` / `Attachment_Key` field (reference is stored in `Driver_Notes`).
  2. `Issues.Photo` is an `IMAGE` field requiring Creator multipart file upload (`/report/.../Photo/upload`), not a Stratus object key string. Linking Stratus uploads directly into `Issues.Photo` requires either adding a `Stratus_Object_Key` field on `Issues` or adding a Catalyst-side image relay into Creator.

---

## 4. Retry, Idempotency & Security Review

- **Idempotency:** `DriverSyncEvents.Event_ID = client_event_id` and `All_Executions.Client_Event_ID` prevent duplicate Creator records if `/attachments/complete` is retried after a transient failure.
- **Expired Auth & Partial Failures:** Expired `PUT` URLs (`401`/`403`) or Creator linking failures (`202 synced: false, retryable: true`) retain the local photo on disk and retry cleanly.
- **Security:** Bucket remains private; no permanent public photo URLs or Stratus credentials are returned in API responses or Flutter logs; `completeUpload` enforces `objectKey.startsWith('stops/${routeStopId}/${driverId}/')` and rejects path traversal (`..`).

---

## 5. Automated Test Results (Fake Stratus / Fake HTTP)

| Suite | Command | Result | Coverage |
|---|---|---|---|
| **Catalyst Backend** | `npm test` (`node --test test/api.test.js`) | **15/15 PASS** | `I1`: client key rejection, unauthorized device (`403`), invalid MIME/oversized/bad stop (`400`/`404`), `prepare-upload` signed URL, missing Stratus object (`502`), Creator linking failure (`202`), retry (`201`), duplicate (`200`) |
| **Flutter Static Analysis** | `flutter analyze` | **PASS** (`0` errors, `0` warnings; 57 info lints) | Full `mobile/` codebase |
| **Flutter Test Suite** | `flutter test` | **23/23 PASS** | Includes [phase7_2c_photo_upload_test.dart](mobile/test/phase7_2c_photo_upload_test.dart): restart survival, network drop, 403 expired auth, failed Creator link, retry, local file retention, duplicate prevention, mock mode |

*Note:* Live Stratus signed URL upload and Creator attachment persistence remain pending until `zcatalyst-sdk-node` is upgraded to a Stratus-enabled release and `od_fleet_api` is deployed.
