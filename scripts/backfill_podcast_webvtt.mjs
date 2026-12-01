/**
 * Batch Backfill Script: Synchronize Existing Podcasts & Episodes to WebVTT (.vtt)
 *
 * Scans Appwrite `podcast_episodes` (and show-level `podcasts` audio) and runs
 * acoustic forced-alignment via `podcast_transcription.mjs` (Groq Whisper / OpenAI /
 * Deepgram) so older episodes whose pasted transcripts drifted out of sync get
 * exact millisecond-locked `WEBVTT` cues saved back into Appwrite.
 *
 * Usage:
 *   node scripts/backfill_podcast_webvtt.mjs --dry-run   # List episodes needing .vtt
 *   node scripts/backfill_podcast_webvtt.mjs             # Generate .vtt for missing/non-WEBVTT
 *   node scripts/backfill_podcast_webvtt.mjs --force     # Re-transcribe ALL episodes cleanly
 */

import fs from 'node:fs';
import { execFileSync } from 'node:child_process';

if (fs.existsSync('.env')) {
  const envText = fs.readFileSync('.env', 'utf8');
  for (const line of envText.split(/\r?\n/)) {
    if (!line || line.startsWith('#') || !line.includes('=')) continue;
    const idx = line.indexOf('=');
    const k = line.slice(0, idx).trim();
    const v = line.slice(idx + 1).trim().replace(/^['"]|['"]$/g, '');
    if (k && !process.env[k]) process.env[k] = v;
  }
}

import { handlePodcastTranscribeRequest } from '../server/payment_api/podcast_transcription.mjs';

const dryRun = process.argv.includes('--dry-run');
const force = process.argv.includes('--force');

const endpoint = (process.env.APPWRITE_ENDPOINT || 'https://api.alivenigeria.org/v1').replace(/\/+$/, '');
const projectId = process.env.APPWRITE_PROJECT_ID || '6a3bef53002f5090dedf';
const databaseId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
const apiKey = process.env.APPWRITE_API_KEY || '';

if (!apiKey) {
  console.error('APPWRITE_API_KEY is required in .env or environment.');
  process.exit(1);
}

const adminHeaders = {
  'X-Appwrite-Project': projectId,
  'X-Appwrite-Key': apiKey,
  'Content-Type': 'application/json',
};

async function listAllDocuments(collectionId) {
  const docs = [];
  let offset = 0;
  const limit = 100;
  while (true) {
    const queries = [
      JSON.stringify({ method: 'limit', values: [limit] }),
      JSON.stringify({ method: 'offset', values: [offset] }),
    ]
      .map((q) => `queries[]=${encodeURIComponent(q)}`)
      .join('&');
    const r = await fetch(`${endpoint}/databases/${databaseId}/collections/${collectionId}/documents?${queries}`, {
      headers: adminHeaders,
    });
    if (!r.ok) {
      throw new Error(`Failed listing ${collectionId}: HTTP ${r.status} ${await r.text()}`);
    }
    const data = await r.json();
    const batch = Array.isArray(data?.documents) ? data.documents : [];
    docs.push(...batch);
    if (batch.length < limit) break;
    offset += limit;
  }
  return docs;
}

function isWebVttSynced(transcript) {
  return String(transcript || '').trimStart().startsWith('WEBVTT');
}

async function resolveAdminCallerId() {
  const r = await fetch(`${endpoint}/users?queries[]=${encodeURIComponent(JSON.stringify({ method: 'limit', values: [50] }))}`, {
    headers: adminHeaders,
  });
  if (!r.ok) return '';
  const data = await r.json();
  const users = Array.isArray(data?.users) ? data.users : [];
  const adminUser = users.find(
    (u) =>
      Array.isArray(u.labels) &&
      u.labels.some((l) => ['admin', 'super_admin', 'leader', 'director', 'bod', 'trustee'].includes(String(l).toLowerCase())),
  );
  return adminUser?.$id || users[0]?.$id || '';
}

function invokeLocalHandler({ callerUserId, audioUrl, docId, podcastId, collection, title, speaker }) {
  return new Promise((resolve) => {
    const req = {
      method: 'POST',
      headers: { 'x-appwrite-user-id': callerUserId },
      body: JSON.stringify({
        audioUrl,
        episodeId: collection === 'podcast_episodes' ? docId : '',
        podcastId,
        collection,
        title,
        speaker,
        saveToAppwrite: true,
      }),
    };
    const res = {
      json(payload, status = 200) {
        resolve({ status, payload });
      },
    };
    handlePodcastTranscribeRequest({
      req,
      res,
      log: (m) => console.log(`  [stt] ${m}`),
      error: (m) => console.error(`  [stt-err] ${m}`),
    });
  });
}

async function invokeRemoteCoreApi({ audioUrl, docId, podcastId, collection, title, speaker }) {
  const coreApiUrl = (process.env.ALIVE_API_URL || process.env.PAYMENT_API_URL || 'https://pay.alivenigeria.org').replace(/\/+$/, '');
  const res = await fetch(`${coreApiUrl}/api/podcasts/transcribe`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Alive-Admin-Key': apiKey,
    },
    body: JSON.stringify({
      audioUrl,
      episodeId: collection === 'podcast_episodes' ? docId : '',
      podcastId,
      collection,
      title,
      speaker,
      saveToAppwrite: true,
    }),
    signal: AbortSignal.timeout(300_000),
  });
  const payload = await res.json().catch(() => ({ ok: false, error: `HTTP ${res.status}` }));
  return { status: res.status, payload };
}

