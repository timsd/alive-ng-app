# ALIVE Nigeria App — Project Handover & Operations Guide

**Version:** `2.0.17+28`
**Last Updated:** 2026-12-08
**Production Web URL:** https://app.alivenigeria.org
**Always-On Core API URL:** https://pay.alivenigeria.org (Coolify UUID: `gmt9z9bhyh9cs4qxhjcccoew`, `is_buildtime=false` runtime secrets)
**Appwrite Endpoint:** https://api.alivenigeria.org/v1
**Appwrite Project ID:** `6a3bef53002f5090dedf`
**Appwrite Database ID:** `6a089307002e54291a32`

---

## 1. Architecture Overview

The ALIVE Nigeria App uses **Ports & Adapters (Hexagonal Architecture)** to isolate all external SDKs:

- **Ports (`lib/services/ports/`)**:
  - `AuthGateway` (`auth_gateway.dart`)
  - `MeetingGateway` (`meeting_gateway.dart`)
  - `PaymentGateway` (`payment_gateway.dart`)
- **Adapters (`lib/services/adapters/`)**:
  - `AppwriteAuthGateway` (`appwrite_auth_gateway.dart`)
  - `LiveKitMeetingGateway` (`livekit_meeting_gateway.dart`)
  - `PaystackPaymentGateway` (`paystack_payment_gateway.dart`)
- **UID Validation (`lib/utils/appwrite_id_utils.dart`)**:
  - `AppwriteIdUtils.isValidUid`, `AppwriteIdUtils.uniqueId`, and `AppwriteIdUtils.toValidUid` ensure every Appwrite 1.8 `TablesDB` `rowId` satisfies `^[a-zA-Z0-9][a-zA-Z0-9_]{0,35}$` (max 36 chars, no hyphens or spaces, no leading underscore).
- **SQLite Isolation**:
  - `sqflite` is confined strictly to `lib/services/*_database_helper.dart` (`bible_database_helper.dart`, `sop_database_helper.dart`).

---

## 2. Backend Infrastructure (Appwrite 1.8)

### TablesDB (`6a089307002e54291a32`)
- **82 Live Tables**: 81 application tables defined in `scripts/appwrite_infrastructure_schema.mjs` (including new `audio_optimization_jobs`) plus 1 server-only `officer_registry` table used by `bind_office_on_signup`.
- **Spotify-Grade Audio Architecture**:
  - `podcast_episodes`: extended with 7 compression attributes (`compressed_audio_url`, `audio_format`, `audio_bitrate`, `original_file_size`, `compressed_file_size`, `compression_ratio`, `compression_status`).
  - `podcasts`: extended with `compressed_audio_url` and `audio_format`.
  - `audio_optimization_jobs`: dedicated job tracking collection with 12 attributes.
- **Schema Verification & Audit**:
  - Test schema column budgets: `node --test scripts/appwrite_schema_sizes.test.mjs`
  - Audit live TablesDB against code & schema: `node scripts/audit_database.mjs`
  - Dry-run schema provisioning: `npm run appwrite:dry-run`
  - Apply schema changes: `npm run appwrite:provision`

### Storage Buckets (9 Live Buckets)
1. `chat_files` (100MB) — Chat image, audio, video, and document attachments
2. `profile_files` (50MB) — User profile avatars
3. `board_documents` (500MB) — Board & Trustee governance documents
4. `tract_files` (500MB) — Evangelism tracts & books (PDFs and cover images)
5. `podcast_media` (500MB) — Podcast audio (`mp3`, `m4a`, `wav`, `aac`, `ogg`, `opus`) and cover images
6. `content_media` (500MB) — General CMS & devotional media
7. `meeting_files` (500MB) — Shared LiveKit meeting documents (`pdf`, `doc`, `docx`, `xls`, `xlsx`, `ppt`, `pptx`, `txt`, `md`, images)
8. `system_exports` (500MB) — Admin CSV/JSON data exports
9. `app_releases` (200MB) — Direct Android APK release hosting (`alive_ng_android_release`)

