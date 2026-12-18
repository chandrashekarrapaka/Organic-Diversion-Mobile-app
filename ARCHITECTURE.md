# Organic Diversion – Driver & Fleet Operations Platform
## System Architecture (Phase 1)

**Date:** 2026-12-08  
**Status:** Phase 1 Audit & Architecture Proposal (Read-Only Audit Complete; No Resources Created/Modified)

---

## 1. Executive Summary

Organic Diversion's Driver & Fleet Operations Platform is an **offline-first** mobile and web system built across three tiers:

1. **Zoho Creator (`organic-diversion` / `organicdiversionllc` / `development`)**: Remains the operational and financial **source of truth** for Customers, Sites, Services, Service Schedules, Routes, Route Days, Route Day Assignments, Route Stops, Stop Executions, Issues, Scale Tickets, Fuel Transactions, Downtime Events, and Route Closeouts.
2. **Zoho Catalyst (`Project-Rainfall` / Org `950513011` / `Development`)**: Serves as the **mobile backend, telemetry ingestion engine, offline sync gateway, and dashboard host**—handling high-frequency GPS ingestion, latest-location lookups, break tracking, live-tracking override state, media/file staging (Stratus), scheduled retention/sync jobs, and secure API mediation to Zoho Creator.
3. **Client Applications**:
   - **Flutter Tablet App (Android Tablets & iPads)**: Single unified application supporting **Driver** (offline-first route execution, background GPS, breaks, camera/photos, geofencing, navigation) and **Admin** (fleet-wide visibility, configuration, diagnostics) experiences, validated on the backend.
   - **Fleet Tracking Dashboard (Responsive Web App)**: Hosted on Catalyst (Web Client Hosting / Slate or AppSail) and embedded inside Zoho Creator's `Dispatcher` / `Operations` pages, displaying live driver locations, break statuses, route progress, and 10-minute / 20-minute live-tracking override controls.

---

## 2. Confirmed Environment Baseline

| Layer | Confirmed Resource | Current State |
|---|---|---|
| **Zoho Creator** | Workspace `organicdiversionllc` (`947693222`), App `Organic Diversion` (`organic-diversion`, dev ID `5002620000000019002`) | 35 forms, 35 reports, 7 pages (`Operations`, `Dispatcher`, `Route_Management`, `Closeouts`, `Issues1`, `Billing`, `Customer360`). `development` created; `stage` & `production` not yet published. |
| **Zoho Catalyst** | Org `Developer` (`950513011`), Project `Project-Rainfall` (`179945000000014023`), Env `Development` | Clean project: 0 Data Store tables, 0 Functions, 0 Stratus buckets, 0 Crons, 0 Web Apps/AppSail, 0 Channels, 0 End Users. Default Cache Segment (`Default`, `179945000000014041`) and default roles (`App Administrator`, `App User`) exist. |
| **Local Workspace** | `c:\Users\user\Desktop\Organic Diversion Mobile app` | Empty directory. Node `v24.18.0`, npm `11.16.0`, Java `17.0.21`, Git `2.55.0`, Catalyst CLI `1.29.2` installed. Flutter SDK and Android SDK not yet installed on this machine; iOS/iPadOS builds require macOS + Xcode. |

---

## 3. High-Level Architecture & Component Responsibilities

