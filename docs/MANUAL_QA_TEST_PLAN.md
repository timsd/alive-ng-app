# ALIVE Nigeria App — Complete Manual QA & Feature Test Guide

**Target Versions:** Web (`https://app.alivenigeria.org/`) & Android (`v2.0.18+29`, APK / Google Play `production` track)  
**Core API Health:** `https://pay.alivenigeria.org/health`  
**Direct APK Download:** `https://app.alivenigeria.org/downloads/alive-ng-app.apk`

Use the checkboxes (`[ ]`) below to verify every area manually across Web (Desktop & Mobile browser) and Android (APK / Play Store build).

---

## 1. Landing Page, Web Boot & App Distribution

- [ ] **Landing Page Hero (`https://app.alivenigeria.org/`):**
  - [ ] Page renders cleanly on mobile and desktop with zero broken images or console errors.
  - [ ] Clicking **Open Web App** launches the loading overlay, progresses smoothly through `Downloading app` -> `Almost ready` -> `100% Ready` without stalling (test slow 3G throttling as well).
  - [ ] If loading takes >30s on an ultra-slow connection, verify the **Tap to Retry** button appears.
- [ ] **Direct APK Download Link (`Android App` button on `.html`):**
  - [ ] Clicking **Android App** hits `/downloads/alive-ng-app.apk`, redirects to Appwrite Storage (`alive_ng_v2.0.14_25` or latest `app_settings.app_version`), and downloads `alive-ng-app-v2.0.14.apk` (~118.6 MB) instead of returning `404`.
  - [ ] Downloaded APK installs and opens cleanly on an Android device.
- [ ] **In-App OTA Update Prompt (`InAppUpdateService`):**
  - [ ] On an older Android APK (e.g. `<= v2.0.13`), launching the app checks `app_settings/app_version` and displays the update prompt with **Direct APK** / Play Store options.
- [ ] **Responsive Policy Pages & Safety Center (`privacy-policy.html`, `terms-conditions.html`, `safety.html`):**
  - [ ] Mobile hamburger drawer opens TOC smoothly, collapsible FAQ/policy sections toggle with clickable arrows, and `safety.html` Safety Center tab renders all 9 ZuriTech/ALIVE app icons cleanly (`web/images/apps/*`).
- [ ] **3D Impact Hub Walkthrough (`/alive_ng_3d_viewer.html`):**
  - [ ] Latest 3D campus walkthrough loads cleanly in browser & in-app viewer.
- [ ] **Landing Featured Projects Modal:**
  - [ ] Click **Explore Projects** / featured cards on the landing preview and confirm live project progress bars load.

---

## 2. Onboarding, Authentication & Account Security

- [ ] **Splash & Onboarding:**
  - [ ] Animated ALIVE mark splash plays cleanly and transitions to Onboarding / Home (`/home`).
  - [ ] New user onboarding screens and Oath commitment flow (`OathScreen`) display and advance properly.
- [ ] **Sign Up & Branded Email Verification:**
  - [ ] Register a new account with email, password, name, and chapter/profile details.
  - [ ] **Email Verification Banner** (`VerifyEmailScreen`) displays if unverified; clicking **Send Verification Email** dispatches branded wide **ALIVE Nigeria App** verification email (no `dbalive-app`), and **I've Verified / Check Status** or tapping the link verifies cleanly (`av1.*`).
- [ ] **Sign In & Session Persistence:**
  - [ ] Email + Password sign in succeeds; refreshing the browser or reopening Android keeps the user signed in.
  - [ ] **Google Sign-In:** Works smoothly without stalling for both new and existing users on Web OAuth (synchronous tab redirect) and native Android (`POST /api/auth/google` + OAuth2 fallback).
  - [ ] **Biometric Auth (Android):** Enable fingerprint/face prompt inside Profile -> Lock/Unlock with biometrics on next launch.
  - [ ] **Forgot / Reset Password:** Opens wide responsive **Reset Password** dialog (`password_reset_email_sent`), delivers branded wide **ALIVE Nigeria App** reset mail via Resend (`ar1.*`), and resets cleanly on `ResetPasswordScreen`.
- [ ] **New Account Push & Daily Reminders:**
  - [ ] Newly registered account receives OS notification permission prompt on sign-in, attaches to `all_users` topic (`register_user_device`), and persists + schedules local morning/evening daily reminders reliably.
