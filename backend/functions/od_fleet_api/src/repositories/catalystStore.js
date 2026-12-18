'use strict';

/**
 * Production Catalyst Data Store & ZCQL repository wrapper.
 * Respects Catalyst's 300-row ZCQL query cap and provides clean table operations.
 */
class CatalystStore {
  constructor(catalystApp) {
    this.catalystApp = catalystApp;
    this.datastore = catalystApp.datastore();
    this.zcql = catalystApp.zcql();
  }

  async insertRow(tableName, row) {
    const table = this.datastore.table(tableName);
    return table.insertRow(row);
  }

  async updateRow(tableName, row) {
    if (!row || !row.ROWID) {
      throw new Error(`updateRow(${tableName}) requires ROWID`);
    }
    const table = this.datastore.table(tableName);
    return table.updateRow(row);
  }

  async query(zcqlQuery) {
    const rows = await this.zcql.executeZCQLQuery(zcqlQuery);
    return Array.isArray(rows) ? rows : [];
  }

  async findOne(tableName, whereClause) {
    const rows = await this.query(`SELECT * FROM ${tableName} WHERE ${whereClause} LIMIT 0, 1`);
    if (!rows.length) return null;
    return rows[0][tableName] || rows[0];
  }

  async findMany(tableName, whereClause = '', { offset = 0, limit = 100, orderBy = '' } = {}) {
    const safeLimit = Math.min(Math.max(Number(limit) || 50, 1), 300);
    const safeOffset = Math.max(Number(offset) || 0, 0);
    const whereSql = whereClause ? ` WHERE ${whereClause}` : '';
    const orderSql = orderBy ? ` ORDER BY ${orderBy}` : '';
    const rows = await this.query(
      `SELECT * FROM ${tableName}${whereSql}${orderSql} LIMIT ${safeOffset}, ${safeLimit}`
    );
    return rows.map((r) => r[tableName] || r);
  }
}

function escapeZcqlString(val) {
  return String(val).replace(/\\/g, '\\\\').replace(/'/g, "\\'");
}

module.exports = { CatalystStore, escapeZcqlString };
