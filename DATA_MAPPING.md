# Data Mapping: Zoho Creator ↔ Zoho Catalyst ↔ Mobile SQLite (Phase 1)

**Date:** 2026-12-08  
**Verified Source:** Zoho Creator App `Organic Diversion` (`organic-diversion` in workspace `organicdiversionllc`, `development` environment) via `ZohoODCreator` MCP.

---

## 1. Confirmed Zoho Creator Operational Data Chain

```
Customers
  └── Sites (lookup: Customer, Customer_Number)
        └── Services (lookup: Site, SiteName, Customer_NO, Material, Container_Types)
              ├── Service_Schedules (lookup: Service)
              └── Service_Route_Assignments (lookup: Service, Route)
                    └── Routes (Default_Vehicle -> Vehicles, Default_Driver -> Employees, Default_Helper -> Employees, Default_Disposal_Facility -> Disposal_Facilities)
                          └── Route_Days (lookup: Route)
                                ├── Route_Day_Assignments (lookup: Route_Day, Employee, Vehicle; Assignment_Role: Driver|Helper)
                                ├── Route_Stops (lookup: Route_Day, Service)
                                │     ├── Stop_Executions (lookup: Route_Stop)
                                │     └── Issues (lookup: Route_Stop)
                                ├── Downtime_Events (lookup: Route_Day, Employee)
                                ├── Scale_Tickets (lookup: Route_Day, Facility, Vehicle)
                                ├── Fuel_Transactions (lookup: Route_Day, Vehicle)
                                └── Route_Closeouts (lookup: Route_Day)
```

### How Driver & Vehicle Associate with a Route Day (Confirmed)
1. **Template Defaults (`Routes`)**: `Routes.Default_Driver` (`Employees`), `Routes.Default_Helper` (`Employees`), and `Routes.Default_Vehicle` (`Vehicles`) define the default crew and truck for a route template.
2. **Actual Daily Assignment (`Route_Day_Assignments`)**: A `Route_Day` does **not** have a direct `Driver` or `Vehicle` lookup on `Route_Days` itself. Instead, `Route_Day_Assignments` is the junction form linking:
   - `Route_Day` (mandatory lookup → `Route_Days`)
   - `Employee` (mandatory lookup → `Employees`)
   - `Vehicle` (optional lookup → `Vehicles`)
   - `Assignment_Role` (mandatory dropdown: `Driver`, `Helper`)
   - `Assigned_From`, `Assigned_To` (`DATE_TIME`), `Status` (`Active`, `Reassigned`, `Cancelled`)
   - *Verified in live dev records*: e.g. Route Day `5002620000000061004` has two active `Route_Day_Assignments`—one `Driver` (`DEMO Driver 327`) and one `Helper` (`DEMO Helper 328`), both linked to `Vehicle` `DEMO-TRUCK-327`.

---

## 2. Verified Zoho Creator Forms & Field Link Names

### 2.1 `Customers`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Customer_No`, `Customer_Name` | `SINGLE_LINE` | No | |
| `Customer_Status` | `DROP_DOWN` | No | `Prospect`, `Active`, `Suspended`, `Inactive`, `Cancelled` |
| `Phone`, `Email`, `Address` | `PHONE_NUMBER`, `EMAIL`, `ADDRESS` | No | `Address` has `capture_geo_coordinates: true` |
| `Default_Billing_Account` | `SINGLE_SELECT_LOOKUP` | No | → `Billing_Accounts` |
| `Customer_Segment`, `Business_Type` | `SINGLE_SELECT_LOOKUP` | No | → `Customer_Segments`, `Business_Types` |

### 2.2 `Sites`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Site_No`, `Site_Name`, `Site_Store_ID` | `SINGLE_LINE` | No | |
| `Site_Status` | `DROP_DOWN` | No | `Active`, `Suspended`, `Inactive`, `Cancelled` |
| `Customer`, `Customer_Number` | `SINGLE_SELECT_LOOKUP` | No | → `Customers` |
| `Collection_Address`, `Site_Address` | `ADDRESS` | No | Both have `capture_geo_coordinates: true`; subfields include `latitude`, `longitude` |
| `Latitude`, `Longitude` | `DECIMAL` (8 dec) | No | Explicit decimal coordinates |
| `Gate_Instructions`, `Access_Notes`, `Container_Location_Instructions`, `Notes` | `MULTI_LINE` | No | Critical driver instructions |
| `Site_Contacts` | `SUBFORM` | No | Links to `Contacts`, `Site_Role`, `Is_Primary_Contact` |

