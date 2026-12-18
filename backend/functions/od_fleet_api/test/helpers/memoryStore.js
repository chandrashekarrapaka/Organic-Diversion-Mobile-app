'use strict';

/**
 * In-memory Catalyst Data Store simulator for automated API tests.
 * Enforces unique keys, 4-decimal double rounding (matching Catalyst behavior),
 * and Catalyst's 300-row ZCQL query cap.
 */
class MemoryCatalystStore {
  constructor() {
    this.seq = 1000;
    this.tables = {
      DriverSessions: [],
      BreakRecords: [],
      DriverLocationBatches: [],
      DriverLatestLocation: [],
      DeviceRegistrations: [],
      TrackingConfig: [],
      LiveTrackingRequests: [],
      DriverSyncEvents: [],
    };
    this.uniqueCols = {
      DriverSessions: 'Session_ID',
      BreakRecords: 'Break_ID',
      DriverLocationBatches: 'Batch_ID',
      DriverLatestLocation: 'Driver_ID',
      DeviceRegistrations: 'Device_ID',
      TrackingConfig: 'Config_ID',
      LiveTrackingRequests: 'Request_ID',
      DriverSyncEvents: 'Event_ID',
    };
    this.doubleCols = new Set([
      'Check_In_Latitude', 'Check_In_Longitude', 'Check_Out_Latitude', 'Check_Out_Longitude',
      'Start_Latitude', 'Start_Longitude', 'End_Latitude', 'End_Longitude',
      'Latitude', 'Longitude', 'Accuracy', 'Speed', 'Heading',
    ]);
  }

  seedTrackingDefaults() {
    const base = {
      Config_Version: 1,
      Moving_Capture_Seconds: 30,
      Stationary_Capture_Seconds: 120,
      Break_Capture_Seconds: 300,
      Normal_Upload_Seconds: 300,
      Dispatcher_Refresh_Seconds: 30,
      Live_Capture_Seconds: 10,
      Live_Upload_Seconds: 30,
      Maximum_Live_Duration_Minutes: 20,
      Geofence_Radius_Meters: 100,
      GPS_Accuracy_Threshold_Meters: 50,
      Raw_GPS_Retention_Days: 30,
      Aggregated_History_Retention_Days: 180,
      Is_Active: true,
      Effective_From: '2026-12-08 00:00:00',
      Modified_Time: '2026-12-08 15:58:00',
    };
    this.tables.TrackingConfig.push(
      { ROWID: '1', Config_ID: 'CFG-NORMAL-V1', Profile_Name: 'NORMAL', ...base },
      { ROWID: '2', Config_ID: 'CFG-BREAK-V1', Profile_Name: 'BREAK', ...base, Moving_Capture_Seconds: 300, Stationary_Capture_Seconds: 300 },
      { ROWID: '3', Config_ID: 'CFG-LIVE_TRACKING-V1', Profile_Name: 'LIVE_TRACKING', ...base, Moving_Capture_Seconds: 10, Stationary_Capture_Seconds: 10, Break_Capture_Seconds: 10, Normal_Upload_Seconds: 30, Dispatcher_Refresh_Seconds: 10 }
    );
  }

  normalizeRow(row) {
    const out = { ...row };
    for (const [k, v] of Object.entries(out)) {
      if (this.doubleCols.has(k) && v !== null && v !== undefined && v !== '') {
        out[k] = Number(Number(v).toFixed(4));
      }
    }
    return out;
  }

  async insertRow(tableName, row) {
    const rows = this.tables[tableName];
    if (!rows) throw new Error(`Unknown table ${tableName}`);
    const uniqueCol = this.uniqueCols[tableName];
    if (uniqueCol && row[uniqueCol] !== undefined) {
      if (rows.some((r) => String(r[uniqueCol]) === String(row[uniqueCol]))) {
        throw new Error(`Duplicate value for unique column ${tableName}.${uniqueCol}`);
      }
    }
    const created = {
      ROWID: String(++this.seq),
      ...this.normalizeRow(row),
    };
    rows.push(created);
    return { ...created };
  }

  async updateRow(tableName, row) {
    const rows = this.tables[tableName];
    if (!rows) throw new Error(`Unknown table ${tableName}`);
    const idx = rows.findIndex((r) => String(r.ROWID) === String(row.ROWID));
    if (idx === -1) throw new Error(`ROWID ${row.ROWID} not found in ${tableName}`);
    rows[idx] = { ...rows[idx], ...this.normalizeRow(row) };
    return { ...rows[idx] };
  }

  async findOne(tableName, whereClause) {
    const matches = await this.findMany(tableName, whereClause, { limit: 1 });
    return matches[0] || null;
  }

  async findMany(tableName, whereClause = '', { offset = 0, limit = 100, orderBy = '' } = {}) {
    const rows = this.tables[tableName] || [];
    let filtered = rows.filter((r) => matchesWhere(r, whereClause));
    if (orderBy) {
      const [col, dir] = orderBy.trim().split(/\s+/);
      const desc = (dir || 'ASC').toUpperCase() === 'DESC';
      filtered = [...filtered].sort((a, b) => {
        const av = a[col] ?? '';
        const bv = b[col] ?? '';
        return desc ? String(bv).localeCompare(String(av)) : String(av).localeCompare(String(bv));
      });
    }
    const safeLimit = Math.min(Math.max(Number(limit) || 50, 1), 300);
    const safeOffset = Math.max(Number(offset) || 0, 0);
    return filtered.slice(safeOffset, safeOffset + safeLimit).map((r) => ({ ...r }));
  }
}

function matchesWhere(row, whereClause) {
  if (!whereClause || !whereClause.trim()) return true;
  const parts = whereClause.split(/\s+AND\s+/i);
  return parts.every((cond) => {
    const inMatch = cond.match(/^(\w+)\s+IN\s*\((.+)\)$/i);
    if (inMatch) {
      const col = inMatch[1];
      const vals = inMatch[2].split(',').map((s) => s.trim().replace(/^'|'$/g, ''));
      return vals.includes(String(row[col]));
    }
    const opMatch = cond.match(/^(\w+)\s*(=|>=|<=)\s*(.+)$/);
    if (!opMatch) return true;
    const [, col, op, rawVal] = opMatch;
    const val = rawVal.trim();
    if (val === 'true' || val === 'false') {
      return Boolean(row[col]) === (val === 'true');
    }
    const cleanVal = val.replace(/^'|'$/g, '');
    const rowVal = String(row[col] ?? '');
    if (op === '=') return rowVal === cleanVal;
    if (op === '>=') return rowVal >= cleanVal;
    if (op === '<=') return rowVal <= cleanVal;
    return true;
  });
}

module.exports = { MemoryCatalystStore };