- [ ] **Pending Approval Screen:**
  - [ ] Unapproved new accounts see the pending approval hold screen until approved by an Admin.
- [ ] **Profile Completion & Self-Service Account Deletion:**
  - [ ] `ProfileCompletionScreen` saves commitment type (`Financial`, `Active Availability`, `Both`) and chapter info.
  - [ ] **Delete Account** (`POST /api/auth/delete-account`) requires confirmation, deletes the test account/session cleanly, and signs the user out.

---

## 3. Multilingual Localization (`en`, `yo`, `ig`, `ha`)

Switch language in **Profile / Settings -> Language** across **English**, **Yoruba**, **Igbo**, and **Hausa**, and verify:
- [ ] **Greeting Header:**
  - [ ] Guest shows localized *"Welcome to ALIVE Nigeria"* (`Welcome to ALIVE Nigeria` / `Káàbọ̀ sí ALIVE Nigeria` / `Nnọọ na ALIVE Nigeria` / `Barka da zuwa ALIVE Nigeria`).
  - [ ] Signed-in user shows localized greeting + first name (e.g., `Welcome Timothy`), switching to **Happy Sabbath** between **Friday 6:00 PM – Saturday 6:00 PM**.
- [ ] **Core Member Screens:** Home, Bible Reader, Bible Game, Tracts, Podcasts, Library, Prayer Hub, Prayer Wall, Private Prayer Room, Chapters, Chat, Discipleship, Donation, Kids Mission, Kids Stories, Video Meetings, and Profile labels translate accurately without `null` or overflow clipping.
- [ ] **Dynamic Translation (`/api/translate`):** Dynamic posts (Announcements, Prayer Wall requests, Testimonies, Chat messages) offer inline translation and cache results offline.

---

## 4. Home Dashboard, News Feed, Events & Daily Devotion

- [ ] **Home Screen (`/home`):** Greeting header, Daily Verse card (copy/share/listen), Quick Actions grid, Featured Today cards, and bottom/side navigation render properly in Light and Dark mode.
- [ ] **Announcements (`/announcements`):** Broadcast announcements load, deep-link action buttons navigate to target routes, and marking/reading works cleanly.
- [ ] **Events & Calendar (`/events`):** Upcoming events show dates, location, details, and reminder scheduling (7 days, 1 day, and start-time broadcast alerts).
- [ ] **Daily Verse & Devotion (`/daily`):** Daily devotional content renders cleanly and increments reading streak.
- [ ] **Achievements (`/achievements`):** Badges, streaks, and milestone cards load and open `AchievementDetailScreen`.

---

## 5. Bible Reader, Study Guides, Lessons & Bible Memory Game

- [ ] **Bible Reader (`/bible`):**
  - [ ] Bundled Bible database loads offline (`bible.db` on mobile, `sqflite_common_ffi_web` on Web) — never shows an empty Bible.
  - [ ] Test book/chapter navigation, jump to reference (e.g., `John 3:16`), keyword search, copy/share verse, and localized book names in `en`, `yo`, `ig`, `ha`.
- [ ] **Study Guides (`/study`, `/study-guides`) & Interactive Lessons (`/interactive-lessons`):**
  - [ ] Browse study guides, open lessons, mark progress, and resume reading in `InteractiveLessonReaderScreen`.
- [ ] **Bible Memory Game (`/bible-game`):**
  - [ ] **Separate Mode Verses:** Switching between **Voice**, **Fill Gaps**, and **#Ref (References)** loads an independent active verse per mode so switching tabs never leaks the current answer.
  - [ ] **Fill-in-Gaps Layout:** Check that *"Fill in the missing words: 0/# right"* and the progress bar appear cleanly **above** the verse box.
  - [ ] **Crisp Success Sound:** Completing a verse plays the instant synthesized celebration bell chime (`GameSoundEffects`) + haptic pulse immediately with no sluggish TTS delay.
  - [ ] **Manual Continue:** `VerseAnalysisCard` stays visible after completion until clicking **Continue** (does not auto-advance prematurely).
  - [ ] **Voice Mode:** Mic listens (`speech_to_text`), scores spoken recitation, and supports manual passage additions (`AddPassageSheet`) and curated bundles (`VerseBundleBrowserSheet`).
  - [ ] **Game Over Dialog:** Dropping to 0 points triggers clean **Game Over** restart prompt.

---

## 6. Books, Gospel Tracts, Library & Podcasts (With Synced WebVTT)

