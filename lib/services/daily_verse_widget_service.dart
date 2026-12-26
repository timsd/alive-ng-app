import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Crash-safe bridge for the ALIVE Nigeria Daily Verse Home Screen Widget.
///
/// - Uses a lightweight native Android `AppWidgetProvider` over MethodChannel
///   (zero fragile third-party widget plugin risk).
/// - All native calls are wrapped in try/catch and safely no-op on Web,
///   Desktop, iOS, or older/OEM Android launchers that do not support
///   `requestPinAppWidget`.
class DailyVerseWidgetService {
  DailyVerseWidgetService._();
  static final DailyVerseWidgetService instance = DailyVerseWidgetService._();

  static const MethodChannel _channel =
      MethodChannel('com.alive.alivengandroidapp/daily_verse_widget');

  static const String _postTourPromptSeenKey =
      'daily_verse_widget_post_tour_prompt_seen_v1';
  static const String _cachedVerseKey = 'daily_verse_widget_verse';
  static const String _cachedRefKey = 'daily_verse_widget_ref';
  static const String _cachedTranslationKey = 'daily_verse_widget_translation';

  bool get isAndroidMobile =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Returns whether this device's launcher supports one-tap widget pinning
  /// (Android 8.0+ with launcher support). Always returns false on Web/iOS or
  /// unsupported OEM launchers — never throws.
  Future<bool> isPinSupported() async {
    if (!isAndroidMobile) return false;
    try {
      final supported = await _channel.invokeMethod<bool>('isPinSupported');
      return supported == true;
    } catch (_) {
      return false;
    }
  }

  /// Syncs the latest Daily Verse (and optional Bible Game streak/points) to
  /// local storage and refreshes all active Android Home Screen widgets.
  Future<void> syncDailyVerse({
    required String verse,
    required String reference,
    String translation = 'KJV',
    int streak = 0,
    int points = 0,
  }) async {
    final trimmedVerse = verse.trim();
    final trimmedRef = reference.trim();
    if (trimmedVerse.isEmpty || trimmedRef.isEmpty) return;

    final safeTranslation =
        translation.trim().isNotEmpty ? translation.trim() : 'KJV';
    final now = DateTime.now();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cachedVerseKey, trimmedVerse);
      await prefs.setString(_cachedRefKey, trimmedRef);
      await prefs.setString(_cachedTranslationKey, safeTranslation);
    } catch (_) {}

    if (!isMobilePlatform) return;
    try {
      await _channel.invokeMethod<bool>('updateWidgetData', {
        'verse': trimmedVerse,
        'reference': trimmedRef,
        'translation': safeTranslation,
        'streak': streak,
        'points': points,
        'dateKey': dateKey,
      });
    } catch (_) {
      // Non-fatal: never interrupt app UI if launcher/widget manager rejects update.
    }
  }

  /// Triggers Android's native "Add to Home Screen" widget pin sheet when
  /// supported by the user's phone/launcher. Returns `true` if the OS prompt
  /// was launched, or `false` if the caller should show manual instructions.
  Future<bool> requestPinWidget({
    String? verse,
    String? reference,
    String? translation,
    int streak = 0,
    int points = 0,
  }) async {
    if (!isAndroidMobile) return false;
    try {
      if (verse != null &&
          verse.trim().isNotEmpty &&
          reference != null &&
          reference.trim().isNotEmpty) {
        await syncDailyVerse(
          verse: verse,
          reference: reference,
          translation: translation ?? 'KJV',
          streak: streak,
          points: points,
        );
      }
      final ok = await _channel.invokeMethod<bool>('requestPinWidget');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Returns cached daily verse preview data (with a graceful fallback if the
  /// user opens the Widget sheet before Daily Verse has loaded).
  Future<({String verse, String reference, String translation})>
      getCachedPreview() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_cachedVerseKey)?.trim() ?? '';
      final r = prefs.getString(_cachedRefKey)?.trim() ?? '';
      final t = prefs.getString(_cachedTranslationKey)?.trim() ?? 'KJV';
      if (v.isNotEmpty && r.isNotEmpty) {
        return (verse: v, reference: r, translation: t.isNotEmpty ? t : 'KJV');
      }
    } catch (_) {}
    return (
      verse: 'The LORD is my shepherd; I shall not want.',
      reference: 'Psalms 23:1',
      translation: 'KJV',
    );
  }

  Future<bool> hasSeenPostTourPrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_postTourPromptSeenKey) == true;
    } catch (_) {
      return true;
    }
  }

  Future<void> markPostTourPromptSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_postTourPromptSeenKey, true);
    } catch (_) {}
  }
}
