# Phase 7.7B — UAT Route Day and Dummy Service Creation Report

**Date:** 2026-12-15  
**Environment:** Zoho Creator `organicdiversionllc` / `organic-diversion` (`development` only) & Zoho Catalyst `Project-Rainfall` (`Development`)  
**Safety Confirmation:** **Development only. Stage and Production remain completely untouched. Original `Friday AM 422` template and `09-Dec-2026` Route Day (`5002620000000101040`) were NOT modified. New Route Day remains `Scheduled` (NOT dispatched).**

---

## 1. Created Record IDs Summary

| Entity | Creator Form | Created Record ID | Details |
|---|---|---|---|
| **Dummy UAT Service (Seq 1)** | `Services` | `5002620000000131002` | `Service_Code: "UAT-DUMMY-439"`, `Service_Description: "UAT Dummy Service - Shoprite of Warminster #439"`, `Site: 5002620000000080583` (`Shoprite of Warminster #439`), `Customer_NO: 5002620000000071120` (`Shoprite of Warminster`), `Status: "Active"`, `Billable: false`, `Routable: false` |
| **UAT Route Day** | `Route_Days` | `5002620000000132002` | `Route: 5002620000000122638` (`Friday AM 422`), `Service_Date: "18-Dec-2026"`, `Status: "Scheduled"` |
| **Driver Assignment** | `Route_Day_Assignments` | `5002620000000133002` | `Route_Day: 5002620000000132002`, `Employee: 5002620000000118162` (`Javier Morales`), `Vehicle: 5002620000000103538` (`422`), `Assignment_Role: "Driver"`, `Status: "Active"` |
| **Route Stops (25 records)** | `Route_Stops` | `5002620000000134002` .. `5002620000000134050` | Sequences `1`–`25`, `Status: "Planned"` |

---

## 2. All 25 Created Route Stop IDs & Mappings

| Seq | Route Stop ID | Service ID | Site ID | Customer ID | Customer & Site |
|---:|---|---|---|---|---|
| 1 | `5002620000000134002` | `5002620000000131002` *(UAT Dummy)* | `5002620000000080583` | `5002620000000071120` | Shoprite of Warminster — Shoprite of Warminster #439 |
| 2 | `5002620000000134004` | `5002620000000122270` | `5002620000000080307` | `5002620000000071082` | Shoprite Supermarkets, Inc — Shoprite of Roosevelt Boulevard #532 |
| 3 | `5002620000000134006` | `5002620000000122392` | `5002620000000080431` | `5002620000000071094` | Wawa, Inc. — Wawa #0252 |
| 4 | `5002620000000134008` | `5002620000000122340` | `5002620000000080379` | `5002620000000071094` | Wawa, Inc. — Wawa #8013 |
| 5 | `5002620000000134010` | `5002620000000122184` | `5002620000000080221` | `5002620000000071052` | Brown's Super Stores, Inc. — Shoprite of Fox Street #430 |
| 6 | `5002620000000134012` | `5002620000000122190` | `5002620000000080227` | `5002620000000071052` | Brown's Super Stores, Inc. — Shoprite of Parkside #419 |
| 7 | `5002620000000134014` | `5002620000000122194` | `5002620000000080231` | `5002620000000071052` | Brown's Super Stores, Inc. — Fresh Grocer of Monument Avenue #456 |
| 8 | `5002620000000134016` | `5002620000000122192` | `5002620000000080229` | `5002620000000071052` | Brown's Super Stores, Inc. — Shoprite of Roxborough #519 |
| 9 | `5002620000000134018` | `5002620000000122174` | `5002620000000080211` | `5002620000000071052` | Brown's Super Stores, Inc. — Fresh Grocer of Wyncote #415 |
| 10 | `5002620000000134020` | `5002620000000122502` | `5002620000000080541` | `5002620000000071094` | Wawa, Inc. — Wawa #8080 |
| 11 | `5002620000000134022` | `5002620000000122180` | `5002620000000080217` | `5002620000000071052` | Brown's Super Stores, Inc. — Shoprite of Cheltenham #426 |
| 12 | `5002620000000134024` | `5002620000000122536` | `5002620000000080575` | `5002620000000071116` | Wakefern Food Corp. — Shoprite of Front & Olney #537 |
| 13 | `5002620000000134026` | `5002620000000122538` | `5002620000000080577` | `5002620000000071116` | Wakefern Food Corp. — Shoprite of Oxford & Levick #402 |
| 14 | `5002620000000134028` | `5002620000000122388` | `5002620000000080427` | `5002620000000071094` | Wawa, Inc. — Wawa #0115 |
| 15 | `5002620000000134030` | `5002620000000122344` | `5002620000000080383` | `5002620000000071094` | Wawa, Inc. — Wawa #8052 |
| 16 | `5002620000000134032` | `5002620000000122552` | `5002620000000080593` | `5002620000000071122` | SFM, LLC d/b/a Sprouts Farmer Market — Sprouts Farmer Market #854 |
| 17 | `5002620000000134034` | `5002620000000122350` | `5002620000000080389` | `5002620000000071094` | Wawa, Inc. — Wawa #8087 |
| 18 | `5002620000000134036` | `5002620000000122386` | `5002620000000080425` | `5002620000000071094` | Wawa, Inc. — Wawa #0108 |
| 19 | `5002620000000134038` | `5002620000000122274` | `5002620000000080313` | `5002620000000071086` | McMenamin Family Shoprite — Shoprite of Morrell Plaza #450 |
| 20 | `5002620000000134040` | `5002620000000122268` | `5002620000000080305` | `5002620000000071080` | Mom's Organic Market — Mom's Organic Market - Abington |
| 21 | `5002620000000134042` | `5002620000000122550` | `5002620000000080591` | `5002620000000071122` | SFM, LLC d/b/a Sprouts Farmer Market — Sprouts Farmer Market #851 |
| 22 | `5002620000000134044` | `5002620000000122464` | `5002620000000080503` | `5002620000000071094` | Wawa, Inc. — Wawa #0149 |
| 23 | `5002620000000134046` | `5002620000000122452` | `5002620000000080491` | `5002620000000071094` | Wawa, Inc. — Wawa #8055 |
| 24 | `5002620000000134048` | `5002620000000122224` | `5002620000000080261` | `5002620000000071064` | McCaffrey's — McCaffrey's - Simply Fresh |
| 25 | `5002620000000134050` | `5002620000000122226` | `5002620000000080263` | `5002620000000071064` | McCaffrey's — McCaffrey's - New Hope |

