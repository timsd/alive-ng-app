# ALIVE Nigeria App

ALIVE Nigeria is a Flutter ministry app for discipleship, prayer, Bible study,
health education, missions, donations, chat, meetings, kids content, tracts,
podcasts, and administrative coordination.

The app is built as a single Flutter codebase for Android, web, Windows, and
other Flutter-supported platforms. The production stack uses Appwrite
for backend services, Coolify for web & Always-On Core API hosting (`Dockerfile` + `Dockerfile.payments`),
LiveKit for meetings, Paystack for payments, Groq Whisper for podcast WebVTT transcription,
and Resend-backed Node.js Core API + Appwrite Functions for email.

## What The App Provides

- Appwrite email/OAuth authentication and user profile management
- Admin approval flow with approval links and notification records
- Real-time Appwrite chat with attachments, mentions, and channel metadata
- Prayer requests, testimonies, daily verses, study guides, and Bible progress
- Bible reader and offline local Bible support
- Tracts, books, podcasts, kids stories, kids missions, and learning resources
- Donation projects, downloadable materials, Paystack payment initialization,
  and secure webhook processing
- Chapter, board, leadership, discipleship, and meeting-file administration
- LiveKit meetings through an Appwrite token function
- Appwrite Messaging records and local reminders, with Firebase Cloud Messaging
  retained only as the Android/Web push delivery bridge

## Current Stack

- **Architecture:** Ports & Adapters (Hexagonal Architecture) — all 3rd-party SDKs (Appwrite, LiveKit, Paystack, SQLite) are strictly isolated behind abstract ports in `lib/services/ports/` and implemented via concrete adapters in `lib/services/adapters/`. Full details in [Architecture ADR](docs/architecture.md).
- **Frontend:** Flutter (`v2.0.17+28`), Riverpod (`^3.5.0`), GoRouter (`^18.1.5`), path-based web URL routing (`usePathUrlStrategy`), Material 3 theming
- **Backend:** Appwrite 1.8 (`https://api.alivenigeria.org/v1`) & Appwrite Dart SDK (`^28.6.1`), Auth, TablesDB, Storage (9 live buckets including `app_releases` and 500MB media buckets), Functions (`appwrite_functions/`), Teams, Messaging topics, and Webhooks
- **Always-On Core API:** Coolify Docker Node 20 container (`server/payment_api/server.mjs` via `Dockerfile.payments` at `https://pay.alivenigeria.org`, UUID `gmt9z9bhyh9cs4qxhjcccoew`) with `ffmpeg`, handling zero-cold-start Paystack payments/webhooks, LiveKit tokens/egress, Google Auth exchange, Push registration/broadcasts, Resend verification/recovery/transactional emails, dynamic translation, and Groq Whisper podcast transcription — with **all secrets strictly runtime-only (`is_buildtime=false`)**.
- **Web hosting:** Coolify Docker build (`https://app.alivenigeria.org`, UUID `o8splgp9v0w1ak7cn7t2ecgq`) serving Flutter web, responsive Legal/Safety Center pages, and 3D Impact Hub through Nginx
- **Backups & Object Storage:** Automated Coolify database backups to Cloudflare R2 S3 Object Storage (`alive-coolify-backups`) with zero egress fees
- **Android Compatibility:** Multi-ABI packaging (`armeabi-v7a`, `arm64-v8a`, `x86_64`) with `useLegacyPackaging = true` for full compatibility on 32-bit ARM userspace devices (e.g. Nokia G20) and 64-bit hardware alike
- **Meetings:** LiveKit (`^2.11.0`, isolated behind `MeetingGateway` port) + ALIVE Scribe continuous dictation
- **Payments:** Paystack (isolated behind `PaymentGateway` port; server-side Core API & fallback functions for verification/webhooks)
- **Email:** Resend via Always-On Core API (`/api/email`, `/api/auth/send-verification`, `/api/auth/send-recovery`) and `send_email` Appwrite Function
- **Local data:** SQLite/Sqflite (confined to `*_database_helper.dart`), SharedPreferences, Secure Storage
- **Push & Deep Links:** Appwrite Messaging with FCM Android/Web bridge, central URL routing for deep links across Bible, podcasts, tracts, prayer wall, and events
- **Crash reporting:** GlitchTip using the Sentry-compatible Flutter SDK
- **Analytics:** Appwrite `analytics_events` plus local session/event storage

## Repository Layout

```text
lib/
  config/          Build-time config and backend IDs
  constants/       App constants
  models/          Owned domain models (AppUser, MeetingSession, PaymentRequest, BibleVerse)
  providers/       Riverpod state providers (consume ports, zero SDK imports)
  screens/         User and admin UI (consume providers and domain models)
  services/
    ports/         Abstract gateway contracts (AuthGateway, MeetingGateway, PaymentGateway)
    adapters/      Concrete SDK implementations (AppwriteAuthGateway, LiveKitMeetingGateway, PaystackPaymentGateway)
    ...            Feature services and database helpers
  utils/           Routing, theming, helpers, validation, responsiveness
  widgets/         Reusable UI components

docs/              Architecture ADR, setup guides, and operational notes
scripts/           Appwrite provisioning, build config, and content tooling
appwrite_functions/ Appwrite Functions source
assets/            Bundled images, fonts, Bible/content assets
```