```
+-----------------------------------------------------------------------+
|                     Zoho Creator (Source of Truth)                    |
|  Customers -> Sites -> Services -> Service_Schedules                  |
|  Routes -> Route_Days <-> Route_Day_Assignments (Employee + Vehicle)  |
|  Route_Stops -> Stop_Executions / Issues / Route_Closeouts            |
|  Pages: Operations, Dispatcher (embeds Fleet Tracking Dashboard)      |
+-----------------------------------+-----------------------------------+
                                    ^
                                    | OAuth 2.0 (Server-to-Server)
                                    | Catalyst -> Creator REST API v2.1
                                    v
+-----------------------------------------------------------------------+
|                Zoho Catalyst (Project-Rainfall - Backend)             |
|  - Advanced I/O API Functions (Auth, Sync, GPS, Breaks, Config, Admin)|
|  - Data Store (Operational cache, GPS batches, LatestLocation, Config)|
|  - Cache (Default segment: live-tracking overrides & hot config)      |
|  - Stratus (Photos, receipts, scale tickets before/with Creator link) |
|  - Cron Jobs (Creator sync, GPS retention purge, stale session close) |
|  - Web Hosting (Fleet Tracking Dashboard SPA)                         |
+---------------+---------------------------------------+---------------+
                ^                                       ^
                | HTTPS + Catalyst Auth (JWT/Session)   | HTTPS + Catalyst Auth
                |                                       |
+---------------+-------------------+   +---------------+---------------+
|   Flutter Tablet App (Landscape)  |   |   Fleet Tracking Dashboard    |
|  - Driver Mode & Admin Mode       |   |  - Live Map & Driver Status   |
|  - SQLite (Offline Route & Queue) |   |  - Break & Route Progress     |
|  - Local File Store (Photos)      |   |  - 10m / 20m Live Tracking    |
|  - Background GPS Isolate         |   |  - Embedded in Creator Page   |
+-----------------------------------+   +-------------------------------+
```

### 3.1 Flutter Tablet Application (Android & iPadOS)
- **Role-Based UI in One App**:
  - **Driver Mode**: Assigned Route Days, stop sequence, turn-by-turn external map handoff + geofence arrival detection, "I Have Reached" capture, quantity/weight entry, camera/gallery photos, issue reporting, break management, offline sync indicator.
  - **Admin Mode**: Fleet overview, active driver sessions, live/recent locations, sync health, and remote diagnostics—gated by backend-verified `App Administrator` / Admin role claims.
- **Tablet-First Landscape UX**: Split-pane master-detail layout (stop list / map on left, active stop execution / forms on right) optimized for 10"+ tablets in cab mounts.
- **SQLite Local Database + Outbox Queue**:
  - Stores downloaded Route Days, Route Stops, Sites, Services, Materials, Container Types, and local `Stop_Executions`, `Issues`, `Break_Records`, and `GPS_Points`.
  - Uses an **append-only idempotent Outbox Queue** (`client_event_id` UUID + `offline_batch_id`) so all mutations survive app kills and device restarts.
- **Local Attachment Store**: Photos captured offline are saved in app-private storage (`getApplicationDocumentsDirectory()`) with SHA-256 hash and upload state in SQLite; compressed before upload to Catalyst Stratus.

### 3.2 Zoho Catalyst Backend
- **API Layer (Advanced I/O Node.js Functions)**:
  - Single authenticated API gateway for both the Flutter app and the Fleet Tracking Dashboard.
  - Validates Catalyst user identity and role (`Driver` vs `Admin`) on every request; drivers can only access Route Days where they are assigned via `Route_Day_Assignments`.
- **High-Frequency Telemetry & Latest Location**:
  - Receives batched GPS points from devices, validates/deduplicates by `(device_id, client_point_id)`, writes historical points to `GpsPoints` / `GpsBatches`, and upserts a single row per driver in `DriverLatestLocation` for $O(1)$ dashboard reads.
- **Configuration & Live-Tracking Override**:
  - Stores global/fleet tracking intervals (`moving_interval_sec`, `stationary_interval_sec`, `break_interval_sec`, `normal_upload_interval_sec`, `live_capture_interval_sec`, `live_upload_interval_sec`, retention days) in `TrackingConfig`.
  - Stores dispatcher-triggered 10-minute / 20-minute overrides in `LiveTrackingRequests` (and mirrored in Catalyst Cache for low-latency polling), automatically reverting to normal mode once `expires_at` passes.
- **Creator Synchronization & Mediation**:
  - Pulls assigned Route Days, Route Stops, Sites, Services, and Assignments from Zoho Creator using server-side OAuth 2.0 credentials (never exposing Creator OAuth tokens to mobile clients).
  - Pushes synced `Stop_Executions`, `Issues`, `Route_Days` timestamps/status, `Downtime_Events`, and `Route_Stops` updates back to Zoho Creator idempotently.