### 2.3 `Services`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Service_Code`, `Service_Description`, `Service_Type`, `Pick_Up_Frequency` | `SINGLE_LINE` | No | |
| `Site` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Sites` |
| `SiteName`, `Customer_NO` | `SINGLE_SELECT_LOOKUP` | No | → `Sites`, `Customers` |
| `Status` | `DROP_DOWN` | No | `Draft`, `Active`, `Suspended`, `Cancelled`, `Expired` |
| `Material`, `Container_Types` | `SINGLE_SELECT_LOOKUP` | No | → `Materials`, `Container_Types` |
| `Driver_Notes`, `Driver_Instructions` | `MULTI_LINE` | No | |
| `Container_Size`, `Container_Qty` | `NUMBER` | No | |
| `Agreed_Weight_LB_Per_Container`, `Container_Weight`, `Planned_Quantity` | `DECIMAL` | No | |
| `Billable`, `Routable` | `DECISION_BOX` | No | |

### 2.4 `Service_Schedules` & `Service_Route_Assignments`
- **`Service_Schedules`**: `Service` (mandatory lookup → `Services`), `Frequency` (mandatory: `Daily`, `Weekly`, `Biweekly`, `Monthly`, `On Demand`), `Day_Pattern` (`MULTI_SELECT_LIST` Mon–Sun), `Effective_From` (mandatory `DATE`), `Effective_To` (`DATE`), `Exception_Calendar` (`MULTI_LINE`), `Status` (`Active`, `Inactive`, `Expired`).
- **`Service_Route_Assignments`**: `Service` (mandatory lookup → `Services`), `Route` (mandatory lookup → `Routes`), `Effective_From` (mandatory `DATE`), `Effective_To` (`DATE`), `Status` (`Active`, `Inactive`, `Expired`).

### 2.5 `Routes`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Route_No` (unique), `Route_Name` | `SINGLE_LINE` | **Yes** | |
| `Route_Type`, `Start_Location` | `SINGLE_LINE` | No | |
| `Target_Duration_Minutes`, `Average_Call_Time_Minutes` | `NUMBER` | No | |
| `Status` | `DROP_DOWN` | No | `Active`, `Inactive` |
| `Default_Vehicle` | `SINGLE_SELECT_LOOKUP` | No | → `Vehicles` |
| `Default_Driver`, `Default_Helper` | `SINGLE_SELECT_LOOKUP` | No | → `Employees` |
| `Default_Disposal_Facility`, `Material` | `SINGLE_SELECT_LOOKUP` | No | → `Disposal_Facilities`, `Materials` |
| `Route_Template_Stops` | `SUBFORM` | No | `Service` (mandatory), `Sequence_No`, `Planned_Container_Quantity`, `Preferred_Start_Time`, `Preferred_End_Time`, `Route_Notes` |

### 2.6 `Route_Days`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Service_Date` | `DATE` | **Yes** | |
| `Status` | `DROP_DOWN` | **Yes** | `Draft`, `Scheduled`, `Dispatched`, `In Progress`, `Driver Completed`, `Office Closed`, `Reopened` |
| `Route` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Routes` |
| `Scheduled_At`, `Downloaded_At`, `Started_At`, `Completed_At`, `Closed_At` | `DATE_TIME` | No | Lifecycle timestamps |
| `Odometer_Start`, `Odometer_End`, `Distance_Miles`, `Expected_Tons`, `Actual_Tons` | `DECIMAL` | No | |
| `Tonnage_Source` | `DROP_DOWN` | No | `Scale Ticket`, `Calculated - No Ticket`, `Other` |
| `Closeout_Notes` | `MULTI_LINE` | No | |

### 2.7 `Route_Day_Assignments`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Assignment_Role` | `DROP_DOWN` | **Yes** | `Driver`, `Helper` |
| `Route_Day` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Route_Days` |
| `Employee` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Employees` |
| `Vehicle` | `SINGLE_SELECT_LOOKUP` | No | → `Vehicles` |
| `Assigned_From`, `Assigned_To` | `DATE_TIME` | No | |
| `Status` | `DROP_DOWN` | No | `Active`, `Reassigned`, `Cancelled` |

