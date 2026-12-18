/**
 * Automatic Podcast Audio -> Synchronized WebVTT (.vtt) Transcription Service
 *
 * Uses Google Gemini AI (`gemini-3.5-flash-lite` first, cascading through
 * `gemini-3.1-flash-lite-preview`, `gemini-2.5-flash-lite`, `gemini-2.5-flash`,
 * and `gemini-flash-lite-latest`, then OpenAI / Deepgram / Whisper fallbacks)
 * playback timestamps from 00:00 to the end of the episode.
 *
 * Long episodes (> 10–20 MB) are cleanly transcoded & split via `ffmpeg` into
 * 16kHz mono 48kbps MP3 segments (~3.5 MB per 10 min) and merged using exact
 * `ffprobe` durations per chunk so there is zero cumulative timestamp drift.
 */

import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

const DIRECT_UPLOAD_LIMIT_BYTES = 20 * 1024 * 1024; // Keep well below Groq/OpenAI 25 MB limit
const MAX_AUDIO_DOWNLOAD_BYTES = 460 * 1024 * 1024; // Matches Flutter Admin 450 MB cap + margin
const CHUNK_DURATION_SECONDS = 600; // 10 minutes per speech chunk (~3.5 MB at 48kbps)
const OPTIMIZE_THRESHOLD_BYTES = 12 * 1024 * 1024; // Compress >12 MB or non-M4A/MP3 uploads to 80kbps M4A (AAC-LC)

const TRUSTED_DOWNLOAD_HOSTS = new Set([
  'api.alivenigeria.org',
  'alivenigeria.org',
  'www.alivenigeria.org',
  'app.alivenigeria.org',
]);

const KNOWN_HALLUCINATIONS = new Set([
  'thank you.',
  'thank you for watching.',
  'thanks for watching.',
  'subscribe.',
  '[blank_audio]',
  '(blank audio)',
  'you',
  '.',
  'recovery',
  'recoverage',
  'recommentous',
  'recommendously',
  'recommental situations',
]);

const MUSIC_ARTIFACT_RE =
  /^(?:\[?\s*(?:music|instrumental|singing|applause|choir|sound)\s*\]?|\(?\s*(?:music|instrumental|singing|applause)\s*\)?|♪+|rec(?:overy|overage|omment[a-z\s]*|ommend[a-z\s]*|oncalia|avia(?:\s+circia)?))$/i;

const NOISY_PREFIX_RE = /^(?:REC[A-Z]{2,}(?:\s+[A-Z]{2,})?\s*[-:]\s*|RECONCALIA\s+)/;

const PRESERVED_UPPERCASE_WORDS = new Set(['ALIVE', 'SDA', 'W3', 'UK', 'USA', 'NG']);

/**
 * Converts accidental Whisper ALL-CAPS runs to readable sentence case while
 * preserving ministry acronyms like ALIVE and W3.
 */
export function normalizeAllCapsText(rawText) {
  const text = String(rawText || '').trim();
  if (!text) return '';
  const letters = text.replace(/[^a-zA-Z]/g, '');
  if (letters.length < 12) return text;
  const upperCount = (letters.match(/[A-Z]/g) || []).length;
  if (upperCount / letters.length < 0.8) return text;

  const lower = text.toLowerCase();
  let cased = lower.replace(/(^|[.!?]\s+)([a-z])/g, (_, sep, ch) => `${sep}${ch.toUpperCase()}`);
  cased = cased.replace(/\bi\b/g, 'I');
  cased = cased.replace(/\b(god|lord|jesus|christ|bible|scripture)\b/gi, (w) => {
    const low = w.toLowerCase();
    return low.charAt(0).toUpperCase() + low.slice(1);
  });
  for (const acr of PRESERVED_UPPERCASE_WORDS) {
    cased = cased.replace(new RegExp(`\\b${acr}\\b`, 'gi'), acr);
  }
  return cased;
}

/**
 * Formats seconds (float) as strict WebVTT `HH:MM:SS.mmm`.
 */
export function formatVttTimestamp(rawSeconds) {
  const safe = Number.isFinite(rawSeconds) && rawSeconds > 0 ? rawSeconds : 0;
  const totalMs = Math.round(safe * 1000);
  const hours = Math.floor(totalMs / 3600000);
  const minutes = Math.floor((totalMs % 3600000) / 60000);
  const seconds = Math.floor((totalMs % 60000) / 1000);
  const millis = totalMs % 1000;
  return (
    `${String(hours).padStart(2, '0')}:` +
    `${String(minutes).padStart(2, '0')}:` +
    `${String(seconds).padStart(2, '0')}.` +
    `${String(millis).padStart(3, '0')}`
  );
}

/**
 * Cleans cue text into single/clean lines while stripping VTT/HTML artifacts.
 */
export function sanitizeCueText(rawText) {
  const cleaned = String(rawText || '')
    .replace(/\r?\n+/g, ' ')
    .replace(NOISY_PREFIX_RE, '')
    .replace(/\s{2,}/g, ' ')
    .trim();
  return normalizeAllCapsText(cleaned);
}

/**
 * Normalizes, de-overlaps, and formats raw ASR segments into valid WEBVTT text.
 * Converts Whisper music/no-speech hallucinations into clean `[Music]` cues.
 */
