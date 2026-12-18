# API Design Specification (Phase 1 – Updated in Phase 3)

**Date:** 2026-12-08  
**Backend Host:** Zoho Catalyst (`Project-Rainfall`, Development URL: `https://project-rainfall-950513011.development.catalystserverless.com`)  
**Pattern:** Catalyst Advanced I/O Functions (`od_fleet_api`, Node.js 20 + Express) behind Catalyst Embedded Authentication.  
**Implemented Route Reference:** See [API_IMPLEMENTATION_REFERENCE.md](API_IMPLEMENTATION_REFERENCE.md) for the exact implemented Phase 3 paths, payloads, and roles.

---

## 1. Authentication & Authorization

### 1.1 Authentication Flow
- **Flutter Tablet App & Fleet Tracking Dashboard**: Users sign in via **Zoho Catalyst Authentication** (Catalyst Auth SDK / OAuth2).
- Every API request includes the Catalyst session/JWT header (`Authorization: Bearer <catalyst_token>` or Catalyst cookie/session).
- **Catalyst → Zoho Creator**: Catalyst functions use a server-side **Zoho OAuth 2.0 Refresh Token** stored in Catalyst Environment Variables / Secrets to call Zoho Creator REST API v2.1. Mobile clients **never** hold Creator OAuth tokens.

### 1.2 Role-Based Authorization (Backend Enforced)
- Catalyst resolves `catalyst_user_id` → `DriverIdentityMap` (`creator_employee_id`, `role`).
- **`DRIVER` Role**:
  - Can only read `Route_Days` / `Route_Stops` where `Route_Day_Assignments` (`Employee == creator_employee_id`, `Status == "Active"`).
  - Can only mutate sessions, breaks, GPS points, stop executions, and issues owned by their `creator_employee_id`.
- **`ADMIN` / `DISPATCHER` Role** (Catalyst `App Administrator` or mapped Admin role):
  - Can access `/fleet/*` live locations, `/admin/*` configuration, `/admin/live-tracking-requests`, and all active sessions/routes.
  - Non-admin requests to `/fleet/*` or `/admin/*` return `403 Forbidden`.

---

## 2. Idempotency & Error Contract

- **Idempotency**: All mutating endpoints (`POST`) accept `client_event_id` (UUID v4) or per-item `client_point_id` / `client_break_id`.
  - Repeated submissions with the same `client_event_id` return `200 OK` with `{"duplicate": true, "status": "already_processed"}` without creating duplicate Catalyst or Creator records.
- **Standard Error Response**:
```json
{
  "status": "error",
  "error": {
    "code": "VALIDATION_ERROR | UNAUTHORIZED | FORBIDDEN | NOT_FOUND | CONFLICT | UPSTREAM_QUOTA | INTERNAL_ERROR",
    "message": "Human-readable description",
    "retryable": true,
    "details": {}
  }
}
```

---

## 3. Proposed API Endpoints

### 3.1 Session & Bootstrap
| Method | Path | Role | Description |
|---|---|---|---|
| `GET` | `/api/v1/me` | Driver, Admin | Returns authenticated user profile, mapped `creator_employee_id`, role, and current `TrackingConfig`. |
| `POST` | `/api/v1/devices/register` | Driver, Admin | Registers/updates `device_id`, `platform`, `os_version`, `app_version`, `has_gps_hardware`, `push_token`. |
| `GET` | `/api/v1/config/tracking` | Driver, Admin | Returns `TrackingConfig` + any active `live_override` for the driver. |

### 3.2 Route Sync (Creator → Catalyst → Tablet)
| Method | Path | Role | Description |
|---|---|---|---|
| `GET` | `/api/v1/driver/routes` | Driver | Query: `?date=YYYY-MM-DD&include_completed=false`. Fetches assigned `Route_Days`, `Route_Day_Assignments` (vehicle/helper), `Route_Stops`, `Sites`, `Services`, `Materials`, `Container_Types`. |
| `GET` | `/api/v1/driver/routes/{routeDayId}/version` | Driver | Lightweight check returning `route_version` hash to detect dispatcher changes. |

### 3.3 Driver Session Lifecycle
| Method | Path | Role | Description |
|---|---|---|---|
| `POST` | `/api/v1/sessions/check-in` | Driver | Starts shift (`client_event_id`, `route_day_id`, `vehicle_id`, `device_id`, `odometer_start`, `lat`, `lng`, `accuracy_m`, `checkin_at`). Updates Creator `Route_Days` (`Status="In Progress"`, `Started_At`). |
| `POST` | `/api/v1/sessions/check-out` | Driver | Ends shift (`client_event_id`, `session_id`, `odometer_end`, `lat`, `lng`, `accuracy_m`, `checkout_at`). Updates Creator `Route_Days` (`Status="Driver Completed"`, `Completed_At`). |

