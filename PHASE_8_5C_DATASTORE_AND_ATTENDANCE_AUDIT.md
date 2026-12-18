# Phase 8.5C — Catalyst Data Store & Driver Attendance Read-Only Audit

**Date:** 2026-12-17  
**Environment:** Development only (`Project-Rainfall` `179945000000014023`, `organicdiversionllc/organic-diversion` `development`)  
**Audit Mode:** 100% Read-Only (zero deployments, zero schema changes, zero record modifications/deletions, personal data masked).

---

## 1. Current Architecture & Integration Diagram

```mermaid
flowchart LR
  Flutter["Flutter App (Web / Mobile)"] -->|GET /me, /routes/assigned, POST /devices/register, POST /sync/events| API["Catalyst Function: od_fleet_api"]
  Flutter -.->|"GAP: checkIn/checkOut/startBreak/endBreak not wired in LocationTrackingService & BreakManagementService"| API
  Flutter -->|"POST /telemetry/gps-batch (404 Session not found because check-in wasn't sent)"| API

  API -->|"Writes SYNCED/FAILED"| DS_Sync["DriverSyncEvents (9 rows)"]
  API -->|"Writes ACTIVE devices"| DS_Dev["DeviceRegistrations (8 rows)"]
  API -->|"Seeded only (1 row)"| DS_Sess["DriverSessions (1 row)"]
  API -->|"Seeded only (1 row)"| DS_Loc["DriverLatestLocation (1 row)"]
  API -->|"Seeded only (1 row)"| DS_Batch["DriverLocationBatches (1 row)"]
  API -->|"Seeded only (1 row)"| DS_Brk["BreakRecords (1 row)"]
  API -->|"Reads configs (3 rows)"| DS_Cfg["TrackingConfig (3 rows)"]
  API -->|"Reads pending (2 rows)"| DS_Live["LiveTrackingRequests (2 rows)"]

  API -->|"OAuth v2.1 (Route, Stops, Executions, Issues)"| Creator["Zoho Creator Development"]
```

---

## 2. Catalyst Cloud Scale Table Inventory (Part A)

| Table Name | Purpose | Important Fields | Record Count | Relationships | Actively Populated During UAT? |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **`DriverSessions`** | Driver shift check-in/check-out & active session state | `Session_ID`, `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Vehicle_ID`, `Check_In_Time`, `Check_Out_Time`, `Check_In_Latitude/Longitude`, `Check_Out_Latitude/Longitude`, `Session_Status` | **1** | Links Driver (`Employees.ID`), `DeviceRegistrations.Device_ID`, Creator `Route_Day` | **No** (only Dec 08 seed `UAT-SESS-001`; Flutter check-in did not call `/sessions/check-in`) |
| **`DriverLatestLocation`** | Single latest position, status & tracking profile per driver | `Driver_ID`, `Session_ID`, `Device_ID`, `Route_Day_ID`, `Latitude`, `Longitude`, `Latitude_Precise`, `Longitude_Precise`, `Accuracy`, `Tracking_Profile`, `Driver_Status`, `Location_Timestamp`, `Last_Heartbeat` | **1** | References `DriverSessions.Session_ID` & `DeviceRegistrations.Device_ID` | **No** (only Dec 08 seed `UAT-DRV-001`; blocked by missing `DriverSessions` row) |
| **`DriverLocationBatches`** | Historical GPS breadcrumb batches (`<= 500` pts/batch) | `Batch_ID`, `Session_ID`, `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Point_Count`, `Location_Points_JSON`, `Batch_Start_Time`, `Batch_End_Time`, `Processing_Status` | **1** | References `DriverSessions.Session_ID` | **No** (only Dec 08 seed `UAT-BATCH-001`; `POST /telemetry/gps-batch` returned `404 Session not found`) |
| **`BreakRecords`** | Driver break intervals (`LUNCH`, `REST`, `FUEL`, `MAINTENANCE`, `OTHER`) | `Break_ID`, `Session_ID`, `Driver_ID`, `Route_Day_ID`, `Break_Type`, `Break_Start_Time`, `Break_End_Time`, `Duration_Seconds`, `Break_Status`, `Start/End_Latitude/Longitude` | **1** | References `DriverSessions.Session_ID` | **No** (only Dec 08 seed `UAT-BRK-001`; `BreakManagementService` did not call `/breaks/start` or `/breaks/end`) |
| **`DeviceRegistrations`** | Registered driver devices & ownership validation | `Device_ID`, `Driver_ID`, `Device_Platform`, `Device_Model`, `App_Version`, `Registration_Status`, `Registered_Time`, `Last_Seen` | **8** | Referenced by `DriverSessions`, `DriverSyncEvents`, `LocationService` | **Yes** (7 live Chrome UAT registrations for Driver `***8162` + 1 seed) |
| **`DriverSyncEvents`** | Durable server-side idempotency & sync audit log | `Event_ID`, `Event_Type`, `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Session_ID`, `Client_Timestamp`, `Server_Timestamp`, `Processing_Status`, `Related_Record_ID`, `Retry_Count`, `Error_Details` | **9** | Maps `Event_ID` → Creator `Related_Record_ID` (`Stop_Executions`, `Issues`, `Route_Days`) | **Yes** (1 `ROUTE_STATUS_UPDATE` + 6 Phase 8.5B stop/issue events `SYNCED`; 1 earlier pre-fix `FAILED` row) |
| **`LiveTrackingRequests`** | Admin-triggered 10m/20m high-frequency tracking requests | `Request_ID`, `Driver_ID`, `Requested_Duration_Minutes`, `Request_Status`, `Requested_By`, `Request_Time`, `Activation_Time`, `Expiry_Time` | **2** | Targets `Driver_ID`, overrides `TrackingConfig` profile | **Read-only** (polled via `GET /api/v1/live-tracking/pending` → `200`; 2 Dec 08 seed rows) |
| **`TrackingConfig`** | Centralized GPS capture & upload intervals per profile | `Config_ID`, `Profile_Name` (`NORMAL`, `BREAK`, `LIVE_TRACKING`), `Moving_Capture_Seconds`, `Stationary_Capture_Seconds`, `Break_Capture_Seconds`, `Normal_Upload_Seconds`, `Live_Upload_Seconds`, `GPS_Accuracy_Threshold_Meters` | **3** | Consumed by `LocationTrackingService` & `LocationService` | **Read-only** (`GET /api/v1/config/tracking` → `200`; 3 active configs) |