export function segmentsToWebVtt(segments, { speaker = '' } = {}) {
  const cleanSpeaker = String(speaker || '')
    .replace(/[<>]/g, '')
    .trim();
  const cues = [];
  let prevEndSec = 0;

  for (const seg of Array.isArray(segments) ? segments : []) {
    const rawTrimmed = String(seg?.text || '').replace(/\r?\n+/g, ' ').trim();
    const noSpeechProb = Number(seg?.no_speech_prob ?? 0);
    const isMusicCue =
      MUSIC_ARTIFACT_RE.test(rawTrimmed) ||
      KNOWN_HALLUCINATIONS.has(rawTrimmed.toLowerCase()) ||
      (noSpeechProb >= 0.65 && rawTrimmed.split(/\s+/).length <= 3);

    let text = isMusicCue ? '[Music]' : sanitizeCueText(rawTrimmed);
    if (!text) continue;
    if (!isMusicCue && KNOWN_HALLUCINATIONS.has(text.toLowerCase()) && cues.length > 0) {
      const dur = Number(seg?.end ?? 0) - Number(seg?.start ?? 0);
      if (dur <= 2.0) text = '[Music]';
    }

    const rawStart = Number(seg?.start);
    const rawEnd = Number(seg?.end);
    if (!Number.isFinite(rawStart)) continue;

    const startSec = Math.max(prevEndSec, Math.max(0, rawStart));
    const endSec = Number.isFinite(rawEnd) && rawEnd > startSec
      ? rawEnd
      : startSec + 2.0;
    const boundedEndSec = Math.max(startSec + 0.25, endSec);
    prevEndSec = boundedEndSec;

    if (text === '[Music]' && cues.length > 0 && cues[cues.length - 1].text === '[Music]') {
      cues[cues.length - 1].endSec = boundedEndSec;
      continue;
    }

    cues.push({
      index: cues.length + 1,
      startSec,
      endSec: boundedEndSec,
      text: text === '[Music]' ? '[Music]' : (cleanSpeaker ? `<v ${cleanSpeaker}>${text}</v>` : text),
    });
  }

  if (cues.length === 0) {
    return '';
  }

  const lines = ['WEBVTT', ''];
  for (const cue of cues) {
    lines.push(String(cue.index));
    lines.push(`${formatVttTimestamp(cue.startSec)} --> ${formatVttTimestamp(cue.endSec)}`);
    lines.push(cue.text);
    lines.push('');
  }
  return lines.join('\n').trim() + '\n';
}

/**
 * Merges chunked ASR segments by offsetting each chunk with its exact prior
 * probed duration.
 */
export function mergeChunkSegments(chunkOutputs) {
  const merged = [];
  let offsetSec = 0;
  for (const chunk of Array.isArray(chunkOutputs) ? chunkOutputs : []) {
    const segs = Array.isArray(chunk?.segments) ? chunk.segments : [];
    let maxSegEnd = 0;
    for (const seg of segs) {
      const start = Number(seg?.start ?? 0);
      const end = Number(seg?.end ?? start + 1.0);
      if (!Number.isFinite(start)) continue;
      if (end > maxSegEnd) maxSegEnd = end;
      merged.push({
        start: offsetSec + Math.max(0, start),
        end: offsetSec + Math.max(start + 0.2, end),
        text: seg?.text || '',
      });
    }
    const chunkDur = Number(chunk?.durationSeconds);
    offsetSec += Number.isFinite(chunkDur) && chunkDur > 0 ? chunkDur : maxSegEnd;
  }
  return merged;
}

function isPrivateIpOrLocalHost(hostname) {
  const host = String(hostname || '').toLowerCase().trim();
  if (!host || host === 'localhost' || host.endsWith('.local') || host.endsWith('.internal')) {
    return true;
  }
  const ipVer = net.isIP(host);
  if (ipVer === 4) {
    const parts = host.split('.').map(Number);
    if (parts[0] === 10 || parts[0] === 127 || parts[0] === 0) return true;
    if (parts[0] === 169 && parts[1] === 254) return true;
    if (parts[0] === 192 && parts[1] === 168) return true;
    if (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) return true;
  }
  if (ipVer === 6) {
    if (host === '::1' || host.startsWith('fc') || host.startsWith('fd') || host.startsWith('fe80')) {
      return true;
    }
  }
  return false;
}

/**
 * Validates audio URLs against SSRF targets while supporting Appwrite Storage,
 * R2 CDN, and public podcast HTTPS URLs.
 */
