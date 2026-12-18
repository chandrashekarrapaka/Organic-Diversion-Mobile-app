'use strict';

const { UpstreamError } = require('../shared/errors');

/**
 * Server-side Zoho Creator REST API v2.1 client.
 * Manages OAuth 2.0 refresh-token exchange, token caching, 401 refresh, and bounded retries.
 * Never exposes OAuth credentials to callers or logs.
 */
class CreatorClient {
  constructor(creatorConfig, syncConfig = { maxCreatorRetries: 3, retryBaseDelayMs: 250 }, fetchImpl = global.fetch) {
    this.config = creatorConfig;
    this.maxRetries = syncConfig.maxCreatorRetries ?? 3;
    this.retryBaseDelayMs = syncConfig.retryBaseDelayMs ?? 250;
    this.fetch = fetchImpl;
    this.cachedToken = null;
    this.tokenExpiresAtMs = 0;
  }

  isConfigured() {
    return Boolean(this.config.clientId && this.config.clientSecret && this.config.refreshToken);
  }

  async getAccessToken(forceRefresh = false) {
    if (!this.isConfigured()) {
      throw new UpstreamError(
        'CREATOR_OAUTH_NOT_CONFIGURED',
        'Zoho Creator OAuth credentials are not configured on the server',
        { retryable: false, statusCode: 503 }
      );
    }

    const now = Date.now();
    if (!forceRefresh && this.cachedToken && now < this.tokenExpiresAtMs - 60_000) {
      return this.cachedToken;
    }

    const params = new URLSearchParams({
      refresh_token: this.config.refreshToken,
      client_id: this.config.clientId,
      client_secret: this.config.clientSecret,
      grant_type: 'refresh_token',
    });

    const resp = await this.fetch(this.config.accountsUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: params.toString(),
    });

    const body = await resp.json().catch(() => ({}));
    if (!resp.ok || !body.access_token) {
      throw new UpstreamError(
        'CREATOR_OAUTH_ERROR',
        `Failed to refresh Zoho Creator OAuth token (HTTP ${resp.status})`,
        { retryable: resp.status >= 500 || resp.status === 429, statusCode: 502 }
      );
    }

