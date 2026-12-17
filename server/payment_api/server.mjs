/**
 * ALIVE Nigeria Always-On Unified Backend Server
 * (Payments + Webhooks + ALIVE Meet + Google Auth + Push + Email + Account Deletion)
 *
 * Runs EVERY interactive HTTP backend action inside ONE standard, always-on
 * Node.js container (e.g. Coolify on OCI) rather than scale-to-zero serverless
 * functions. Cold starts are eliminated completely, TLS keep-alive pools stay
 * open, and every user action (Payments, ALIVE Meet, Google Login, Push,
 * Transactional Email, Account Closure) responds in milliseconds.
 *
 * Endpoints:
 *   GET  /health                   -> instant liveness & readiness probe (< 5 ms)
 *   POST /                         -> Paystack payments (initialize, verify, subscriptions, FX rate)
 *   POST /api/paystack             -> alias of POST /
 *   POST /webhooks/paystack        -> Paystack webhook receiver (HMAC-SHA512 verified)
 *   POST /api/livekit/token        -> ALIVE Meet token minting, listRooms, endRoom
 *   POST /api/livekit/broadcast    -> ALIVE Meet YouTube/Facebook RTMP egress control
 *   POST /api/auth/google          -> Native Google Sign-In ID token verification & session mint
 *   POST /api/auth/delete-account  -> Authenticated self-service account deletion + PII cleanup
 *   POST /api/push                 -> Push notifications (broadcasts, prayer support, admin alerts, guest registration)
 *   POST /api/email                -> Transactional email dispatch via Resend
 */
import crypto from 'node:crypto';
import http from 'node:http';
import { URL } from 'node:url';

// Normalize Appwrite env vars before loading handlers so every handler sees
// both APPWRITE_* and APPWRITE_FUNCTION_* regardless of which name is configured.
if (process.env.APPWRITE_ENDPOINT && !process.env.APPWRITE_FUNCTION_API_ENDPOINT) {
  process.env.APPWRITE_FUNCTION_API_ENDPOINT = process.env.APPWRITE_ENDPOINT;
}
if (process.env.APPWRITE_PROJECT_ID && !process.env.APPWRITE_FUNCTION_PROJECT_ID) {
  process.env.APPWRITE_FUNCTION_PROJECT_ID = process.env.APPWRITE_PROJECT_ID;
}
if (process.env.APPWRITE_API_KEY && !process.env.APPWRITE_FUNCTION_API_KEY) {
  process.env.APPWRITE_FUNCTION_API_KEY = process.env.APPWRITE_API_KEY;
}
if (process.env.APPWRITE_FUNCTION_API_ENDPOINT && !process.env.APPWRITE_ENDPOINT) {
  process.env.APPWRITE_ENDPOINT = process.env.APPWRITE_FUNCTION_API_ENDPOINT;
}
if (process.env.APPWRITE_FUNCTION_PROJECT_ID && !process.env.APPWRITE_PROJECT_ID) {
  process.env.APPWRITE_PROJECT_ID = process.env.APPWRITE_FUNCTION_PROJECT_ID;
}
if (process.env.APPWRITE_FUNCTION_API_KEY && !process.env.APPWRITE_API_KEY) {
  process.env.APPWRITE_API_KEY = process.env.APPWRITE_FUNCTION_API_KEY;
}

import paystackPaymentsHandler from '../../appwrite_functions/paystackPayments/src/main.js';
import paystackWebhookHandler from '../../appwrite_functions/paystackWebhook/src/main.js';
import createLiveKitTokenHandler from '../../appwrite_functions/createLiveKitToken/src/main.js';
import startLiveKitBroadcastHandler from '../../appwrite_functions/startLiveKitBroadcast/src/main.js';
import googleNativeAuthHandler from '../../appwrite_functions/googleNativeAuth/src/main.js';
import deleteAccountHandler from '../../appwrite_functions/deleteAccount/src/main.js';
import sendPushHandler from '../../appwrite_functions/sendPush/src/main.js';
import sendEmailHandler from '../../appwrite_functions/sendEmail/src/main.js';
import {
  handleConfirmRecovery,
  handleConfirmVerification,
  handleSendRecovery,
  handleSendVerification,
} from './auth_mail.mjs';
import { handlePodcastTranscribeRequest } from './podcast_transcription.mjs';
import { handleAdminPdfEnhanceRequest } from './admin_pdf_ai.mjs';

