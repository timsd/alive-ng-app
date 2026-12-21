/**
 * ALIVE Nigeria Dedicated Media & AI Worker (`media.alivenigeria.org`)
 *
 * Strictly isolated from Payments (`PAYSTACK_SECRET_KEY`), Auth, and LiveKit.
 * Serves:
 *   GET  /health
 *   POST|GET /api/podcasts/transcribe
 *   POST /api/admin/extract-format-pdf
 *   POST /api/translate
 */
import crypto from 'node:crypto';
import http from 'node:http';
import { URL } from 'node:url';

import { handlePodcastTranscribeRequest } from '../payment_api/podcast_transcription.mjs';
import { handleAdminPdfEnhanceRequest } from '../payment_api/admin_pdf_ai.mjs';

const PORT = Number(process.env.PORT || 4041);
const APPWRITE_ENDPOINT = (
  process.env.APPWRITE_ENDPOINT ||
  process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
  'https://api.alivenigeria.org/v1'
).replace(/\/+$/, '');
const APPWRITE_PROJECT_ID =
  process.env.APPWRITE_PROJECT_ID ||
  process.env.APPWRITE_FUNCTION_PROJECT_ID ||
  '6a3bef53002f5090dedf';

const ROUTES = [
  '/api/podcasts/transcribe',
  '/api/admin/extract-format-pdf',
  '/api/translate',
];

const ALLOWED_ORIGINS = new Set([
  'https://app.alivenigeria.org',
  'https://alivenigeria.org',
  'https://www.alivenigeria.org',
]);

function corsHeaders(origin) {
  const allow =
    origin && (ALLOWED_ORIGINS.has(origin) || origin.startsWith('http://localhost:'))
      ? origin
      : '*';
  return {
    'Access-Control-Allow-Origin': allow,
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers':
      'Content-Type, Authorization, X-Appwrite-JWT, X-Appwrite-Project',
    'Access-Control-Max-Age': '86400',
  };
}