---

## 3. Independent Verification Results

### 3.1 Creator Retrieval Checks
- **`All_Services` (`ID == 5002620000000131002`):** Verified 1 record (`Service_Code: "UAT-DUMMY-439"`, `Site: 5002620000000080583`, `Customer_NO: 5002620000000071120`).
- **`All_Route_Days` (`Service_Date == "18-Dec-2026"`):** Verified exactly **1** record (`5002620000000132002`, `Status: "Scheduled"`).
- **`All_Route_Day_Assignments` (`Route_Day == 5002620000000132002`):** Verified exactly **1** record (`5002620000000133002`, `Employee: Javier Morales`, `Vehicle: 422`, `Assignment_Role: "Driver"`, `Status: "Active"`).
- **`Route_Stops_Report` (`Route_Day == 5002620000000132002`):** Verified exactly **25** stops, `Sequence_No` `1..25`, `missingSite = 0`, `missingCust = 0`, Sequence 1 linked to `5002620000000131002`.

### 3.2 Live Catalyst Development API Check
Verified `GET /api/v1/routes/assigned` in the authenticated UAT Driver session (`chandur00003@gmail.com` → `Javier Morales`):
- **HTTP Status:** `200`
- **Route Metadata:**
  - `route_day_id`: `"5002620000000132002"`
  - `route_id`: `"5002620000000122638"`
  - `route_number`: `"5105"`
  - `route_name`: `"Friday AM 422"`
  - `service_date`: `"18-Dec-2026"`
  - `vehicle_number`: `"422"`
  - `route_status`: `"Scheduled"`
  - `stops.length`: `25`
- **Representative Stops:**
  - Stop 1 (`5002620000000134002`): `Shoprite of Warminster` / `Shoprite of Warminster #439`, `"942 W Street Road, Warminster, PA, 18974"`, `service_type: "UAT Dummy Service - Shoprite of Warminster #439"`.
  - Stop 2 (`5002620000000134004`): `Shoprite Supermarkets, Inc` / `Shoprite of Roosevelt Boulevard #532`, `"11000 Roosevelt Boulevard, Philadelphia, PA, 19116"`, `service_type: "Service - Food Waste Recycling"`, `planned_quantity: 6`.
- *(Note: Existing Creator `All_Sites` records have `Latitude`/`Longitude` decimal columns swapped on some sites, e.g. `-75.108597` / `40.209575`, whereas `Site_Address.latitude`/`longitude` has the standard order. Existing `Sites` records were left untouched.)*

### 3.3 Skipped / Failed Operations
- **None.** All 28 Creator record creations (`1` dummy Service, `1` Route Day, `1` Route Day Assignment, `25` Route Stops) succeeded with `code: 3000`.
