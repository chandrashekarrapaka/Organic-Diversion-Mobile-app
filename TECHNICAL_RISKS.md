# Technical Risks & Architectural Decisions (Phase 1)

**Date:** 2026-12-08

---

## 1. Platform & Background GPS Risks

| Risk | Severity | Details & Findings | Mitigation |
|---|---|---|---|
| **Wi-Fi-Only iPads Lack GPS Chips** | **Critical** | Standard Wi-Fi-only iPads do not include GNSS/GPS hardware and rely on Wi-Fi triangulation, which fails on collection routes away from known routers. | Mandate **Wi-Fi + Cellular** iPad models (or Android tablets with dedicated GNSS) for field drivers; check hardware capability during `/devices/register` and warn if unavailable. |
| **Android 14+ Foreground Service & Doze** | **High** | Android 14+ (API 34+) kills background location unless a Foreground Service with `foregroundServiceType="location"`, `FOREGROUND_SERVICE_LOCATION`, and a persistent notification is active. OEM battery savers (Samsung/Xiaomi) can still throttle. | Implement a dedicated Foreground Service (`flutter_background_service` or `flutter_background_geolocation`), request `ACCESS_FINE_LOCATION` then `ACCESS_BACKGROUND_LOCATION`, and prompt drivers to exempt the app from battery optimization. |
| **iPadOS Background Throttling** | **High** | iPadOS suspends arbitrary background timers. Continuous location requires `UIBackgroundModes: location` + `NSLocationAlwaysAndWhenInUseUsageDescription` + `allowsBackgroundLocationUpdates = true`. | Use native CoreLocation `distanceFilter` + `pausesLocationUpdatesAutomatically = false` during active `DriverSession`, and stop updates cleanly on Check-Out. |
| **App Store / Play Store Review** | **Medium** | Both stores reject background location apps without clear user-facing justification and prominent disclosure. | Include prominent in-app disclosure before requesting "Always" / background location, and document fleet-tracking necessity in store review notes. |

---

## 2. Offline Synchronization & Conflict Risks

| Risk | Severity | Details & Findings | Mitigation |
|---|---|---|---|
| **Duplicate Events on Flaky Networks** | **High** | Cellular drops mid-upload can cause the tablet to retry an already-processed batch. | Every GPS point (`client_point_id`), break (`client_break_id`), and stop event (`client_event_id`) uses a client-generated UUID v4. Catalyst deduplicates via `SyncOutboxAudit` / unique keys before writing to Creator. |
| **Route Version Changes While Offline** | **Medium** | Dispatcher may reorder, add, or cancel stops in Creator while a driver is offline. | `Route_Day` carries a `route_version` hash. Completed/started local stop executions are **never overwritten**; only unstarted stops update on delta sync, and conflicts are logged in `SyncOutboxAudit`. |
| **Large Photo Payloads Blocking Queue** | **Medium** | Uncompressed tablet photos (5–12 MB each) can stall cellular uploads and block GPS/stop sync. | Separate the **Telemetry/Events Outbox** from the **Media Upload Queue**. Compress photos on-device (max 1600px, ~300–500 KB JPEG) and upload directly to Catalyst Stratus via signed URLs. |
| **Data Loss on App Crash / Reboot** | **High** | In-memory queues are lost if the OS kills the app or the tablet reboots. | Persist all route data, GPS points, breaks, and outbox events immediately to **SQLite** with WAL mode enabled; register Android `BOOT_COMPLETED` / iOS state restoration to resume active sessions. |

---

## 3. Zoho Catalyst & Zoho Creator Quotas & Scalability