export function isAllowedAudioUrl(rawUrl, extraAllowedHost = '') {
  try {
    const parsed = new URL(String(rawUrl || '').trim());
    if (parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.toLowerCase();
    if (TRUSTED_DOWNLOAD_HOSTS.has(host)) return true;
    if (extraAllowedHost && host === extraAllowedHost.toLowerCase()) return true;
    if (isPrivateIpOrLocalHost(host)) return false;
    return true;
  } catch {
    return false;
  }
}

export async function authorizeMediaAdmin(callerUserId, endpoint, projectId, databaseId, apiKey) {
  if (!callerUserId) {
    return { ok: false, status: 401, error: 'Authentication required. Please sign in again.' };
  }
  if (!apiKey) {
    return { ok: false, status: 500, error: 'Server Appwrite API key is not configured.' };
  }

  const adminHeaders = {
    'X-Appwrite-Project': projectId,
    'X-Appwrite-Key': apiKey,
    'Content-Type': 'application/json',
  };
  const privilegedRoles = new Set(['admin', 'super_admin', 'leader', 'director', 'bod', 'trustee']);

  try {
    const userRes = await fetch(`${endpoint}/users/${encodeURIComponent(callerUserId)}`, {
      headers: adminHeaders,
      signal: AbortSignal.timeout(6000),
    });
    if (userRes.ok) {
      const userData = await userRes.json();
      const labels = Array.isArray(userData?.labels)
        ? userData.labels.map((l) => String(l).toLowerCase().trim())
        : [];
      if (labels.some((l) => privilegedRoles.has(l))) {
        return { ok: true };
      }
      const superAdmins = String(process.env.APPWRITE_SUPER_ADMIN_EMAILS || '')
        .split(',')
        .map((s) => s.toLowerCase().trim())
        .filter(Boolean);
      if (userData?.email && superAdmins.includes(String(userData.email).toLowerCase().trim())) {
        return { ok: true };
      }
    }
  } catch (_) {}

  const usersTableId = process.env.APPWRITE_USERS_TABLE_ID || '6a08943100226f5b4963';
  try {
    const docRes = await fetch(
      `${endpoint}/databases/${databaseId}/collections/${usersTableId}/documents/${encodeURIComponent(callerUserId)}`,
      { headers: adminHeaders, signal: AbortSignal.timeout(6000) },
    );
    if (docRes.ok) {
      const doc = await docRes.json();
      const approvalStatus = String(doc?.approval_status || '').toLowerCase().trim();
      const isApproved =
        doc?.is_archived !== true &&
        doc?.is_approved === true &&
        (approvalStatus === '' || approvalStatus === 'approved');
      const role = String(doc?.role || '').toLowerCase().trim();
      if (isApproved && (doc?.is_admin === true || privilegedRoles.has(role))) {
        return { ok: true };
      }
    }
  } catch (_) {}

  // Check active office holder grants in org_office_holders
  try {
    const q = encodeURIComponent(JSON.stringify({ method: 'equal', attribute: 'user_id', values: [callerUserId] }));
    const holderRes = await fetch(
      `${endpoint}/databases/${databaseId}/collections/org_office_holders/documents?queries[]=${q}`,
      { headers: adminHeaders, signal: AbortSignal.timeout(6000) },
    );
    if (holderRes.ok) {
      const data = await holderRes.json();
      if (Array.isArray(data?.documents) && data.documents.some((d) => d?.is_active !== false)) {
        return { ok: true };
      }
    }
  } catch (_) {}

  return { ok: false, status: 403, error: 'Admin or media leader privileges required to transcribe podcasts.' };
}

async function hasFfmpeg() {
  try {
    await execFileAsync('ffmpeg', ['-version'], { timeout: 5000 });
    await execFileAsync('ffprobe', ['-version'], { timeout: 5000 });
    return true;
  } catch {
    return false;
  }
}

async function probeDurationSeconds(filePath) {
  try {
    const { stdout } = await execFileAsync(
      'ffprobe',
      [
        '-v', 'error',
        '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1',
        filePath,
      ],
      { timeout: 15000 },
    );
    const val = Number.parseFloat(String(stdout || '').trim());
    return Number.isFinite(val) && val > 0 ? val : 0;
  } catch {
    return 0;
  }
}

async function downloadAudioToFile(audioUrl, targetPath, { appwriteApiKey, appwriteProjectId, appwriteEndpointHost }) {
  const headers = {};
  try {
    const u = new URL(audioUrl);
    if (appwriteApiKey && appwriteEndpointHost && u.hostname.toLowerCase() === appwriteEndpointHost.toLowerCase()) {
      headers['X-Appwrite-Project'] = appwriteProjectId;
      headers['X-Appwrite-Key'] = appwriteApiKey;
    }
  } catch (_) {}

  const res = await fetch(audioUrl, {
    headers,
    signal: AbortSignal.timeout(120_000),
  });
  if (!res.ok || !res.body) {
    throw new Error(`Failed to fetch podcast audio (HTTP ${res.status})`);
  }
  const declaredLen = Number(res.headers.get('content-length') || 0);
  if (declaredLen > MAX_AUDIO_DOWNLOAD_BYTES) {
    throw new Error('Audio file exceeds 460 MB processing limit.');
  }

  let downloaded = 0;
  const limiter = new Readable({
    read() {},
  });
  const nodeStream = Readable.fromWeb(res.body);
  nodeStream.on('data', (chunk) => {
    downloaded += chunk.length;
    if (downloaded > MAX_AUDIO_DOWNLOAD_BYTES) {
      nodeStream.destroy(new Error('Audio stream exceeded 460 MB processing limit.'));
      limiter.destroy(new Error('Audio stream exceeded 460 MB processing limit.'));
      return;
    }
    limiter.push(chunk);
  });
  nodeStream.on('end', () => limiter.push(null));
  nodeStream.on('error', (err) => limiter.destroy(err));

  await pipeline(limiter, fs.createWriteStream(targetPath));
  return downloaded;
}

function parseAppwriteStorageUrl(audioUrl, endpointHost) {
  try {
    const u = new URL(audioUrl);
    if (!endpointHost || u.hostname.toLowerCase() !== endpointHost.toLowerCase()) return null;
    const m = u.pathname.match(/\/storage\/buckets\/([^/]+)\/files\/([^/]+)\/(?:view|download)/);
    if (!m) return null;
    return { bucketId: decodeURIComponent(m[1]), fileId: decodeURIComponent(m[2]) };
  } catch {
    return null;
  }
}

/**
 * Compresses oversized or heavy-format podcast audio (e.g. .mpeg/.wav) to
 * Spotify/Apple-standard 80 kbps AAC-LC (.m4a, 44.1 kHz, +faststart) in
 * Appwrite Storage and replaces the original oversized file safely.
 */
async function optimizeStoredPodcastAudio({
  rawFile,
  downloadedBytes,
  extGuess,
  audioUrl,
  endpoint,
  endpointHost,
  projectId,
  apiKey,
  tmpDir,
  log,
}) {
  const ref = parseAppwriteStorageUrl(audioUrl, endpointHost);
  if (!ref || ref.bucketId !== 'podcast_media' || !apiKey) return null;

  const isHeavyExt = !['.m4a', '.mp3'].includes(extGuess);
  if (!isHeavyExt && downloadedBytes <= OPTIMIZE_THRESHOLD_BYTES) return null;

  const outPath = path.join(tmpDir, 'optimized_podcast.m4a');
  await execFileAsync(
    'ffmpeg',
    [
      '-y',
      '-i', rawFile,
      '-vn',
      '-ac', '1',
      '-ar', '44100',
      '-c:a', 'aac',
      '-b:a', '80k',
      '-movflags', '+faststart',
      outPath,
    ],
    { timeout: 240_000 },
  );

  const stat = await fsp.stat(outPath).catch(() => null);
  if (!stat || stat.size <= 0 || stat.size >= downloadedBytes * 0.85) {
    return null;
  }

  const bytes = await fsp.readFile(outPath);
  const form = new FormData();
  form.append('fileId', 'unique()');
  form.append('file', new Blob([bytes], { type: 'audio/mp4' }), `${Date.now()}_podcast_optimized.m4a`);
  form.append('permissions[]', 'read("any")');

  const uploadRes = await fetch(`${endpoint}/storage/buckets/${encodeURIComponent(ref.bucketId)}/files`, {
    method: 'POST',
    headers: {
      'X-Appwrite-Project': projectId,
      'X-Appwrite-Key': apiKey,
    },
    body: form,
    signal: AbortSignal.timeout(120_000),
  });
  if (!uploadRes.ok) {
    log(`Audio optimization upload skipped (HTTP ${uploadRes.status})`);
    return null;
  }
  const uploaded = await uploadRes.json();
  const newFileId = uploaded?.$id;
  if (!newFileId) return null;

  const optimizedUrl = `${endpoint}/storage/buckets/${encodeURIComponent(ref.bucketId)}/files/${encodeURIComponent(newFileId)}/view?project=${encodeURIComponent(projectId)}`;

  // Delete old oversized file only after the optimized .m4a is safely stored.
  await fetch(
    `${endpoint}/storage/buckets/${encodeURIComponent(ref.bucketId)}/files/${encodeURIComponent(ref.fileId)}`,
    {
      method: 'DELETE',
      headers: {
        'X-Appwrite-Project': projectId,
        'X-Appwrite-Key': apiKey,
      },
      signal: AbortSignal.timeout(15_000),
    },
  ).catch(() => {});

  log(
    `Optimized podcast audio: ${(downloadedBytes / 1024 / 1024).toFixed(1)} MB (${extGuess}) -> ` +
    `${(stat.size / 1024 / 1024).toFixed(1)} MB (.m4a 80kbps AAC)`,
  );
  return {
    optimizedAudioUrl: optimizedUrl,
    originalBytes: downloadedBytes,
    optimizedBytes: stat.size,
  };
}

function selectTranscriptionConfig() {
  const forced = String(process.env.TRANSCRIPTION_PROVIDER || 'auto').toLowerCase().trim();
  const geminiKey = String(process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY || '').trim();
  const groqKey = String(process.env.GROQ_API_KEY || '').trim();
  const openaiKey = String(process.env.OPENAI_API_KEY || '').trim();
  const customUrl = String(process.env.WHISPER_API_URL || '').trim();
  const customKey = String(process.env.WHISPER_API_KEY || '').trim();
  const deepgramKey = String(process.env.DEEPGRAM_API_KEY || '').trim();

  const configs = [];
  if (geminiKey && (forced === 'auto' || forced === 'gemini')) {
    const primaryGeminiModel =
      String(process.env.GEMINI_TRANSCRIPTION_MODEL || process.env.GEMINI_MODEL || '').trim() ||
      'gemini-3.5-flash-lite';
    const baseGeminiUrl = String(
      process.env.GEMINI_BASE_URL || 'https://generativelanguage.googleapis.com/v1beta',
    )
      .trim()
      .replace(/\/+$/, '');
    const geminiModels = [
      primaryGeminiModel,
      'gemini-3.5-flash-lite',
      'gemini-3.1-flash-lite-preview',
      'gemini-3.6-flash',
      'gemini-2.5-flash-lite',
      'gemini-2.5-flash',
      'gemini-flash-lite-latest',
    ];
    const seenModels = new Set();
    for (const modelName of geminiModels) {
      if (!modelName || seenModels.has(modelName)) continue;
      seenModels.add(modelName);
      configs.push({
        provider: 'gemini',
        url: `${baseGeminiUrl}/models/${encodeURIComponent(modelName)}:generateContent`,
        apiKey: geminiKey,
        model: modelName,
      });
    }
  }
  if (openaiKey && (forced === 'auto' || forced === 'openai')) {
    configs.push({
      provider: 'openai',
      url: 'https://api.openai.com/v1/audio/transcriptions',
      apiKey: openaiKey,
      model: process.env.OPENAI_WHISPER_MODEL || 'whisper-1',
    });
  }
  if (customUrl && (forced === 'auto' || forced === 'local_whisper' || forced === 'whisper')) {
    configs.push({
      provider: 'custom_whisper',
      url: customUrl.replace(/\/+$/, ''),
      apiKey: customKey,
      model: process.env.WHISPER_MODEL || 'whisper-1',
    });
  }
  if (deepgramKey && (forced === 'auto' || forced === 'deepgram')) {
    configs.push({
      provider: 'deepgram',
      url: 'https://api.deepgram.com/v1/listen?model=nova-2&smart_format=true&utterances=true&punctuate=true',
      apiKey: deepgramKey,
      model: 'nova-2',
    });
  }
  if (groqKey && (forced === 'auto' || forced === 'groq')) {
    configs.push({
      provider: 'groq',
      url: 'https://api.groq.com/openai/v1/audio/transcriptions',
      apiKey: groqKey,
      model: process.env.GROQ_WHISPER_MODEL || 'whisper-large-v3-turbo',
    });
  }
  return configs;
}

function parseGeminiTranscriptPayload(rawText) {
  const cleaned = String(rawText || '')
    .trim()
    .replace(/^```(?:json)?\s*/i, '')
    .replace(/\s*```$/i, '')
    .trim();

  try {
    return JSON.parse(cleaned);
  } catch (_) {}

  // Repair bare [Music] tokens or trailing commas that Gemini occasionally emits.
  const repaired = cleaned
    .replace(/,\s*\[Music\]\s*\}?\s*(?=[,\]])/gi, '')
    .replace(/\[\s*Music\s*\]\s*\}?\s*,/gi, '')
    .replace(/,\s*([\]}])/g, '$1');
  try {
    return JSON.parse(repaired);
  } catch (_) {}

  // Last-resort regex recovery: extract every well-formed segment object.
  const segments = [];
  const segRe =
    /\{[^{}]*?"start"\s*:\s*(-?\d+(?:\.\d+)?)[^{}]*?"end"\s*:\s*(-?\d+(?:\.\d+)?)[^{}]*?"text"\s*:\s*"((?:\\.|[^"\\])*)"[^{}]*?\}/g;
  let m;
  while ((m = segRe.exec(cleaned)) !== null) {
    try {
      const textVal = JSON.parse(`"${m[3]}"`);
      segments.push({
        start: Number(m[1]),
        end: Number(m[2]),
        text: String(textVal || '').trim(),
      });
    } catch (_) {}
  }
  if (segments.length > 0) {
    return { language: 'en', durationSeconds: 0, segments };
  }
  throw new Error('Gemini returned malformed transcript JSON');
}

