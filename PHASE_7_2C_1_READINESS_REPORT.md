# Phase 7.2C.1 — Stratus SDK Compatibility & Creator Attachment Readiness Report

**Date:** 2026-12-09  
**Scope:** Verify `zcatalyst-sdk-node` Stratus SDK compatibility, inspect live Creator `development` attachment schemas (`Stop_Executions`, `Issues`), and assess photo lifecycle security & recovery without deploying Catalyst or modifying Creator schemas.

---

## 1. Compatible Catalyst SDK Version & Evidence (Verified Facts)

- **Previous Version (`2.5.1`):** Exposed `filestore()`, `datastore()`, `zcql()`, and `userManagement()`, but did **not** include `lib/stratus/` or `catalystApp.stratus()`.
- **Upgraded Version (`zcatalyst-sdk-node@^3.4.0`):** Installed in `backend/functions/od_fleet_api/package.json` (`3.4.0` verified in `node_modules`).
- **Verified SDK Type Definitions (`lib/stratus/bucket.d.ts`, `lib/stratus/object.d.ts`, `lib/utils/pojo/stratus.d.ts`):**
  - `catalystApp.stratus().bucket(bucketName)` returns a `Bucket` instance.
  - **Signed PUT Authorization:** `bucket.generatePreSignedUrl(key, 'PUT', { expiryIn: '300' })` returns `Promise<{ signature?: string, expires_in_seconds?: string, active_from?: string }>`. *(Note: earlier Phase 7.2C draft code called `generateSignedUrl` with `{ expiryInSeconds, contentType }`, which is not the `3.4.0` SDK signature.)*
  - **Upload Verification:** `bucket.headObject(key, { throwErr: false })` returns `Promise<boolean>` (`true` if object exists and is accessible), and `bucket.object(key).getDetails()` returns `Promise<IStratusObjectDetails>` including `size: number` and `content_type: string`.

---

## 2. Required Code Changes Made

- **`backend/functions/od_fleet_api/package.json`:** Upgraded `zcatalyst-sdk-node` from `^2.1.0` (`2.5.1` installed) to `^3.4.0`.
- **`backend/functions/od_fleet_api/src/services/attachmentService.js`:**
  - Updated `prepareUpload` to call `bucket.generatePreSignedUrl(objectKey, 'PUT', { expiryIn: String(SIGNED_URL_EXPIRY_SECONDS) })`.
  - Updated `completeUpload` to call `bucket.headObject(objectKey, { throwErr: false })` (boolean) and `bucket.object(objectKey).getDetails()` (`size > 0`).
- **`backend/functions/od_fleet_api/test/api.test.js`:** Updated test double to match the exact `3.4.0` Stratus `Bucket` / `StratusObject` contract.

---

## 3. Breaking-Change Assessment

- **Verified Compatible:** `zcatalyst.initialize(req)` (`typeof sdk.initialize === 'function'`), `datastore()`, `zcql()`, `userManagement()`, and all existing Phase 3–7.2B routes continue passing **15/15** tests in `npm test` with zero breaking changes to Data Store, Auth, or Creator services.

---

## 4. Recommended Creator Attachment Architecture (Facts vs. Recommendations)

### Verified Creator Schema (`ZohoCreator_getFormMetadata` on `development`)
- **`Stop_Executions`:** Has `Event_Type` (`Start`, `Finish`, `Quantity Update`, `Issue`, `Photo`, `Note`), `Client_Event_ID` (`SINGLE_LINE`), `Driver_Notes` (`MULTI_LINE`), `Device_ID`, `Offline_Batch_ID`, `Sync_Status`, `Route_Stop`. Has **no** `IMAGE` field and **no** `Stratus_Object_Key` / `Attachment_Key` field.
- **`Issues`:** Has `Photo` (`IMAGE`), `Description` (`MULTI_LINE`), `Client_Event_ID` (`SINGLE_LINE`), `Reported_By` (`SINGLE_LINE`), `Route_Stop`. Has **no** `Stratus_Object_Key` / `Attachment_Key` text field.

### Options Compared & Recommended Architecture
| Option | Stop Executions | Issues | Assessment |
|---|---|---|---|
| **A. Store key in `Driver_Notes` (Current interim)** | Works without schema change | Only indirect via `Stop_Executions` | **Limitation:** Unstructured text mixed with driver comments; hard for Dispatcher UI to query or render thumbnails cleanly. |
| **B. Add `Stratus_Object_Key` (`SINGLE_LINE`) + `Stratus_Bucket` (`SINGLE_LINE`) on `Stop_Executions` & `Issues` (Recommended)** | Clean structured reference (`stops/...`) | Clean structured reference (`stops/...`) | **Recommended:** Keeps private Stratus bucket as the single source of truth, avoids duplicating 10 MB binaries into Creator storage, and enables authorized Catalyst proxy/signed-GET viewing in Dispatcher UI. |
| **C. Server-side image relay into Creator `Issues.Photo` (`IMAGE`)** | Not supported (`Stop_Executions` has no `IMAGE` field) | Supported via Creator file upload API | **Trade-off:** Duplicates binary files into Creator and still leaves `Stop_Executions` without a structured photo field. |

---

## 5. Exact Creator Schema Changes Required (Pending Approval — Not Applied)

If **Option B** is approved for Creator `development`:
1. **`Stop_Executions`:** Add `Stratus_Object_Key` (`SINGLE_LINE`, max 255) and `Attachment_MIME_Type` (`SINGLE_LINE`, max 100).
2. **`Issues`:** Add `Stratus_Object_Key` (`SINGLE_LINE`, max 255) — or approve Option C (`Issues.Photo` server-side relay) if Dispatcher UI requires native Creator `IMAGE` rendering on `All_Issues`.

---

## 6. Security & Recovery Verification

- **Recoverable Partial Failure:** If Stratus `PUT` succeeds and Creator linking fails, `/attachments/complete` returns `202` (`verified: true, synced: false, retryable: true`); Flutter retains the local photo and retries safely.
- **Zero Duplicate Photo Executions:** Enforced via `DriverSyncEvents.Event_ID` and `All_Executions.Client_Event_ID`.
- **Cross-Driver Isolation:** `prepareUpload` validates device ownership (`validateAuthorizedActiveDevice`) and Route Day assignment; `completeUpload` enforces `objectKey.startsWith('stops/${routeStopId}/${driverId}/')` and rejects `..`.
- **No Public URLs / Credentials:** Bucket remains private; only short-lived (`300s`) `PUT` URLs are issued for upload.

---

## 7. Remaining Blockers & Verification Results

- **Backend (`npm test`):** **15/15 PASS** (mocked Creator + `3.4.0`-aligned Stratus double).
- **Flutter (`flutter analyze` / `flutter test`):** **PASS** (`0` errors, `0` warnings; **23/23 PASS**).
- **Remaining Blockers Before Live Integration:**
  1. Approve Creator schema additions (`Stratus_Object_Key` on `Stop_Executions` / `Issues` or `Issues.Photo` relay).
  2. Deploy `od_fleet_api` (`catalyst login` + `catalyst deploy`) with Creator OAuth env vars and test live `generatePreSignedUrl` + `headObject` against `od-driver-attachments`.
  3. Configure interactive Catalyst Embedded Auth WebView/PKCE flow in Flutter.