### 2.8 `Route_Stops`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Sequence_No` | `NUMBER` | **Yes** | |
| `Status` | `DROP_DOWN` | **Yes** | `Planned`, `Assigned`, `En Route`, `Arrived`, `Started`, `Completed`, `Missed`, `Deferred`, `Cancelled` |
| `Route_Day` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Route_Days` |
| `Service` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Services` |
| `Planned_Container_Quantity`, `Not_Present_Quantity`, `Left_Behind_Quantity` | `NUMBER` | No | |
| `Actual_Container_Quantity` | `NUMBER` (formula) | No | Formula-computed in Creator |
| `Effective_Weight_LB_Per_Container_Snapshot` | `DECIMAL` (formula) | No | Formula-computed in Creator |
| `Start_Time`, `End_Time` | `DATE_TIME` | No | |
| `Driver_Notes` | `MULTI_LINE` | No | |

### 2.9 `Stop_Executions`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Event_Type` | `DROP_DOWN` | **Yes** | `Start`, `Finish`, `Quantity Update`, `Issue`, `Photo`, `Note` |
| `Event_Time` | `DATE_TIME` | **Yes** | |
| `Route_Stop` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Route_Stops` |
| `Recorded_By`, `Device_ID`, `Offline_Batch_ID` | `SINGLE_LINE` | No | |
| `Sync_Status` | `DROP_DOWN` | No | `Pending`, `Synced`, `Failed` |

### 2.10 `Issues`
| Field Link Name | Type | Mandatory | Notes / Choices |
|---|---|---|---|
| `Issue_Type` | `DROP_DOWN` | **Yes** | `Contamination`, `Access`, `Not Present`, `Equipment`, `Other` |
| `Description` | `MULTI_LINE` | **Yes** | |
| `Route_Stop` | `SINGLE_SELECT_LOOKUP` | **Yes** | → `Route_Stops` |
| `Left_Behind` | `DECISION_BOX` | No | |
| `Photo` | `IMAGE` | No | Camera/gallery enabled |
| `Resolution_Status` | `DROP_DOWN` | No | `Open`, `In Progress`, `Resolved`, `Closed` |
| `Notification_Status` | `DROP_DOWN` | No | `Not Required`, `Draft`, `Pending Approval`, `Sent`, `Failed` |
| `Resolved_By`, `Resolved_Date`, `Resolution_Notes` | `SINGLE_LINE`, `DATE_TIME`, `MULTI_LINE` | No | |

### 2.11 `Employees`, `Vehicles`, `Downtime_Events`, `Route_Closeouts`
- **`Employees`**: `Employee_No` (mandatory, unique), `Employee_Name` (mandatory), `Phone`, `Hire_Date`, `Hourly_Rate`, `Payroll_Category`, `CDL_Holder`, `License_Expiry`, `Medical_Card_Expiry`, `Status` (`Active`, `Inactive`, `Leave`).
- **`Vehicles`**: `Vehicle_No` (mandatory, unique), `Vehicle_Type`, `Registration_Number` (unique), `Capacity`, `Status` (`Active`, `Inactive`, `Maintenance`), `Registration_Expiry`, `Inspection_Due`, `Emissions_Due`, `Preventive_Maintenance_Due`, `Default_Facility` (→ `Disposal_Facilities`).
- **`Downtime_Events`**: `Reason` (`Breakdown`, `Traffic`, `Weather`, `Safety`, `Other`), `Start_Time`, `End_Time`, `Approval_Status` (`Pending`, `Approved`, `Rejected`), `Notes`, `Route_Day` (mandatory), `Employee` (mandatory).
- **`Route_Closeouts`**: `Route_Day` (mandatory), `Reviewed_By`, `Reviewed_At`, `Exceptions_Resolved`, `Scale_Tickets_Verified`, `Fuel_Verified`, `Odometer_Verified`, `Bill_Of_Lading_Verified`, `Billing_Release_Status` (`Not Released`, `Released`, `Held`), `Reopened_Reason`, `Closeout_Notes`.

---

## 3. Creator Schema Status (Updated in Phase 2)

Phase 2 resolved the core Creator schema gaps in the **`development`** environment (see [CREATOR_SCHEMA_CHANGES.md](CREATOR_SCHEMA_CHANGES.md) for full details):

| Gap Area | Phase 2 Resolution in Creator (`development`) |
|---|---|
| **Driver Authentication Link** | Added `Driver_Login_Email` (`EMAIL`), `Zoho_User_ID` (`SINGLE_LINE`), `Mobile_App_Enabled` (`DECISION_BOX`), and `Driver_Active_Status` (`Active`/`Inactive`/`Suspended`) to `Employees`. |
| **Stop Arrival / Reach GPS & Weight** | Added `Client_Event_ID`, `Latitude` (8 dec), `Longitude` (8 dec), `GPS_Accuracy_Meters`, `Arrival_Timestamp`, `Completion_Timestamp`, `Actual_Weight_LB`, `Actual_Container_Quantity`, and `Driver_Notes` to `Stop_Executions`. |
| **Partially Completed Stop Status** | Added `Partially Completed` to `Route_Stops.Status` choices. |
| **Issue Idempotency & Attribution** | Added `Client_Event_ID` and `Reported_By` to `Issues`. |
| **Telemetry & Session Entities** | Implemented in Catalyst Data Store (`DriverSessions`, `BreakRecords`, `DriverLocationBatches`, `DriverLatestLocation`, `DeviceRegistrations`, `TrackingConfig`, `LiveTrackingRequests`, `DriverSyncEvents`). |

---

## 4. Implemented Zoho Catalyst Data Store Schema (`Project-Rainfall` Development)

See [CATALYST_SCHEMA_REFERENCE.md](CATALYST_SCHEMA_REFERENCE.md) for table IDs, column types, and constraints.

| Catalyst Table | Table ID | Purpose | Key Columns |
|---|---|---|---|
| `DriverSessions` | `179945000000018001` | Check-in / Check-out sessions | `Session_ID` (unique), `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Vehicle_ID`, `Check_In_Time`, `Check_Out_Time`, `Check_In_Latitude`, `Check_In_Longitude`, `Check_Out_Latitude`, `Check_Out_Longitude`, `Session_Status` |
| `BreakRecords` | `179945000000020001` | Driver break periods | `Break_ID` (unique), `Session_ID`, `Driver_ID`, `Route_Day_ID`, `Break_Type`, `Break_Start_Time`, `Break_End_Time`, `Start_Latitude`, `Start_Longitude`, `End_Latitude`, `End_Longitude`, `Duration_Seconds`, `Break_Status`, `Notes` |
| `DriverLocationBatches` | `179945000000021001` | Compact batched GPS history (`Location_Points_JSON`) | `Batch_ID` (unique), `Session_ID`, `Driver_ID`, `Device_ID`, `Route_Day_ID`, `Batch_Start_Time`, `Batch_End_Time`, `Point_Count`, `Location_Points_JSON`, `Upload_Time`, `Processing_Status` |
| `DriverLatestLocation` | `179945000000022001` | 1 row per driver for $O(1)$ dashboard reads | `Driver_ID` (unique), `Session_ID`, `Device_ID`, `Route_Day_ID`, `Vehicle_ID`, `Latitude`, `Longitude`, `Latitude_Precise`, `Longitude_Precise`, `Accuracy`, `Speed`, `Heading`, `Location_Timestamp`, `Server_Updated_Time`, `Driver_Status`, `Tracking_Profile`, `Last_Heartbeat`, `Connectivity_Status` |
| `DeviceRegistrations` | `179945000000023001` | Registered tablets & push tokens | `Device_ID` (unique), `Driver_ID`, `Device_Platform`, `Device_Model`, `App_Version`, `Push_Token`, `Registration_Status`, `Last_Seen`, `Registered_Time` |
| `TrackingConfig` | `179945000000024001` | Versioned GPS & retention policies (`NORMAL`, `BREAK`, `LIVE_TRACKING`) | `Config_ID` (unique), `Profile_Name`, `Config_Version`, `Moving_Capture_Seconds`, `Stationary_Capture_Seconds`, `Break_Capture_Seconds`, `Normal_Upload_Seconds`, `Dispatcher_Refresh_Seconds`, `Live_Capture_Seconds`, `Live_Upload_Seconds`, `Maximum_Live_Duration_Minutes`, `Geofence_Radius_Meters`, `GPS_Accuracy_Threshold_Meters`, `Raw_GPS_Retention_Days`, `Aggregated_History_Retention_Days`, `Is_Active`, `Effective_From` |
| `LiveTrackingRequests` | `179945000000014049` | Dispatcher 10m / 20m live tracking overrides | `Request_ID` (unique), `Driver_ID`, `Requested_By`, `Requested_Duration_Minutes`, `Request_Time`, `Expiry_Time`, `Request_Status`, `Device_Acknowledgement_Time`, `Activation_Time`, `Completion_Time`, `Failure_Reason` |
| `DriverSyncEvents` | `179945000000025001` | Idempotent offline event outbox & Creator sync audit | `Event_ID` (unique), `Driver_ID`, `Device_ID`, `Session_ID`, `Route_Day_ID`, `Event_Type`, `Client_Timestamp`, `Server_Timestamp`, `Processing_Status`, `Retry_Count`, `Error_Details`, `Related_Record_ID` |

---

## 5. Cross-System Identity & Data Ownership

- **System Ownership:** Zoho Creator owns `Employees`, `Vehicles`, `Routes`, `Route_Days`, `Route_Day_Assignments`, `Route_Stops`, `Stop_Executions`, `Issues`, and `Route_Closeouts`. Zoho Catalyst owns `DriverSessions`, `BreakRecords`, `DriverLocationBatches`, `DriverLatestLocation`, `DeviceRegistrations`, `TrackingConfig`, `LiveTrackingRequests`, and `DriverSyncEvents`.
- **Driver Identification:** Catalyst Auth resolves user email / `zuid` → Creator `Employees.Driver_Login_Email` / `Zoho_User_ID` → `Driver_ID` (`Employees.ID`).
- **Device Association:** `DeviceRegistrations` maps `Device_ID` ↔ `Driver_ID`.
- **Route Day ↔ Session Link:** `DriverSessions.Route_Day_ID` stores `Route_Days.ID`; active driver/vehicle validation queries `Route_Day_Assignments` where `Route_Day == Route_Day_ID` and `Employee == Driver_ID` and `Status == "Active"`.
- **Offline Event ↔ Creator Record:** Every offline mutation carries `Event_ID` / `Client_Event_ID` (UUID v4) in `DriverSyncEvents` and maps to `Stop_Executions.Client_Event_ID` or `Issues.Client_Event_ID` via `DriverSyncEvents.Related_Record_ID`.


---

## Phase 7.3 – 7.4 Verified Creator Field & Lookup Notes (2026-12-15)
- **`All_Route_Day_Assignments.Vehicle`:** Creator REST API v2.1 returns `ID`, `Vehicle_No`, and `zc_display_value` (not `display_value`).
- **`All_Route_Days`:** Current report layout omits the `Route` lookup field on `Route_Days` records; `RouteService` falls back cleanly to `route_day_id` / `"Assigned Route"` when `Route` is absent.
- **`Route_Stops_Report`:** Supports dot-notation lookup columns (`Service.Site`, `Service.Customer_NO`, `Service.Material`, `Service.Driver_Instructions`, `Sites.Gate_Instructions`, `Sites.Collection_Address`); on the 26 UAT stops for Route Day `5002620000000101040`, `Service` and `Sites` lookups are currently empty in `development`, so `RouteService` returns `"Customer"` / `"Site"` fallbacks.
- **`Stop_Executions` & `Issues` Attachments:** Verified fields `Stop_Executions.Stratus_Object_Key`, `Stop_Executions.Attachment_MIME_Type`, and `Issues.Stratus_Object_Key` in Creator `development`.
