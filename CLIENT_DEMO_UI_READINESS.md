# Client Demo UI Readiness — Organic Diversion Driver & Fleet App

**Date:** 2026-12-16  
**Environment:** Development / Demo (`OD_API_MODE=mock` + `OD_CLIENT_DEMO=true` or `OD_API_MODE=catalyst_dev`)  
**Safety Confirmation:** No deployments made; Stage & Production untouched; no Creator business records modified or dispatched.

---

## 1. Visual & Design System Improvements

- **Theme (`mobile/lib/core/theme/app_theme.dart`):**
  - Enterprise fleet logistics palette: Deep Navy primary (`#0F294A`), Teal accent (`#0D9488`), Completed Green (`#15803D`), Pending Amber (`#D97706`), Exception Red (`#DC2626`), and light surface (`#F6F8FB`).
  - Rounded cards (`16px` radius) with subtle navy shadows and `1px` borders.
  - Glove-friendly touch targets (`minimumSize: Size(120, 50)` for primary buttons, `48px` for outlined actions).
- **Reusable States (`mobile/lib/core/widgets/state_views.dart`):**
  - Added `LoadingSkeletonList`, alongside `LoadingView`, `EmptyView`, `ErrorView`, and `OfflineBanner`.

---

## 2. Screens Implemented & Reused

| Screen | File | Status | Connected Backend / Local Service |
|---|---|---|---|
| **A. Login & Identity** | `features/auth/login_screen.dart` | **Reused** | `DevAuthService` (dev/demo) or `CatalystAuthService` (live OTP WebView SSO) |
| **B. Driver Home Dashboard** | `features/driver/driver_home_screen.dart` | **New** | `OfflineSyncService`, `LocationTrackingService`, `BreakManagementService`, `LiveTrackingClientService` |
| **C. Assigned Route & Stops** | `features/driver/assigned_route_screen.dart` | **New** | `OfflineSyncService` + SQLite `route_days` / `route_stops` (search, filter, tablet split-pane) |
| **D. Stop Detail & Execution** | `features/driver/stop_detail_screen.dart` | **Refined** | `OfflineSyncService` (`STOP_ARRIVAL`, `STOP_COMPLETE`, `STOP_PARTIAL`, `STOP_DEFER`, photos); `Start Service` is a local UI workflow step |
| **E. Issue Reporting** | `features/driver/issue_report_screen.dart` | **New** | `OfflineSyncService.reportIssue` + `queueStopPhoto` + real GPS capture when available |
| **F. Route Map** | `features/driver/route_map_screen.dart` | **New** | Renders 25 stop sequence markers + Map/List toggle; shows driver GPS marker only when real GPS exists |
| **G. Break & Tracking** | `features/driver/break_tracking_screen.dart` | **New** | `BreakManagementService`, `LocationTrackingService`, `OfflineSyncService` |
| **H. Route Closeout** | `features/driver/route_closeout_screen.dart` | **New** | `OfflineSyncService.recordDriverRouteComplete` + `LocationTrackingService.checkOut` + Sync/Logout guard |
| **Bottom Navigation Shell** | `features/driver/driver_shell.dart` | **Refined** | Bottom `NavigationBar` (`Home`, `Route`, `Map`, `Break`, `Closeout`) + AppBar `Offline`, `Sync Centre`, `Profile`, `Sign Out` |
| **Sync Centre & Profile** | `sync_centre_screen.dart`, `driver_profile_screen.dart` | **Reused** | Durable SQLite outbox + retry + sign-out guard |

---

## 3. Demo Data Configuration (`DemoRouteData`)

- **File:** `mobile/lib/services/api/demo_route_data.dart`
- **Dataset (`OD_CLIENT_DEMO=true`):** Serves `Friday AM 422` (`18-Dec-2026`, Vehicle `422`, `25` stops using real Creator Development customers/sites/addresses, stops 1–2 pre-marked Completed for progress preview, clearly badged `DEMO / UAT`).
- **Isolation:** `MockFleetApiClient(useClientDemoRoute: true)` is strictly separated from `CatalystFleetApiClient` (`OD_API_MODE=catalyst_dev`), and default `MockFleetApiClient()` preserves `UAT-RD-326` for existing regression tests.

---

## 4. Exact Run Commands & Demo Login Procedure

### Run with Local Demo Data (`Friday AM 422 · 25 Stops`)
```powershell
cd "c:\Users\user\Desktop\Organic Diversion Mobile app\mobile"
& "$env:USERPROFILE\flutter\bin\flutter.bat" run --dart-define=OD_API_MODE=mock --dart-define=OD_CLIENT_DEMO=true
```
- On the Login screen, click **Fill Driver** (dev-only) and **Sign In** (or use **Catalyst SSO** in `catalyst_dev` mode).

### Run Against Live Catalyst Development API
```powershell
cd "c:\Users\user\Desktop\Organic Diversion Mobile app\mobile"
& "$env:USERPROFILE\flutter\bin\flutter.bat" run --dart-define=OD_API_MODE=catalyst_dev --dart-define=CATALYST_BASE_URL=https://project-rainfall-950513011.development.catalystserverless.com
```
- On the Login screen, tap **Sign in with Zoho Catalyst** and authenticate with existing UAT Driver `chandur00003@gmail.com` (email OTP) or UAT Admin `chandur00005@gmail.com`.

---

## 5. Known Limitations & Visual-Only vs Connected Features

1. **Connected to SQLite + Outbox + Catalyst API Contracts:** Login/SSO, Route download, Stop Arrival, Complete, Partial, Defer, Issue creation, Photo queue/upload, Break start/end, GPS batching/profile, Sync Centre, and Driver Checkout.
2. **Visual / Local-Only:** `Start Service` button on `StopDetailPanel` tracks local in-session UI state before completion; `RouteMapScreen` uses a `CustomPaint` vector canvas with real stop coordinates / deterministic fallback (no third-party map tiles SDK added).
3. **Physical Hardware:** Android Studio / Android SDK is not installed on this Windows host, and iPadOS requires macOS + Xcode. Physical device testing and live device screenshots remain pending.
