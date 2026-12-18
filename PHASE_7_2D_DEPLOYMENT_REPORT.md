# Phase 7.2D — Development Deployment Report

**Date:** 2026-12-14  
**Catalyst Project:** `Project-Rainfall` (ID: `179945000000014023`, Org ID: `950513011`)  
**Environment:** `Development` **ONLY** (`Stage` and `Production` untouched)  
**Deployed Function:** `od_fleet_api` (ID: `179945000000026001`, `node20`, `applogic`, 256 MB)  
**Deployed Endpoint:** `https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api/`

---

## 1. Creator Schema Verification (`development`)

Verified via `ZohoCreator_getFormMetadata` (`organicdiversionllc/organic-diversion`, `development`):
- **`Stop_Executions.Stratus_Object_Key`:** `SINGLE_LINE`, max 255 chars, optional.
- **`Stop_Executions.Attachment_MIME_Type`:** `SINGLE_LINE`, max 255 chars, optional.
- **`Issues.Stratus_Object_Key`:** `SINGLE_LINE`, max 255 chars, optional.

### Backend Alignment Applied Before Deployment
- `backend/functions/od_fleet_api/src/services/attachmentService.js`: `completeUpload` now populates `Stratus_Object_Key` and `Attachment_MIME_Type` on `Stop_Executions` (`Event_Type = 'Photo'`) and updates `Issues.Stratus_Object_Key` via `All_Issues` when `issue_id` is supplied.
- `backend/functions/od_fleet_api/src/services/syncService.js`: `ISSUE_CREATE` forwards `stratus_object_key` to `Issues.Stratus_Object_Key` when provided.
- `backend/functions/od_fleet_api/package.json`: Confirmed `zcatalyst-sdk-node@^3.4.0` installed.

---

## 2. Catalyst CLI & Deployment Execution

1. Bound `backend/.catalystrc` to `Project-Rainfall` (`179945000000014023`, `Development`, Org `950513011`) via `catalyst project:use 179945000000014023`.
2. Executed `catalyst deploy --only functions:od_fleet_api` (`DEPLOY_EXIT=0`).
3. Verified via `CatalystbyZoho_List_All_Functions`:
   - Function `od_fleet_api` (`179945000000026001`) is live at `https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api/`.
   - `configuration.environment` is currently `{}` (empty).

---

## 3. Live Smoke Checks & Remaining Interactive Configuration

- **`GET /health`:** **PASS (`200 OK`)** — `{ "status": "success", "data": { "service": "od_fleet_api", "environment": "development", "creator_oauth_configured": false } }`.
- **Unauthenticated `GET /api/v1/me`:** **PASS (`401`)**.
- **Action Required From User to Unblock Authenticated E2E UAT:**
  1. In **Catalyst Console → Project-Rainfall (Development) → Functions → `od_fleet_api` → Configuration → Environment Variables**, configure:
     - `CREATOR_CLIENT_ID`
     - `CREATOR_CLIENT_SECRET`
     - `CREATOR_REFRESH_TOKEN`
     - `ADMIN_EMAILS` (`chandur00005@gmail.com,developer@organicdiversion.com`)
  2. Complete interactive Catalyst Embedded Auth login for UAT Admin (`chandur00005@gmail.com`) and UAT Driver (`chandur00003@gmail.com`) so authenticated live E2E tests can execute.
