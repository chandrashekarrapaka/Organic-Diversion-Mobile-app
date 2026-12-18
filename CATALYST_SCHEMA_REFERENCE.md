# Zoho Catalyst Schema Reference (Phase 2)

**Project:** `Project-Rainfall` (ID: `179945000000014023`)  
**Organization:** `Developer` (ID: `950513011`)  
**Environment:** `Development`  
**Scope:** All 8 tables created with `table_scope: GLOBAL`.

---

## 1. Table Inventory & Resource IDs

| Table Name | Table ID | Purpose | Unique / Indexed Keys |
|---|---|---|---|
| `DriverSessions` | `179945000000018001` | Driver check-in / check-out shift sessions | `Session_ID` (Unique, Indexed), `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Vehicle_ID`, `Check_In_Time`, `Session_Status` |
| `BreakRecords` | `179945000000020001` | Driver break periods (`LUNCH`, `REST`, `FUEL`, `OTHER`) | `Break_ID` (Unique, Indexed), `Session_ID`, `Driver_ID`, `Route_Day_ID`, `Break_Type`, `Break_Start_Time`, `Break_Status` |
| `DriverLocationBatches` | `179945000000021001` | Compact batched GPS arrays (`Location_Points_JSON`) | `Batch_ID` (Unique, Indexed), `Session_ID`, `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Batch_Start_Time`, `Upload_Time`, `Processing_Status` |
| `DriverLatestLocation` | `179945000000022001` | Single-row-per-driver latest telemetry for $O(1)$ dashboard reads | `Driver_ID` (Unique, Indexed), `Session_ID`, `Device_ID`, `Route_Day_ID`, `Vehicle_ID`, `Location_Timestamp`, `Driver_Status`, `Tracking_Profile`, `Connectivity_Status` |
| `DeviceRegistrations` | `179945000000023001` | Tablet registration & push token registry | `Device_ID` (Unique, Indexed), `Driver_ID`, `Device_Platform`, `Registration_Status`, `Last_Seen` |
| `TrackingConfig` | `179945000000024001` | Versioned GPS capture, upload & retention policies | `Config_ID` (Unique, Indexed), `Profile_Name`, `Config_Version`, `Is_Active`, `Effective_From` |
| `LiveTrackingRequests` | `179945000000014049` | Dispatcher 10-min / 20-min live tracking overrides | `Request_ID` (Unique, Indexed), `Driver_ID`, `Request_Time`, `Expiry_Time`, `Request_Status` |
| `DriverSyncEvents` | `179945000000025001` | Idempotent offline event outbox & Creator sync audit | `Event_ID` (Unique, Indexed), `Driver_ID`, `Device_ID`, `Session_ID`, `Route_Day_ID`, `Event_Type`, `Server_Timestamp`, `Processing_Status`, `Related_Record_ID` |

---

## 2. Observed Catalyst Data Store Constraints & Adaptations

1. **System Columns:** Every table automatically includes `ROWID` (bigint PK), `CREATORID`, `CREATEDTIME`, and `MODIFIEDTIME`. Explicit UTC `Created_Time` / `Modified_Time` / `Server_Updated_Time` `datetime` columns were added where required by application contracts.
2. **`double` Precision Limit (Resolved in Phase 3):** Catalyst Data Store caps `double` columns at **`decimal_digits: 4`** (even when `7` is requested). In Phase 3, `Latitude_Precise` (`179945000000021379`, `varchar(30)`) and `Longitude_Precise` (`179945000000021380`, `varchar(30)`) were added to `DriverLatestLocation` to preserve full-precision coordinate strings alongside the numeric `double` fields, and `DriverLocationBatches.Location_Points_JSON` (`text`) preserves full 6–7+ decimal precision.
3. **`text` Column Indexing:** Catalyst `text` columns (`Location_Points_JSON`, `Notes`, `Push_Token`, `Failure_Reason`, `Error_Details`) do not support `is_unique` or `search_index_enabled`.
4. **ZCQL `JOIN` Behavior:** ZCQL `INNER JOIN` requires formal Catalyst `foreign key` (`ROWID`) columns and fails on logical `varchar` keys (`Session_ID`). Querying `DriverSessions` and `BreakRecords` via indexed `WHERE Session_ID = '...'` avoids `ROWID` coupling during offline batch sync.
5. **ZCQL Row Limit:** `SELECT` queries return at most **300 rows** and **30 columns**; all history queries must use `LIMIT offset, count`.

---

## 3. Initial `TrackingConfig` Records (Verified)

| `ROWID` | `Config_ID` | `Profile_Name` | `Config_Version` | `Moving` | `Stationary` | `Break` | `Normal Upload` | `Disp. Refresh` | `Live Capture` | `Live Upload` | `Max Live (m)` | `Geofence (m)` | `Accuracy (m)` | `Raw Ret (d)` | `Agg Ret (d)` | `Is_Active` |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `179945000000024384` | `CFG-NORMAL-V1` | `NORMAL` | `1` | `30s` | `120s` | `300s` | `300s` | `30s` | `10s` | `30s` | `20` | `100` | `50` | `30` | `180` | `true` |
| `179945000000024385` | `CFG-BREAK-V1` | `BREAK` | `1` | `300s` | `300s` | `300s` | `300s` | `30s` | `10s` | `30s` | `20` | `100` | `50` | `30` | `180` | `true` |
| `179945000000024386` | `CFG-LIVE_TRACKING-V1` | `LIVE_TRACKING` | `1` | `10s` | `10s` | `10s` | `30s` | `10s` | `10s` | `30s` | `20` | `100` | `50` | `30` | `180` | `true` |

---

## 4. `Location_Points_JSON` Compact Schema

Stored inside `DriverLocationBatches.Location_Points_JSON` (`text`) to avoid creating one Catalyst row per GPS coordinate:
```json
[
  {"lat": 40.089123, "lng": -75.149211, "ts": "2026-12-08T15:50:00Z", "acc": 6.5, "spd": 11.2, "hdg": 90.0}
]
```
