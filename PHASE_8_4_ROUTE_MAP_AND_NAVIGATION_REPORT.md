# Phase 8.4 — Full Route Map, Road Routing & Driver Navigation Report

**Date:** 2026-12-16  
**Scope:** Flutter Driver App (`mobile/`) — Map-First Geographical Navigation, Road Routing & Integrated Stop Execution  
**Safety Compliance:** Development only; zero Stage/Production changes; zero Catalyst deployments; zero Creator schema or business record modifications; no fabricated coordinates; mock mode isolated from Catalyst/Creator.

---

## 1. Map & Routing Technology Audit (Part A)

### Map SDK Comparison
| Option | Android & iOS | Flutter Web | API Key / Billing | Verdict |
| :--- | :--- | :--- | :--- | :--- |
| **`flutter_map 8.4.0` + `latlong2 0.10.1`** | Yes (Pure Dart) | Yes (Chrome) | None required for Dev/OSM tiles (commercial tile key recommended for high-volume Prod) | **Selected** |
| `google_maps_flutter` | Yes | Requires `google_maps_flutter_web` + JS SDK script | Google Cloud billing + Maps API keys required | Deferred (key/billing dependency) |
| `maplibre_gl` | Yes | WebGL setup required | Vector tile provider key required | Deferred (heavier native/WebGL setup) |

### Road Routing Comparison
| Option | Road Geometry | Sequence Preservation | API Key / Cost | Verdict |
| :--- | :--- | :--- | :--- | :--- |
| **OSRM Driving API (`OsrmRoadRoutingService`)** | Yes (`overview=full&geometries=geojson`) | Exact `orderedStops` sequence | Free public demo server for Dev/Demo; self-host or commercial provider for Prod SLA | **Selected** (`RoadRoutingService` abstraction) |
| Google Routes / Directions API | Yes | Configurable | Requires Google Cloud billing + API key (per-request pricing) | Supported via `RoadRoutingService` swap later |

### Optional Future In-App Turn-by-Turn Navigation (Part F)
- **Evaluated:** `flutter_mapbox_navigation` / Google Navigation SDK.
- **Findings:** Native-only (no Flutter Web support), requires commercial navigation SDK licensing/billing and API keys, and adds significant native platform setup. Hybrid external navigation via `url_launcher` (`launchNativeStopNavigation`) remains the recommended Phase 8.4 approach.

---

## 2. Creator UAT Route Coordinate Audit

Audited Zoho Creator Development `Route_Stops_Report` (`Route_Day == 5002620000000132002`, `Friday AM 422`, `18-Dec-2026`) and `All_Sites`:
- **Total Stops:** `25`
- **Mapped Stops with Valid Coordinates:** `24`
- **Missing Coordinates:** `1`
  - **Sequence 9:** `Fresh Grocer of Wyncote #415` (Route Stop ID: `5002620000000134018`)
- **Graceful Handling:** Missing-coordinate stops are flagged in `map_missing_coords_pill` (`1 stop(s) missing GPS coords (address nav ready)`), excluded from map pin fabrication, selectable via the `Stops (25)` list, and navigable via verified address (`launchNativeStopNavigation`).

---

## 3. Implemented Architecture (Parts B–H)

1. **`RoadRoutingService` (`mobile/lib/services/map/road_routing_service.dart`):**
   - Requests driving road geometry from OSRM preserving the exact `RouteStopItem` sequence.
   - Separates `fullRoutePoints` (full route polyline) and `currentSegmentPoints` (highlighted active segment to the selected/next destination stop).
   - Explicitly sets `isRoadGeometry = false` on offline/network errors (never labels straight lines as road routing).
2. **Geographical `RouteMapScreen` (`mobile/lib/features/driver/route_map_screen.dart`):**
   - `FlutterMap` with `TileLayer`, `PolylineLayer`, `MarkerLayer`, `MapController` (`Fit Full Route`, `Zoom In`, `Zoom Out`), and live Driver GPS marker (`map_driver_location_marker`).
   - Strict 1:1 `Route_Stop.ID → Map Marker → Stop Detail` using `ValueKey('map_marker_${stop.stopId}')` and distinct visual states (Pending, Next Eligible, In Progress/Arrived, Completed, Partial, Deferred, Issue Reported).
3. **Map-First Responsive Layouts & Integrated Execution:**
   - **Mobile (`< 600px`):** Full-width map + expandable bottom sheet (`mobile_stop_bottom_sheet`, `map_sheet_expand_btn`) embedding `StopDetailPanel`.
   - **Tablet Portrait (`600px–959px`):** Full-width map + bottom stop info & expandable execution form.
   - **Tablet Landscape (`>= 960px`):** ~66% geographical map on left + ~34% Next-Stop Execution / `Stops (25)` toggle on right.
   - **Auto-Advance & External Navigation:** `Start Route` selects the next eligible stop; `Navigate` opens external maps with coordinates or address while preserving `selectedStopId` and never auto-marking arrival/completion; `Finish Stop` / `Partial` / `Defer` updates the marker immediately and advances to the next eligible stop on the map screen.

---

## 4. Verification Results (Part I)

- **Flutter Test Suite (`flutter test -j 1`):** **42/42 passed** (including all 35 prior tests + 7 new tests in `test/phase8_4_geo_map_routing_test.dart` covering `OsrmRoadRoutingService`, all 5 viewports `375×667`, `390×844`, `768×1024`, `1024×768`, `1440×900`, 1:1 `stopId` markers, missing-coordinate handling, `Navigate` preservation, and integrated `Finish Stop` → auto-advance).
- **`flutter analyze` (Phase 8.4 files):** **0 errors**.

---

## 5. Remaining Limitations
1. **OSM Public Tile & OSRM Demo Servers:** Suitable for Development/Demo preview only; Production requires a commercial tile/routing provider API key and billing configuration.
2. **Physical Device Testing:** Physical Android tablet and iPad builds/screenshots require Android SDK (Windows) and macOS + Xcode respectively.