- **Retention & Archival**:
  - Scheduled Catalyst Cron job purges or archives expired GPS history and closed session artifacts according to configurable retention policies.

### 3.3 Zoho Creator (Operational Source of Truth)
- Retains all master data (`Customers`, `Sites`, `Services`, `Service_Schedules`, `Routes`, `Employees`, `Vehicles`, `Disposal_Facilities`, `Materials`, `Container_Types`).
- Retains operational execution records (`Route_Days`, `Route_Day_Assignments`, `Route_Stops`, `Stop_Executions`, `Issues`, `Route_Closeouts`, `Scale_Tickets`, `Fuel_Transactions`, `Downtime_Events`).
- Embeds the Catalyst-hosted Fleet Tracking Dashboard inside the `Dispatcher` / `Operations` page via an iframe/widget.

### 3.4 Fleet Tracking Dashboard (Web App)
- Responsive React/TypeScript SPA hosted on Catalyst Web Hosting (or AppSail), authenticated via Catalyst Auth / signed session token.
- Polls Catalyst `/fleet/live` (every 5–10s during active viewing) to render:
  - Driver markers, heading/speed, GPS accuracy, last-seen age, active vehicle.
  - Current tracking mode (`NORMAL` vs `LIVE_OVERRIDE` with countdown timer).
  - Break status (`LUNCH`, `REST`, `FUEL`, `OTHER`, start time, duration).
  - Route Day progress (completed/total stops).
  - One-click **Request 10-Min Live Tracking** / **Request 20-Min Live Tracking** buttons.

---

## 4. Driver Session & Stop Execution Lifecycle

### 4.1 Driver Session Lifecycle
1. **Login**: Driver authenticates via Catalyst Auth (linked to Creator `Employees` record by email/employee mapping). Backend verifies role and returns session + `TrackingConfig`.
2. **Route Sync**: App downloads assigned `Route_Days` (status `Scheduled`/`Dispatched`/`In Progress`) and nested `Route_Stops`, `Sites`, `Services` into SQLite.
3. **Check-In**: Driver taps **Check In** (optionally entering `Odometer_Start` and confirming assigned `Vehicle`).
   - App creates a local `DriverSession` (`ACTIVE`), starts the background GPS foreground service (Android) / background location manager (iPadOS), and queues a `SESSION_CHECKIN` event.
   - Catalyst updates `Route_Days.Status = "In Progress"` and `Started_At` in Creator.
4. **Active Execution & Breaks**:
   - GPS points buffer in SQLite at the active policy interval (`moving`, `stationary`, `break`, or `live_override`).
   - Driver can start a break (`LUNCH`, `REST`, `FUEL`, `OTHER`), capturing start GPS + timestamp. GPS continues at `break_interval_sec`.
   - Driver resumes work, capturing end GPS + timestamp + computed duration.
5. **Check-Out**:
   - Once all stops are `Completed`, `Partially Completed` (or `Completed`/`Deferred`/`Missed` in Creator), driver taps **Check Out** (optionally entering `Odometer_End`).
   - App flushes pending outbox events/GPS points, stops background GPS tracking, marks `DriverSession = COMPLETED`, and updates `Route_Days.Completed_At` / `Status = "Driver Completed"` in Creator.

### 4.2 Stop Execution Lifecycle
1. **Navigate**: Driver selects next stop; app offers deep-link to Google Maps / Apple Maps using `Sites.Latitude`/`Longitude` (or `Collection_Address`). Geofence monitor watches proximity.
2. **I Have Reached**: Driver taps **I Have Reached**.
   - App captures GPS (`lat`, `lng`, `accuracy_m`, `captured_at`), transitions local stop status to `Arrived`, and queues a `Stop_Executions` (`Event_Type = "Start"`) event.
