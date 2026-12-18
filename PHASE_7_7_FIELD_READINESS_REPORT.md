# Phase 7.7 — Driver App Field Readiness & UAT Closure Report

**Date:** 2026-12-15  
**Environments:**
- **Catalyst:** `Project-Rainfall` (`179945000000014023`), Org `950513011`, **`Development`** (`https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api/`)
- **Creator:** `organicdiversionllc` / `organic-diversion`, **`development`**
- **Stage & Production:** **UNTOUCHED**

---

## 1. Creator UAT Data Reconciliation (Task 1)

### 1.1 Assigned Route Day & Stop Audit
Inspected Creator `development` records for UAT Driver `Javier Morales` (`5002620000000118162`):
- **Route Day (`All_Route_Days`):** `ID = 5002620000000101040`, `Service_Date = "09-Dec-2026"`, `Status = "Dispatched"` (note: `All_Route_Days` report layout omits the `Route` lookup column).
- **Route Day Assignment (`All_Route_Day_Assignments`):** `Vehicle = 422` (`ID = 5002620000000103538`).
- **Route Stops (`Route_Stops_Report` for `Route_Day == 5002620000000101040`):** **26 stops** (`ID` `5002620000000101048` .. `5002620000000101094`, `Sequence_No` `2..27`, `Status = "Planned"`):
  - **Missing `Service` lookup:** `26 / 26`
  - **Missing `Sites` lookup:** `26 / 26`
  - **Empty `Service.Customer_NO`:** `26 / 26`
  - **Empty `Sites.Collection_Address`:** `26 / 26`

### 1.2 Existing Creator Master Data & Template Audit
- **`All_Customers`:** `46` records exist (e.g., `1154 Home Food Service of Pa., Inc`, `1153 Trenton Renewables`, `1152 Princeton Campus Dining`, `1149 Americana Kitchen & Bar`, `1146 ShopRite of Yardley`, `1140 SFM, LLC d/b/a Sprouts Farmer Market`).
- **`All_Sites`:** `200+` records exist (e.g., `5002620000000080609 Agostino Foods`, `5002620000000080607 Botto's Italian Market`, `5002620000000080605 Americana Kitchen & Bar`).
- **`All_Services`:** `200+` records exist linking `Site` + `Customer_NO` (e.g., `5002620000000122570` → `1 - Agostino Foods`, `5002620000000122568` → `2 - Botto's Italian Market`).
- **`All_Routes`:** `43` routes exist, including `Wednesday AM 422` (`5002620000000122614`, `09-Dec-2026` is a Wednesday).
- **`All_Route_Template_Stops`:** `Wednesday AM 422` (`5002620000000122614`) currently has **0** template stops (`code 9280`), while `Friday AM 422` has 25 and `Thursday AM 422` has 21.

### 1.3 Proposed UAT Data Corrections (Awaiting Approval)
Because `Wednesday AM 422` has no template stops and the 26 stops on `5002620000000101040` have empty `Service` and `Sites` lookups, **no arbitrary assignment was made**. To complete full human-readable UAT on `5002620000000101040`, choose one of the following:
1. **Option A (Recommended):** Populate `Service` and `Sites` on the 26 `Route_Stops` records (`5002620000000101048` .. `5002620000000101094`) in Creator `development` from existing `All_Services` / `All_Sites` records (and expose `Route` on `All_Route_Days`).
2. **Option B:** Create/assign a new UAT `Route_Day` from a populated route template (such as `Friday AM 422` or `Saturday AM 084`) and link it to `Javier Morales` (`5002620000000118162`) in `Route_Day_Assignments`.

---

## 2. Route API Validation (Task 2)

Current live `GET /api/v1/routes/assigned` response (verified against deployed `od_fleet_api` with authenticated UAT Driver session):
- **HTTP Status:** `200`
- **Route fields:** `route_day_id: "5002620000000101040"`, `service_date: "09-Dec-2026"`, `route_status: "Dispatched"`, `vehicle_id: "5002620000000103538"`, `vehicle_number: "422"`, `stops.length: 26`.
- **Stop fields:** `stop_id`, `sequence_no` (`2..27`), `material: "Organics"`, `status: "Planned"`, and graceful `"Customer"` / `"Site"` fallbacks until Task 1 Creator links are approved and populated.
- **Pending post-approval check:** Re-verify `customer_name`, `site_name`, `address`, `service_type`, `driver_instructions`, `gate_instructions`, and `route_name` on all 26 stops after Task 1 approval.

---

## 3. Executable Driver Workflow UAT Checklist (Task 3)

