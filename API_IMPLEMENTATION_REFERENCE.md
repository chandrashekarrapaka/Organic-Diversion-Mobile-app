# Catalyst Backend API Implementation Reference (Phase 3)

**Catalyst Project:** `Project-Rainfall` (`179945000000014023`, `Development`)  
**Function Name:** `od_fleet_api` (`advancedio`, `node20`) — **Pending Deployment** (blocked on `catalyst login`)  
**Authentication:** Zoho Catalyst Embedded Auth (`embedded_auth: true`, `public_signup: false`)

---

## 0. User Provisioning & Auth Mapping

- **Admin / Dispatcher Provisioning:** Add the user in **Catalyst Console → Authentication → Users** with role `App Administrator` (or add their email to `ADMIN_EMAILS` env var). Public signup remains disabled (`public_signup: false`).
- **Driver Provisioning:**
  1. Add the driver in **Catalyst Console → Authentication → Users** with role `App User`.
  2. In Zoho Creator `Employees`, set `Driver_Login_Email` to match the Catalyst user's email, set `Mobile_App_Enabled = true`, and `Driver_Active_Status = "Active"`.
  3. On login, `auth.js` maps the Catalyst user's email to Creator `Employees.Driver_Login_Email`; disabled (`Mobile_App_Enabled != true`) or `Inactive`/`Suspended` drivers are rejected with `403 FORBIDDEN`.
- **Store Binding:** `index.js` initializes `CatalystStore(req.catalystApp)` per request and never falls back to `MemoryCatalystStore` (which exists only in `test/`).

---

## 1. Backend Project Structure

```text
backend/
├── catalyst.json
└── functions/
    └── od_fleet_api/
        ├── catalyst-config.json
        ├── package.json
        ├── index.js
        ├── src/
        │   ├── app.js
        │   ├── config/env.js
        │   ├── shared/{errors.js, response.js, time.js, geo.js, validation.js}
        │   ├── middleware/{auth.js, authorize.js, errorHandler.js}
        │   ├── repositories/{catalystStore.js, creatorClient.js}
        │   ├── services/
        │   │   ├── deviceService.js
        │   │   ├── trackingConfigService.js
        │   │   ├── sessionService.js
        │   │   ├── breakService.js
        │   │   ├── liveTrackingService.js
        │   │   ├── locationService.js
        │   │   ├── syncService.js
        │   │   └── attachmentService.js
        │   └── routes/
        │       ├── authRoutes.js
        │       ├── deviceRoutes.js
        │       ├── sessionRoutes.js
        │       ├── breakRoutes.js
        │       ├── locationRoutes.js
        │       ├── configRoutes.js
        │       ├── liveTrackingRoutes.js
        │       ├── syncRoutes.js
        │       └── attachmentRoutes.js
        └── test/
            ├── helpers/{memoryStore.js, mockCreator.js}
            └── api.test.js
```

---

## 2. Implemented Endpoints (`/api/v1/*`)

All `/api/v1/*` routes require Catalyst Authentication (`401 UNAUTHORIZED` if missing/invalid). Drivers are restricted to their own `driverId` (`403 FORBIDDEN` on cross-driver access). Admin/Dispatcher endpoints enforce `req.auth.role === 'ADMIN'`.

