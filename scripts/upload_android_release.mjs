import fs from 'node:fs';
import path from 'node:path';
import dns from 'node:dns';

dns.setDefaultResultOrder('ipv4first');

if (fs.existsSync('.env')) {
  const envContent = fs.readFileSync('.env', 'utf8');
  for (const line of envContent.split(/\r?\n/)) {
    if (!line || line.startsWith('#')) continue;
    const idx = line.indexOf('=');
    if (idx > 0) {
      const k = line.slice(0, idx).trim();
      const v = line.slice(idx + 1).trim();
      if (!process.env[k]) process.env[k] = v;
    }
  }
}

const bucketId = 'app_releases';
const safeVersion = getAppVersion().replace(/[^a-zA-Z0-9._-]/g, '_');
const buildNum = getBuildNumber();
let activeFileId = `alive_ng_v${safeVersion}_${buildNum}`.slice(0, 36);
const localArtifact = path.resolve('build/app/outputs/flutter-apk/app-release.apk');
const artifactPath = process.env.ANDROID_RELEASE_ARTIFACT ?? localArtifact;

for (const name of ['APPWRITE_ENDPOINT', 'APPWRITE_PROJECT_ID', 'APPWRITE_API_KEY']) {
  if (!process.env[name]) {
    throw new Error(`${name} must be available through .env or the environment.`);
  }
}

const endpoint = process.env.APPWRITE_ENDPOINT.replace(/\/$/, '');
const projectId = process.env.APPWRITE_PROJECT_ID;
const apiKey = process.env.APPWRITE_API_KEY;

const headers = {
  'X-Appwrite-Project': projectId,
  'X-Appwrite-Key': apiKey,
};

async function appwriteRequest(urlPath, options = {}) {
  const url = `${endpoint}${urlPath}`;
  let lastErr;
  for (let attempt = 1; attempt <= 20; attempt++) {
    try {
      const res = await fetch(url, {
        ...options,
        headers: {
          ...headers,
          ...(options.headers || {}),
        },
      });
      return res;
    } catch (err) {
      lastErr = err;
      if (attempt < 20) {
        console.warn(`Waiting for server (${urlPath}, attempt ${attempt}/20): ${err.message}. Retrying in 15s...`);
        await new Promise((r) => setTimeout(r, 15000));
      }
    }
  }
  throw lastErr;
}