const PORT = Number(process.env.PORT || 4040);
const APPWRITE_ENDPOINT = (
  process.env.APPWRITE_ENDPOINT ||
  process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
  'https://api.alivenigeria.org/v1'
).replace(/\/+$/, '');
const APPWRITE_PROJECT_ID =
  process.env.APPWRITE_PROJECT_ID ||
  process.env.APPWRITE_FUNCTION_PROJECT_ID ||
  '6a3bef53002f5090dedf';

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
      'Content-Type, Authorization, X-Appwrite-JWT, X-Appwrite-Project, X-Paystack-Signature',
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

// Short-lived in-memory JWT -> userId cache (60s TTL) so bursts of back-to-back
// authenticated calls (e.g. join meeting + push + email) don't re-verify the
// same JWT on every single request.
const _jwtCache = new Map();
const JWT_CACHE_TTL_MS = 60_000;

async function resolveUserIdFromJwt(jwt) {
  if (!jwt || typeof jwt !== 'string' || !jwt.trim()) return '';
  const token = jwt.trim();
  const cached = _jwtCache.get(token);
  if (cached && cached.expiresAt > Date.now()) {
    return cached.uid;
  }
  try {
    const res = await fetch(`${APPWRITE_ENDPOINT}/account`, {
      headers: {
        'X-Appwrite-Project': APPWRITE_PROJECT_ID,
        'X-Appwrite-JWT': token,
      },
      signal: AbortSignal.timeout(4000),
    });
    if (!res.ok) return '';
    const data = await res.json();
    const uid = typeof data?.$id === 'string' ? data.$id : '';
    if (uid) {
      if (_jwtCache.size > 500) _jwtCache.clear();
      _jwtCache.set(token, { uid, expiresAt: Date.now() + JWT_CACHE_TTL_MS });
    }
    return uid;
  } catch (_) {
    return '';
  }
}

function makeResponseAdapter(nodeRes, extraHeaders) {
  let sent = false;
  const finish = (status, body, contentType) => {
    if (sent || nodeRes.writableEnded) return;
    sent = true;
    nodeRes.writeHead(status, {
      'Content-Type': contentType,
      'Cache-Control': 'no-store',
      ...extraHeaders,
    });
    nodeRes.end(body);
  };
  return {
    json(data, status = 200) {
      finish(status, JSON.stringify(data), 'application/json; charset=utf-8');
    },
    text(str, status = 200) {
      finish(status, String(str ?? ''), 'text/plain; charset=utf-8');
    },
    empty() {
      finish(204, '', 'text/plain; charset=utf-8');
    },
    get sent() {
      return sent;
    },
  };
}

const ROUTES = [
  '/api/paystack',
  '/webhooks/paystack',
  '/api/livekit/token',
  '/api/livekit/broadcast',
  '/api/auth/google',
  '/api/auth/send-verification',
  '/api/auth/confirm-verification',
  '/api/auth/send-recovery',
  '/api/auth/confirm-recovery',
  '/api/auth/delete-account',
  '/api/push',
  '/api/email',
  '/api/translate',
  '/api/podcasts/transcribe',
  '/api/admin/extract-format-pdf',
  '/downloads/alive-ng-app.apk',
  '/api/app/latest-apk',
];

const FALLBACK_APK_URL =
  `https://api.alivenigeria.org/v1/storage/buckets/app_releases/files/alive_ng_android_latest/download?project=${encodeURIComponent(APPWRITE_PROJECT_ID)}`;
let _cachedApkMeta = { url: FALLBACK_APK_URL, version: '2.0.17', expiresAt: 0 };

async function resolveLatestApkMetadata() {
  if (_cachedApkMeta.expiresAt > Date.now()) {
    return _cachedApkMeta;
  }
  try {
    const r = await fetch(
      `${APPWRITE_ENDPOINT}/databases/${APPWRITE_DATABASE_ID}/collections/app_settings/documents/app_version`,
      {
        headers: {
          'X-Appwrite-Project': APPWRITE_PROJECT_ID,
          ...(process.env.APPWRITE_API_KEY
            ? { 'X-Appwrite-Key': process.env.APPWRITE_API_KEY }
            : {}),
        },
        signal: AbortSignal.timeout(4000),
      },
    );
    if (r.ok) {
      const doc = await r.json();
      const rawVal = doc?.value ?? doc?.setting_value;
      const parsed = typeof rawVal === 'string' ? JSON.parse(rawVal) : rawVal;
      const candidate = String(parsed?.update_url || '').trim();
      const ver = String(parsed?.latest_version || '2.0.17').trim();
      if (candidate.startsWith('https://')) {
        _cachedApkMeta = {
          url: candidate,
          version: ver,
          expiresAt: Date.now() + 60_000,
        };
        return _cachedApkMeta;
      }
    }
  } catch (_) {}
  return { ..._cachedApkMeta, expiresAt: Date.now() + 15_000 };
}