| Domain | Method & Path | Auth Role | Key Behavior |
|---|---|---|---|
| **Health** | `GET /health` | Public | Returns service & OAuth config status (zero secrets) |
| **Profile** | `GET /api/v1/me` | Driver, Admin | Resolves Catalyst user ↔ Creator `Employees`, returns active `TrackingConfig` |
| **Devices** | `POST /api/v1/devices/register` | Driver, Admin | Registers/updates Android or iPadOS tablet (`DeviceRegistrations`) |
| **Devices** | `GET /api/v1/devices/:deviceId` | Driver, Admin | Retrieves owned device registration |
| **Devices** | `PATCH /api/v1/devices/:deviceId/heartbeat` | Driver, Admin | Updates `App_Version`, `Push_Token`, `Last_Seen` |
| **Devices** | `POST /api/v1/devices/:deviceId/deactivate` | Driver, Admin | Sets `Registration_Status = DEACTIVATED` |
| **Sessions** | `POST /api/v1/sessions/check-in` | Driver | Validates device, Creator `Route_Days` & `Route_Day_Assignments`, active session guard |
| **Sessions** | `POST /api/v1/sessions/check-out` | Driver | Captures checkout timestamp/coords, marks `COMPLETED` |
| **Sessions** | `GET /api/v1/sessions/active` | Driver, Admin | Returns current `ACTIVE` or `ON_BREAK` session |
| **Sessions** | `GET /api/v1/sessions/history` | Driver, Admin | Paginated (`offset`, `limit <= 300`) session history |
| **Sessions** | `GET /api/v1/sessions/:sessionId` | Driver, Admin | Returns session details (owner/admin only) |
| **Breaks** | `POST /api/v1/breaks/start` | Driver | Types: `LUNCH`, `REST`, `FUEL`, `MAINTENANCE`, `OTHER`; prevents overlaps; sets `BREAK` profile |
| **Breaks** | `POST /api/v1/breaks/end` | Driver | Computes `Duration_Seconds` on server; restores `NORMAL` profile |
| **Breaks** | `GET /api/v1/breaks/active` | Driver, Admin | Returns active break for `session_id` |
| **Breaks** | `GET /api/v1/breaks/history` | Driver, Admin | Paginated break history (`offset`, `limit <= 300`) |
| **GPS** | `POST /api/v1/telemetry/gps-batch` | Driver | Validates 1–500 points, deduplicates `Batch_ID`, stores `Location_Points_JSON`, upserts `DriverLatestLocation` with `Latitude_Precise`/`Longitude_Precise` only if newer |
| **GPS** | `POST /api/v1/telemetry/heartbeat` | Driver | Updates `Last_Heartbeat` & `Connectivity_Status`, returns pending live request |
| **GPS** | `GET /api/v1/telemetry/latest` | Driver, Admin | Returns latest location with full-precision coordinates |
| **GPS** | `GET /api/v1/telemetry/history` | Driver, Admin | Paginated `DriverLocationBatches` (`session_id`, `from`, `to`, `offset`, `limit <= 300`) |
| **Fleet** | `GET /api/v1/fleet/live` | Admin | Returns all `DriverLatestLocation` rows (<=300) for dashboard |
| **Config** | `GET /api/v1/config/tracking` | Driver, Admin | Returns active `NORMAL`, `BREAK`, `LIVE_TRACKING` configs |
| **Config** | `PUT /api/v1/admin/tracking-config/:profileName` | Admin | Increments `Config_Version`, deactivates prior active row, inserts new active version |
| **Live** | `POST /api/v1/admin/live-tracking-requests` | Admin | Creates 10m or 20m request (`Requested`) |
| **Live** | `GET /api/v1/live-tracking/pending` | Driver, Admin | Auto-expires stale requests; returns active/pending request |
| **Live** | `POST /api/v1/live-tracking/:requestId/acknowledge` | Driver | Transitions `Requested` → `Acknowledged` |
| **Live** | `POST /api/v1/live-tracking/:requestId/activate` | Driver | Transitions → `Active`, sets `Tracking_Profile = LIVE_TRACKING` |
| **Live** | `POST /api/v1/live-tracking/:requestId/complete` | Driver | Transitions → `Completed`/`Failed`, reverts profile to `NORMAL`/`BREAK` |
| **Sync** | `POST /api/v1/sync/events` | Driver | Idempotent `DriverSyncEvents` → Creator (`STOP_ARRIVAL`, `STOP_COMPLETE`, `STOP_PARTIAL`, `ISSUE_CREATE`, `ROUTE_STATUS_UPDATE`) |
| **Sync** | `POST /api/v1/sync/events/:eventId/retry` | Driver | Bounded retry (max 3) for `FAILED` events |
| **Sync** | `GET /api/v1/sync/events/:eventId` | Driver, Admin | Retrieves sync event status & `Related_Record_ID` |
| **Media** | `POST /api/v1/attachments/prepare-upload` | Driver | Validates MIME (`image/jpeg`, `image/png`, `image/webp`) & size (<=10 MB); requires Stratus bucket initialization |


---

## Phase 7.3 – 7.4 Contract Updates (2026-12-15)
- **`GET /api/v1/routes/assigned`:** Deployed and live-verified (`200`). Returns `route_day_id`, `route_id`, `route_number`, `route_no`, `route_name`, `service_date`, `vehicle_id`, `vehicle_number`, `vehicle_no`, `helper_name`, `route_status`, `route_version`, and `stops[]` (each with `stop_id`, `sequence_no`, `customer_name`, `site_name`, `address`, `site_latitude`, `site_longitude`, `material`, `service_type`, `container_summary`, `planned_quantity`, `status`, `driver_instructions`, `gate_instructions`, `actual_quantity`, `not_present_quantity`, `left_behind_quantity`, `driver_notes`).
- **`POST /api/v1/sync/events` (`ISSUE_CREATE`):** Accepts `latitude`, `longitude`, `accuracy`, and `session_id` alongside `route_stop_id`, `issue_type`, `description`, and `left_behind`, returning `event_id` for `Issues.Stratus_Object_Key` attachment linking via `POST /api/v1/attachments/complete`.