---

## 3. Driver Attendance Audit — Check-In & Check-Out (Part B)

### Traced Implementation
- **Backend Endpoints (`sessionRoutes.js` & `sessionService.js`):**
  - **Check-In:** `POST /api/v1/sessions/check-in` → `SessionService.checkIn` inserts into `DriverSessions` (`Session_Status = 'ACTIVE'`, `Check_In_Time`, `Check_In_Latitude`, `Check_In_Longitude`). Enforces registered device ownership (`DeviceRegistrations`), prevents multiple active sessions (`409 Conflict`), and validates Creator `All_Route_Days` + `All_Route_Day_Assignments`.
  - **Check-Out:** `POST /api/v1/sessions/check-out` → `SessionService.checkOut` **updates the existing `DriverSessions` row in place** (`ROWID`), setting `Check_Out_Time`, `Check_Out_Latitude`, `Check_Out_Longitude`, `Session_Status = 'COMPLETED'`, and `Modified_Time`. Rejects `check_out_time < Check_In_Time`.
  - **Active/History Reads:** `GET /api/v1/sessions/active` & `GET /api/v1/sessions/history`.
- **Timestamps:** All stored in **UTC** via `toCatalystDateTime(...)` (`YYYY-MM-DD HH:mm:ss` UTC).
- **Duplicate Check-In:**
  - Same `Session_ID` → idempotent `200` (`duplicate: true`).
  - Different `Session_ID` while an `ACTIVE`/`ON_BREAK` session exists → `409 Conflict`.
- **App Crash / Unexpected Close & Recovery:**
  - On Android/iOS (SQLite `OfflineStore`), `LocationTrackingService.initializeForDriver` recovers `_activeSession` from local SQLite.
  - On Flutter Web (`MemoryOfflineStore`), local session state is lost on browser refresh, and `initializeForDriver` **does not currently call `GET /api/v1/sessions/active`** to recover an active server session.
- **Critical Integration Gap Found:**
  - Although `CatalystFleetApiClient` already defines `checkInSession()` and `checkOutSession()`, `LocationTrackingService.checkIn()` and `checkOut()` (`mobile/lib/services/location/location_tracking_service.dart`) **only persist locally (`_store.saveDriverSession`) and never invoke the Catalyst API**.
  - Consequently, `SESS-1797512687823000-1` existed in Flutter's local store and `DriverSyncEvents.Session_ID`, but **never existed in Catalyst `DriverSessions`**.

### Masked `DriverSessions` Record Example (Existing Development Seed)
```json
{
  "ROWID": "179945000000020384",
  "Session_ID": "UAT-SESS-001",
  "Driver_ID": "UAT-DRV-***",
  "Device_ID": "UAT-DEV-001",
  "Route_Day_ID": "UAT-RD-001",
  "Vehicle_ID": "UAT-VEH-001",
  "Session_Status": "ACTIVE",
  "Check_In_Time": "2026-12-08 12:00:00",
  "Check_Out_Time": null,
  "Check_In_Latitude": 40.0891,
  "Check_In_Longitude": -75.1492
}
```

---

## 4. GPS & Break Persistence Audit (Part C)

- **Backend Design (Verified in `locationService.js` & `breakService.js`):**
  - `POST /api/v1/telemetry/gps-batch` stores full historical arrays in `DriverLocationBatches` (`Location_Points_JSON`) AND upserts the newest point into `DriverLatestLocation` (preserving `Latitude_Precise` / `Longitude_Precise`).
  - `POST /api/v1/breaks/start` and `/breaks/end` persist `BreakRecords`, toggle `DriverSessions.Session_Status` (`ON_BREAK` ↔ `ACTIVE`), and update `DriverLatestLocation.Tracking_Profile` (`BREAK` ↔ `NORMAL`).
  - `TrackingConfig` intervals verified live: `NORMAL` (`30s` moving / `120s` stationary / `300s` upload), `BREAK` (`300s` capture / `300s` upload), `LIVE_TRACKING` (`10s` capture / `30s` upload).
