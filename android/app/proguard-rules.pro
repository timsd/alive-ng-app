# ALIVE NG — R8 / ProGuard rules for the release build.
# The Flutter Gradle plugin injects its own keep rules for the Flutter engine
# and plugins. These rules cover common third-party SDKs used by this app.

# Firebase / Google Play Services use official consumer ProGuard rules shipped in AARs.
-dontwarn com.google.firebase.**
-dontwarn com.google.android.gms.**

# Android 14+ media projection FGS: keep dedicated class intact so R8 never
# outlines its startForeground call into unrelated synthetic classes.
-keep class com.alive.alivengandroidapp.MediaProjectionForegroundService { *; }
-keep class com.alive.alivengandroidapp.DailyVerseWidgetProvider { *; }

# flutter_local_notifications / workmanager style plugins that use reflection.
-keep class com.dexterous.** { *; }

# Keep annotations used by plugins for reflection.
-keepattributes *Annotation*
-keepattributes Signature
-keepattributes InnerClasses
-keepattributes EnclosingMethod

# lineq-style reflections guards: silence harmless warnings instead of failing the build.
-dontwarn java.lang.invoke.StringConcatFactory
-dontwarn org.slf4j.**

# OkHttp / Conscrypt / BouncyCastle / OpenJSSE TLS platform optional dependencies
-dontwarn org.bouncycastle.jsse.BCSSLParameters
-dontwarn org.bouncycastle.jsse.BCSSLSocket
-dontwarn org.bouncycastle.jsse.provider.BouncyCastleJsseProvider
-dontwarn org.conscrypt.Conscrypt$Version
-dontwarn org.conscrypt.Conscrypt
-dontwarn org.conscrypt.ConscryptHostnameVerifier
-dontwarn okhttp3.**
-dontwarn io.sentry.**
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**
-keep class com.livekit.** { *; }
-dontwarn com.livekit.**
-keep class com.cloudwebrtc.** { *; }
-dontwarn com.cloudwebrtc.**
-dontwarn androidx.**

# Appwrite & WebAuth OAuth callbacks
-keep class io.appwrite.** { *; }
-dontwarn io.appwrite.**
-keep class com.linusu.flutter_web_auth_2.** { *; }
-dontwarn com.linusu.flutter_web_auth_2.**

# AudioService / just_audio_background lifecycle
-keep class com.ryanheise.** { *; }
-dontwarn com.ryanheise.**