function readBody(req, maxBytes = 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > maxBytes) {
        reject(new Error('Request body too large'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

const _jwtCache = new Map();
async function resolveUserIdFromJwt(jwt) {
  const trimmed = String(jwt || '').trim();
  if (!trimmed || trimmed.length > 4096) return null;
  const cached = _jwtCache.get(trimmed);
  if (cached && cached.expiresAt > Date.now()) return cached.uid;
  try {
    const r = await fetch(`${APPWRITE_ENDPOINT}/account`, {
      headers: {
        'X-Appwrite-Project': APPWRITE_PROJECT_ID,
        'X-Appwrite-JWT': trimmed,
      },
      signal: AbortSignal.timeout(4000),
    });
    if (!r.ok) return null;
    const account = await r.json();
    const uid = typeof account?.$id === 'string' && account.$id ? account.$id : null;
    if (uid) {
      if (_jwtCache.size > 500) _jwtCache.clear();
      _jwtCache.set(trimmed, { uid, expiresAt: Date.now() + 60_000 });
    }
    return uid;
  } catch {
    return null;
  }
}

const _translateCache = new Map();
const MAX_TRANSLATE_CACHE = 2500;
const SUPPORTED_TRANSLATE_LANGS = new Set(['en', 'yo', 'ig', 'ha']);

async function translateTextCached(text, targetLang) {
  const trimmed = String(text || '').trim().slice(0, 4000);
  const lang = String(targetLang || '').toLowerCase().trim();
  if (!trimmed || !SUPPORTED_TRANSLATE_LANGS.has(lang)) {
    return { ok: false, error: 'Invalid text or targetLang (en, yo, ig, ha)' };
  }
  const hash = crypto.createHash('sha256').update(`${lang}:${trimmed}`).digest('hex');
  if (_translateCache.has(hash)) {
    return { ok: true, translatedText: _translateCache.get(hash), targetLang: lang, cached: true };
  }
  let translated = '';
  try {
    const gUrl =
      `https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=${encodeURIComponent(lang)}&dt=t&q=${encodeURIComponent(trimmed)}`;
    const r = await fetch(gUrl, { signal: AbortSignal.timeout(8000) });
    if (r.ok) {
      const data = await r.json();
      if (Array.isArray(data) && Array.isArray(data[0])) {
        translated = data[0].map((seg) => (Array.isArray(seg) ? seg[0] || '' : '')).join('').trim();
      }
    }
  } catch (_) {}

  if (!translated) {
    try {
      const emailParam = process.env.MYMEMORY_EMAIL
        ? `&de=${encodeURIComponent(process.env.MYMEMORY_EMAIL)}`
        : '';
      const mUrl =
        `https://api.mymemory.translated.net/get?q=${encodeURIComponent(trimmed.slice(0, 500))}&langpair=en|${encodeURIComponent(lang)}${emailParam}`;
      const r = await fetch(mUrl, { signal: AbortSignal.timeout(8000) });
      if (r.ok) {
        const data = await r.json();
        const candidate = String(data?.responseData?.translatedText || '').trim();
        if (candidate && !candidate.toUpperCase().includes('INVALID')) {
          translated = candidate;
        }
      }
    } catch (_) {}
  }

  if (!translated && process.env.GEMINI_API_KEY) {
    const langNames = { en: 'English', yo: 'Yoruba', ig: 'Igbo', ha: 'Hausa' };
    const baseGemini = (process.env.GEMINI_BASE_URL || 'https://generativelanguage.googleapis.com/v1beta').replace(/\/+$/, '');
    for (const model of ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite-preview']) {
      try {
        const gr = await fetch(`${baseGemini}/models/${model}:generateContent`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', 'X-goog-api-key': process.env.GEMINI_API_KEY },
          body: JSON.stringify({
            contents: [{ parts: [{ text: `Translate the following text accurately into ${langNames[lang] || lang}. Return ONLY the translated text without quotes or commentary:\n\n${trimmed}` }] }],
            generationConfig: { temperature: 0.1 },
          }),
          signal: AbortSignal.timeout(10000),
        });
        if (gr.ok) {
          const gd = await gr.json();
          const cand = gd?.candidates?.[0]?.content?.parts?.[0]?.text?.trim();
          if (cand) {
            translated = cand;
            break;
          }
        }
      } catch (_) {}
    }
  }

  if (!translated) {
    return { ok: false, error: 'Translation provider unavailable' };
  }
  if (_translateCache.size >= MAX_TRANSLATE_CACHE) {
    const firstKey = _translateCache.keys().next().value;
    _translateCache.delete(firstKey);
  }
  _translateCache.set(hash, translated);
  return { ok: true, translatedText: translated, targetLang: lang, cached: false };
}

const server = http.createServer(async (nodeReq, nodeRes) => {
  const origin = nodeReq.headers.origin || '';
  const headers = corsHeaders(origin);

  if (nodeReq.method === 'OPTIONS') {
    nodeRes.writeHead(204, headers);
    nodeRes.end();
    return;
  }

  const parsedUrl = new URL(nodeReq.url || '/', `http://localhost:${PORT}`);
  const pathname = parsedUrl.pathname.replace(/\/+$/, '') || '/';

  if (nodeReq.method === 'GET' && (pathname === '/health' || pathname === '/')) {
    nodeRes.writeHead(200, { 'Content-Type': 'application/json', ...headers });
    nodeRes.end(
      JSON.stringify({
        ok: true,
        service: 'alive-media-ai-api',
        routes: ROUTES,
        uptimeSec: Math.round(process.uptime()),
        ts: Date.now(),
      }),
    );
    return;
  }

  const resAdapter = {
    sent: false,
    json(payload, status = 200) {
      if (this.sent) return;
      this.sent = true;
      nodeRes.writeHead(status, { 'Content-Type': 'application/json', ...headers });
      nodeRes.end(JSON.stringify(payload));
    },
    text(payload, status = 200) {
      if (this.sent) return;
      this.sent = true;
      nodeRes.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8', ...headers });
      nodeRes.end(String(payload ?? ''));
    },
    empty() {
      if (this.sent) return;
      this.sent = true;
      nodeRes.writeHead(204, headers);
      nodeRes.end();
    },
  };

  const log = (msg) => console.log(`[media-api] ${msg}`);
  const error = (msg) => console.error(`[media-api] ERR: ${msg}`);

  try {
    const bodyLimit = pathname === '/api/admin/extract-format-pdf' ? 12 * 1024 * 1024 : 1024 * 1024;
    const rawBody = await readBody(nodeReq, bodyLimit);
    const reqHeaders = { ...nodeReq.headers };
    delete reqHeaders['x-appwrite-user-id'];
    delete reqHeaders['x-alive-internal-admin'];

    const suppliedAdminKey = String(reqHeaders['x-alive-admin-key'] || '').trim();
    delete reqHeaders['x-alive-admin-key'];
    const serverApiKey = String(process.env.APPWRITE_API_KEY || process.env.APPWRITE_FUNCTION_API_KEY || '').trim();
    if (suppliedAdminKey && serverApiKey && suppliedAdminKey.length === serverApiKey.length) {
      try {
        if (crypto.timingSafeEqual(Buffer.from(suppliedAdminKey), Buffer.from(serverApiKey))) {
          reqHeaders['x-alive-internal-admin'] = '1';
        }
      } catch (_) {}
    }

    const jwt = reqHeaders['x-appwrite-jwt'];
    if (jwt) {
      const verifiedUid = await resolveUserIdFromJwt(jwt);
      if (verifiedUid) reqHeaders['x-appwrite-user-id'] = verifiedUid;
    }

    const reqAdapter = {
      method: nodeReq.method,
      path: pathname,
      url: nodeReq.url,
      headers: reqHeaders,
      body: rawBody,
      bodyRaw: rawBody,
      bodyText: rawBody,
    };

    switch (pathname) {
      case '/api/podcasts/transcribe':
        if (nodeReq.method !== 'POST' && nodeReq.method !== 'GET') {
          resAdapter.json({ error: 'Method not allowed' }, 405);
          break;
        }
        await handlePodcastTranscribeRequest({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/admin/extract-format-pdf':
        if (nodeReq.method !== 'POST') {
          resAdapter.json({ error: 'Method not allowed' }, 405);
          break;
        }
        await handleAdminPdfEnhanceRequest({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/translate': {
        if (nodeReq.method !== 'POST') {
          resAdapter.json({ error: 'Method not allowed' }, 405);
          break;
        }
        let parsed = {};
        try {
          parsed = rawBody ? JSON.parse(rawBody) : {};
        } catch {
          resAdapter.json({ error: 'Invalid JSON body' }, 400);
          break;
        }
        const result = await translateTextCached(parsed.text, parsed.targetLang);
        resAdapter.json(result, result.ok ? 200 : 400);
        break;
      }
      default:
        resAdapter.json({ error: 'Not found' }, 404);
    }

    if (!resAdapter.sent) {
      resAdapter.json({ ok: true }, 200);
    }
  } catch (err) {
    error(err?.stack || err?.message || String(err));
    if (!resAdapter.sent) {
      resAdapter.json({ error: 'Internal server error' }, 500);
    }
  }
});

server.keepAliveTimeout = 65000;
server.headersTimeout = 66000;
server.requestTimeout = 300000;

server.listen(PORT, '0.0.0.0', () => {
  console.log(`ALIVE Media & AI Worker listening on 0.0.0.0:${PORT}`);
});