    this.cachedToken = body.access_token;
    const expiresInSec = Number(body.expires_in || 3600);
    this.tokenExpiresAtMs = now + expiresInSec * 1000;
    return this.cachedToken;
  }

  buildUrl(path) {
    const base = this.config.baseUrl.replace(/\/+$/, '');
    const dataBase = base.endsWith('/data') ? base : `${base}/data`;
    return `${dataBase}/${this.config.ownerName}/${this.config.appLinkName}${path}`;
  }

  async request(method, path, { body = undefined, query = undefined } = {}) {
    let url = this.buildUrl(path);
    if (query) {
      const qs = new URLSearchParams();
      for (const [k, v] of Object.entries(query)) {
        if (v !== undefined && v !== null && v !== '') {
          qs.set(k, String(v));
        }
      }
      const str = qs.toString();
      if (str) url += `?${str}`;
    }

    let lastError;
    let forceRefresh = false;

    for (let attempt = 0; attempt <= this.maxRetries; attempt++) {
      try {
        const token = await this.getAccessToken(forceRefresh);
        forceRefresh = false;

        const headers = {
          Authorization: `Zoho-oauthtoken ${token}`,
          'Content-Type': 'application/json',
        };
        if (this.config.environment && this.config.environment !== 'production') {
          headers.environment = this.config.environment;
        }

        const resp = await this.fetch(url, {
          method,
          headers,
          body: body !== undefined ? JSON.stringify(body) : undefined,
        });

        const payload = await resp.json().catch(() => ({}));

        if (resp.status === 401 && attempt < this.maxRetries) {
          forceRefresh = true;
          continue;
        }

        if ((resp.status === 429 || resp.status >= 500) && attempt < this.maxRetries) {
          await sleep(this.retryBaseDelayMs * Math.pow(2, attempt));
          continue;
        }

        if (!resp.ok || isCreatorErrorPayload(payload)) {
          // Zoho Creator v2.1 returns code 9280 (criteria matched 0 records) or 9220 (empty report)
          const numericCode = Number(payload?.code);
          if (numericCode === 9280 || numericCode === 9220) {
            return { code: numericCode, data: [] };
          }
          const extractedMessage = extractCreatorErrorMessage(payload, resp.status);
          console.error(
            JSON.stringify({
              level: 'error',
              component: 'CreatorClient',
              method,
              path,
              httpStatus: resp.status,
              creatorCode: payload?.code ?? null,
              creatorError: extractedMessage,
            })
          );
          throw new UpstreamError(
            resp.status === 429 ? 'CREATOR_RATE_LIMITED' : 'CREATOR_API_ERROR',
            extractedMessage,
            {
              retryable: resp.status === 429 || resp.status >= 500,
              statusCode: 502,
              details: { creatorCode: payload?.code, httpStatus: resp.status },
            }
          );
        }

        return payload;
      } catch (err) {
        lastError = err;
        if (err instanceof UpstreamError && !err.retryable) {
          throw err;
        }
        if (attempt < this.maxRetries) {
          await sleep(this.retryBaseDelayMs * Math.pow(2, attempt));
          continue;
        }
      }
    }

    throw lastError instanceof UpstreamError
      ? lastError
      : new UpstreamError('CREATOR_NETWORK_ERROR', lastError?.message || 'Creator request failed', { retryable: true });
  }

  async getRecords(reportLinkName, criteria = '') {
    const query = { field_config: 'all' };
    if (criteria) query.criteria = criteria;
    const res = await this.request('GET', `/report/${reportLinkName}`, { query });
    return res.data || [];
  }

  async getRecordById(reportLinkName, recordId) {
    const res = await this.request('GET', `/report/${reportLinkName}/${recordId}`, {
      query: { field_config: 'all' },
    });
    return res.data || null;
  }

  async addRecord(formLinkName, data) {
    const res = await this.request('POST', `/form/${formLinkName}`, { body: { data } });
    return res.data || res;
  }

  async updateRecordById(reportLinkName, recordId, data) {
    const res = await this.request('PATCH', `/report/${reportLinkName}/${recordId}`, { body: { data } });
    return res.data || res;
  }
}

function isCreatorErrorPayload(payload) {
  if (!payload || typeof payload !== 'object') return false;
  if (payload.code !== undefined && payload.code !== null && Number(payload.code) !== 3000) {
    return true;
  }
  if (payload.error) return true;
  if (Array.isArray(payload.result) && payload.result.some((r) => r && r.code !== undefined && Number(r.code) !== 3000)) {
    return true;
  }
  return false;
}

function extractCreatorErrorMessage(payload, httpStatus) {
  if (payload && typeof payload === 'object') {
    const parts = [];
    if (payload.message) parts.push(String(payload.message));
    if (payload.description && payload.description !== payload.message) {
      parts.push(String(payload.description));
    }
    if (payload.error) {
      parts.push(typeof payload.error === 'string' ? payload.error : JSON.stringify(payload.error));
    }
    if (payload.result) {
      parts.push(typeof payload.result === 'string' ? payload.result : JSON.stringify(payload.result));
    }
    if (parts.length > 0) {
      const codePrefix = payload.code !== undefined ? `[Creator ${payload.code}] ` : '';
      return `${codePrefix}${parts.join(' | ')}`.slice(0, 1500);
    }
    if (payload.code !== undefined) {
      return `Creator API returned code ${payload.code} (HTTP ${httpStatus})`;
    }
  }
  return `Creator API returned HTTP ${httpStatus}`;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

module.exports = { CreatorClient, isCreatorErrorPayload, extractCreatorErrorMessage };