async function transcribeSingleChunkGemini(chunkPath, cfg, { language, prompt, chunkDurationSec = 0 }) {
  const bytes = await fsp.readFile(chunkPath);
  const ext = path.extname(chunkPath).toLowerCase() || '.mp3';
  const mimeMap = {
    '.mp3': 'audio/mp3',
    '.m4a': 'audio/mp4',
    '.wav': 'audio/wav',
    '.ogg': 'audio/ogg',
    '.aac': 'audio/aac',
    '.webm': 'audio/webm',
    '.flac': 'audio/flac',
  };
  const mime = mimeMap[ext] || 'audio/mp3';
  const langLabel = language && language !== 'auto' ? `language "${language}"` : 'the spoken language';
  const durHint = chunkDurationSec > 0 ? ` (duration ~${chunkDurationSec.toFixed(1)}s)` : '';

  const instruction = [
    `Transcribe the attached audio accurately in ${langLabel}${durHint}.`,
    'Split speech into natural 3-to-8 second caption cues with numeric `start` and `end` seconds starting from 0.0.',
    'Use natural sentence case (never ALL CAPS), preserve accurate Scripture references and Nigerian names/cities, and label any purely instrumental, choir, or non-speech interval strictly as "[Music]".',
    prompt ? `Context: ${prompt.slice(0, 400)}` : '',
    'Return strictly valid JSON: {"language":"en","durationSeconds":0,"segments":[{"start":0.0,"end":4.5,"text":"..."}]}.',
  ]
    .filter(Boolean)
    .join('\n');

  const res = await fetch(cfg.url, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-goog-api-key': cfg.apiKey,
    },
    body: JSON.stringify({
      contents: [
        {
          parts: [
            { text: instruction },
            { inline_data: { mime_type: mime, data: bytes.toString('base64') } },
          ],
        },
      ],
      generationConfig: {
        temperature: 0,
        responseMimeType: 'application/json',
        responseSchema: {
          type: 'OBJECT',
          properties: {
            language: { type: 'STRING' },
            durationSeconds: { type: 'NUMBER' },
            segments: {
              type: 'ARRAY',
              items: {
                type: 'OBJECT',
                properties: {
                  start: { type: 'NUMBER' },
                  end: { type: 'NUMBER' },
                  text: { type: 'STRING' },
                },
                required: ['start', 'end', 'text'],
              },
            },
          },
          required: ['segments'],
        },
      },
    }),
    signal: AbortSignal.timeout(180_000),
  });

  const text = await res.text();
  if (!res.ok) {
    throw new Error(`gemini (${cfg.model}) HTTP ${res.status}: ${text.slice(0, 300)}`);
  }

  const outer = JSON.parse(text);
  const rawParts = outer?.candidates?.[0]?.content?.parts;
  const rawText = Array.isArray(rawParts)
    ? rawParts.map((p) => p?.text || '').join('\n').trim()
    : '';
  if (!rawText) {
    throw new Error(`gemini (${cfg.model}) returned empty transcription payload`);
  }

  const parsed = parseGeminiTranscriptPayload(rawText);
  const rawSegments = Array.isArray(parsed?.segments) ? parsed.segments : [];
  const segments = rawSegments
    .map((s) => ({
      start: Number(s?.start ?? 0),
      end: Number(s?.end ?? 0),
      text: String(s?.text || '').trim(),
    }))
    .filter((s) => Number.isFinite(s.start) && s.text.length > 0);

  return {
    segments,
    durationSeconds: Number(parsed?.durationSeconds) || chunkDurationSec || 0,
    language: String(parsed?.language || language || 'en'),
  };
}