| # | Workflow Step | Automated Coverage | Physical Device Required |
|---|---|---|---|
| 1 | Driver login (Catalyst Embedded Auth OTP) | `phase7_2f_embedded_auth_test.dart` + Live browser UAT (`200`) | Yes (Android/iPad WebView cookie handoff) |
| 2 | Route download (`GET /api/v1/routes/assigned`) | `phase7_2b_sync_contract_test.dart` + Live browser UAT (`200`, 26 stops) | Yes (end-to-end tablet UI check) |
| 3 | Stop navigation (`geo:` / `https:` launch) | `url_launcher` configured in `AndroidManifest.xml` `<queries>` | Yes (Maps app handoff) |
| 4 | GPS arrival (`STOP_ARRIVAL`) | `phase7_stop_execution_test.dart` + backend `F1` | Yes (real tablet GPS hardware) |
| 5 | Stop completion (`STOP_COMPLETE`) | `phase7_stop_execution_test.dart` + backend `F1` | Yes (live Creator write UAT) |
| 6 | Partial completion (`STOP_PARTIAL`) | `phase7_stop_execution_test.dart` + backend `F1` | Yes (live Creator write UAT) |
| 7 | Deferred stop (`STOP_DEFER`) | `phase7_stop_execution_test.dart` + backend `H1` | Yes (live Creator write UAT) |
| 8 | Issue reporting (`ISSUE_CREATE` + GPS) | `phase7_stop_execution_test.dart` + backend `F1` | Yes (live Creator write UAT) |
| 9 | Photo attachment (7-step Stratus lifecycle) | `phase7_2c_photo_upload_test.dart` + backend `I1` | Yes (physical camera + Stratus upload) |
| 10 | Break start/end & profile transition | `phase6_tracking_test.dart` + backend `C1` | Yes (8h shift background service) |
| 11 | Offline stop execution & app restart | `offline_sync_test.dart`, `phase7_stop_execution_test.dart` | Yes (airplane-mode + force-close test) |
| 12 | Offline issue creation & photo persistence | `phase7_stop_execution_test.dart` | Yes (airplane-mode camera test) |
| 13 | Network restoration & outbox sync | `offline_sync_test.dart`, `phase7_2b_sync_contract_test.dart` | Yes (live reconnect sync to Creator) |
| 14 | Logout guard & session restoration | `widget_test.dart`, `phase7_2f_embedded_auth_test.dart` | Yes (secure storage persistence on device) |

---

## 4. Physical Device Readiness (Task 4)

### 4.1 Android Audit & Build Commands
- **Manifest fix applied in Phase 7.7:** Added `<uses-permission android:name="android.permission.INTERNET" />` and `<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />` to `mobile/android/app/src/main/AndroidManifest.xml` (required for release/profile HTTPS calls; previously only `src/debug/AndroidManifest.xml` granted `INTERNET`).
- **Confirmed Android permissions & service:** `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `id.flutter.flutter_background_service.BackgroundService` (`foregroundServiceType="location"`), and `<queries>` for `geo` / `https` navigation.
- **Workstation status (`flutter doctor`):** Android Studio / Android SDK is **not installed** on this Windows host (`Unable to locate Android SDK`).

**Exact commands once Android Studio + Android SDK are installed and an Android tablet is connected via USB debugging:**
```powershell
cd "c:\Users\user\Desktop\Organic Diversion Mobile app\mobile"
& "$env:USERPROFILE\flutter\bin\flutter.bat" doctor -v
& "$env:USERPROFILE\flutter\bin\flutter.bat" pub get
& "$env:USERPROFILE\flutter\bin\flutter.bat" run --dart-define=OD_ENV=catalystDevelopment --dart-define=CATALYST_BASE_URL=https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api
# Build release APK for UAT tablet sideloading:
& "$env:USERPROFILE\flutter\bin\flutter.bat" build apk --release --dart-define=OD_ENV=catalystDevelopment --dart-define=CATALYST_BASE_URL=https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api
```

### 4.2 iPadOS Checklist (Requires macOS + Xcode)
- Verified `mobile/ios/Runner/Info.plist` includes `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `UIBackgroundModes` (`location`, `fetch`), and `UISupportedInterfaceOrientations~ipad` (all 4 orientations).
- **macOS / Xcode manual steps:**
  1. Clone/sync repository onto macOS with Xcode installed (`xcode-select --install`, `sudo gem install cocoapods`).
  2. Run `cd mobile && flutter pub get && cd ios && pod install`.
  3. Open `mobile/ios/Runner.xcworkspace` in Xcode, configure Apple Developer Team & Bundle Identifier (`com.organicdiversion.od_fleet_app`), and verify **Signing & Capabilities → Background Modes** (`Location updates`, `Background fetch`).
  4. Test on a **Wi-Fi + Cellular iPad** (Wi-Fi-only iPads lack built-in GPS hardware):
     `flutter run --dart-define=OD_ENV=catalystDevelopment --dart-define=CATALYST_BASE_URL=https://project-rainfall-950513011.development.catalystserverless.com/server/od_fleet_api`

---

## 5. Final Regression Results (Task 5)

| Check | Result | Notes |
|---|---|---|
| **Live `/health` (`Project-Rainfall` `Development`)** | **HTTP 200** | `{"status":"success","data":{"service":"od_fleet_api","environment":"development","creator_oauth_configured":true}}` |
| **Backend `npm test`** | **17/17 PASS** | `node --test test/api.test.js` (`0` fail) |
| **Flutter `flutter analyze`** | **0 errors, 0 warnings** | Verified in `task-1610` |
| **Flutter `flutter test -j 1`** | **26/26 PASS** | Sequential run (`0` fail) |