- **Live UAT Observation:**
  - Proxy log (`task-2658.log`) captured `POST /api/v1/telemetry/gps-batch → 404` (`"Session SESS-1797512687823000-1 not found"`) because Flutter's `checkIn()` had not created the session in `DriverSessions`.
  - Similarly, `BreakManagementService` only persists breaks locally and queues nothing to `/api/v1/breaks/start` or `/api/v1/breaks/end`.

---

## 5. Zoho Creator Synchronization Audit (Part D)

All **6** Phase 8.5B operational events + **1** earlier `ROUTE_STATUS_UPDATE` in `DriverSyncEvents` reached **`SYNCED`** with **zero duplicate Creator records**:

| Event ID (`DriverSyncEvents`) | Event Type | Sync Status | Creator Record ID | Creator Verification (`development`) |
| :--- | :--- | :---: | :--- | :--- |
| `ROUTE_STATUS_UPDATE-1797428667304000-1` | `ROUTE_STATUS_UPDATE` | `SYNCED` | `5002620000000132002` | `All_Route_Days`: `Status = "In Progress"`, `Started_At = "16-Dec-2026 08:44:27"` |
| `STOP_ARRIVAL-1797512702219000-1` | `STOP_ARRIVAL` | `SYNCED` | `5002620000000136002` | `All_Executions`: `Event_Type = "Start"`, Stop Seq `1` (`5002620000000134002`) |
| `STOP_COMPLETE-1797512705245000-2` | `STOP_COMPLETE` | `SYNCED` | `5002620000000137002` | `All_Executions`: `Event_Type = "Finish"`, Stop Seq `1` `Status = "Completed"` |
| `STOP_PARTIAL-1797512716204000-3` | `STOP_PARTIAL` | `SYNCED` | `5002620000000138002` | `All_Executions`: `Event_Type = "Finish"`, Stop Seq `2` (`5002620000000134004`) `Status = "Partially Completed"` |
| `ISS-1797512831609000-4` | `ISSUE_CREATE` | `SYNCED` | `5002620000000138004` | `All_Issues`: `Issue_Type = "Not Present"`, `Description = "Bins not out"`, `Resolution_Status = "Open"` |
| `STOP_ARRIVAL-1797512839964000-5` | `STOP_ARRIVAL` | `SYNCED` | `5002620000000137004` | `All_Executions`: `Event_Type = "Start"`, Stop Seq `3` (`5002620000000134006`) |
| `STOP_COMPLETE-1797512842983000-6` | `STOP_COMPLETE` | `SYNCED` | `5002620000000139002` | `All_Executions`: `Event_Type = "Finish"`, Stop Seq `3` `Status = "Completed"` |

*(Note: 1 earlier pre-fix `STOP_ARRIVAL-1797511851584000-1` row remains `FAILED` in `DriverSyncEvents` from before Phase 8.5B deployment; zero duplicate execution records exist in `All_Executions`.)*

---

## 6. Attendance Architecture Recommendation (Part E)

### Is Catalyst `DriverSessions` Sufficient?
- **For real-time mobile/GPS operational state:** **Yes.** Catalyst Data Store `DriverSessions` is fast, handles concurrent telemetry/break updates cleanly, and should remain the operational session store.
- **For HR attendance, daily working hours, and payroll exports:** **No — not alone.**
  1. `DriverSessions` lives in Catalyst Data Store (not visible in Zoho Creator Dispatch/HR reports or Deluge workflows).
  2. It has no precomputed `Worked_Duration_Minutes`, `Break_Duration_Minutes`, or `Net_Paid_Hours` fields, and no `Employee` lookup in Creator.
  3. Currently Flutter does not even call `/sessions/check-in` or `/sessions/check-out`.

### Recommended Target Architecture (For Next Implementation Phase)
1. **Wire Flutter → Catalyst Sessions & Breaks:** Update `LocationTrackingService.checkIn/checkOut` and `BreakManagementService.startBreak/endBreak` to call `CatalystFleetApiClient.checkInSession/checkOutSession/startBreak/endBreak` (with offline queue fallback) and recover active sessions via `GET /api/v1/sessions/active` on login.
2. **Add a Creator `Driver_Attendance` (or `Driver_Sessions`) Summary Form:** Have Catalyst `SessionService.checkIn` / `checkOut` sync a clean summary record to Creator (`Employee` lookup, `Route_Day` lookup, `Check_In_Time`, `Check_Out_Time`, `Break_Minutes`, `Net_Worked_Minutes`, `Catalyst_Session_ID` for idempotency) so HR/Payroll can run native Creator reports and exports without querying Catalyst Data Store.