3. **Record Execution**:
   - Driver enters collected container quantity, not-present/left-behind quantities, actual weight/tonnage (`Actual_Weight_LB` / `Actual_Tons`), and notes.
   - Driver captures photos (camera/gallery -> local file store -> compressed JPEG -> Stratus upload queue).
   - Driver logs operational `Issues` (`Contamination`, `Access`, `Not Present`, `Equipment`, `Other`, `Left_Behind`, photo, description).
4. **Complete / Partial / Defer**:
   - Driver marks stop **Completed**, **Partially Completed**, or **Deferred** (with reason/issue).
   - App queues `Stop_Executions` (`Event_Type = "Finish"` / `"Quantity Update"` / `"Issue"` / `"Photo"` / `"Note"`) with `client_event_id` and `offline_batch_id`.

---

## 5. GPS, Live Tracking & Offline Synchronization Architecture

### 5.1 Adaptive GPS Policy Engine (Client-Side)
The Flutter background isolate evaluates state locally (even offline) using the cached `TrackingConfig` + active `LiveTrackingOverride`:
- **If `live_override_expires_at > now`**: Capture at `live_capture_interval_sec` (e.g., 5–10s), upload at `live_upload_interval_sec` (e.g., 10–15s). Automatically expires when `now >= live_override_expires_at`—no server command required to revert.
- **Else if `session_status == ON_BREAK`**: Capture at `break_interval_sec` (e.g., 120–300s), upload at `normal_upload_interval_sec`.
- **Else if `speed_mps >= moving_threshold` (or distance moved > threshold)**: Capture at `moving_interval_sec` (e.g., 15–30s).
- **Else (Stationary)**: Capture at `stationary_interval_sec` (e.g., 60–120s).

### 5.2 Config & Live-Tracking Delivery (Push + Polling Hybrid)
- **Primary**: **Adaptive Config Polling** — every GPS batch upload response (`POST /telemetry/gps-batch`) and heartbeat (`GET /config/sync-state`) returns the current `config_version` and any active `live_override` (`request_id`, `expires_at`, `capture_interval_sec`, `upload_interval_sec`).
- **Secondary (Recommended Enhancement)**: **Silent Push (FCM / APNs)** — when a dispatcher requests 10m/20m live tracking, Catalyst sends a data-only push notification to wake the app/trigger an immediate config pull so live tracking engages in <5 seconds rather than waiting for the next `normal_upload_interval_sec`.

### 5.3 Offline-First Synchronization & Conflict Safety
- **Idempotency**: Every GPS point, break event, stop execution, and issue carries a client-generated UUID (`client_event_id` / `client_point_id`). Catalyst enforces uniqueness/deduplication before writing to Data Store or Creator.
- **Ordered Outbox**: Events are drained in FIFO order per entity (`Session` -> `Stop_Execution` -> `Issue` -> `Photo` -> `GPS Batch`).
- **Route Version Conflicts**: Each downloaded `Route_Day` carries a `route_version` / `modified_time` hash. If dispatch modifies stop sequence or cancels a stop while the driver is offline:
  - Driver's completed stop executions are **never discarded** (append-only `Stop_Executions`).
  - Pending/unstarted stops update cleanly on next delta sync; conflicting status changes are flagged in `SyncAuditLog` for dispatcher review.


---

## Phase 7.3 – 7.6 Architecture Update (2026-12-15)
- **Backend (`od_fleet_api`, `Project-Rainfall` `Development`):** `RouteService` (`src/services/routeService.js`) performs single-request batch enrichment across `All_Routes`, `All_Vehicles`, `All_Services`, `All_Sites`, and `All_Customers` (zero N+1 queries) and resolves `Vehicle.Vehicle_No` (e.g. `"422"`).
- **Mobile (`mobile/`):** `CatalystFleetApiClient` + `OfflineSyncService` + `StopDetailPanel` support enriched route/stop display, GPS-tagged issue creation (`reportIssue` returning `eventId` for `Issues.Stratus_Object_Key` photo linking), durable SQLite outbox (`LocalDatabase` v3), 7-step private Stratus upload, and background GPS profile priority (`STOPPED` > `LIVE_TRACKING` > `BREAK` > `NORMAL`).