## Required Local Setup

Install:

- Flutter SDK
- Dart SDK
- Node.js 20+
- Android Studio or the Android command-line tools
- Git

Install dependencies:

```bash
flutter pub get
npm install
```

Create a local `.env` for scripts and server-side provisioning. Do not commit
secrets. Flutter runtime values should be passed with `--dart-define` or through
Coolify build arguments.

Key public Flutter build values:

```bash
--dart-define=APPWRITE_ENDPOINT=...
--dart-define=APPWRITE_PROJECT_ID=...
--dart-define=APPWRITE_DATABASE_ID=...
--dart-define=APPWRITE_FCM_PROVIDER_ID=...
--dart-define=LIVEKIT_URL=...
--dart-define=PAYSTACK_PUBLIC_KEY=...
--dart-define=PAYSTACK_CALLBACK_URL=...
--dart-define=GLITCHTIP_DSN=...
--dart-define=GLITCHTIP_ENVIRONMENT=production
```

Keep private values such as `APPWRITE_API_KEY`, `PAYSTACK_SECRET_KEY`,
`LIVEKIT_API_SECRET`, and `RESEND_API_KEY` server-side only. They belong in
local `.env`, Appwrite Function variables, or deployment secrets, not in Flutter
web output.

## Appwrite Infrastructure

The source of truth for Appwrite infrastructure is:

```text
scripts/appwrite_infrastructure_schema.mjs
scripts/provision_appwrite_infrastructure.mjs
```

Preview changes:

```bash
npm run appwrite:dry-run
```

Apply changes when the Appwrite endpoint is reachable:

```bash
npm run appwrite:provision
```

If the current Appwrite server requires legacy database endpoints:

```bash
npm run appwrite:provision:legacy
```

Sync function variables and deploy function code:

```bash
npm run appwrite:function-vars
npm run appwrite:deploy-functions
```

Useful setup docs:

- `docs/appwrite-coolify-livekit-setup.md`
- `docs/appwrite-migration-readiness.md`
- `docs/oracle-free-tier-deployment-roadmap.md`
- `docs/paystack_functions_reference.md`

## Run The App

Run on Chrome:

```bash
flutter run -d chrome
```

Run on Android:

```bash
flutter run -d android
```

Run analysis:

```bash
flutter analyze
```

Run tests:

```bash
flutter test
```

## Web Deployment With Coolify

The root `Dockerfile` builds Flutter web and serves it with Nginx.

Set Coolify build argument:

```text
FLUTTER_BUILD_ARGS=--dart-define=APPWRITE_ENDPOINT=... --dart-define=APPWRITE_PROJECT_ID=... --dart-define=APPWRITE_DATABASE_ID=... --dart-define=LIVEKIT_URL=... --dart-define=GLITCHTIP_DSN=...
```

Also configure public FCM web-push bridge values only while the web service
worker remains in use. Do not pass private secrets as build args.

## Android Release

Required private files are intentionally not committed:

```text
android/key.properties
android/app/alive-release.keystore
android/app/google-services.json
```

Build a Play Store bundle:

```bash
flutter clean
flutter pub get
flutter build appbundle --release
```

Output:

```text
build/app/outputs/bundle/release/app-release.aab
```

## Security Notes

- Paystack card data must never touch this app server. Paystack handles card
  entry and PCI-sensitive processing.
- Paystack webhook endpoints must verify Paystack signatures before updating
  donation records.
- LiveKit API secret, Appwrite API key, Resend API key, and Paystack secret key
  must stay server-side.
- Appwrite platform entries must include the Android package name and the final
  web domain, for example `https://app.alivenigeria.org`.

## Migration And Archive Policy

The app is 100% live on Appwrite 1.8 for database (`TablesDB`), storage, auth,
analytics/event tracking, and function-backed workflows (`createLiveKitToken`,
`paystack_payments`, `paystack_webhook`, `send_email`, `bind_office_identity`,
`delete_account`, `monthly_donation_reminder`, and `notify_admin_signup`).
Firebase is retained only for native FCM push delivery. Legacy Firebase
Functions, Firestore rules/indexes, Firebase Hosting config, and the old
Express/Firebase Admin sidecar have been removed from the active repository.

## Project Health Commands

```bash
flutter analyze
npm run appwrite:dry-run
npm run appwrite:ping
```

Duplicate Dart filename check:

```bash
dart scripts/duplicate_dart_files.dart android appwrite_functions assets build docs ios lib scripts test tool tools web windows
```

## Support

Project repository:

```text
https://github.com/timsd/alive-ng-app
```

Production app domain:

```text
https://app.alivenigeria.org
```
