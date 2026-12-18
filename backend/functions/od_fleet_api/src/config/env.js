'use strict';

/**
 * Environment configuration loader.
 * Never hardcode OAuth secrets or tokens; read strictly from process.env.
 */
function loadEnvConfig() {
  return {
    nodeEnv: process.env.NODE_ENV || 'development',
    catalystProjectId: process.env.CATALYST_PROJECT_ID || '179945000000014023',
    catalystOrgId: process.env.CATALYST_ORG_ID || '950513011',
    creator: {
      baseUrl: process.env.CREATOR_API_BASE_URL || 'https://www.zohoapis.com/creator/v2.1',
      accountsUrl: process.env.ZOHO_ACCOUNTS_URL || 'https://accounts.zoho.com/oauth/v2/token',
      ownerName: process.env.CREATOR_OWNER_NAME || 'organicdiversionllc',
      appLinkName: process.env.CREATOR_APP_LINK_NAME || 'organic-diversion',
      environment: process.env.CREATOR_ENVIRONMENT || 'development',
      clientId: process.env.CREATOR_CLIENT_ID || '',
      clientSecret: process.env.CREATOR_CLIENT_SECRET || '',
      refreshToken: process.env.CREATOR_REFRESH_TOKEN || '',
    },
    stratus: {
      bucketName: process.env.STRATUS_BUCKET_NAME || 'od-driver-attachments',
      maxFileSizeBytes: Number(process.env.MAX_ATTACHMENT_BYTES || 10 * 1024 * 1024),
    },
    sync: {
      maxCreatorRetries: Number(process.env.MAX_CREATOR_RETRIES || 3),
      retryBaseDelayMs: Number(process.env.RETRY_BASE_DELAY_MS || 250),
    },
    adminEmails: (process.env.ADMIN_EMAILS || '')
      .split(',')
      .map((s) => s.trim().toLowerCase())
      .filter(Boolean),
  };
}

module.exports = { loadEnvConfig };