### Appwrite Functions (10 Live Functions in `appwrite_functions/`)
1. `createLiveKitToken` — Generates signed LiveKit room tokens for authenticated members and leaders.
2. `paystack_payments` — Initializes and verifies Paystack transactions server-side.
3. `paystack_webhook` — Verifies `x-paystack-signature` (HMAC-SHA512), updates `donation_records`, increments project totals, and sends receipts.
4. `send_email` — Transactional email delivery via Resend.
5. `bind_office_on_signup` — Automatically binds official `@alivenigeria.org` accounts to their designated ministry role and team on sign-in.
6. `delete_account` — Self-service and admin-triggered GDPR/Play Store compliant account and profile deletion.
7. `monthly_donation_reminder` — Scheduled monthly donor pledge reminder with one-click opt-out support.
8. `start_livekit_broadcast` — Coordinates server-side LiveKit broadcasts and streaming sessions.
9. `send_push` — High-concurrency Appwrite Messaging push notifications across registered FCM tokens with topic routing.
10. `optimize_audio` (`optimizeAudio`) — Audio optimization worker job scheduler for Opus / HE-AAC conversions.

### Automated Backups (Coolify + Cloudflare R2)
- **S3 Endpoint**: `https://2845b708662490a3921c7ff0dd48a099.r2.cloudflarestorage.com`
- **Bucket**: `alive-coolify-backups` (Region: `auto`, Location: Western Europe)
- **Coolify S3 Storage UUID**: `faons4g1qjkos9rqqe4lb8sv`
- Automated daily backups for Appwrite MariaDB (`appwrite-mariadb`) stream compressed database dumps directly to Cloudflare R2 without incurring egress charges.

---

## 3. Build, Release & Deployment Workflows

### A. Static Analysis & Tests
```bash
dart analyze lib
flutter test
node --test scripts/appwrite_schema_sizes.test.mjs
```

### B. Coolify Deployments (`https://app.alivenigeria.org` & `https://pay.alivenigeria.org`)
- **Flutter Web Application UUID:** `o8splgp9v0w1ak7cn7t2ecgq` (`Dockerfile`, `FLUTTER_BUILD_ARGS` public `--dart-define` only — zero secrets)
- **Always-On Core API UUID:** `gmt9z9bhyh9cs4qxhjcccoew` (`Dockerfile.payments`, Node 20 + `ffmpeg`, ALL runtime secrets enforced as `is_buildtime=false`)
- Trigger a production web deployment after pushing to `origin/master`:
```bash
node scripts/deploy_coolify_app.mjs
```

### C. Android Release Build (APK + Play Store AAB) & Multi-ABI Support
- Build both Release APK (`build/app/outputs/flutter-apk/app-release.apk`) and Play Store AAB (`build/app/outputs/bundle/release/app-release.aab`) with production `--dart-define` values from `.env`:
```bash
node scripts/build_android_release.mjs all
```
- **Device Compatibility (Nokia G20 / 32-bit ARM)**:
  - Packaged ABIs include `armeabi-v7a`, `arm64-v8a`, and `x86_64`.
  - Configured with `packaging { jniLibs { useLegacyPackaging = true } }` in `android/app/build.gradle.kts` to ensure 16KB/4KB page alignment on 32-bit devices.
  - Manifest hardware features (`camera`, `microphone`, `telephony`) have `android:required="false"`.
  - When publishing to Google Play, ensure the generated `.aab` is uploaded to the active test/production track to update Google Play's device catalog compatibility.
- Upload the Release APK to Appwrite Storage (`app_releases` / `alive_ng_android_release`) and sync `app_settings.app_version`:
```bash
node --env-file=.env scripts/upload_android_release.mjs
npm run appwrite:app-version
```

### D. Appwrite Function Deployment
- Sync environment variables and deploy all functions:
```bash
npm run appwrite:function-vars
npm run appwrite:deploy-functions
```
- Deploy a single function:
```bash
node scripts/deploy_function.mjs <functionId>
```
