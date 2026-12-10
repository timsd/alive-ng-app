# CHANGELOG

All notable changes to the ALIVE Nigeria App are documented here.
Format: [Semantic Versioning](https://semver.org) - `MAJOR.MINOR.PATCH+BUILD`

---

## [2.0.20+31] - 2026-12-10

### Added & Fixed
- **Sign-In Method Indicator (`lib/services/appwrite_auth_service.dart`, `lib/screens/auth/appwrite_auth_screen.dart`, `lib/screens/profile/profile_screen.dart`)**:
  - Remembers whether the user signed in with **Google** or **Email & Password** across logouts, displays a returning-user hint banner and `"Last used"` Google badge on `/auth`, and shows the active sign-in method under **Profile → Account & Security**.
- **Android 15+ Release Hardening (`android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `lib/services/appwrite_push_service.dart`)**:
  - Enabled 16 KB page-size alignment (`useLegacyPackaging = false`) and stripped transitive Appwrite `PushBootReceiver`/`PushService` components (`background: false`) for Android 15 Play Store compliance.
- **Pre-Build Bug Fixes**:
  - Fixed silent non-JSON account-deletion error handling, cleared `pendingAvatarBytesProvider` after avatar upload/failure, guarded Account prefs avatar sync to self-edits only, relaxed email validation for `.church`/`.online`/`+` aliases, and prevented duplicate biometric navigation.

---

## [2.0.19+30] - 2026-12-10

### Fixed & Hardened
- **Auth Display Names & Profile Data-Loss Prevention (`lib/services/appwrite_profile_service.dart`, `lib/services/appwrite_auth_service.dart`)**:
  - Fixed a signup data-loss race where `getUserProfile` auto-created a bare-bones row before `ensureUserProfile` could persist registration details (`phone_number`, `local_chapter`, `commitment_type`, `bio`, `date_of_birth`, etc.).
  - Fixed partial profile updates overwriting sibling keys inside `additional_profile` by reading and merging the existing JSON map before writing.
  - Synced display name changes and missing Auth account names back to Appwrite Auth (`account.updateName`) on login and profile updates.
- **Approval Tokens Table & Appwrite Infrastructure (`lib/config/appwrite_backend_config.dart`, `scripts/appwrite_infrastructure_schema.mjs`, `scripts/diagnose_appwrite_infrastructure.mjs`)**:
  - Migrated email approval tokens to clean table `approval_tokens_v2` (replacing corrupted legacy `approval_tokens` metadata) and added per-table fallback probing in `diagnose_appwrite_infrastructure.mjs`.
  - Enabled public read (`read("any")`) on `app_settings` for guest OTA checks and provisioned missing governance teams (`bod`, `trustees`, `directors`, `chapter_leaders`, `content_editors`, `moderators`).
- **Automatic Old APK Cleanup (`scripts/upload_android_release.mjs`)**:
  - Switched OTA uploads to versioned file IDs (`alive_ng_v<version>_<build>`) with zero-downtime replacement and automatic post-upload pruning of all older APK files in `app_releases` (plus `--prune-only` support).
- **Deep Link & Payment/Content Updates**:
  - Added `aliveng://payment` Android deep link intent filter, Paystack payment/webhook updates, and web legal/donation updates.

---

## [2.0.18+29] - 2026-12-09

### Fixed & Hardened
- **Android / Google Play & OTA Release (`2.0.18+29`)**: Packaged all Community Chat, Meeting Chat, Google Sign-In, Notification/Reminder, Forgot Password dialog, Scribe/LiveKit, Policies, and Mobile 3D Impact Hub fixes into signed Play Store `.aab` (`versionCode 29`) and direct `.apk` releases.

---

## [2.0.17+28] - 2026-12-08

### Added & Changed
- **Always-On Core API Auth Mail (`server/payment_api/auth_mail.mjs`)**:
  - Added `/api/auth/send-verification`, `/api/auth/confirm-verification`, `/api/auth/send-recovery`, and `/api/auth/confirm-recovery` routes backed by HMAC-SHA256 signed single-use tokens (`av1.*`, `ar1.*`) and wide responsive **ALIVE Nigeria App** Resend HTML templates (removing legacy `dbalive-app` Appwrite mail headers).
- **Web Legal, Safety Center & Impact Hub 3D Updates**:
  - Updated `web/privacy-policy.html`, `web/terms-conditions.html`, `web/policies.css`, and `web/policies.js` with responsive mobile navigation drawers, collapsible disclosure arrows, and `web/safety.html` Safety Center populated with 9 real ZavTech/ALIVE SVGs in `web/images/apps/`.
  - Updated Impact Hub 3D interactive walkthrough (`web/alive_ng_3d_viewer.html`).
- **ALIVE Scribe & LiveKit Real-Time Enhancements**:
  - Added throttled live interim dictation preview (`AliveScribeService.interimPreviewStream`) and live draft bubble rendering in `LeaderMeetingTranscriptionScreen`.
  - Enabled automatic meeting minutes `.docx` capture on manual Scribe stop and PiP leave (`saveAndDisposeGlobalRetainedScribe`), plus `rootMessengerKey` fallback notices after screen exit.
  - Wired `LiveKitMeetingGateway` `ActiveSpeakersChangedEvent` normalized `audioLevel` to `VoiceActivityBars` in participant lists and video stages, and added live Light/Dark theme support + toggle across `LiveKitMeetingScreen`, `MeetingControlBar`, and `MeetingGalleryView`.
- **Podcast Transcription Pipeline (`server/payment_api/podcast_transcription.mjs`)**:
  - Added `no_speech_prob` music detection (`[Music]`), ALL-CAPS sentence-case normalization (`normalizeAllCapsText`), and Whisper hallucination stripping, and cleaned live Appwrite sermon transcripts (`episode_mec_agana_01`, `podcast_mec_agana_01`).

### Fixed & Hardened
- **Coolify Runtime Secrets Isolation**: Configured all 50 env entries (`25` production + `25` preview) on `ALIVE Always-On Core API` (`gmt9z9bhyh9cs4qxhjcccoew`) with `is_buildtime=false` so zero secrets enter Docker build args or image layers.
- **Google Sign-In / Sign-Up Stalls**: Fixed Web user-gesture stripping in `AppwriteAuthService.signInWithGoogle` by clearing cookie fallback synchronously and using `redirectWebPage`, removed CredentialManager pre-sign-out hangs and added explicit timeouts and OAuth2 fallback on interrupted native prompts (`google_sign_in ^7.2.0`), normalized `/v1` in `googleNativeAuth`, and scoped streaming timeout error messages cleanly.
- **New Account Push & Daily Reminder Delivery**: Triggered OS permission sync and default/saved daily reminder scheduling in `NotificationService.onAuthUserChanged`, guaranteed `all_users` topic attachment via `sendPush` `register_user_device`, persisted notification preferences locally before remote sync in `NotificationSettingsService.updateSettings`, and switched `ReminderService` from non-deterministic `.hashCode` IDs to FNV-1a / stable IDs.
- **Forgot Password Dialog**: Widened `_showForgotPasswordDialog` (`AlertDialog` container) and fixed localization lookup (`password_reset_email_sent`).
- **Community Chat, Meeting Chat & Tag Admin Fixes**:
  - Switched `AppwriteChatService.subscribeToChannelMessages` and `ChatScreen` state updates to mutable copies (`List<ChatMessage>.from`), fixed realtime delete/update events, added `'edited_at'` + UTC edit-window handling in `editMessage`, wired reply IDs to attachment sends, added `Leave Channel` action, and removed double message fetches.
  - Made `ChatInputWidget` compact (`minLines: 1, maxLines: 4`), initialized `_isComposing` from initial controller text, fixed dark-mode Send button contrast (`colorScheme.primary`/`colorScheme.onPrimary`), expanded `ChatConfig.fileUpload` + `_getContentType` formats (`webp`, `xlsx`, `pptx`, `mp3`, `mp4`), and hardened picker/upload validation errors.
  - Fixed `MeetingChatSheet` height (`66%`), Send button contrast, dark-mode self-bubble text readability (`colorScheme.onPrimary`), and recipient pill ellipsis truncation.
  - Compacted `ChatScreen` header strip, bounded attachment pill width and message floating action bar inside `ChatMessageWidget`, stopped email addresses from parsing as `@mentions`, fixed role badge contrast, and updated `ErrorHandler` + `ManageMembersDialog` + `ChatTagManagementScreen` (also removing invalid `is_private` schema column & raw channel ID labels) so zero developer exceptions appear in UI.
- **Policies App Icons & Mobile 3D Impact Hub Viewer**:
  - Added `location ^~ /images/` to the `policies.zavolah.com` virtual host in `nginx.conf` so all 9 app icons on `safety.html` (`Products` marquee) return `200` instead of `302 -> /overview`, and removed deferred `loading="lazy"` on the horizontal marquee badges.
  - Fixed the uncaught `#hudSub` `null` TypeError in `web/alive_ng_3d_viewer.html` (`goToSpot('aerial')`), added mobile collapsible bottom drawer (`Buildings & Tools`), quick-action floating pills (`Buildings`, `Orbit`/`Walk`, `Roofs`, `Reset View`), touch-enabled `OrbitControls`, `ResizeObserver` sizing, `100dvh` viewport height, mobile `1024px` shadow map, and compact `?embed=1` card previews in `web/index.html` and `web/donation.html`.

---

## [2.0.10+21] - 2026-11-21

### Added
- **Audio Architecture (Opus / HE-AAC @ 64–96 kbps)**:
  - Extended `podcast_episodes` schema with 7 compression tracking attributes: `compressed_audio_url`, `audio_format`, `audio_bitrate`, `original_file_size`, `compressed_file_size`, `compression_ratio`, `compression_status`.
  - Added `compressed_audio_url` and `audio_format` to `podcasts` collection.
  - Created new Appwrite collection `audio_optimization_jobs` with 12 tracking attributes for background transcoding jobs.
  - Updated `PodcastEpisode` model and UI playback logic to dynamically resolve and stream `compressed_audio_url` when available.
  - Implemented `optimizeAudio` Appwrite Function (`appwrite_functions/optimizeAudio`) registered in `appwrite.config.json`.
- **Automated Google Play Beta Track Publishing Pipeline**:
  - Implemented automated AAB upload and edit commit via Google Play Developer API v3 (`scripts/upload_play_store_release.mjs`).
  - Successfully published App Bundle version code `21` to Google Play Console Beta Track (Open Testing).
- **Automated Appwrite Storage OTA Distribution**:
  - Synchronized chunked direct upload of `app-release.apk` to `app_releases` bucket and automatic OTA version bump to `v2.0.10+21` in `app_settings`.
- **Storage Bucket Quota Expansion**:
  - Expanded 6 media and documents buckets to 500MB (`podcast_media`, `content_media`, `tract_files`, `board_documents`, `meeting_files`, `system_exports`).
  - Tuned `app_releases` bucket to 200MB dedicated to Android APK distribution.

### Changed
- **Kotlin Toolchain Upgrade**:
  - Upgraded Kotlin Gradle Plugin to `2.2.20` across `android/settings.gradle.kts` and `android/build.gradle.kts` with resolution strategy alignment.
- **Podcast Player UI Streamlining**:
  - Removed "Transcript timeline auto-aligned to episode audio length" banner container from `modern_podcast_player_sheet.dart` for an uncluttered listening view.

---

## [2.1.0] - 2026-11-20

### Added
- **Cloudflare R2 + Coolify Automated S3 Backup Pipeline**:
  - Created dedicated S3-compatible Cloudflare R2 bucket `alive-coolify-backups` in Western Europe (`WEUR`) with zero egress fees.
  - Registered and validated S3 storage in Coolify (`faons4g1qjkos9rqqe4lb8sv`) to automate scheduled database backups of Appwrite MariaDB (`appwrite-mariadb`).
- **Prayer Wall Intercessory Support Notifications**:
  - Dispatched instant push notification to prayer request authors whenever another member supports them via `I Prayed for This` (`AppwritePushService.sendPrayerSupportPush`).
  - Added "Edit Request" capability to `ReusablePrayerCard` popup menu across both public and private prayer rooms.
- **Centralized Deep-Link Architecture**:
  - Unified URL routing across Podcasts, Tracts, Bible Reader/Highlights, Daily Health Nuggets, Announcements, Events, Prayer Wall, Achievements, and LiveKit Meeting rooms (`alivenigeria.org`).
- **Comprehensive Penetration Testing & Threat Assessment**:
  - Completed security audit and threat model covering Document-Level Security, Paystack webhook HMAC-SHA512 verification, function execution privileges, and storage upload constraints.

### Changed
- **Appwrite Schema Drift & Obsolete Table Cleanup**:
  - Dropped obsolete `user_events` collection from live Appwrite database `6a089307002e54291a32` (HTTP 204), removed `userEventsCollectionId` from `AppwriteBackendConfig.dart`, and pruned from `appwrite_infrastructure_schema.mjs`.
  - Synchronized 10 live table schemas (`donation_records`, `projects`, `material_downloads`, `announcements`, `dynamic_content`, `discipleship_contacts`, `discipleship_reports`, `tracts`, `podcasts`, and `podcast_episodes`).
  - Aligned function execution timeouts (60s), scopes on `startLiveKitBroadcast`, and execution roles in `appwrite.config.json` with the production server.

### Fixed
- **Nokia G20 & 32-bit Android Device Incompatibility on Google Play**:
  - Packaged multi-ABI binaries (`armeabi-v7a`, `arm64-v8a`, `x86_64`) in `android/app/build.gradle.kts` to support devices like the Nokia G20 (MediaTek Helio G35) that use 64-bit hardware with 32-bit ARM userspaces.
  - Enabled `useLegacyPackaging = true` to eliminate native library page-alignment rejections.
  - Ensured all manifest hardware features (`camera`, `microphone`, `telephony`) have `android:required="false"`.
- **Podcast Screen Nullable Safety**:
  - Fixed `isEmpty` nullable dereference on `podcasts_screen.dart:73, 80, 101` using null-coalescing fallback.

---

## [2.0.5+12] - 2026-10-31

### Added
- **Appwrite 1.8 UID Sanitization Utility (`AppwriteIdUtils`)**: Created `lib/utils/appwrite_id_utils.dart` (`isValidUid`, `uniqueId`, `toValidUid`) to enforce Appwrite 1.8's strict `rowId` rules (`^[a-zA-Z0-9][a-zA-Z0-9_]{0,35}$`, max 36 chars, no hyphens or spaces, no leading underscore).
- **Live Audio, Book, Article & Video Feeds in `LibraryScreen`**: Added `listBooks()`, `listArticles()`, `listAudio()` (merging `podcast_episodes` and `podcasts`), and `listVideos()` to `AppwriteLibraryService` and wired `LibraryScreen` to load live Appwrite content alongside curated collections.
- **Prayer Hub & Study Quick Navigation**: Added quick-action header cards on `PrayerScreen` to open `PrayerWallScreen` (`/prayer-wall`) and `PrivatePrayerRoomScreen` (`/private-prayer-room` for leaders/admins), removed the redundant top donation icon on `PrayerWallScreen`, and wired `StudyScreen`'s "Study Guides" card directly to `/study-guide`.
- **In-App Achievement Notifications & Detail View**: Wired `AchievementNotificationService` on badge unlock in `AchievementService` and badge tap navigation to `AchievementDetailScreen` in `AchievementScreen`.
- **8 Production Appwrite Functions**: Deployed and synchronized `createLiveKitToken`, `paystack_payments`, `paystack_webhook`, `send_email`, `bind_office_identity`, `delete_account`, `monthly_donation_reminder`, and `notify_admin_signup`.

### Fixed
- **Audio Playback & Database `Invalid 'rowId' param` (400 `general_argument_invalid`)**:
  - Fixed `AppwriteLibraryService._getByIdOrTitle` passing human-readable titles with spaces directly to `_tables.getRow(rowId:)` before checking `AppwriteIdUtils.isValidUid`.
  - Replaced hyphenated `Uuid().v4()`, `YYYY-MM-DD`, and >36-char composite `rowId` values across `AppwriteAdminContentService`, `DailyVerseRepository`, `TractService`, `ChapterService`, `DiscipleshipService`, `DonationService`, `LeadershipService`, `StudyGuideService`, `KidsContentService`, `AppwriteBoardService`, `AppwriteStudyService`, `ContentManagementScreen`, `AppSettingsScreen`, and `RoleManagementScreen`.
- **28-Screen Admin Area Audit & CRUD Fixes**:
  - `AdminApprovalScreen`: Fixed approval query to match both `pending` and `pending_approval`, and persisted `rejection_reason` on user rejection.
  - `AnnouncementEditorScreen`: Fixed edit mode silently creating duplicate rows instead of calling `updateRow`, and mapped `expiry_date` to `expires_at`.
  - `AppSettingsScreen`: Replaced destructive delete-all-before-upsert save flow with safe upsert + stale-row cleanup.
  - `TractPodcastAdminScreen` & `AppwriteStorageCompatService`: Added `updateTract` and `updatePodcast` so editing preserves the existing `$id` instead of creating duplicates.
  - `MaterialSyncService`: Added `syncFromDatabase()` to populate in-memory cache from Appwrite `downloadable_materials` on startup.
  - `DiscipleshipService`, `BoardDecisionsScreen`, `AppwriteBoardService`, `LeadershipArchiveScreen`, `BodTrusteesScreen`, `ChapterReportsScreen`, `ContentManagementScreen`, `RoleManagementScreen`, `AppwriteAdminExportService`, `AdminApprovalLinkHandlerScreen`, and `AdminDashboardScreen`: Resolved missing column mappings, role enum mismatches, and route guard alignment.
- **Guest Mode & App Tour Polish**: Hid the "Account Pending Approval" banner for unauthenticated guests in the More modal and fixed App Tour route targets.

### Changed
- **Appwrite 1.8 TablesDB Schema & Storage Sync**:
  - Provisioned missing live columns on `study_guides`, `study_questions`, `Users` (`rejection_reason`, `requested_role`), `podcast_episodes` (`transcript`), `discipleship_prayer_requests` (`history`), and `discipleship_reports` (`feedback`).
  - Removed 14 obsolete 0-row legacy tables and `Users.work_contact` from live Appwrite TablesDB and `scripts/appwrite_infrastructure_schema.mjs` (80 active app tables + 1 server-only `officer_registry` table).
  - Updated live `podcast_media` (`ogg`) and `meeting_files` (`md`) storage bucket extensions, plus `app_releases` bucket for Android APK distribution.
- **Model & Codebase Consolidation**: Consolidated duplicate domain models (`Chapter`, `ChapterMember`, `LeadershipRecord`, `Mission`, `BibleStory`, `BibleVerse`, `Meeting`, `PrayerRequest`, `StudyProgress`) into their canonical model files and removed 27 orphaned legacy Dart files and 25 redundant/one-off scripts.

---

## [1.2.0] - 2026-09-04

### Added
- **Hexagonal Architecture (Ports & Adapters)** across all third-party integrations:
  - **Authentication**: Isolated behind `AuthGateway` port (`lib/services/ports/auth_gateway.dart`) and `AppwriteAuthGateway` adapter (`lib/services/adapters/appwrite_auth_gateway.dart`). Created owned `AppUser` and `AppAuthResult` models (`lib/models/auth_models.dart`). Decoupled all screens, widgets, and Riverpod providers from `package:appwrite/models.dart`.
  - **Video Meetings (LiveKit)**: Isolated behind `MeetingGateway` port (`lib/services/ports/meeting_gateway.dart`) and `LiveKitMeetingGateway` adapter (`lib/services/adapters/livekit_meeting_gateway.dart`). Created owned `MeetingSession`, `ParticipantInfo`, and `RoomStatus` models (`lib/models/meeting_models.dart`). Confined `package:livekit_client` strictly to the adapter.
  - **Payment Processing (Paystack)**: Isolated behind `PaymentGateway` port (`lib/services/ports/payment_gateway.dart`) and `PaystackPaymentGateway` adapter (`lib/services/adapters/paystack_payment_gateway.dart`). Created owned `PaymentRequest`, `PaymentResponse`, and `PaymentStatus` models (`lib/models/payment_models.dart`). Standardized reference generation (`ALIVE-WEB-APP-` for web and `ALIVE-FLUTTER-` for mobile) and clean browser redirect vs. native SDK execution.
  - **Bible Storage & SQLite**: Created `BibleUserProgress` domain model in `lib/models/bible_models.dart`. Refactored `BibleDatabaseHelper` and `OfflineBibleService` to return typed domain models instead of raw `Map<String, dynamic>`. Refactored `bible_reader_screen.dart` to consume `models.BibleVerse` instead of raw maps. Confined `sqflite` imports strictly to `*_database_helper.dart`.
- **Architecture Documentation & Freeze Policy**: Added `docs/architecture.md` defining the Ports & Adapters rules, verification grep commands, upgrade protocol, and framework freeze policy (`flutter_riverpod: ^2.6.1`, `go_router: ^14.0.0`).

### Changed
- **Appwrite Dart SDK**: Upgraded from `^21.3.0` to `^26.1.0` in `pubspec.yaml`. All breaking changes resolved strictly within the adapter layer (`lib/services/adapters/appwrite_auth_gateway.dart`) without leaking to any UI screens.

### Changed
- Continued Firebase-to-Appwrite migration; project status is about 99.5% migrated.
- Stabilized Bible game state handling, multiple-choice answer checking, fill-gap blank selection, speech/TTS cleanup, and daily verse randomization.
- Improved UI/theme consistency for shared buttons, admin settings/board/meeting file surfaces, podcast cards, tract reader progress text, and role access screens in light and dark mode.
- Kids content CRUD and default seeding now use Appwrite instead of Firestore.
- Meeting file sharing now stores files and metadata through Appwrite Storage/Databases.
- Enhanced health service now uses Appwrite Databases instead of Firestore.
- Leadership records and leadership transition history now use Appwrite Databases instead of Firestore.
- Discipleship contacts, interactions, study sessions, prayer tracking, milestones, and reports now use dedicated Appwrite collections instead of Firestore.
- Chapter management, memberships, activities, tasks, reports, and task assignments now use Appwrite collections instead of Firestore.
- Archived unused legacy `AdminService` into `oldfirebasedelete`.
- Archived unused `FirestoreService` into `oldfirebasedelete`.
- Renamed the Appwrite-backed storage compatibility facade from `FirebaseStorageService` to `AppwriteStorageCompatService`.
- Updated Appwrite/Coolify/LiveKit/Paystack documentation to reflect current migration state and server reachability blocker.

### Notes
- Firebase Messaging, native Firebase config, legacy server/functions code, and the mixed `FirebaseDatabaseService` compatibility bridge remain until their active Firebase internals are replaced.
- Real Appwrite provisioning is blocked while the current server/domain is unreachable; `npm run appwrite:dry-run` remains the safe local validation command.

---

## [1.1.0+2] - 2026-03-12

### Added
- **View Projects modal** on Donation screen - fetches live ministry projects from Firestore, ordered by priority. Each card shows image, title, summary, description, goal/raised in NGN, and status badge.
- **Per-project donate button** - pre-selects a project on the donation form (works for guests and signed-in users).
- **App-wide Material 3 text hierarchy** - consistent `textTheme` (`displayLarge` to `labelSmall`) in both light and dark themes.
- **Dev admin bypass** (`lib/debug/dev_admin_override.dart`) - debug-mode-only floating button for testing admin screens without Firebase custom claims.

### Fixed
- Study guide screen grey colors replaced with theme-aware colors (dark mode visibility).
- Podcast bottom sheet drag handle now theme-aware.
- Donation dialog: removed non-Paystack payment options (PayPal, bank transfer, mobile money) - Paystack is the only provider.
- `donation_dialog.dart` hardcoded `Colors.grey` replaced with `colorScheme.onSurface` equivalents.
- Web `index.html`: "Donate for this item" donation flow confirmation + GA event tracking.

### Changed
- `PaymentMethod` enum: Paystack is the only active payment provider. Legacy enum values kept for backward compatibility with Firestore records.
- Projects Firestore query: now orders by `priority` (matching web modal). Shows all statuses (active, planning, completed) in app picker.

---

## [1.0.0+1] - Initial Release

### Added
- Bible reader with multiple translations, book/chapter navigation.
- Bible game (fill-the-gaps, multiple choice).
- Daily devotional verse rotation from local bundled Bible corpus.
- Prayer journal and testimonies.
- Study guides and programs.
- Discipleship modules.
- Podcast listing and playback.
- Books & Tracts (download with donation).
- Health tracker (activities, fasting, wellness).
- Donation screen with Paystack integration.
- Admin dashboard (announcements, content, users, board).
- Firebase Auth (email/password + Google Sign-In).
- Push notifications (Firebase Messaging).
- Light and dark theme support.
- Responsive layout (mobile, tablet, desktop).
