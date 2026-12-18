'use strict';

const { UpstreamError } = require('../../src/shared/errors');

/**
 * Mock Zoho Creator API v2.1 client for automated testing.
 * Supports failure injection, idempotent record lookups, and call counting.
 */
class MockCreatorClient {
  constructor() {
    this.seq = 5000;
    this.failNextCalls = 0;
    this.failNextIssueCalls = 0;
    this.failNextExecCalls = 0;
    this.employees = [
      {
        ID: 'EMP-UAT-326',
        Employee_Name: 'DEMO Driver 326',
        Driver_Login_Email: 'driver326@organicdiversion.com',
        Mobile_App_Enabled: 'true',
        Driver_Active_Status: 'Active',
      },
      {
        ID: 'EMP-UAT-327',
        Employee_Name: 'DEMO Driver 327',
        Driver_Login_Email: 'driver327@organicdiversion.com',
        Mobile_App_Enabled: 'true',
        Driver_Active_Status: 'Active',
      },
    ];
    this.routeDays = {
      'RD-UAT-100': {
        ID: 'RD-UAT-100',
        Status: 'Dispatched',
        Service_Date: '08-Dec-2026',
        Route: { ID: 'R-326', Route_No: 'UAT-ROUTE-326', Route_Name: 'UAT Route 326' },
      },
      'RD-UAT-200': {
        ID: 'RD-UAT-200',
        Status: 'Dispatched',
        Service_Date: '08-Dec-2026',
        Route: { ID: 'R-327', Route_No: 'UAT-ROUTE-327', Route_Name: 'UAT Route 327' },
      },
      'RD-UAT-CLOSED': {
        ID: 'RD-UAT-CLOSED',
        Status: 'Office Closed',
        Service_Date: '07-Dec-2026',
      },
    };
    this.assignments = [
      {
        ID: 'RDA-1',
        Route_Day: { ID: 'RD-UAT-100' },
        Employee: { ID: 'EMP-UAT-326' },
        Vehicle: { ID: 'VEH-326' },
        Assignment_Role: 'Driver',
        Status: 'Active',
      },
      {
        ID: 'RDA-2',
        Route_Day: { ID: 'RD-UAT-200' },
        Employee: { ID: 'EMP-UAT-327' },
        Vehicle: { ID: 'VEH-327' },
        Assignment_Role: 'Driver',
        Status: 'Active',
      },
    ];
    this.routeStops = {
      'STOP-UAT-1': {
        ID: 'STOP-UAT-1',
        Route_Day: { ID: 'RD-UAT-100' },
        Sequence_No: 1,
        Customer_Name: 'Green Valley Market',
        Site_Name: 'Loading Dock A',
        Address: '1200 Market St, Philadelphia, PA',
        Material: 'Food Organics',
        Planned_Container_Quantity: 4,
        Status: 'Assigned',
      },
    };
    this.stopExecutions = [];
    this.issues = [];
  }

  isConfigured() {
    return true;
  }

  maybeFail() {
    if (this.failNextCalls > 0) {
      this.failNextCalls--;
      throw new UpstreamError('CREATOR_API_ERROR', 'Simulated Creator API 503 failure', {
        retryable: true,
        statusCode: 502,
      });
    }
  }

  async getRecords(reportLinkName, criteria = '') {
    this.maybeFail();
    if (reportLinkName === 'All_Employees') {
      const m = criteria.match(/Driver_Login_Email\s*==\s*"([^"]+)"/);
      if (m) return this.employees.filter((e) => e.Driver_Login_Email === m[1]);
      return this.employees;
    }
    if (reportLinkName === 'All_Route_Day_Assignments') {
      const rd = criteria.match(/Route_Day\s*==\s*([^\s&]+)/)?.[1];
      const emp = criteria.match(/Employee\s*==\s*([^\s&]+)/)?.[1];
      return this.assignments.filter(
        (a) => (!rd || a.Route_Day.ID === rd) && (!emp || a.Employee.ID === emp) && a.Status === 'Active'
      );
    }
    if (reportLinkName === 'All_Executions') {
      const cid = criteria.match(/Client_Event_ID\s*==\s*"([^"]+)"/)?.[1];
      return cid ? this.stopExecutions.filter((e) => e.Client_Event_ID === cid) : this.stopExecutions;
    }
    if (reportLinkName === 'All_Issues') {
      if (this.failNextIssueCalls > 0) {
        this.failNextIssueCalls--;
        throw new UpstreamError('CREATOR_API_ERROR', 'Simulated Creator API 503 failure', {
          retryable: true,
          statusCode: 502,
        });
      }
      const cid = criteria.match(/Client_Event_ID\s*==\s*"([^"]+)"/)?.[1];
      return cid ? this.issues.filter((i) => i.Client_Event_ID === cid) : this.issues;
    }
    if (reportLinkName === 'Route_Stops_Report') {
      const rd = criteria.match(/Route_Day\s*==\s*([^\s&]+)/)?.[1];
      return Object.values(this.routeStops).filter(
        (s) => !rd || String(s.Route_Day?.ID || s.Route_Day) === rd
      );
    }
    return [];
  }

  async getRecordById(reportLinkName, recordId) {
    this.maybeFail();
    if (reportLinkName === 'All_Route_Days') {
      return this.routeDays[recordId] || null;
    }
    return null;
  }

  async addRecord(formLinkName, data) {
    this.maybeFail();
    if (formLinkName === 'Stop_Executions' && this.failNextExecCalls > 0) {
      this.failNextExecCalls--;
      throw new UpstreamError('CREATOR_API_ERROR', 'Simulated Creator Stop_Executions 503 failure', {
        retryable: true,
        statusCode: 502,
      });
    }
    const id = `CR-${++this.seq}`;
    const record = { ID: id, ...data };
    if (formLinkName === 'Stop_Executions') this.stopExecutions.push(record);
    if (formLinkName === 'Issues') this.issues.push(record);
    return record;
  }

  async updateRecordById(reportLinkName, recordId, data) {
    this.maybeFail();
    if (reportLinkName === 'Route_Stops_Report' && this.routeStops[recordId]) {
      Object.assign(this.routeStops[recordId], data);
      return this.routeStops[recordId];
    }
    if (reportLinkName === 'All_Route_Days' && this.routeDays[recordId]) {
      Object.assign(this.routeDays[recordId], data);
      return this.routeDays[recordId];
    }
    return { ID: recordId, ...data };
  }
}

module.exports = { MockCreatorClient };