async function transcribeSingleChunkOpenAiCompatible(chunkPath, cfg, { language, prompt }) {
  const bytes = await fsp.readFile(chunkPath);
  const ext = path.extname(chunkPath).toLowerCase() || '.mp3';
  const mime = ext === '.m4a' ? 'audio/mp4' : ext === '.wav' ? 'audio/wav' : ext === '.ogg' ? 'audio/ogg' : 'audio/mpeg';

  const form = new FormData();
  form.append('file', new Blob([bytes], { type: mime }), `audio${ext}`);
  form.append('model', cfg.model);
  form.append('response_format', 'verbose_json');
  form.append('timestamp_granularities[]', 'segment');
  form.append('temperature', '0');
  if (language && language !== 'auto') {
    form.append('language', language);
  }
  if (prompt) {
    form.append('prompt', prompt.slice(0, 450));
  }

  const headers = {};
  if (cfg.apiKey) {
    headers.Authorization = `Bearer ${cfg.apiKey}`;
  }

  const res = await fetch(cfg.url, {
    method: 'POST',
    headers,
    body: form,
    signal: AbortSignal.timeout(180_000),
  });
  const text = await res.text();
  if (!res.ok) {
    throw new Error(`${cfg.provider} HTTP ${res.status}: ${text.slice(0, 300)}`);
  }
  const parsed = JSON.parse(text);
  const segments = Array.isArray(parsed?.segments) && parsed.segments.length > 0
    ? parsed.segments
    : (parsed?.text ? [{ start: 0, end: parsed.duration || 5, text: parsed.text }] : []);

  return {
    segments,
    durationSeconds: Number(parsed?.duration) || 0,
    language: parsed?.language || language || 'en',
  };
}

