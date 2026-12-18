'use strict';

const { ValidationError } = require('./errors');

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

function pad2(n) {
  return String(n).padStart(2, '0');
}

/**
 * Parses an ISO-8601 or 'YYYY-MM-DD HH:mm:ss' UTC string into a Date.
 */
function parseUtcTimestamp(input, fieldName = 'timestamp') {
  if (!input || typeof input !== 'string') {
    throw new ValidationError(`${fieldName} is required and must be a string`);
  }
  const normalized = input.includes('T') ? input : `${input.replace(' ', 'T')}Z`;
  const date = new Date(normalized);
  if (Number.isNaN(date.getTime())) {
    throw new ValidationError(`${fieldName} is not a valid timestamp: ${input}`);
  }
  return date;
}

/**
 * Formats Date as Catalyst Data Store datetime: 'YYYY-MM-DD HH:mm:ss' (UTC).
 */
function toCatalystDateTime(date = new Date()) {
  const d = date instanceof Date ? date : parseUtcTimestamp(String(date));
  return `${d.getUTCFullYear()}-${pad2(d.getUTCMonth() + 1)}-${pad2(d.getUTCDate())} ` +
    `${pad2(d.getUTCHours())}:${pad2(d.getUTCMinutes())}:${pad2(d.getUTCSeconds())}`;
}

/**
 * Formats Date as Zoho Creator DATE_TIME ('dd-MMM-yyyy HH:mm:ss' in America/New_York or UTC).
 * Uses UTC unless America/New_York formatting is requested; Creator app timezone is America/New_York.
 */
function toCreatorDateTime(date = new Date()) {
  const d = date instanceof Date ? date : parseUtcTimestamp(String(date));
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'America/New_York',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  }).formatToParts(d);
  const map = Object.fromEntries(parts.map((p) => [p.type, p.value]));
  const monthName = MONTHS[Number(map.month) - 1];
  const hour = map.hour === '24' ? '00' : map.hour;
  return `${map.day}-${monthName}-${map.year} ${hour}:${map.minute}:${map.second}`;
}

function addMinutes(date, minutes) {
  return new Date(date.getTime() + minutes * 60 * 1000);
}

module.exports = {
  parseUtcTimestamp,
  toCatalystDateTime,
  toCreatorDateTime,
  addMinutes,
};