async function main() {
  let hasLocalFfmpeg = true;
  try {
    execFileSync('ffmpeg', ['-version'], { stdio: 'ignore' });
  } catch {
    hasLocalFfmpeg = false;
    console.log('Local ffmpeg not installed; using Coolify Core API (pay.alivenigeria.org) for chunked ffmpeg + WebVTT transcription.');
  }
  const useRemote = process.argv.includes('--remote') || !hasLocalFfmpeg;

  const podcasts = await listAllDocuments('podcasts');
  const episodes = await listAllDocuments('podcast_episodes');
  const podcastById = new Map(podcasts.map((p) => [p.$id, p]));

  const targets = [];
  for (const ep of episodes) {
    const audioUrl = String(ep.audio_url || '').trim();
    if (!audioUrl) continue;
    const synced = isWebVttSynced(ep.transcript);
    if (force || !synced) {
      const show = podcastById.get(ep.podcast_id);
      targets.push({
        collection: 'podcast_episodes',
        docId: ep.$id,
        podcastId: ep.podcast_id || '',
        title: ep.title || 'Podcast Episode',
        speaker: show?.host || ep.speaker || '',
        audioUrl,
        reason: !ep.transcript ? 'missing_transcript' : (synced ? 'force_refresh' : 'unsynced_plain_or_drifted'),
      });
    }
  }
  for (const pod of podcasts) {
    const audioUrl = String(pod.audio_url || '').trim();
    if (!audioUrl) continue;
    const synced = isWebVttSynced(pod.transcript);
    if (force || !synced) {
      targets.push({
        collection: 'podcasts',
        docId: pod.$id,
        podcastId: pod.$id,
        title: pod.title || 'Podcast',
        speaker: pod.host || '',
        audioUrl,
        reason: !pod.transcript ? 'missing_transcript' : (synced ? 'force_refresh' : 'unsynced_plain_or_drifted'),
      });
    }
  }

  console.log(`Scanned ${podcasts.length} podcasts & ${episodes.length} episodes -> ${targets.length} item(s) need WebVTT sync.`);
  for (const t of targets) {
    console.log(`- [${t.collection}] "${t.title}" (${t.docId}) [${t.reason}]`);
  }

  if (dryRun || targets.length === 0) return;

  const callerUserId = useRemote ? '' : await resolveAdminCallerId();
  let okCount = 0;
  for (const t of targets) {
    console.log(`\nProcessing [${t.collection}] "${t.title}"...`);
    const { status, payload } = useRemote
      ? await invokeRemoteCoreApi(t)
      : await invokeLocalHandler({ callerUserId, ...t });
    if (status === 200 && payload?.ok) {
      okCount++;
      console.log(`  SUCCESS: ${payload.segmentsCount} WebVTT cues saved (${payload.durationFormatted}).`);
    } else {
      console.error(`  FAILED (HTTP ${status}): ${payload?.error || JSON.stringify(payload)}`);
      if (payload?.code === 'transcription_not_configured') break;
    }
  }
  console.log(`\nDone: ${okCount}/${targets.length} synced to WebVTT.`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