async function transcribeChunkDeepgram(chunkPath, cfg, { language }) {
  const bytes = await fsp.readFile(chunkPath);
  const langParam = language && language !== 'auto' ? `&language=${encodeURIComponent(language)}` : '&detect_language=true';
  const res = await fetch(`${cfg.url}${langParam}`, {
    method: 'POST',
    headers: {
      Authorization: `Token ${cfg.apiKey}`,
      'Content-Type': 'audio/mpeg',
    },
    body: bytes,
    signal: AbortSignal.timeout(180_000),
  });
  const text = await res.text();
  if (!res.ok) {
    throw new Error(`deepgram HTTP ${res.status}: ${text.slice(0, 300)}`);
  }
  const parsed = JSON.parse(text);
  const utterances = parsed?.results?.utterances;
  const alt = parsed?.results?.channels?.[0]?.alternatives?.[0];
  let segments = [];
  if (Array.isArray(utterances) && utterances.length > 0) {
    segments = utterances.map((u) => ({
      start: u.start,
      end: u.end,
      text: u.transcript,
    }));
  } else if (alt?.transcript) {
    segments = [{ start: 0, end: parsed?.metadata?.duration || 5, text: alt.transcript }];
  }
  return {
    segments,
    durationSeconds: Number(parsed?.metadata?.duration) || 0,
    language: language || 'en',
  };
}

function formatDurationShort(totalSeconds) {
  if (!Number.isFinite(totalSeconds) || totalSeconds <= 0) return '';
  const secs = Math.round(totalSeconds);
  const h = Math.floor(secs / 3600);
  const m = Math.floor((secs % 3600) / 60);
  const s = secs % 60;
  if (h > 0) {
    return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
  }
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
}

const _transcriptionJobs = new Map();
const _JOB_TTL_MS = 30 * 60 * 1000;

function _pruneTranscriptionJobs() {
  const now = Date.now();
  for (const [id, job] of _transcriptionJobs.entries()) {
    if (now - job.updatedAt > _JOB_TTL_MS) {
      _transcriptionJobs.delete(id);
    }
  }
}

function formatFriendlyTranscriptionError(err) {
  const raw = String(err?.message || err || '').trim();
  const lower = raw.toLowerCase();
  if (
    lower.includes('429') ||
    lower.includes('rate limit') ||
    lower.includes('quota') ||
    lower.includes('resource_exhausted') ||
    lower.includes('too many requests')
  ) {
    return 'Transcription rate limit exceeded. Please wait a few minutes and try again, or paste your .vtt transcript.';
  }
  if (
    lower.includes('401') ||
    lower.includes('403') ||
    lower.includes('api key') ||
    lower.includes('unauthorized')
  ) {
    return 'Transcription service authentication failed. Please check the server API key or paste your .vtt transcript.';
  }
  if (lower.includes('timeout') || lower.includes('aborted')) {
    return 'Audio transcription timed out. Please try again in a moment.';
  }
  if (lower.includes('is not valid json') || lower.includes('malformed transcript json')) {
    return 'Transcription response could not be parsed. Please retry in a moment or paste your .vtt transcript.';
  }
  const withoutJson = raw.replace(/\{[\s\S]*\}$/, '').trim();
  return withoutJson || 'Podcast transcription failed. Please try again.';
}

