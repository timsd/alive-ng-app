# ALIVE Nigeria iOS App Store Release Checklist

Everything in `ios/` is pre-configured to match Android (`com.alive.alivengiosapp`):
- `ios/Runner/Info.plist`: All App Store usage descriptions (Camera, Photos, Photos Add, Mic, Speech Recognition, Local Network, Face ID, Contacts, Calendar iOS 16/17+), `ITSAppUsesNonExemptEncryption = false`, `UIBackgroundModes` (`audio`, `fetch`, `remote-notification`), Google Sign-In `GIDClientID` & URL schemes, and `LSApplicationQueriesSchemes`.
- `ios/Runner/PrivacyInfo.xcprivacy`: Apple-required Privacy Manifest (`UserDefaults`, `FileTimestamp`, `SystemBootTime`, `DiskSpace`, `NSPrivacyTracking = false`).
- `ios/Runner/Runner.entitlements`: Push Notifications (`aps-environment`), Universal Links (`applinks:app.alivenigeria.org`), and App Group (`group.com.alive.alivengiosapp`).
- `ios/Runner/GoogleService-Info.plist`: Firebase & Google Sign-In iOS config (`com.alive.alivengiosapp`).
- `ios/Podfile`: iOS 14.0+, `use_frameworks!`, and `permission_handler` macros.
- `ios/Runner/AppDelegate.swift` + `ios/DailyVerseWidget/`: Native SwiftUI WidgetKit Daily Verse ticket widget synced via App Group `group.com.alive.alivengiosapp`.

## Final Steps Once Your Apple Developer Account Is Active (on macOS / Xcode)

1. **Generate Xcode Project Wrapper (one-time if `.xcodeproj` isn't generated yet):**
   ```bash
   flutter create --platforms=ios --org com.alive --project-name alive_flutter_app .
   flutter pub get
   cd ios && pod install && cd ..
   ```
   *(Verify Bundle Identifier in Xcode is `com.alive.alivengiosapp` and Entitlements points to `Runner/Runner.entitlements`.)*
2. **Sign in with Apple Developer Team in Xcode (`open ios/Runner.xcworkspace`):**
   - Select **Runner** target → **Signing & Capabilities** → select your **Team** (Automatically manage signing).
   - Confirm capabilities: **Push Notifications**, **Background Modes** (`Audio`, `Background fetch`, `Remote notifications`), **Associated Domains** (`applinks:app.alivenigeria.org`), **App Groups** (`group.com.alive.alivengiosapp`).
   - Add `Runner/PrivacyInfo.xcprivacy` to the Runner target's **Copy Bundle Resources**.
3. **Attach the Daily Verse Widget Extension Target (2 minutes in Xcode):**
   - **File → New → Target → Widget Extension** → Name: `DailyVerseWidget`, Bundle ID: `com.alive.alivengiosapp.DailyVerseWidget` (uncheck Live Activity / Configuration App Intent).
   - Replace the generated Swift/Info.plist/Entitlements with the ready-made files in `ios/DailyVerseWidget/`.
   - Under **Signing & Capabilities**, select the same **Team** and enable App Group `group.com.alive.alivengiosapp`.
4. **Upload APNs Key to Firebase / Appwrite:**
   - In Apple Developer Portal → **Keys** → create an **APNs (.p8)** key and upload it to Firebase Cloud Messaging (`alive-ng-flutter-app`) & Appwrite Push Provider so iOS push notifications deliver immediately.
5. **Build & Upload to App Store Connect / TestFlight:**
   ```bash
   flutter build ipa --release --dart-define-from-file=config/production_env.json
   ```
   Upload `build/ios/ipa/*.ipa` via **Transporter** or **Xcode Organizer** → submit for review!