| Risk | Severity | Verified Constraint | Mitigation & Sizing |
|---|---|---|---|
| **Zoho Creator API v2.1 Rate Limits** | **High** | **50 requests/min/user** (REST) and **250–1,000 Developer API calls/user/day** depending on Zoho Creator plan (Standard: 250, Professional: 500, Enterprise/Zoho One: 1,000). | **Never** send GPS points or frequent polling to Creator. Buffer all telemetry in Catalyst; batch-sync only state transitions (`Route_Days`, `Route_Stops`, `Stop_Executions`, `Issues`) from Catalyst to Creator. |
| **Catalyst ZCQL Query & JOIN Limits** | **Medium** | ZCQL `SELECT` returns a **maximum of 300 rows and 30 columns** per query, and `INNER JOIN` requires formal Catalyst `foreign key` (`ROWID`) columns (fails on `varchar` logical keys like `Session_ID`). | Maintain `DriverLatestLocation` (1 row per driver) so the dashboard reads all active drivers in **1 query** (<300 drivers). Paginate `DriverLocationBatches` with `LIMIT` / `OFFSET`, and query related tables via indexed `WHERE Session_ID = '...'` lookups. |
| **Catalyst `double` 4-Decimal Cap** | **Low** | Observed in Phase 2: Catalyst Data Store caps `double` columns at `decimal_digits: 4` (~11 m precision). | **Resolved in Phase 3:** Added `Latitude_Precise` / `Longitude_Precise` (`varchar(30)`) on `DriverLatestLocation` for full-precision strings, plus full-precision JSON inside `DriverLocationBatches.Location_Points_JSON` and 8-decimal `DECIMAL` on Creator `Stop_Executions`. |
| **Catalyst CLI & Stratus First-Time Init** | **Medium** | Catalyst MCP does not expose `Create_Function`; deploying `od_fleet_api` requires `catalyst login` + `catalyst deploy`. Stratus bucket creation via API returns `OPERATION_NOT_ALLOWED` until Stratus is opened once in an authenticated browser session. | Documented exact setup steps in `CREATOR_OAUTH_SETUP.md`; backend code and tests are complete and ready to deploy once logged in. |
| **GPS Storage Growth** | **Medium** | Example: 25 drivers × 10 hr shift × 1 point/20s = 1,800 pts/driver/day = **45,000 rows/day** (~1.35M rows/month). | Enforce configurable `gps_retention_days` (e.g., 30–90 days) via a daily Catalyst Cron job that purges or archives expired `GpsPoints` to Stratus cold JSON/CSV. |
| **Creator Report Column Visibility** | **Medium** | Observed in Phase 1: `ZohoCreator_getCreatorRecords` omits fields not present on the report layout (e.g., `Route` lookup on `All_Route_Days`). | Catalyst should use `ZohoCreator_getRecordByID` for full record hydration or use dedicated API-only Creator reports exposing all required fields. |

---

## 4. Security, Hosting & Dashboard Embedding Risks

| Risk | Severity | Details & Findings | Mitigation |
|---|---|---|---|
| **Embedding Dashboard in Creator** | **High** | Browsers block third-party cookies and cross-origin iframes if `X-Frame-Options` or `Content-Security-Policy: frame-ancestors` is misconfigured. | Configure Catalyst Web Hosting response headers to allow framing by Zoho Creator domains, and pass an explicit Catalyst Auth / signed token rather than relying on third-party cookies. |
| **Client-Side Role Spoofing** | **High** | Driver and Admin experiences live in one Flutter app; UI-only hiding is insecure. | Validate `DriverIdentityMap.role` server-side in every Catalyst Advanced I/O function; return `403 Forbidden` for any `/fleet/*` or `/admin/*` call from a `DRIVER` token. |
| **Creator OAuth Token Exposure** | **Critical** | Exposing Creator OAuth tokens in the Flutter binary would allow full Creator access. | Keep Creator OAuth refresh tokens strictly inside Catalyst server-side Environment Variables/Secrets. |
| **Live Tracking Trigger Latency** | **Medium** | Polling-only config checks wait up to `normal_upload_interval_sec` (e.g., 60–120s) to engage 10m/20m live tracking. | Use a **hybrid approach**: return `live_override` in every `/telemetry/gps-batch` response + send a lightweight **FCM/APNs silent push** on dispatcher request to trigger immediate config fetch. |