export async function handlePodcastTranscribeRequest({ req, res, log, error }) {
  const endpoint = (
    process.env.APPWRITE_ENDPOINT ||
    process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
    'https://api.alivenigeria.org/v1'
  ).replace(/\/+$/, '');
  const projectId =
    process.env.APPWRITE_PROJECT_ID ||
    process.env.APPWRITE_FUNCTION_PROJECT_ID ||
    '6a3bef53002f5090dedf';
  const databaseId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
  const apiKey = process.env.APPWRITE_API_KEY || process.env.APPWRITE_FUNCTION_API_KEY || '';

  const isInternalAdmin = String(req?.headers?.['x-alive-internal-admin'] || '') === '1';
  const callerUserId = String(req?.headers?.['x-appwrite-user-id'] || '').trim();
  const auth = isInternalAdmin
    ? (apiKey ? { ok: true } : { ok: false, status: 500, error: 'Server Appwrite API key is not configured.' })
    : await authorizeMediaAdmin(callerUserId, endpoint, projectId, databaseId, apiKey);
  if (!auth.ok) {
    return res.json({ ok: false, error: auth.error }, auth.status);
  }

  _pruneTranscriptionJobs();

  if (String(req?.method || 'POST').toUpperCase() === 'GET') {
    let jobId = '';
    try {
      const parsedUrl = new URL(String(req.url || req.path || ''), 'http://localhost');
      jobId = String(parsedUrl.searchParams.get('jobId') || '').trim();
    } catch (_) {}
    if (!jobId) {
      return res.json({ ok: false, error: 'jobId query parameter is required.' }, 400);
    }
    const job = _transcriptionJobs.get(jobId);
    if (!job || (!isInternalAdmin && job.ownerUserId && job.ownerUserId !== callerUserId)) {
      return res.json({ ok: false, error: 'Transcription job not found or expired.' }, 404);
    }
    if (job.status === 'done') {
      return res.json({ ok: true, status: 'done', ...job.result }, 200);
    }
    if (job.status === 'error') {
      return res.json({ ok: false, status: 'error', error: job.error || 'Transcription failed.' }, 200);
    }
    return res.json({ ok: true, status: job.status || 'processing', jobId }, 200);
  }

  let body = {};
  try {
    body = req.body ? (typeof req.body === 'string' ? JSON.parse(req.body) : req.body) : {};
  } catch {
    return res.json({ ok: false, error: 'Invalid JSON request body.' }, 400);
  }

  const providers = selectTranscriptionConfig();
  if (providers.length === 0) {
    return res.json(
      {
        ok: false,
        code: 'transcription_not_configured',
        error: 'Automatic transcription is not configured yet: add GEMINI_API_KEY (or OPENAI_API_KEY / DEEPGRAM_API_KEY) on ALIVE Always-On Core API.',
      },
      503,
    );
  }

  const audioUrl = String(body.audioUrl || '').trim();
  const episodeId = String(body.episodeId || '').trim();
  const podcastId = String(body.podcastId || '').trim();
  const collection = body.collection === 'podcasts' ? 'podcasts' : 'podcast_episodes';
  const targetDocId = collection === 'podcasts' ? podcastId : episodeId;
  const saveToAppwrite = body.saveToAppwrite !== false && Boolean(targetDocId);
  const language = String(body.language || 'en').toLowerCase().trim();
  const title = String(body.title || '').trim();
  const speaker = String(body.speaker || '').trim();
  const prompt = String(
    body.prompt ||
      `ALIVE Nigeria Christian sermon or podcast${title ? `: ${title}` : ''}${speaker ? ` by ${speaker}` : ''}. Use natural sentence capitalization (never ALL CAPS), accurate Scripture names and Nigerian cities such as Owerri, Nigeria, and transcribe non-speech music intervals strictly as [Music].`,
  ).trim();

  let endpointHost = '';
  try {
    endpointHost = new URL(endpoint).hostname;
  } catch (_) {}

  if (!isAllowedAudioUrl(audioUrl, endpointHost)) {
    return res.json(
      { ok: false, error: 'A valid public HTTPS audioUrl is required for transcription.' },
      400,
    );
  }

  const runJob = async () => {
    const tmpDir = await fsp.mkdtemp(path.join(os.tmpdir(), 'alive-stt-'));
    try {
    const extGuess = (() => {
      try {
        const cleanPath = new URL(audioUrl).pathname;
        const ext = path.extname(cleanPath).toLowerCase();
        return [
          '.mp3', '.mpeg', '.mpga', '.m4a', '.mp4', '.wav', '.ogg', '.oga',
          '.opus', '.aac', '.webm', '.flac', '.amr', '.3gp', '.wma', '.aiff',
        ].includes(ext)
          ? ext
          : '.mp3';
      } catch {
        return '.mp3';
      }
    })();
    const rawFile = path.join(tmpDir, `source${extGuess}`);
    log(`Downloading podcast audio for WebVTT transcription (${audioUrl.slice(0, 90)}...)`);
    const downloadedBytes = await downloadAudioToFile(audioUrl, rawFile, {
      appwriteApiKey: apiKey,
      appwriteProjectId: projectId,
      appwriteEndpointHost: endpointHost,
    });

    const ffmpegReady = await hasFfmpeg();
    let chunkFiles = [];
    let totalDurationSec = 0;

    const effectiveDirectLimitBytes =
      providers[0]?.provider === 'gemini' ? 10 * 1024 * 1024 : DIRECT_UPLOAD_LIMIT_BYTES;
    const needsTranscodeForGemini = !['.mp3', '.m4a', '.wav', '.ogg', '.flac', '.webm'].includes(extGuess);

    if (ffmpegReady) {
      totalDurationSec = await probeDurationSeconds(rawFile);
      if (downloadedBytes > effectiveDirectLimitBytes || needsTranscodeForGemini) {
        const pattern = path.join(tmpDir, 'chunk_%03d.mp3');
        log(`Splitting/compressing ${Math.round(downloadedBytes / 1024 / 1024)} MB audio via ffmpeg...`);
        await execFileAsync(
          'ffmpeg',
          [
            '-y',
            '-i', rawFile,
            '-vn',
            '-ac', '1',
            '-ar', '16000',
            '-c:a', 'libmp3lame',
            '-b:a', '48k',
            '-f', 'segment',
            '-segment_time', String(CHUNK_DURATION_SECONDS),
            '-reset_timestamps', '1',
            pattern,
          ],
          { timeout: 180_000 },
        );
        const dirEntries = await fsp.readdir(tmpDir);
        chunkFiles = dirEntries
          .filter((name) => /^chunk_\d{3}\.mp3$/.test(name))
          .sort()
          .map((name) => path.join(tmpDir, name));
      }
    }

    if (chunkFiles.length === 0) {
      if (downloadedBytes > 24.5 * 1024 * 1024) {
        return res.json(
          {
            ok: false,
            error: 'Audio exceeds 24 MB single-upload limit and ffmpeg chunking is unavailable in this container.',
          },
          422,
        );
      }
      chunkFiles = [rawFile];
    }

    let optimizedInfo = null;
    const optimizePromise = ffmpegReady
      ? optimizeStoredPodcastAudio({
          rawFile,
          downloadedBytes,
          extGuess,
          audioUrl,
          endpoint,
          endpointHost,
          projectId,
          apiKey,
          tmpDir,
          log,
        }).catch((optErr) => {
          log(`Notice optimizing stored audio: ${optErr?.message || optErr}`);
          return null;
        })
      : Promise.resolve(null);

    let chosenProvider = providers[0];
    let lastErr = null;
    let finalSegments = null;

    for (const cfg of providers) {
      try {
        const chunkOutputs = new Array(chunkFiles.length);
        const concurrency = chunkFiles.length > 1 ? 3 : 1;
        let nextIndex = 0;
        const worker = async () => {
          while (nextIndex < chunkFiles.length) {
            const i = nextIndex++;
            const chunkPath = chunkFiles[i];
            const probedDur = ffmpegReady ? await probeDurationSeconds(chunkPath) : 0;
            const result = cfg.provider === 'gemini'
              ? await transcribeSingleChunkGemini(chunkPath, cfg, {
                  language,
                  prompt,
                  chunkDurationSec: probedDur,
                })
              : cfg.provider === 'deepgram'
                ? await transcribeChunkDeepgram(chunkPath, cfg, { language })
                : await transcribeSingleChunkOpenAiCompatible(chunkPath, cfg, { language, prompt });
            chunkOutputs[i] = {
              segments: result.segments,
              durationSeconds: probedDur > 0 ? probedDur : result.durationSeconds,
            };
          }
        };
        await Promise.all(Array.from({ length: concurrency }, () => worker()));
        finalSegments = mergeChunkSegments(chunkOutputs);
        chosenProvider = cfg;
        break;
      } catch (err) {
        lastErr = err;
        log(`Provider ${cfg.provider} failed: ${err?.message || err}`);
      }
    }

    if (!finalSegments) {
      throw lastErr || new Error('All transcription providers failed.');
    }

    optimizedInfo = await optimizePromise;

    const webvtt = segmentsToWebVtt(finalSegments, { speaker });
    if (!webvtt) {
      return {
        status: 422,
        payload: { ok: false, error: 'No speech segments could be detected in the uploaded audio.' },
      };
    }

    const effectiveDurationSec = totalDurationSec > 0
      ? totalDurationSec
      : (finalSegments.length > 0 ? finalSegments[finalSegments.length - 1].end : 0);

    let savedToAppwrite = false;
    if (saveToAppwrite && targetDocId) {
      try {
        const updatePayload = {
          transcript: webvtt,
          ...(optimizedInfo?.optimizedAudioUrl ? { audio_url: optimizedInfo.optimizedAudioUrl } : {}),
        };
        if (collection === 'podcast_episodes') {
          const existingRes = await fetch(
            `${endpoint}/databases/${databaseId}/collections/${collection}/documents/${encodeURIComponent(targetDocId)}`,
            {
              headers: {
                'X-Appwrite-Project': projectId,
                'X-Appwrite-Key': apiKey,
              },
              signal: AbortSignal.timeout(8000),
            },
          );
          if (existingRes.ok) {
            const existing = await existingRes.json();
            const durStr = String(existing?.duration || '').trim();
            if ((!durStr || durStr === '00:00' || durStr === '0:00') && effectiveDurationSec > 0) {
              updatePayload.duration = formatDurationShort(effectiveDurationSec);
            }
          }
        }
        const patchRes = await fetch(
          `${endpoint}/databases/${databaseId}/collections/${collection}/documents/${encodeURIComponent(targetDocId)}`,
          {
            method: 'PATCH',
            headers: {
              'X-Appwrite-Project': projectId,
              'X-Appwrite-Key': apiKey,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({ data: updatePayload }),
            signal: AbortSignal.timeout(10_000),
          },
        );
        savedToAppwrite = patchRes.ok;
        if (!patchRes.ok) {
          log(`Notice updating Appwrite ${collection}/${targetDocId}: HTTP ${patchRes.status}`);
        }
      } catch (saveErr) {
        log(`Notice updating Appwrite ${collection}/${targetDocId}: ${saveErr?.message || saveErr}`);
      }
    }

    log(
      `WebVTT transcript generated via ${chosenProvider.provider} (${finalSegments.length} cues, ` +
      `${chunkFiles.length} chunk(s), savedToAppwrite=${savedToAppwrite}).`,
    );

    return {
      status: 200,
      payload: {
        ok: true,
        format: 'webvtt',
        provider: chosenProvider.provider,
        model: chosenProvider.model,
        chunksProcessed: chunkFiles.length,
        segmentsCount: finalSegments.length,
        durationSeconds: Math.round(effectiveDurationSec),
        durationFormatted: formatDurationShort(effectiveDurationSec),
        savedToAppwrite,
        webvtt,
        ...(optimizedInfo || {}),
      },
    };
  } finally {
    await fsp.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
  }
  };

  if (body.async === true) {
    const jobId = `stt_${crypto.randomUUID()}`;
    _transcriptionJobs.set(jobId, {
      status: 'processing',
      ownerUserId: callerUserId,
      updatedAt: Date.now(),
    });
    void runJob()
      .then((outcome) => {
        if (outcome.status === 200 && outcome.payload?.ok) {
          _transcriptionJobs.set(jobId, {
            status: 'done',
            ownerUserId: callerUserId,
            result: outcome.payload,
            updatedAt: Date.now(),
          });
        } else {
          _transcriptionJobs.set(jobId, {
            status: 'error',
            ownerUserId: callerUserId,
            error: outcome.payload?.error || 'Podcast transcription failed.',
            updatedAt: Date.now(),
          });
        }
      })
      .catch((err) => {
        error(`Async podcast transcription failed (${jobId}): ${err?.stack || err?.message || err}`);
        _transcriptionJobs.set(jobId, {
          status: 'error',
          ownerUserId: callerUserId,
          error: formatFriendlyTranscriptionError(err),
          updatedAt: Date.now(),
        });
      });
    return res.json({ ok: true, async: true, status: 'processing', jobId }, 202);
  }

  try {
    const outcome = await runJob();
    return res.json(outcome.payload, outcome.status);
  } catch (err) {
    error(`Podcast transcription failed: ${err?.stack || err?.message || err}`);
    return res.json(
      { ok: false, error: formatFriendlyTranscriptionError(err) },
      500,
    );
  }
}
