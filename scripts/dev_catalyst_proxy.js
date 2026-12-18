'use strict';

const fs = require('fs');
const http = require('http');
const https = require('https');
const path = require('path');

const PORT = Number(process.env.PORT || 8080);
const CATALYST_ORIGIN = 'https://project-rainfall-950513011.development.catalystserverless.com';
const CATALYST_ORIGIN_RE = /https?:\/\/project-rainfall-950513011\.development\.catalystserverless\.com(:\d+)?/gi;
const WEB_ROOT = path.resolve(__dirname, '../mobile/build/web');

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.wasm': 'application/wasm',
};

function sanitizePath(rawUrl) {
  return String(rawUrl || '/').split('?')[0];
}

function proxyToCatalyst(req, res) {
  const targetUrl = new URL(req.url, CATALYST_ORIGIN);
  const headers = { ...req.headers, host: targetUrl.host };
  if (headers.origin) headers.origin = CATALYST_ORIGIN;
  if (headers.referer) {
    headers.referer = headers.referer.replace(/^https?:\/\/localhost:\d+/i, CATALYST_ORIGIN);
  }
  if (req.url.startsWith('/server/')) {
    delete headers['if-none-match'];
    delete headers['if-modified-since'];
    delete headers['accept-encoding'];
    if (headers.cookie && !headers['x-zcsrf-token']) {
      const match = headers.cookie.match(/(?:^|;\s*)ZD_CSRF_TOKEN=([^;]+)/);
      if (match && match[1]) {
        headers['x-zcsrf-token'] = `zd_csrparam=${decodeURIComponent(match[1].trim())}`;
      }
    }
  }

  const reqCookieNames = headers.cookie
    ? headers.cookie.split(';').map((c) => c.split('=')[0].trim()).filter(Boolean)
    : [];

  const proxyReq = https.request(
    targetUrl,
    { method: req.method, headers },
    (proxyRes) => {
      const outHeaders = { ...proxyRes.headers };
      const cookieNames = [];
      if (Array.isArray(outHeaders['set-cookie'])) {
        outHeaders['set-cookie'] = outHeaders['set-cookie'].map((c) => {
          const name = String(c).split('=')[0].trim();
          if (name) cookieNames.push(name);
          return c
            .replace(/;\s*Domain=[^;]+/gi, '')
            .replace(/;\s*Secure/gi, '')
            .replace(/;\s*Partitioned/gi, '')
            .replace(/;\s*SameSite=None/gi, '; SameSite=Lax');
        });
      }
      if (typeof outHeaders.location === 'string') {
        outHeaders.location = outHeaders.location.replace(
          CATALYST_ORIGIN_RE,
          `http://localhost:${PORT}`
        );
      }

      const locLog = outHeaders.location ? ` -> Location: ${sanitizePath(outHeaders.location)}` : '';
      const cookieLog = cookieNames.length ? ` [Set-Cookie: ${cookieNames.join(',')}]` : '';
      const reqCookiesLog = req.url.startsWith('/server/') ? ` [ReqCookies: ${reqCookieNames.join(',')}] [CSRF: ${Boolean(headers['x-zcsrf-token'])}]` : '';
      console.log(`[PROXY] ${req.method} ${sanitizePath(req.url)} -> ${proxyRes.statusCode}${locLog}${cookieLog}${reqCookiesLog}`);

      if (req.url.startsWith('/server/') && proxyRes.statusCode >= 400) {
        const chunks = [];
        proxyRes.on('data', (chunk) => chunks.push(chunk));
        proxyRes.on('end', () => {
          const body = Buffer.concat(chunks);
          console.log(`[PROXY ERR BODY] ${sanitizePath(req.url)} -> ${body.toString('utf8').slice(0, 300)}`);
          res.writeHead(proxyRes.statusCode || 502, outHeaders);
          res.end(body);
        });
        return;
      }

      res.writeHead(proxyRes.statusCode || 502, outHeaders);
      proxyRes.pipe(res);
    }
  );

  proxyReq.on('error', (err) => {
    console.error(`[PROXY ERROR] ${req.method} ${sanitizePath(req.url)}: ${err.message}`);
    res.writeHead(502, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ status: 'error', error: { code: 'PROXY_ERROR', message: err.message } }));
  });

  req.pipe(proxyReq);
}

const server = http.createServer((req, res) => {
  const urlPath = sanitizePath(req.url);

  // Catalyst post-login default landing path -> redirect cleanly to Flutter Web root `/`
  if (urlPath === '/app' || urlPath.startsWith('/app/')) {
    console.log(`[REDIRECT] ${req.method} ${urlPath} -> 302 /`);
    res.writeHead(302, {
      Location: '/',
      'Cache-Control': 'no-store, no-cache, must-revalidate',
    });
    res.end();
    return;
  }

  if (
    urlPath.startsWith('/server/') ||
    urlPath.startsWith('/__catalyst/') ||
    urlPath.startsWith('/baas/') ||
    urlPath.startsWith('/accounts/') ||
    urlPath.startsWith('/oauthorize') ||
    urlPath.startsWith('/za/')
  ) {
    return proxyToCatalyst(req, res);
  }

  const safePath = path.normalize(urlPath === '/' ? '/index.html' : urlPath).replace(/^(\.\.[/\\])+/, '');
  let filePath = path.join(WEB_ROOT, safePath);
  if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
    filePath = path.join(WEB_ROOT, 'index.html');
  }
  const ext = path.extname(filePath).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
    'Cache-Control': 'no-store, no-cache, must-revalidate',
  });
  fs.createReadStream(filePath).pipe(res);
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`Organic Diversion Dev Proxy listening at http://localhost:${PORT} -> ${CATALYST_ORIGIN}`);
});
