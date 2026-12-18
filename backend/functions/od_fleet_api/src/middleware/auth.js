'use strict';

const { UnauthorizedError, ForbiddenError } = require('../shared/errors');

/**
 * Catalyst authentication middleware.
 * Resolves the authenticated Catalyst user and maps them to a Driver (Employees) or Admin role.
 */
function createAuthMiddleware({ envConfig, creatorClient, authResolver }) {
  return async function authenticate(req, res, next) {
    try {
      const authUser = authResolver
        ? await authResolver(req)
        : await resolveCatalystUser(req);

      if (!authUser || !authUser.email) {
        throw new UnauthorizedError('Valid Catalyst authentication session is required');
      }

      const normalizedEmail = String(authUser.email).trim().toLowerCase();
      const roleName = String(authUser.roleName || '').trim();
      const isAdmin =
        roleName === 'App Administrator' ||
        roleName === 'ADMIN' ||
        envConfig.adminEmails.includes(normalizedEmail);

      let employee = null;
      if (creatorClient.isConfigured()) {
        const matches = await creatorClient.getRecords(
          'All_Employees',
          `Driver_Login_Email == "${normalizedEmail}"`
        );
        if (matches.length > 0) {
          employee = matches[0];
        }
      } else if (authUser.driverId) {
        // Test/bootstrap fallback when Creator OAuth is not configured in unit tests
        employee = {
          ID: authUser.driverId,
          Employee_Name: authUser.name || normalizedEmail,
          Driver_Login_Email: normalizedEmail,
          Mobile_App_Enabled: 'true',
          Driver_Active_Status: 'Active',
        };
      }

      if (!isAdmin) {
        if (!employee) {
          throw new ForbiddenError('Authenticated user is not linked to an authorized driver record');
        }
        const appEnabled = employee.Mobile_App_Enabled === true || employee.Mobile_App_Enabled === 'true';
        const activeStatus = employee.Driver_Active_Status || employee.Status;
        if (!appEnabled || (activeStatus && activeStatus !== 'Active')) {
          throw new ForbiddenError('Driver mobile access is disabled or inactive');
        }
      }

      req.auth = {
        userId: String(authUser.userId || ''),
        zuid: String(authUser.zuid || ''),
        email: normalizedEmail,
        role: isAdmin ? 'ADMIN' : 'DRIVER',
        driverId: employee ? String(employee.ID) : null,
        employeeName: employee ? employee.Employee_Name : authUser.name || normalizedEmail,
      };

      return next();
    } catch (err) {
      return next(err);
    }
  };
}

async function resolveCatalystUser(req) {
  if (!req.catalystApp) {
    return null;
  }
  const userMgmt = req.catalystApp.userManagement();
  const currentUser = await userMgmt.getCurrentUser();
  if (!currentUser || !currentUser.email_id) {
    return null;
  }
  return {
    userId: currentUser.user_id,
    zuid: currentUser.zuid,
    email: currentUser.email_id,
    name: `${currentUser.first_name || ''} ${currentUser.last_name || ''}`.trim(),
    roleName: currentUser.role_details?.role_name || 'App User',
  };
}

module.exports = { createAuthMiddleware };