// ---------------------------------------------------------------------------
// Layer 3 On-Demand Dynamic Translation (`POST /api/translate`) with LRU cache
// ---------------------------------------------------------------------------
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
  // Primary: Google Translate lightweight gtx endpoint (supports en/yo/ig/ha)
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

  // Fallback: MyMemory public translation API
  if (!translated) {
    try {
      const mUrl =
        `https://api.mymemory.translated.net/get?q=${encodeURIComponent(trimmed.slice(0, 500))}&langpair=en|${encodeURIComponent(lang)}`;
      const r = await fetch(mUrl, { signal: AbortSignal.timeout(8000) });
      if (r.ok) {
        const data = await r.json();
        const candidate = data?.responseData?.translatedText;
        if (typeof candidate === 'string' && candidate.trim()) {
          translated = candidate.trim();
        }
      }
    } catch (_) {}
  }

  if (!translated) {
    return { ok: false, error: 'Translation service temporarily unavailable' };
  }

  if (_translateCache.size >= MAX_TRANSLATE_CACHE) {
    const firstKey = _translateCache.keys().next().value;
    if (firstKey) _translateCache.delete(firstKey);
  }
  _translateCache.set(hash, translated);
  return { ok: true, translatedText: translated, targetLang: lang, cached: false };
}

// ---------------------------------------------------------------------------
// Server-Side 3-Stage Event & Program Announcement Push Reminder Sweeper
// Fires broadcast pushes to `all_users` at:
//   - 7 days (1 week) before start
//   - 1 day (24 hours) before start
//   - At commencement (start time)
// ---------------------------------------------------------------------------
const APPWRITE_DATABASE_ID = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
const _dispatchedReminderKeys = new Set();

async function appwriteAdminFetch(path, options = {}) {
  const apiKey = process.env.APPWRITE_API_KEY || process.env.APPWRITE_FUNCTION_API_KEY || '';
  if (!apiKey) return null;
  const r = await fetch(`${APPWRITE_ENDPOINT}${path}`, {
    ...options,
    headers: {
      'X-Appwrite-Project': APPWRITE_PROJECT_ID,
      'X-Appwrite-Key': apiKey,
      'Content-Type': 'application/json',
      ...(options.headers || {}),
    },
    signal: AbortSignal.timeout(10000),
  });
  return r;
}

async function wasReminderAlreadySent(markerKey) {
  if (_dispatchedReminderKeys.has(markerKey)) return true;
  try {
    const r = await appwriteAdminFetch(
      `/databases/${APPWRITE_DATABASE_ID}/collections/app_settings/documents/${encodeURIComponent(markerKey)}`,
    );
    if (r && r.ok) {
      _dispatchedReminderKeys.add(markerKey);
      return true;
    }
  } catch (_) {}
  return false;
}

async function markReminderSent(markerKey, summary) {
  _dispatchedReminderKeys.add(markerKey);
  try {
    await appwriteAdminFetch(
      `/databases/${APPWRITE_DATABASE_ID}/collections/app_settings/documents`,
      {
        method: 'POST',
        body: JSON.stringify({
          documentId: markerKey,
          data: {
            key: markerKey,
            value: summary.slice(0, 250),
            is_active: false,
          },
        }),
      },
    );
  } catch (_) {}
}