- [ ] **Books & Gospel Tracts (`/tracts`):**
  - [ ] Search and filter across categories (`Doctrine`, `Prophecy`, `Health`, `Youth`, `Family`, `Evangelism`, `Sabbath`).
  - [ ] Open/View PDF tract, download for offline reading, verify **Downloaded** tab lists saved items, and test **Share** softcopy link/file.
- [ ] **Resource Library (`/library`):**
  - [ ] Filter by Category (`Bible Study`, `Devotional`, `Health`, `Youth`) and Language (`English`, `Yoruba`, `Igbo`, `Hausa`), open Books/Articles/Videos cleanly.
- [ ] **Podcasts & Audio (`/podcasts`):**
  - [ ] Load *"Reclaiming God's Pattern: The Biblical Strategy for Mission"* (`podcast_agana_01_v2`). Audio plays cleanly (`HTTP 206` stream, seek bar moves smoothly, background playback/pause/speed controls work).
  - [ ] **Synced WebVTT Transcript Tab:**
    - [ ] All 335 `WEBVTT` cues render cleanly (`00:00:00.000` -> `00:59:29.362`) with speaker label (`Pastor Agana`).
    - [ ] Active line highlights in tight sync with the audio from start (`00:00`) through `59:33` without drifting.
    - [ ] Searching inside transcript filters cues; tapping any cue jumps playback to that exact second and resumes sync.
    - [ ] Scrolling manually shows the **"Jump back to active line"** floating button; personal episode study notes save and persist.

---

## 7. Prayer, Missions, Chapters, Discipleship & Chat

- [ ] **Prayer Hub (`/prayer`), Prayer Wall (`/prayer-wall`) & Private Prayer Room (`/private-prayer-room`):**
  - [ ] Submit a public prayer request, increment **Pray For** counter, add replies, and verify private prayer entries stay private to your user account.
- [ ] **Testimonies (`/testimonies`):** Submit and view community praise testimonies.
- [ ] **Missions & Outreach (`/missions`):** View active mission fields and outreach details.
- [ ] **ALIVE Chapters (`/chapters`):** Join/browse chapters, inspect recent activities and upcoming tasks cards (including empty states), and verify chapter officer actions.
- [ ] **Discipleship Tracker (`/discipleship-tracker`):**
  - [ ] Add mentee contact, log interaction, study session, prayer request, and update discipleship level.
  - [ ] Test **Request Deletion** / **Officer Inbox** & **DOCX Report Export** (verify member names render properly, never raw Appwrite user IDs).
- [ ] **Community Chat (`/chat`):**
  - [ ] Switch channels (including `General` room), filter Mentions, create channel (`CreateChannelDialog`), manage/leave members, send text and file/image attachments (`chat_files` including `webp`, `pdf`, `docx`, `xlsx`, `pptx`), `@`-tag members, copy/reply/edit/delete messages (verify editing saves immediately and deleting removes the message cleanly with zero `unmodifiable list` or raw exception messages), and confirm the composer & Send button stay compact and clearly visible in both Light and Dark themes.

---

## 8. ALIVE Meet & Video Conferencing (`/conference`, `/meet`)

- [ ] **Pre-Join Lobby:** Camera & microphone toggle preview, enter/select room, mint LiveKit JWT via `/api/livekit/token`.
- [ ] **In-Call Features:** Stage view, Projector/screenshare view, Participant list & host mute/kick actions, **Breakout Rooms** (create/assign/join room + "Joined" chip badge), in-call chat sheet, Picture-in-Picture / floating overlay.
- [ ] **RTMP Livestream (Host/Admin):** Trigger & stop YouTube/Facebook broadcast egress via `/api/livekit/broadcast`.

---

## 9. Health+ & Kids Ministry

- [ ] **Health & Wellness (`/health`):** Log water intake, exercise, sleep, nutrition, read Daily Health Nugget, check wellness score recalculation.
- [ ] **Health+ & Recipes (`/enhanced-health`, `/recipe-submission`):** Browse plant-based recipes and submit a new recipe.
- [ ] **Kids Mission (`/kids-mission`):**
  - [ ] Complete a mission challenge/activity, verify **Appwrite Account Preferences cloud sync** (`kids_mission_progress_v1`) restores your exact progress after clearing local cache or logging in on another device/browser.
