# Zoho Creator Schema Changes (Phase 2)

**Workspace:** `organicdiversionllc` (ID: `947693222`)  
**Application:** `Organic Diversion` (`organic-diversion`, Dev ID: `5002620000000019002`)  
**Environment Modified:** `development` **ONLY**  
**Stage & Production Status:** `Not Yet Published` (Untouched)

---

## 1. `Employees` (Section: `Employee_Details`)

Added driver identity and mobile access fields without altering existing employee records:

| Field Link Name | Display Name | Field Type | Mandatory | Notes |
|---|---|---|---|---|
| `Driver_Login_Email` | Driver Login Email | `EMAIL` | No | Maps Catalyst Auth login email to `Employees` |
| `Zoho_User_ID` | Zoho User ID | `SINGLE_LINE` | No | Stores Zoho/Catalyst user ID (`zuid` / `user_id`) |
| `Mobile_App_Enabled` | Mobile App Enabled | `DECISION_BOX` | No | Default `false`; gates mobile login access |
| `Driver_Active_Status` | Driver Active Status | `DROP_DOWN` | No | Choices: `Active`, `Inactive`, `Suspended` |

---

## 2. `Stop_Executions` (Section: `Stop_Execution_Details`)

Retained existing `Device_ID`, `Offline_Batch_ID`, `Sync_Status`, `Event_Type`, `Event_Time`, `Recorded_By`, and `Route_Stop`. Added the following missing execution fields:

| Field Link Name | Display Name | Field Type | Precision / Length | Mandatory |
|---|---|---|---|---|
| `Client_Event_ID` | Client Event ID | `SINGLE_LINE` | max 255 | No |
| `Latitude` | Latitude | `DECIMAL` | 8 decimal places | No |
| `Longitude` | Longitude | `DECIMAL` | 8 decimal places | No |
| `GPS_Accuracy_Meters` | GPS Accuracy Meters | `DECIMAL` | 2 decimal places | No |
| `Arrival_Timestamp` | Arrival Timestamp | `DATE_TIME` | `dd-MMM-yyyy hh:mm:ss` | No |
| `Completion_Timestamp` | Completion Timestamp | `DATE_TIME` | `dd-MMM-yyyy hh:mm:ss` | No |
| `Actual_Weight_LB` | Actual Weight LB | `DECIMAL` | 2 decimal places | No |
| `Actual_Container_Quantity` | Actual Container Quantity | `NUMBER` | integer | No |
| `Driver_Notes` | Driver Notes | `MULTI_LINE` | max 65535 | No |

---

## 3. `Route_Stops` (Section: `Route_Stop_Details`)

- **Updated Field:** `Status` (`DROP_DOWN`, mandatory).
- **Updated Choices:** `Planned`, `Assigned`, `En Route`, `Arrived`, `Started`, **`Partially Completed`**, `Completed`, `Missed`, `Deferred`, `Cancelled`.
- **Preserved:** No actual collection weight fields were added to `Route_Stops` (stored on `Stop_Executions.Actual_Weight_LB`).

---

## 4. `Route_Day_Assignments`

- **Verified Unchanged:** Reuses existing `Route_Day` (mandatory → `Route_Days`), `Employee` (mandatory → `Employees`), `Vehicle` (optional → `Vehicles`), `Assignment_Role` (`Driver`/`Helper`), `Assigned_From`, `Assigned_To`, `Status` (`Active`/`Reassigned`/`Cancelled`).

---

## 5. `Issues` (Section: `Issue_Details`)

Existing `Issues` already links to `Route_Stop` (which resolves `Route_Day`, `Route_Day_Assignments` → `Employee`, and `Service` → `Site` → `Customer`). Added two fields for offline idempotency and direct driver attribution:

| Field Link Name | Display Name | Field Type | Mandatory |
|---|---|---|---|
| `Client_Event_ID` | Client Event ID | `SINGLE_LINE` | No |
| `Reported_By` | Reported By | `SINGLE_LINE` | No |

---

## 6. Verification Summary

- Verified all field link names, types, decimal lengths, and dropdown choices via `ZohoCreator_getFormMetadata`.
- Verified `ZohoCreator_getAppEnvironmentStatus` confirms `stage` and `production` remain `Not Yet Published`.
- Zero existing operational records were created, updated, or deleted.