async function runProgramReminderSweep() {
  const apiKey = process.env.APPWRITE_API_KEY || process.env.APPWRITE_FUNCTION_API_KEY || '';
  if (!apiKey) return;
  const nowMs = Date.now();
  const WINDOW_BEFORE_MS = 5 * 60 * 1000;  // 5 min early tolerance
  const WINDOW_AFTER_MS = 15 * 60 * 1000;  // 15 min catch-up tolerance

  const items = [];
  try {
    const evRes = await appwriteAdminFetch(
      `/databases/${APPWRITE_DATABASE_ID}/collections/events/documents?queries[]=${encodeURIComponent(JSON.stringify({ method: 'limit', values: [100] }))}`,
    );
    if (evRes && evRes.ok) {
      const evData = await evRes.json();
      for (const doc of evData.documents || []) {
        const status = String(doc.status || 'published').toLowerCase();
        if (status === 'draft' || status === 'archived') continue;
        const startStr = doc.scheduled_time || doc.scheduled_for;
        const startMs = startStr ? Date.parse(startStr) : NaN;
        if (!Number.isNaN(startMs)) {
          items.push({
            id: doc.$id,
            kind: 'event',
            title: doc.title || 'ALIVE Nigeria Event',
            location: doc.location || '',
            startMs,
          });
        }
      }
    }
  } catch (e) {
    console.error('[reminder-sweep] events fetch error:', e?.message || e);
  }

  try {
    const anRes = await appwriteAdminFetch(
      `/databases/${APPWRITE_DATABASE_ID}/collections/announcements/documents?queries[]=${encodeURIComponent(JSON.stringify({ method: 'limit', values: [100] }))}`,
    );
    if (anRes && anRes.ok) {
      const anData = await anRes.json();
      for (const doc of anData.documents || []) {
        if (doc.is_active === false) continue;
        const startStr = doc.scheduled_time || doc.event_date || doc.starts_at || doc.commencement_at;
        const startMs = startStr ? Date.parse(startStr) : NaN;
        if (!Number.isNaN(startMs)) {
          items.push({
            id: doc.$id,
            kind: 'announcement',
            title: doc.title || 'ALIVE Nigeria Program',
            location: '',
            startMs,
          });
        }
      }
    }
  } catch (e) {
    console.error('[reminder-sweep] announcements fetch error:', e?.message || e);
  }

  const stages = [
    { key: '7d', offsetMs: 7 * 24 * 60 * 60 * 1000, titlePrefix: '1 Week Away', bodyFn: (t, loc) => `Reminder: ${t} begins in 1 week${loc}. Plan to attend!` },
    { key: '1d', offsetMs: 24 * 60 * 60 * 1000, titlePrefix: 'Tomorrow', bodyFn: (t, loc) => `Get ready! ${t} starts tomorrow${loc}.` },
    { key: 'start', offsetMs: 0, titlePrefix: 'Starting Now', bodyFn: (t, loc) => `${t} is commencing now${loc}. Join us!` },
  ];

  for (const item of items) {
    for (const st of stages) {
      const targetMs = item.startMs - st.offsetMs;
      if (nowMs < targetMs - WINDOW_BEFORE_MS || nowMs > targetMs + WINDOW_AFTER_MS) {
        continue;
      }
      const markerKey = `pr_${item.kind[0]}_${item.id.slice(0, 20)}_${st.key}`;
      if (await wasReminderAlreadySent(markerKey)) continue;

      const loc = item.location ? ` • ${item.location}` : '';
      const tab = item.kind === 'announcement' ? 'announcements' : 'events';
      const payload = {
        action: 'broadcast',
        topics: ['all_users'],
        title: `${st.titlePrefix}: ${item.title}`,
        body: st.bodyFn(item.title, loc),
        data: {
          type: 'program_reminder',
          kind: item.kind,
          stage: st.key,
          item_id: item.id,
          route: `/events?tab=${tab}&id=${encodeURIComponent(item.id)}`,
        },
      };

      try {
        await sendPushHandler({
          req: {
            method: 'POST',
            headers: { 'x-appwrite-trigger': 'schedule' },
            body: JSON.stringify(payload),
            bodyRaw: JSON.stringify(payload),
          },
          res: { json() {}, text() {}, empty() {} },
          log: (m) => console.log(`[reminder-sweep] ${m}`),
          error: (m) => console.error(`[reminder-sweep] ERR: ${m}`),
        });
        await markReminderSent(markerKey, `${st.key}:${item.title}`);
        console.log(`[reminder-sweep] Dispatched ${st.key} reminder for ${item.kind} ${item.id} (${item.title})`);
      } catch (e) {
        console.error(`[reminder-sweep] Push dispatch failed for ${markerKey}:`, e?.message || e);
      }
    }
  }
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
        service: 'alive-always-on-api',
        routes: ROUTES,
        uptimeSec: Math.round(process.uptime()),
        ts: Date.now(),
      }),
    );
    return;
  }

  if (nodeReq.method === 'GET' && pathname === '/payment/return') {
    try {
      const appParam = String(parsedUrl.searchParams.get('app') || '').trim().toLowerCase();
      const ref = String(parsedUrl.searchParams.get('reference') || parsedUrl.searchParams.get('trxref') || '').trim();
      const upperRef = ref.toUpperCase();

      let appKey = appParam;
      if (!appKey) {
        if (upperRef.startsWith('WJ-') || upperRef.startsWith('WJ_')) appKey = 'wonder_junction';
        else if (upperRef.startsWith('KOTK-') || upperRef.startsWith('KOTK_')) appKey = 'keepers_of_the_kingdom';
        else if (upperRef.startsWith('DP_PART_') || upperRef.startsWith('DP-')) appKey = 'disciple_path';
        else if (upperRef.startsWith('MEET-')) appKey = 'alive_meet';
        else appKey = 'alive_ng';
      }

      const targets = {
        wonder_junction: {
          name: 'Wonder Junction',
          scheme: 'wonderjunction',
          accent: '#0F766E',
          bg: '#F0FDFA',
        },
        keepers_of_the_kingdom: {
          name: 'Keepers of the Kingdom',
          scheme: 'keepers',
          accent: '#D97706',
          bg: '#FFFBEB',
        },
        disciple_path: {
          name: 'Disciple Path',
          scheme: 'disciplepath',
          accent: '#166534',
          bg: '#F0FDF4',
        },
        alive_meet: {
          name: 'ALIVE Meet',
          scheme: 'alivemeet',
          accent: '#1D4ED8',
          bg: '#EFF6FF',
        },
        alive_ng: {
          name: 'ALIVE Nigeria',
          scheme: 'aliveng',
          accent: '#1A365D',
          bg: '#F8FAFC',
        },
      };
      const cfg = targets[appKey] || targets.alive_ng;
      const safeRef = ref.replace(/[^a-zA-Z0-9._-]/g, '');
      const deepLink = `${cfg.scheme}://payment/callback?status=success${safeRef ? `&reference=${encodeURIComponent(safeRef)}` : ''}`;

      const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Returning to ${cfg.name}</title>
  <style>
    body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:${cfg.bg};font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;padding:20px;color:#0f172a}
    .card{background:#fff;max-width:420px;width:100%;border-radius:22px;padding:32px 26px;text-align:center;box-shadow:0 20px 50px rgba(15,23,42,.12);border:1px solid #e2e8f0}
    .check{width:68px;height:68px;border-radius:50%;background:#ecfdf5;color:#10b981;font-size:36px;display:flex;align-items:center;justify-content:center;margin:0 auto 18px;font-weight:800}
    h1{font-size:22px;margin:0 0 10px}
    p{font-size:14.5px;color:#475569;line-height:1.55;margin:0 0 20px}
    .ref{background:#f1f5f9;padding:8px 12px;border-radius:10px;font-family:monospace;font-size:12.5px;color:#334155;margin-bottom:20px;word-break:break-all}
    a.btn{display:block;width:100%;box-sizing:border-box;padding:14px 20px;border-radius:14px;background:${cfg.accent};color:#fff;text-decoration:none;font-weight:700;font-size:15.5px}
    .hint{font-size:12.5px;color:#94a3b8;margin-top:14px}
  </style>
</head>
<body>
  <div class="card">
    <div class="check">✓</div>
    <h1>Payment Received</h1>
    <p>Thank you! Returning you directly to <strong>${cfg.name}</strong> to finish confirming your gift.</p>
    ${safeRef ? `<div class="ref">Ref: ${safeRef}</div>` : ''}
    <a class="btn" id="open-app" href="${deepLink}">Return to ${cfg.name}</a>
    <p class="hint">If the app did not open automatically, tap the button above or switch back to ${cfg.name}.</p>
  </div>
  <script>
    setTimeout(function(){ window.location.href = ${JSON.stringify(deepLink)}; }, 650);
  </script>
</body>
</html>`;

      nodeRes.writeHead(200, {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
      });
      nodeRes.end(html);
    } catch (err) {
      console.error('[payment/return] Error:', err?.stack || err?.message || err);
      if (!nodeRes.headersSent) {
        nodeRes.writeHead(500, { 'Content-Type': 'text/plain; charset=utf-8' });
      }
      nodeRes.end('Payment received. Please switch back to the app to confirm your gift.');
    }
    return;
  }

  if (
    (nodeReq.method === 'GET' || nodeReq.method === 'HEAD') &&
    (pathname === '/downloads/alive-ng-app.apk' || pathname === '/api/app/latest-apk')
  ) {
    const apk = await resolveLatestApkMetadata();
    if (pathname === '/api/app/latest-apk') {
      nodeRes.writeHead(200, {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'no-store',
        ...headers,
      });
      nodeRes.end(
        nodeReq.method === 'HEAD'
          ? ''
          : JSON.stringify({ ok: true, version: apk.version, downloadUrl: apk.url }),
      );
      return;
    }
    nodeRes.writeHead(302, {
      Location: apk.url,
      'Cache-Control': 'no-store',
      ...headers,
    });
    nodeRes.end();
    return;
  }

  const resAdapter = makeResponseAdapter(nodeRes, headers);
  const log = (msg) => console.log(`[alive-api] ${msg}`);
  const error = (msg) => console.error(`[alive-api] ERROR: ${msg}`);

  try {
    const bodyLimit = pathname === '/api/admin/extract-format-pdf'
      ? 12 * 1024 * 1024
      : 1024 * 1024;
    const rawBody = await readBody(nodeReq, bodyLimit);
    const reqHeaders = { ...nodeReq.headers };

    // Verify caller JWT (never trust client-supplied x-appwrite-user-id or x-appwrite-trigger headers)
    delete reqHeaders['x-appwrite-user-id'];
    delete reqHeaders['x-appwrite-trigger'];
    delete reqHeaders['x-appwrite-event'];
    delete reqHeaders['x-appwrite-events'];
    delete reqHeaders['x-appwrite-key'];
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
      case '/webhooks/paystack':
        await paystackWebhookHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/livekit/token':
        await createLiveKitTokenHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/livekit/broadcast':
        await startLiveKitBroadcastHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/google':
        await googleNativeAuthHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/send-verification':
        await handleSendVerification({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/confirm-verification':
        await handleConfirmVerification({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/send-recovery':
        await handleSendRecovery({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/confirm-recovery':
        await handleConfirmRecovery({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/auth/delete-account':
        await deleteAccountHandler({ req: reqAdapter, res: resAdapter, log, error });
        // Immediately evict deleted user from in-memory JWT cache (no 60s ghost window)
        if (reqHeaders['x-appwrite-user-id']) {
          const deletedUid = reqHeaders['x-appwrite-user-id'];
          for (const [k, v] of _jwtCache.entries()) {
            if (v?.uid === deletedUid) _jwtCache.delete(k);
          }
        }
        break;
      case '/api/push':
        await sendPushHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
      case '/api/email':
        await sendEmailHandler({ req: reqAdapter, res: resAdapter, log, error });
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
      case '/':
      case '/api/paystack':
      case '/paystack':
        await paystackPaymentsHandler({ req: reqAdapter, res: resAdapter, log, error });
        break;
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
server.requestTimeout = 300000; // Allow long sermon audio transcription passes (5 min)

server.listen(PORT, () => {
  console.log(`[alive-api] Always-on Unified API listening on :${PORT} (${ROUTES.length} routes)`);
  // Pre-warm Paystack config & FX cache immediately on boot
  paystackPaymentsHandler({
    req: { method: 'POST', headers: {}, body: JSON.stringify({ action: 'warmup' }) },
    res: { json() {}, text() {} },
    log: (m) => console.log(`[warmup] ${m}`),
    error: (m) => console.error(`[warmup] ${m}`),
  }).catch(() => {});

  // Start automatic 3-stage (7d, 1d, commencement) Event & Announcement reminder sweeper
  setTimeout(() => runProgramReminderSweep().catch(() => {}), 15_000);
  setInterval(() => runProgramReminderSweep().catch(() => {}), 10 * 60 * 1000);
});

process.on('unhandledRejection', (reason) => {
  console.error('[alive-api] Unhandled rejection:', reason?.stack || reason);
});

for (const sig of ['SIGTERM', 'SIGINT']) {
  process.on(sig, () => {
    console.log(`[alive-api] Received ${sig}, shutting down cleanly...`);
    server.close(() => process.exit(0));
  });
}
