'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createApp } = require('../src/app');
const { loadEnvConfig } = require('../src/config/env');
const { CreatorClient } = require('../src/repositories/creatorClient');
const { MemoryCatalystStore } = require('./helpers/memoryStore');
const { MockCreatorClient } = require('./helpers/mockCreator');

function startTestHarness() {
  const store = new MemoryCatalystStore();
  store.seedTrackingDefaults();
  const creator = new MockCreatorClient();
  const envConfig = {
    ...loadEnvConfig(),
    adminEmails: ['admin@organicdiversion.com'],
  };

  const users = {
    'driver326-token': { userId: 'U-326', zuid: '9001', email: 'driver326@organicdiversion.com', roleName: 'App User' },
    'driver327-token': { userId: 'U-327', zuid: '9002', email: 'driver327@organicdiversion.com', roleName: 'App User' },
    'unknown-token': { userId: 'U-999', zuid: '9999', email: 'stranger@organicdiversion.com', roleName: 'App User' },
    'admin-token': { userId: 'U-ADMIN', zuid: '9000', email: 'admin@organicdiversion.com', roleName: 'App Administrator' },
  };

  const stratusObjects = new Map();
  const app = createApp({
    envConfig,
    storeFactory: () => store,
    creatorClient: creator,
    catalystInitializer: (req, res, next) => {
      req.catalystApp = {
        stratus: () => ({
          bucket: (bucketName) => ({
            generatePreSignedUrl: async (objectKey, method, opts) => ({
              signature: `https://stratus.local/${bucketName}/${objectKey}?sig=shortlived&exp=${opts.expiryIn}`,
              expires_in_seconds: String(opts.expiryIn),
            }),
            headObject: async (objectKey) => stratusObjects.has(objectKey),
            object: (objectKey) => ({
              getDetails: async () => {
                if (!stratusObjects.has(objectKey)) throw new Error('NoSuchKey');
                return { key: objectKey, ...stratusObjects.get(objectKey) };
              },
            }),
          }),
        }),
      };
      next();
    },
    authResolver: async (req) => {
      const authHeader = req.headers.authorization || '';
      const token = authHeader.replace(/^Bearer\s+/i, '').trim();
      return users[token] || null;
    },
  });

  const server = app.listen(0);
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  async function api(method, path, token, body) {
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    const res = await fetch(`${baseUrl}${path}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const json = await res.json();
    return { status: res.status, json };
  }

  return { server, store, creator, stratusObjects, api };
}

test('Phase 3 API Suite (A–G)', async (t) => {
  const { server, store, creator, stratusObjects, api } = startTestHarness();
  t.after(() => server.close());

  // ==========================================================
  // A. AUTHENTICATION & AUTHORIZATION
  // ==========================================================
  await t.test('A1. Valid authenticated driver gets /api/v1/me', async () => {
    const r = await api('GET', '/api/v1/me', 'driver326-token');
    assert.equal(r.status, 200);
    assert.equal(r.json.data.user.role, 'DRIVER');
    assert.equal(r.json.data.user.driverId, 'EMP-UAT-326');
    assert.equal(r.json.data.tracking_configs.length, 3);
  });

  await t.test('A2. Unauthenticated request returns 401', async () => {
    const r = await api('GET', '/api/v1/me', null);
    assert.equal(r.status, 401);
    assert.equal(r.json.error.code, 'UNAUTHORIZED');
  });

  await t.test('A3. Unknown user without Employee mapping returns 403', async () => {
    const r = await api('GET', '/api/v1/me', 'unknown-token');
    assert.equal(r.status, 403);
  });

  await t.test('A4. Admin access succeeds on /api/v1/fleet/live', async () => {
    const r = await api('GET', '/api/v1/fleet/live', 'admin-token');
    assert.equal(r.status, 200);
  });

  // ==========================================================
  // DEVICE REGISTRATION + B. SESSIONS
  // ==========================================================
  await t.test('B1. Register device & valid check-in', async () => {
    const reg = await api('POST', '/api/v1/devices/register', 'driver326-token', {
      device_id: 'UAT-TAB-326',
      device_platform: 'ANDROID',
      device_model: 'Galaxy Tab Active5',
      app_version: '1.0.0',
      push_token: 'fcm-uat-326',
    });
    assert.equal(reg.status, 201);

    const reg2 = await api('POST', '/api/v1/devices/register', 'driver327-token', {
      device_id: 'UAT-IPAD-327',
      device_platform: 'IPADOS',
      device_model: 'iPad Pro Cellular',
      app_version: '1.0.0',
    });
    assert.equal(reg2.status, 201);

    const checkin = await api('POST', '/api/v1/sessions/check-in', 'driver326-token', {
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      vehicle_id: 'VEH-326',
      latitude: 40.0891234,
      longitude: -75.1492567,
      check_in_time: '2026-12-08T12:00:00Z',
    });
    assert.equal(checkin.status, 201);
    assert.equal(checkin.json.data.duplicate, false);
    assert.equal(checkin.json.data.session.Session_Status, 'ACTIVE');
  });

  await t.test('B2. Duplicate check-in with same session_id is idempotent; new session_id is 409', async () => {
    const dup = await api('POST', '/api/v1/sessions/check-in', 'driver326-token', {
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      latitude: 40.0891234,
      longitude: -75.1492567,
    });
    assert.equal(dup.status, 200);
    assert.equal(dup.json.data.duplicate, true);

    const overlap = await api('POST', '/api/v1/sessions/check-in', 'driver326-token', {
      session_id: 'UAT-SESS-326-NEW',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      latitude: 40.0891234,
      longitude: -75.1492567,
    });
    assert.equal(overlap.status, 409);
  });

  await t.test('B3. Invalid assignment & invalid device rejected', async () => {
    const badAssign = await api('POST', '/api/v1/sessions/check-in', 'driver327-token', {
      session_id: 'UAT-SESS-BAD1',
      device_id: 'UAT-IPAD-327',
      route_day_id: 'RD-UAT-100', // assigned to 326, not 327
      latitude: 40.089,
      longitude: -75.149,
    });
    assert.equal(badAssign.status, 403);

    const badDev = await api('POST', '/api/v1/sessions/check-in', 'driver327-token', {
      session_id: 'UAT-SESS-BAD2',
      device_id: 'UAT-TAB-326', // owned by 326, not 327
      route_day_id: 'RD-UAT-200',
      latitude: 40.089,
      longitude: -75.149,
    });
    assert.equal(badDev.status, 403);
  });

  // ==========================================================
  // C. BREAKS
  // ==========================================================
  await t.test('C1. Break start, duplicate start, overlapping prevention, and end with duration', async () => {
    const start = await api('POST', '/api/v1/breaks/start', 'driver326-token', {
      break_id: 'UAT-BRK-326',
      session_id: 'UAT-SESS-326',
      break_type: 'Lunch',
      latitude: 40.0912,
      longitude: -75.1510,
      start_time: '2026-12-08T13:00:00Z',
    });
    assert.equal(start.status, 201);
    assert.equal(start.json.data.breakRecord.Break_Type, 'LUNCH');

    // Duplicate start
    const dup = await api('POST', '/api/v1/breaks/start', 'driver326-token', {
      break_id: 'UAT-BRK-326',
      session_id: 'UAT-SESS-326',
      break_type: 'Lunch',
      latitude: 40.0912,
      longitude: -75.1510,
    });
    assert.equal(dup.status, 200);
    assert.equal(dup.json.data.duplicate, true);

    // Overlapping break prevented
    const overlap = await api('POST', '/api/v1/breaks/start', 'driver326-token', {
      break_id: 'UAT-BRK-326-2',
      session_id: 'UAT-SESS-326',
      break_type: 'Fuel',
      latitude: 40.0912,
      longitude: -75.1510,
    });
    assert.equal(overlap.status, 409);

    // End break calculates duration on server
    const end = await api('POST', '/api/v1/breaks/end', 'driver326-token', {
      break_id: 'UAT-BRK-326',
      latitude: 40.0912,
      longitude: -75.1510,
      end_time: '2026-12-08T13:30:00Z',
    });
    assert.equal(end.status, 200);
    assert.equal(end.json.data.breakRecord.Duration_Seconds, 1800);
    assert.equal(end.json.data.breakRecord.Break_Status, 'ENDED');
  });

  // ==========================================================
  // D. GPS TRACKING
  // ==========================================================
  await t.test('D1. Multi-point GPS batch, precision preservation, duplicate batch, out-of-order guard, pagination', async () => {
    const batch1 = await api('POST', '/api/v1/telemetry/gps-batch', 'driver326-token', {
      batch_id: 'UAT-BATCH-1',
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      points: [
        { latitude: 40.0891234, longitude: -75.1492567, timestamp: '2026-12-08T14:00:30Z', accuracy: 6.2, speed: 10.5, heading: 90 },
        { latitude: 40.0895678, longitude: -75.1489123, timestamp: '2026-12-08T14:01:00Z', accuracy: 5.1, speed: 12.0, heading: 92 },
      ],
    });
    assert.equal(batch1.status, 201);
    assert.equal(batch1.json.data.point_count, 2);
    assert.equal(batch1.json.data.latest_location_updated, true);

    // Verify full coordinate precision on DriverLatestLocation
    const latest = await api('GET', '/api/v1/telemetry/latest', 'driver326-token');
    assert.equal(latest.status, 200);
    assert.equal(latest.json.data.Latitude_Precise, '40.0895678');
    assert.equal(latest.json.data.Longitude_Precise, '-75.1489123');

    // Invalid coordinates rejected
    const badCoords = await api('POST', '/api/v1/telemetry/gps-batch', 'driver326-token', {
      batch_id: 'UAT-BATCH-BAD',
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      points: [{ latitude: 95.0, longitude: -75.14, timestamp: '2026-12-08T14:02:00Z' }],
    });
    assert.equal(badCoords.status, 400);

    // Duplicate batch handled idempotently
    const dupBatch = await api('POST', '/api/v1/telemetry/gps-batch', 'driver326-token', {
      batch_id: 'UAT-BATCH-1',
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      points: [{ latitude: 40.0891234, longitude: -75.1492567, timestamp: '2026-12-08T14:00:30Z' }],
    });
    assert.equal(dupBatch.status, 200);
    assert.equal(dupBatch.json.data.duplicate, true);

    // Out-of-order older batch does NOT overwrite newer DriverLatestLocation
    const olderBatch = await api('POST', '/api/v1/telemetry/gps-batch', 'driver326-token', {
      batch_id: 'UAT-BATCH-OLD',
      session_id: 'UAT-SESS-326',
      device_id: 'UAT-TAB-326',
      points: [{ latitude: 40.0111111, longitude: -75.1111111, timestamp: '2026-12-08T13:50:00Z' }],
    });
    assert.equal(olderBatch.status, 201);
    assert.equal(olderBatch.json.data.latest_location_updated, false);

    const latestAfterOld = await api('GET', '/api/v1/telemetry/latest', 'driver326-token');
    assert.equal(latestAfterOld.json.data.Latitude_Precise, '40.0895678');

    // Paginated location history
    const hist = await api('GET', '/api/v1/telemetry/history?session_id=UAT-SESS-326&offset=0&limit=1', 'driver326-token');
    assert.equal(hist.status, 200);
    assert.equal(hist.json.data.length, 1);
  });

  // ==========================================================
  // E. LIVE TRACKING
  // ==========================================================
  await t.test('E1. 10m request lifecycle (Requested -> Acknowledged -> Active -> Completed) & 20m auto-expiry', async () => {
    const req10 = await api('POST', '/api/v1/admin/live-tracking-requests', 'admin-token', {
      request_id: 'UAT-LIVE-10',
      driver_id: 'EMP-UAT-326',
      duration_minutes: 10,
    });
    assert.equal(req10.status, 201);
    assert.equal(req10.json.data.Request_Status, 'Requested');

    const pending = await api('GET', '/api/v1/live-tracking/pending', 'driver326-token');
    assert.equal(pending.json.data.Request_Status, 'Requested');

    const ack = await api('POST', '/api/v1/live-tracking/UAT-LIVE-10/acknowledge', 'driver326-token');
    assert.equal(ack.json.data.Request_Status, 'Acknowledged');

    const act = await api('POST', '/api/v1/live-tracking/UAT-LIVE-10/activate', 'driver326-token');
    assert.equal(act.json.data.Request_Status, 'Active');

    const comp = await api('POST', '/api/v1/live-tracking/UAT-LIVE-10/complete', 'driver326-token', {
      status: 'Completed',
    });
    assert.equal(comp.json.data.Request_Status, 'Completed');

    // Offline pending 20m request that has passed Expiry_Time auto-expires
    await store.insertRow('LiveTrackingRequests', {
      Request_ID: 'UAT-LIVE-20-EXP',
      Driver_ID: 'EMP-UAT-326',
      Requested_By: 'admin@organicdiversion.com',
      Requested_Duration_Minutes: 20,
      Request_Time: '2025-01-01 00:00:00',
      Expiry_Time: '2025-01-01 00:20:00',
      Request_Status: 'Requested',
    });
    const pendingAfterExp = await api('GET', '/api/v1/live-tracking/pending', 'driver326-token');
    assert.equal(pendingAfterExp.json.data, null);
    const expRow = await store.findOne('LiveTrackingRequests', "Request_ID = 'UAT-LIVE-20-EXP'");
    assert.equal(expRow.Request_Status, 'Expired');
  });

  // ==========================================================
  // F. CREATOR SYNCHRONIZATION & IDEMPOTENCY
  // ==========================================================
  await t.test('F1. Stop arrival, completion, partial, issue, duplicate event, and Creator failure + retry', async () => {
    const arr = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'UAT-EVT-ARR-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_ARRIVAL',
      client_timestamp: '2026-12-08T14:10:00Z',
      latitude: 40.09,
      longitude: -75.15,
      accuracy: 4.5,
    });
    assert.equal(arr.status, 201);
    assert.equal(arr.json.data.synced, true);
    assert.equal(creator.routeStops['STOP-UAT-1'].Status, 'Arrived');

    // Duplicate event submission does not create duplicate Creator record
    const dupArr = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'UAT-EVT-ARR-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_ARRIVAL',
      client_timestamp: '2026-12-08T14:10:00Z',
    });
    assert.equal(dupArr.status, 200);
    assert.equal(dupArr.json.data.duplicate, true);
    assert.equal(creator.stopExecutions.length, 1);

    // Partial completion
    const partial = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'UAT-EVT-PART-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_PARTIAL',
      client_timestamp: '2026-12-08T14:20:00Z',
      actual_weight_lb: 450.5,
      actual_container_quantity: 2,
      driver_notes: '1 bin blocked',
    });
    assert.equal(partial.status, 201);
    assert.equal(creator.routeStops['STOP-UAT-1'].Status, 'Partially Completed');

    // Simulate Creator API failure -> FAILED -> Retry -> SYNCED
    creator.failNextIssueCalls = 1;
    const failEvt = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'UAT-EVT-ISS-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'ISSUE_CREATE',
      issue_type: 'Access',
      description: 'UAT gate locked',
      left_behind: true,
      client_timestamp: '2026-12-08T14:22:00Z',
    });
    assert.equal(failEvt.status, 202);
    assert.equal(failEvt.json.data.synced, false);
    assert.equal(failEvt.json.data.event.Processing_Status, 'FAILED');

    const retry = await api('POST', '/api/v1/sync/events/UAT-EVT-ISS-1/retry', 'driver326-token', {
      route_stop_id: 'STOP-UAT-1',
      issue_type: 'Access',
      description: 'UAT gate locked',
      left_behind: true,
    });
    assert.equal(retry.status, 200);
    assert.equal(retry.json.data.synced, true);
    assert.equal(creator.issues.length, 1);

    // Check-out completes session
    const checkout = await api('POST', '/api/v1/sessions/check-out', 'driver326-token', {
      session_id: 'UAT-SESS-326',
      latitude: 40.089,
      longitude: -75.149,
      check_out_time: '2026-12-08T16:00:00Z',
    });
    assert.equal(checkout.status, 200);
    assert.equal(checkout.json.data.session.Session_Status, 'COMPLETED');
  });

  // ==========================================================
  // G. SECURITY & ISOLATION
  // ==========================================================
  await t.test('G1. Cross-driver isolation, admin guard, and zero credential leakage', async () => {
    const crossSession = await api('GET', '/api/v1/sessions/UAT-SESS-326', 'driver327-token');
    assert.equal(crossSession.status, 403);

    const crossLatest = await api('GET', '/api/v1/telemetry/latest?driver_id=EMP-UAT-326', 'driver327-token');
    assert.equal(crossLatest.status, 403);

    const driverAdminReq = await api('POST', '/api/v1/admin/live-tracking-requests', 'driver326-token', {
      driver_id: 'EMP-UAT-326',
      duration_minutes: 10,
    });
    assert.equal(driverAdminReq.status, 403);

    const health = await api('GET', '/health', null);
    assert.equal(health.status, 200);
    const serialized = JSON.stringify(health.json);
    assert.equal(serialized.includes('refresh_token'), false);
    assert.equal(serialized.includes('client_secret'), false);
  });

  // ==========================================================
  // H. PHASE 7.2B COMPLETE SYNC CONTRACT & ASSIGNED ROUTE DAY
  // ==========================================================
  await t.test('H1. Sync device validation, STOP_DEFER, quantities, ROUTE_STATUS_UPDATE, Office Closed guard, and assigned Route Day', async () => {
    // Missing device_id -> 400
    const missingDev = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'EVT-72B-MISSING-DEV',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_ARRIVAL',
      client_timestamp: '2026-12-09T10:00:00Z',
    });
    assert.equal(missingDev.status, 400);

    // Unsupported event -> 400
    const badType = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'EVT-72B-BAD-TYPE',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'PHOTO_UPLOAD',
      client_timestamp: '2026-12-09T10:00:00Z',
    });
    assert.equal(badType.status, 400);

    // Unauthorized / another driver's device -> 403
    const hijackDev = await api('POST', '/api/v1/sync/events', 'driver327-token', {
      event_id: 'EVT-72B-HIJACK',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-200',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_ARRIVAL',
      client_timestamp: '2026-12-09T10:00:00Z',
    });
    assert.equal(hijackDev.status, 403);

    // STOP_COMPLETE forwards not_present_quantity and left_behind_quantity to Route_Stops
    const comp = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'EVT-72B-COMP-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_COMPLETE',
      actual_container_quantity: 2,
      not_present_quantity: 1,
      left_behind_quantity: 1,
      actual_weight_lb: 310.25,
      driver_notes: 'All good',
      client_timestamp: '2026-12-09T10:15:00Z',
    });
    assert.equal(comp.status, 201);
    assert.equal(comp.json.data.synced, true);
    assert.equal(creator.routeStops['STOP-UAT-1'].Status, 'Completed');
    assert.equal(creator.routeStops['STOP-UAT-1'].Not_Present_Quantity, 1);
    assert.equal(creator.routeStops['STOP-UAT-1'].Left_Behind_Quantity, 1);

    // STOP_DEFER updates Route_Stops to Deferred and creates Note execution
    const defer = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'EVT-72B-DEFER-1',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      event_type: 'STOP_DEFER',
      defer_reason: 'Customer Closed',
      driver_notes: 'Customer Closed — gate locked',
      client_timestamp: '2026-12-09T10:20:00Z',
    });
    assert.equal(defer.status, 201);
    assert.equal(defer.json.data.synced, true);
    assert.equal(creator.routeStops['STOP-UAT-1'].Status, 'Deferred');

    // ROUTE_STATUS_UPDATE marks Route_Days Driver Completed
    const routeDone = await api('POST', '/api/v1/sync/events', 'driver326-token', {
      event_id: 'EVT-72B-ROUTE-DONE',
      device_id: 'UAT-TAB-326',
      session_id: 'UAT-SESS-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'ROUTE',
      event_type: 'ROUTE_STATUS_UPDATE',
      status: 'Driver Completed',
      client_timestamp: '2026-12-09T16:30:00Z',
    });
    assert.equal(routeDone.status, 201);
    assert.equal(creator.routeDays['RD-UAT-100'].Status, 'Driver Completed');

    // Office Closed protection: admin attempt or driver attempt cannot overwrite Office Closed
    const closedGuard = await api('POST', '/api/v1/sync/events', 'admin-token', {
      event_id: 'EVT-72B-CLOSED-GUARD',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-CLOSED',
      route_stop_id: 'ROUTE',
      event_type: 'ROUTE_STATUS_UPDATE',
      status: 'Driver Completed',
      client_timestamp: '2026-12-09T16:35:00Z',
    });
    assert.equal(closedGuard.status, 202);
    assert.equal(closedGuard.json.data.synced, false);
    assert.equal(closedGuard.json.data.retryable, false);
    assert.equal(creator.routeDays['RD-UAT-CLOSED'].Status, 'Office Closed');

    // Assigned Route Day endpoint: driver receives own route, 403 for another driver
    const myRoute = await api('GET', '/api/v1/routes/assigned', 'driver326-token');
    assert.equal(myRoute.status, 200);
    assert.equal(myRoute.json.data.route_day_id, 'RD-UAT-100');
    assert.equal(myRoute.json.data.stops.length, 1);

    const crossRoute = await api('GET', '/api/v1/routes/assigned?driver_id=EMP-UAT-327', 'driver326-token');
    assert.equal(crossRoute.status, 403);
  });

  // ==========================================================
  // I. PHASE 7.2C SECURE PHOTO UPLOAD & CREATOR LINKING
  // ==========================================================
  await t.test('I1. Attachment prepare-upload validation, Stratus verification, Creator linking, failure & retry', async () => {
    // Reject client-supplied object_key
    const customKey = await api('POST', '/api/v1/attachments/prepare-upload', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      mime_type: 'image/jpeg',
      size_bytes: 2048,
      object_key: 'arbitrary/path.jpg',
    });
    assert.equal(customKey.status, 400);

    // Reject unauthorized device (driver327 using driver326's device)
    const badDev = await api('POST', '/api/v1/attachments/prepare-upload', 'driver327-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-200',
      route_stop_id: 'STOP-UAT-1',
      mime_type: 'image/jpeg',
      size_bytes: 2048,
    });
    assert.equal(badDev.status, 403);

    // Reject invalid MIME and oversized file
    const badMime = await api('POST', '/api/v1/attachments/prepare-upload', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      mime_type: 'application/pdf',
      size_bytes: 2048,
    });
    assert.equal(badMime.status, 400);

    const tooBig = await api('POST', '/api/v1/attachments/prepare-upload', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      mime_type: 'image/jpeg',
      size_bytes: 20 * 1024 * 1024,
    });
    assert.equal(tooBig.status, 400);

    // Reject invalid stop reference
    const badStop = await api('POST', '/api/v1/attachments/prepare-upload', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-DOES-NOT-EXIST',
      mime_type: 'image/jpeg',
      size_bytes: 2048,
    });
    assert.equal(badStop.status, 404);

    // Valid prepare-upload
    const prep = await api('POST', '/api/v1/attachments/prepare-upload', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      mime_type: 'image/jpeg',
      file_extension: 'jpg',
      size_bytes: 2048,
    });
    assert.equal(prep.status, 200);
    assert.equal(prep.json.data.bucket_name, 'od-driver-attachments');
    assert.equal(prep.json.data.object_key, 'stops/STOP-UAT-1/EMP-UAT-326/PHO-72C-1.jpg');
    assert.equal(prep.json.data.method, 'PUT');
    assert.equal(prep.json.data.expires_in_seconds, 300);

    // Complete before Stratus upload -> 502 STRATUS_OBJECT_NOT_FOUND
    const missingObj = await api('POST', '/api/v1/attachments/complete', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      object_key: prep.json.data.object_key,
    });
    assert.equal(missingObj.status, 502);

    // Simulate successful Stratus PUT, then Creator linking failure -> 202 retryable
    stratusObjects.set(prep.json.data.object_key, { size: 2048, contentLength: 2048, content_type: 'image/jpeg' });
    creator.failNextExecCalls = 1;
    const linkFail = await api('POST', '/api/v1/attachments/complete', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      object_key: prep.json.data.object_key,
    });
    assert.equal(linkFail.status, 202);
    assert.equal(linkFail.json.data.verified, true);
    assert.equal(linkFail.json.data.synced, false);
    assert.equal(linkFail.json.data.retryable, true);

    // Retry complete -> 201 synced and Stop_Executions Photo created with Stratus_Object_Key & Attachment_MIME_Type
    const execCountBefore = creator.stopExecutions.length;
    const linkOk = await api('POST', '/api/v1/attachments/complete', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      object_key: prep.json.data.object_key,
    });
    assert.equal(linkOk.status, 201);
    assert.equal(linkOk.json.data.synced, true);
    assert.equal(creator.stopExecutions.length, execCountBefore + 1);
    assert.equal(creator.stopExecutions.at(-1).Event_Type, 'Photo');
    assert.equal(creator.stopExecutions.at(-1).Stratus_Object_Key, prep.json.data.object_key);
    assert.equal(creator.stopExecutions.at(-1).Attachment_MIME_Type, 'image/jpeg');

    // Duplicate complete -> 200 duplicate: true, no extra Creator record
    const dupComplete = await api('POST', '/api/v1/attachments/complete', 'driver326-token', {
      client_event_id: 'PHO-72C-1',
      device_id: 'UAT-TAB-326',
      route_day_id: 'RD-UAT-100',
      route_stop_id: 'STOP-UAT-1',
      object_key: prep.json.data.object_key,
    });
    assert.equal(dupComplete.status, 200);
    assert.equal(dupComplete.json.data.duplicate, true);
    assert.equal(creator.stopExecutions.length, execCountBefore + 1);
  });

  // ==========================================================
  // J. PHASE 7.2E CREATOR V2.1 /DATA/ URL & US DC DEFAULTS
  // ==========================================================
  await t.test('J1. CreatorClient defaults to US (.com) and includes /data/ in v2.1 URL', async () => {
    const cfg = loadEnvConfig();
    assert.equal(cfg.creator.accountsUrl, 'https://accounts.zoho.com/oauth/v2/token');
    assert.equal(cfg.creator.baseUrl, 'https://www.zohoapis.com/creator/v2.1');

    const clientWithoutData = new CreatorClient(cfg.creator);
    assert.equal(
      clientWithoutData.buildUrl('/report/All_Employees'),
      'https://www.zohoapis.com/creator/v2.1/data/organicdiversionllc/organic-diversion/report/All_Employees'
    );

    const clientWithData = new CreatorClient({
      ...cfg.creator,
      baseUrl: 'https://www.zohoapis.com/creator/v2.1/data/',
    });
    assert.equal(
      clientWithData.buildUrl('/report/All_Employees'),
      'https://www.zohoapis.com/creator/v2.1/data/organicdiversionllc/organic-diversion/report/All_Employees'
    );

    // Creator code 9280 (no records matching criteria) must return [] rather than throwing 502
    const emptyClient = new CreatorClient(
      { ...cfg.creator, clientId: 'cid', clientSecret: 'sec', refreshToken: 'rt' },
      { maxCreatorRetries: 0, retryBaseDelayMs: 1 },
      async (url) => {
        if (String(url).includes('oauth/v2/token')) {
          return { ok: true, status: 200, json: async () => ({ access_token: 'tok', expires_in: 3600 }) };
        }
        return {
          ok: false,
          status: 400,
          json: async () => ({ code: 9280, message: 'No records found matching the given criteria.' }),
        };
      }
    );
    const rows = await emptyClient.getRecords('All_Employees', 'Driver_Login_Email == "admin@test.com"');
    assert.deepEqual(rows, []);
  });

  // ==========================================================
  // K. PHASE 7.3 ROUTE DATA ENRICHMENT (BATCH LOOKUPS & GRACEFUL FALLBACKS)
  // ==========================================================
  await t.test('K1. RouteService enriches Route, Vehicle_No, Service, Site, Customer without N+1 calls', async () => {
    const { RouteService } = require('../src/services/routeService');
    let reportCalls = 0;
    const fakeCreator = {
      getRecords: async (report) => {
        reportCalls++;
        if (report === 'All_Route_Day_Assignments') {
          return [{
            ID: 'RDA-1',
            Route_Day: { ID: 'RD-1' },
            Employee: { ID: 'EMP-1' },
            Vehicle: { ID: 'VEH-1', Vehicle_No: '422', zc_display_value: '422' },
            Assignment_Role: 'Driver',
            Status: 'Active',
          }];
        }
        if (report === 'Route_Stops_Report') {
          return [
            { ID: 'S-1', Sequence_No: 1, Status: 'Planned', Service: { ID: 'SVC-1' }, Planned_Container_Quantity: 4 },
            { ID: 'S-2', Sequence_No: 2, Status: 'Planned', Service: {}, Planned_Container_Quantity: 2 },
          ];
        }
        if (report === 'All_Routes') return [{ ID: 'R-1', Route_No: '3105', Route_Name: 'Wednesday AM 422' }];
        if (report === 'All_Services') {
          return [{
            ID: 'SVC-1',
            Site: { ID: 'SITE-1' },
            Customer_NO: { ID: 'CUST-1' },
            Material: { zc_display_value: 'Food Organics' },
            Service_Type_Reference: { zc_display_value: 'Commercial Organics' },
            Container_Types: { zc_display_value: '64-gal Cart' },
            Driver_Instructions: 'Check for contamination',
          }];
        }
        if (report === 'All_Sites') {
          return [{
            ID: 'SITE-1',
            Site_Name: 'Loading Dock A',
            Collection_Address: { zc_display_value: '1200 Market St, Philadelphia, PA 19107', latitude: 39.9519, longitude: -75.1597 },
            Gate_Instructions: 'Ring bell at rear dock',
          }];
        }
        if (report === 'All_Customers') return [{ ID: 'CUST-1', Customer_Name: 'Green Valley Market' }];
        return [];
      },
      getRecordById: async () => ({
        ID: 'RD-1',
        Service_Date: '09-Dec-2026',
        Status: 'Dispatched',
        Route: { ID: 'R-1' },
      }),
    };

    const routeSvc = new RouteService({ creatorClient: fakeCreator });
    const res = await routeSvc.getAssignedRouteDay({ role: 'DRIVER', driverId: 'EMP-1' });
    assert.equal(res.route_number, '3105');
    assert.equal(res.route_name, 'Wednesday AM 422');
    assert.equal(res.vehicle_number, '422');
    assert.equal(res.stops[0].customer_name, 'Green Valley Market');
    assert.equal(res.stops[0].site_name, 'Loading Dock A');
    assert.equal(res.stops[0].address, '1200 Market St, Philadelphia, PA 19107');
    assert.equal(res.stops[0].driver_instructions, 'Check for contamination');
    assert.equal(res.stops[0].gate_instructions, 'Ring bell at rear dock');
    // Stop 2 with missing Service lookup degrades gracefully
    assert.equal(res.stops[1].customer_name, 'Customer');
    assert.equal(reportCalls, 6); // Batch calls only, zero N+1
  });

  await t.test('L1. CreatorClient handles 9220 empty report and surfaces HTTP 200 payload.error/result', async () => {
    const { CreatorClient } = require('../src/repositories/creatorClient');
    const mockFetch = async (url) => {
      if (String(url).includes('accounts.zoho.com')) {
        return { ok: true, status: 200, json: async () => ({ access_token: 'tok-1', expires_in: 3600 }) };
      }
      if (String(url).includes('All_Executions')) {
        return {
          ok: false,
          status: 400,
          json: async () => ({ code: 9220, message: 'No records exist in this report.' }),
        };
      }
      return {
        ok: true,
        status: 200,
        json: async () => ({
          code: 3002,
          error: { Latitude: 'Value exceeds max length 10' },
          result: [{ code: 3002 }],
        }),
      };
    };

    const client = new CreatorClient(
      {
        ...loadEnvConfig().creator,
        clientId: 'cid',
        clientSecret: 'sec',
        refreshToken: 'ref',
      },
      { maxCreatorRetries: 0, retryBaseDelayMs: 1 },
      mockFetch
    );

    const empty = await client.getRecords('All_Executions');
    assert.deepEqual(empty, []);

    await assert.rejects(
      () => client.addRecord('Stop_Executions', { Route_Stop: 'S1' }),
      (err) => {
        assert.match(err.message, /Creator 3002/);
        assert.match(err.message, /Value exceeds max length 10/);
        return true;
      }
    );
  });

  await t.test('L2. formatCreatorCoordinate fits max_char=10 without silent truncation and preserves Catalyst full precision', async () => {
    const { SyncService, formatCreatorCoordinate } = require('../src/services/syncService');

    assert.equal(String(formatCreatorCoordinate(40.2095759876, 'latitude')).length <= 10, true);
    assert.equal(formatCreatorCoordinate(-75.1085974321, 'longitude'), -75.108597);
    assert.equal(String(formatCreatorCoordinate(-122.4194156789, 'longitude')).length <= 10, true);
    assert.throws(() => formatCreatorCoordinate(-122.4194, 'longitude', 3), /max_char=3/);

    const store = new MemoryCatalystStore();
    await store.insertRow('DeviceRegistrations', {
      Device_ID: 'DEV-1',
      Driver_ID: 'EMP-1',
      Registration_Status: 'ACTIVE',
    });

    const createdPayloads = [];
    let stopExecRecords = [];
    const fakeCreator = {
      isConfigured: () => true,
      getRecords: async (report, criteria) => {
        if (report === 'All_Route_Day_Assignments') return [{ Route_Day: { ID: 'RD-1' } }];
        if (report === 'All_Executions' && String(criteria).includes('EVT-PREC-1')) {
          return stopExecRecords;
        }
        return [];
      },
      addRecord: async (form, data) => {
        createdPayloads.push(data);
        stopExecRecords = [{ ID: 'EXEC-999' }];
        return { ID: 'EXEC-999' };
      },
      updateRecordById: async () => ({}),
    };

    const svc = new SyncService({ store, creatorClient: fakeCreator });
    const auth = { role: 'DRIVER', driverId: 'EMP-1', employeeName: 'Javier Morales' };
    const event = {
      event_id: 'EVT-PREC-1',
      event_type: 'STOP_ARRIVAL',
      route_day_id: 'RD-1',
      route_stop_id: 'STOP-1',
      device_id: 'DEV-1',
      client_timestamp: new Date().toISOString(),
      latitude: 40.2095759876,
      longitude: -122.4194156789,
    };

    const first = await svc.submitEvent(auth, event);
    assert.equal(first.synced, true);
    assert.equal(first.creator_record_id, 'EXEC-999');
    assert.equal(String(createdPayloads[0].Latitude).length <= 10, true);
    assert.equal(String(createdPayloads[0].Longitude).length <= 10, true);

    // Retry same event -> idempotent, zero duplicate Creator records
    const second = await svc.submitEvent(auth, event);
    assert.equal(second.duplicate, true);
    assert.equal(createdPayloads.length, 1);
  });
});