### 3.4 Break Management
| Method | Path | Role | Description |
|---|---|---|---|
| `POST` | `/api/v1/breaks/start` | Driver | `client_break_id`, `session_id`, `break_type` (`LUNCH`/`REST`/`FUEL`/`OTHER`), `start_at`, `lat`, `lng`, `accuracy_m`, `notes`. Updates `DriverLatestLocation.active_break_type`. |
| `POST` | `/api/v1/breaks/end` | Driver | `client_break_id`, `session_id`, `end_at`, `lat`, `lng`, `accuracy_m`. Computes `duration_sec`, clears `active_break_type`. |

### 3.5 GPS Telemetry Ingestion
| Method | Path | Role | Description |
|---|---|---|---|
| `POST` | `/api/v1/telemetry/gps-batch` | Driver | Accepts a compact GPS batch (`Batch_ID`, `Session_ID`, `Device_ID`, `Route_Day_ID`, `Batch_Start_Time`, `Batch_End_Time`, `Point_Count`, `Location_Points_JSON`). Deduplicates by `Batch_ID` in `DriverLocationBatches`, upserts `DriverLatestLocation` by `Driver_ID`, and returns active `Config_Version` + `live_override`. |

**Sample `POST /api/v1/telemetry/gps-batch` Response:**
```json
{
  "status": "success",
  "batch_id": "uuid-v4",
  "duplicate": false,
  "point_count": 24,
  "config_version": 1,
  "live_override": {
    "active": true,
    "request_id": "req_987",
    "expires_at": "2026-12-08T16:30:00Z",
    "capture_interval_sec": 10,
    "upload_interval_sec": 30
  }
}
```

### 3.6 Offline Stop Execution, Issues & Attachments
| Method | Path | Role | Description |
|---|---|---|---|
| `POST` | `/api/v1/sync/stop-events` | Driver | Batch-syncs `REACHED` (`Start`), `COMPLETE` / `PARTIAL` / `DEFER` (`Finish`), `QUANTITY_WEIGHT`, and `NOTE` events (`Event_ID` / `Client_Event_ID`, `Offline_Batch_ID`, `Route_Stop`, `Event_Time`, `Latitude`, `Longitude`, `GPS_Accuracy_Meters`, `Actual_Container_Quantity`, `Actual_Weight_LB`, `Driver_Notes`). Logs to `DriverSyncEvents` and syncs idempotently to Creator `Stop_Executions` + `Route_Stops`. |
| `POST` | `/api/v1/sync/issues` | Driver | Creates Creator `Issues` record (`Client_Event_ID`, `Reported_By`, `Route_Stop`, `Issue_Type`, `Description`, `Left_Behind`, `attachment_id`). |
| `POST` | `/api/v1/attachments/upload-url` | Driver | Generates a Catalyst Stratus signed upload URL (`attachment_id`, `stratus_key`, `upload_url`) for stop/issue photos. |
| `POST` | `/api/v1/attachments/confirm` | Driver | Confirms Stratus upload completion (`attachment_id`, `sha256`, `size_bytes`) and links to stop/issue. |

### 3.7 Fleet Tracking Dashboard & Admin
| Method | Path | Role | Description |
|---|---|---|---|
| `GET` | `/api/v1/fleet/live` | Admin | Reads `DriverLatestLocation` (1 row per driver, <=300 rows) + active `DriverSessions` + active `LiveTrackingRequests` via separate indexed ZCQL queries (Catalyst ZCQL does not join on `varchar` keys). Returns positions, break status, stop progress, and tracking mode. |
| `GET` | `/api/v1/fleet/drivers/{employeeId}/history` | Admin | Query: `?session_id=...&offset=0&limit=50`. Paginated GPS batch retrieval from `DriverLocationBatches` + `BreakRecords` (respecting ZCQL 300-row limit). |
| `POST` | `/api/v1/admin/live-tracking-requests` | Admin | Triggers 10-min or 20-min live tracking (`target_employee_id`, `duration_minutes`: `10` or `20`). Writes `LiveTrackingRequests` + updates Catalyst Cache + sends optional silent push. |
| `DELETE` | `/api/v1/admin/live-tracking-requests/{requestId}` | Admin | Cancels an active live tracking override early. |
| `PUT` | `/api/v1/admin/tracking-config` | Admin | Updates `TrackingConfig` intervals and retention days (`config_version` incremented). |