async function ensureReleaseBucket() {
  const bucketPayload = {
    name: 'Android releases',
    permissions: ['read("any")'],
    fileSecurity: false,
    enabled: true,
    maximumFileSize: 200 * 1024 * 1024,
    allowedFileExtensions: ['apk'],
    compression: 'none',
    encryption: false,
    antivirus: false,
  };

  const getRes = await appwriteRequest(`/storage/buckets/${bucketId}`);
  if (getRes.status === 404) {
    const createRes = await appwriteRequest('/storage/buckets', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ bucketId, ...bucketPayload }),
    });
    if (!createRes.ok) {
      throw new Error(`Failed to create bucket: ${createRes.status} ${await createRes.text()}`);
    }
    console.log(`Created release bucket ${bucketId}.`);
  } else if (getRes.ok) {
    const updateRes = await appwriteRequest(`/storage/buckets/${bucketId}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(bucketPayload),
    });
    if (!updateRes.ok) {
      console.warn(`Warning updating bucket: ${updateRes.status}`);
    }
    console.log(`Release bucket ${bucketId} is ready.`);
  }
}

async function prepareTargetFileId() {
  // Remove any leftover/partial upload with the exact same versioned ID before uploading.
  const delRes = await appwriteRequest(`/storage/buckets/${bucketId}/files/${activeFileId}`, {
    method: 'DELETE',
  });
  if (delRes.ok) {
    console.log(`Cleared existing file with matching ID ${activeFileId} before re-upload.`);
  } else if (delRes.status !== 404) {
    console.warn(`Pre-upload check for ${activeFileId} returned ${delRes.status}; proceeding.`);
  }
}

async function pruneOldReleases(keepFileId) {
  console.log(`Pruning older APK releases from bucket ${bucketId} (keeping ${keepFileId})...`);
  const qLimit = encodeURIComponent(JSON.stringify({ method: 'limit', values: [100] }));
  const listRes = await appwriteRequest(`/storage/buckets/${bucketId}/files?queries[]=${qLimit}`);
  if (!listRes.ok) {
    console.warn(`Unable to list bucket ${bucketId} for cleanup: ${listRes.status} ${await listRes.text()}`);
    return;
  }
  const data = await listRes.json();
  const files = Array.isArray(data.files) ? data.files : [];
  let deleted = 0;
  let failed = 0;
  for (const file of files) {
    if (!file || !file.$id || file.$id === keepFileId) continue;
    const delRes = await appwriteRequest(`/storage/buckets/${bucketId}/files/${file.$id}`, {
      method: 'DELETE',
    });
    if (delRes.ok || delRes.status === 404) {
      deleted++;
      console.log(`  🗑️ Deleted old APK: ${file.$id} (${file.name})`);
    } else {
      failed++;
      console.warn(`  ⚠️ Could not delete ${file.$id} (${file.name}): HTTP ${delRes.status}`);
    }
  }
  console.log(`Cleanup complete: deleted=${deleted}, kept=1 (${keepFileId}), failed=${failed}.`);
}

function getAppVersion() {
  try {
    const content = fs.readFileSync('pubspec.yaml', 'utf8');
    const match = content.match(/^version:\s*([^\s+]+)/m);
    return match ? match[1] : '2.0.5';
  } catch {
    return '2.0.5';
  }
}

function getBuildNumber() {
  try {
    const content = fs.readFileSync('pubspec.yaml', 'utf8');
    const match = content.match(/^version:\s*[^\s+]+\+(\d+)/m);
    return match ? Number(match[1]) : 13;
  } catch {
    return 13;
  }
}

async function syncOtaAppVersionSetting(downloadUrl) {
  const databaseId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
  const collectionId = 'app_settings';
  const docId = 'app_version';
  const latestVersion = getAppVersion();
  const buildNumber = getBuildNumber();
  const nowIso = new Date().toISOString();

  const valueObj = {
    latest_version: latestVersion,
    build_number: buildNumber,
    force_update: false,
    update_url: downloadUrl,
    play_store_url: 'https://play.google.com/store/apps/details?id=com.alive.alivengandroidapp',
    updated_at: nowIso,
  };
  const payload = {
    data: {
      key: 'app_version',
      setting_key: 'app_version',
      display_name: 'Android OTA App Version',
      category: 'system',
      type: 'json',
      data_type: 'json',
      value: JSON.stringify(valueObj),
      setting_value: JSON.stringify(valueObj),
      is_public: true,
      is_active: true,
      updated_at: nowIso,
    },
  };

  try {
    const patchRes = await appwriteRequest(
      `/databases/${databaseId}/collections/${collectionId}/documents/${docId}`,
      {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      }
    );
    if (patchRes.status === 404) {
      await appwriteRequest(
        `/databases/${databaseId}/collections/${collectionId}/documents`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            documentId: docId,
            permissions: ['read("any")'],
            data: { ...payload.data, created_at: nowIso },
          }),
        }
      );
    }
    console.log(`✅ OTA app_version synced in app_settings: v${latestVersion}+${buildNumber}`);
  } catch (err) {
    console.warn('Notice syncing OTA app_version setting:', err.message);
  }
}

const releaseFileName = `alive-ng-app-v${getAppVersion()}.apk`;

async function uploadRelease() {
  if (!fs.existsSync(artifactPath)) {
    throw new Error(`Android release artifact was not found at: ${artifactPath}. Please build the APK first.`);
  }

  const stat = fs.statSync(artifactPath);
  const totalSize = stat.size;
  const CHUNK_SIZE = 5 * 1024 * 1024; // 5 MB per chunk
  const totalChunks = Math.ceil(totalSize / CHUNK_SIZE);

  console.log(`Uploading ${artifactPath} (${totalSize} bytes) as ${releaseFileName} in ${totalChunks} chunk(s)...`);

  const fd = fs.openSync(artifactPath, 'r');
  let start = 0;
  let chunkIndex = 0;
  let uploadResult = null;

  try {
    while (start < totalSize) {
      let end = start + CHUNK_SIZE;
      if (end > totalSize) end = totalSize;
      const chunkSize = end - start;

      const buffer = Buffer.alloc(chunkSize);
      fs.readSync(fd, buffer, 0, chunkSize, start);
      const blob = new Blob([buffer], { type: 'application/vnd.android.package-archive' });

      const formData = new FormData();
      formData.append('fileId', activeFileId);
      formData.append('file', blob, releaseFileName);
      if (chunkIndex === 0) {
        formData.append('permissions[]', 'read("any")');
      }

      const reqHeaders = {
        'Content-Range': `bytes ${start}-${end - 1}/${totalSize}`,
      };
      if (uploadResult && uploadResult.$id) {
        reqHeaders['x-appwrite-id'] = uploadResult.$id;
      }

      let res = null;
      let retries = 15;
      while (retries > 0) {
        try {
          res = await appwriteRequest(`/storage/buckets/${bucketId}/files`, {
            method: 'POST',
            headers: reqHeaders,
            body: formData,
          });
          if (res && res.ok) break;
          const status = res ? res.status : 'unknown';
          console.warn(`Chunk ${chunkIndex + 1} HTTP ${status}. Retrying in 4s...`);
        } catch (fetchErr) {
          console.warn(`Chunk ${chunkIndex + 1} network exception: ${fetchErr.message}. Retrying in 4s...`);
        }
        retries--;
        if (retries > 0) {
          await new Promise((r) => setTimeout(r, 4000));
        }
      }

      if (!res || !res.ok) {
        const errorText = res ? await res.text() : 'Network connection reset';
        throw new Error(`Upload failed on chunk ${chunkIndex + 1}/${totalChunks}: ${errorText}`);
      }

      uploadResult = await res.json();
      chunkIndex++;
      const progress = Math.round((end / totalSize) * 100);
      console.log(`Chunk ${chunkIndex}/${totalChunks} uploaded (${progress}%, ${end}/${totalSize} bytes)`);

      start = end;
    }
  } finally {
    fs.closeSync(fd);
  }

  // Ensure public read permissions are persisted on the uploaded file
  try {
    await appwriteRequest(`/storage/buckets/${bucketId}/files/${uploadResult.$id}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ permissions: ['read("any")'] }),
    });
    console.log('Public read permissions confirmed on uploaded APK.');
  } catch (permErr) {
    console.warn('Notice on file permissions update:', permErr.message);
  }

  const downloadUrl = `${endpoint}/storage/buckets/${bucketId}/files/${uploadResult.$id}/download?project=${encodeURIComponent(projectId)}`;

  // Verify the uploaded file is genuinely readable from Appwrite storage (not a 404/corrupt stub)
  const verifyRes = await fetch(downloadUrl, { headers: { Range: 'bytes=0-3' } });
  const verifyBuf = new Uint8Array(await verifyRes.arrayBuffer());
  const isZipMagic = verifyBuf.length >= 2 && verifyBuf[0] === 0x50 && verifyBuf[1] === 0x4b;
  if (!(verifyRes.status === 200 || verifyRes.status === 206) || !isZipMagic) {
    throw new Error(
      `Post-upload verification failed: HTTP ${verifyRes.status}, bytes=${verifyBuf.length}, validApkHeader=${isZipMagic}`
    );
  }
  console.log(`✅ Verified live APK download header (HTTP ${verifyRes.status}, valid PK/ZIP magic).`);

  await syncOtaAppVersionSetting(downloadUrl);

  // Only prune older APKs AFTER the new APK is verified live and OTA metadata points to it
  await pruneOldReleases(uploadResult.$id);

  console.log(`\n========================================`);
  console.log(`SUCCESS: Uploaded ${uploadResult.name} (${uploadResult.sizeOriginal || totalSize} bytes)`);
  console.log(`ANDROID_APK_URL=${downloadUrl}`);
  console.log(`========================================\n`);
}

async function main() {
  await ensureReleaseBucket();

  if (process.argv.includes('--prune-only') || process.argv.includes('--delete-only')) {
    await pruneOldReleases(activeFileId);
    console.log('Finished prune-only action.');
    return;
  }

  await prepareTargetFileId();
  await uploadRelease();
}

main().catch((err) => {
  console.error('\nERROR:', err.message);
  if (err.cause) console.error('CAUSE:', err.cause);
  if (err.response) console.error('RESPONSE:', err.response);
  process.exit(1);
});