- [ ] **Kids Stories (`/kids-stories`):** Open Bible stories & memory verse views; verify Dark Mode text contrast is readable.

---

## 10. Donations, Paystack Payments, 3D Showcase & Receipts

- [ ] **3D Impact Hub Showcase (`/billboard`, `/project-3d-viewer`):** Interactive 3D building/showcase viewer loads smoothly and displays project milestones.
- [ ] **Monetary Giving (`/donate`):**
  - [ ] **Signed-in & Guest Checkout:** Complete a test donation in **NGN** and **USD** (verify live FX note displays clearly and checkout succeeds via `/api/paystack`).
  - [ ] **Multi-Project Split Giving:** Allocate a single donation across 2+ projects/funds (`fund_designations`, `project_ids`, `split_count`); verify transaction completes via webhook (`/webhooks/paystack`) and credits each project accurately.
  - [ ] **Receipts:** Verify in-app receipt & email receipt (`/api/email`) show itemized split breakdown and FX rate conversion notes when applicable.
- [ ] **Gift In Kind (`/gift-in-kind`) & Non-Monetary Gift (`/non-monetary-gift`):** Submit material gift & volunteer commitment forms and confirm email confirmation dispatches cleanly.

---

## 11. Profile, Notifications & Support

- [ ] **Profile (`/profile`):** Edit name, avatar image (`profile_files`), chapter, commitment, view Subscriptions (`SubscriptionsSheet`), and test Sign Out.
- [ ] **Notification Settings (`/notification-settings`):** Toggle push categories (`all_users`, announcements, prayer alerts) and confirm real notifications arrive (FCM on Android, local/scheduled reminders on Web).
- [ ] **About & Help Screens (`/about-alive`, `/about-app`, `/help-support`):** Check displayed version (`2.0.14`), FAQ items, office hours, and support contact links.

---

## 12. Admin, Leadership & Board Suite *(Authorized Roles Only)*

- [ ] **Access Control:** Verify standard member accounts **cannot** access `/admin` routes; authorized Admin/Leader/Director/BOD accounts can.
- [ ] **Admin Approvals (`/admin-approval`) & User/Role Management:**
  - [ ] Approve/reject pending member signup; test office holder assignment (`org_office_holders`), Leadership Directory & User Archive, Role Management.
- [ ] **Content Management (`/content-management`):**
  - [ ] Create/edit an Announcement with a target route using the searchable Route Picker; confirm Broadcast Push triggers to members.
  - [ ] Create/edit an Event and confirm automatic 7d/1d/start reminders queue cleanly.
- [ ] **Tract & Podcast Admin (`/tract-podcast-admin`) + Automatic WebVTT:**
  - [ ] Upload a new tract PDF & cover.
  - [ ] Create or edit a podcast/episode -> click **Auto-Generate .vtt** -> confirm `WEBVTT` cues populate the transcript field with audio duration auto-filled.
  - [ ] Leave transcript blank with **"Auto-generate synced WebVTT on save"** enabled -> save episode -> confirm transcript automatically saves into `podcast_episodes` in Appwrite.
  - [ ] In **Manage Episodes**, tap the **subtitle sync icon** beside any older episode and confirm it refreshes synced WebVTT cues in place.
- [ ] **Other Content CMS Screens:** Video Content Admin (`/video-content-admin`), Study Guides Admin, Health+ Content Admin, Kids Missions/Stories Admin, Billboard Admin, Chat Tag Management (create/edit channels & special tags without raw IDs or schema errors), App Settings (`app_version`, Paystack mode/FX override).
- [ ] **Donations Financial Report (`/admin/donations-report`) & Chapter/Leadership Reports:**
  - [ ] Verify totals, split allocations, test vs live tags (`is_test`), and export CSV/JSON/DOCX checking that FX conversion notes and resolved member names appear with **zero raw ID leaks**.
- [ ] **Board of Directors / Trustees (`/bod`), Meeting Files & ALIVE Scribe (`/scribe`):**
  - [ ] Upload/view Board Documents (`board_documents`) and Decisions.
  - [ ] Start **ALIVE Scribe** transcription during a meeting, verify live multi-speaker transcript feed, agenda sections, decision/action-item extraction, and export official `.docx` minutes into `meeting_files`.
- [ ] **Infrastructure Screens:** Storage Admin (`StorageAdminScreen`), Backup & Restore (`BackupRestoreScreen`), System Logs (`SystemLogsScreen`).
