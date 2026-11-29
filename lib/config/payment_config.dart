import 'package:appwrite/appwrite.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/appwrite_client.dart';
import 'appwrite_backend_config.dart';

/// Configuration for payment providers
class PaymentConfig {
  static const String _prefsKey = 'paystack_dynamic_public_key';
  static const String _testModePrefsKey = 'paystack_test_mode_enabled';

  static String? _cachedDynamicPublicKey;
  static bool? _cachedTestMode;
  static String? _livePublicKeyFromSettings;
  static String? _testPublicKeyFromSettings;

  /// Whether Paystack is currently operating in Test Sandbox mode.
  static bool get isTestMode {
    if (_cachedTestMode != null) return _cachedTestMode!;
    const envMode = bool.fromEnvironment('PAYSTACK_TEST_MODE', defaultValue: false);
    return envMode;
  }

  /// Sets the active test mode at runtime and persists it locally and in memory.
  static void setTestMode(bool value) {
    _cachedTestMode = value;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setBool(_testModePrefsKey, value);
    }).catchError((_) {});
  }

  /// Known test public key for sandbox development
  static const String testPublicKey = String.fromEnvironment(
    'PAYSTACK_TEST_PUBLIC_KEY',
    defaultValue: 'pk_test_92de7a66b011a1f6491a53faa05b64fe9afe0976',
  );

  /// Known live public key for production
  static const String livePublicKey = String.fromEnvironment(
    'PAYSTACK_LIVE_PUBLIC_KEY',
    defaultValue: 'pk_live_4d497ec0f12f944e22598c8daa40ce716e8971cf',
  );

  /// Returns the active Paystack Public Key.
  /// Guaranteed to strictly match current test/live mode so "invalid key" never occurs:
  /// - If Test Mode is ON: always returns a valid pk_test_ key
  /// - If Test Mode is OFF: always returns a valid pk_live_ key
  static String get paystackPublicKey {
    if (isTestMode) {
      if (_testPublicKeyFromSettings != null && _testPublicKeyFromSettings!.startsWith('pk_test_')) {
        return _testPublicKeyFromSettings!;
      }
      if (_cachedDynamicPublicKey != null && _cachedDynamicPublicKey!.startsWith('pk_test_')) {
        return _cachedDynamicPublicKey!;
      }
      return testPublicKey;
    }

    if (_livePublicKeyFromSettings != null && _livePublicKeyFromSettings!.startsWith('pk_live_')) {
      return _livePublicKeyFromSettings!;
    }
    if (_cachedDynamicPublicKey != null && _cachedDynamicPublicKey!.startsWith('pk_live_')) {
      return _cachedDynamicPublicKey!;
    }
    const envKey = String.fromEnvironment(
      'PAYSTACK_PUBLIC_KEY',
      defaultValue: '',
    );
    if (envKey.startsWith('pk_live_')) return envKey;
    return livePublicKey;
  }

  /// Updates the cached Live or Test public key from admin settings at runtime.
  static void setModePublicKey({required bool isTest, required String key}) {
    final trimmed = key.trim();
    if (isTest && trimmed.startsWith('pk_test_')) {
      _testPublicKeyFromSettings = trimmed;
    } else if (!isTest && trimmed.startsWith('pk_live_')) {
      _livePublicKeyFromSettings = trimmed;
    }
    if (isTest == isTestMode && trimmed.startsWith('pk_')) {
      setDynamicPublicKey(trimmed);
    }
  }

  /// Sets the dynamic public key at runtime (e.g. from Appwrite function response
  /// or Appwrite `app_settings` document) and persists it locally.
  static void setDynamicPublicKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isNotEmpty && trimmed.startsWith('pk_')) {
      _cachedDynamicPublicKey = trimmed;
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString(_prefsKey, trimmed);
      }).catchError((_) {});
    }
  }

  /// Loads the persisted public key and test mode state from device storage.
  static Future<void> loadCachedPublicKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_prefsKey);
      if (cached != null && cached.trim().isNotEmpty) {
        _cachedDynamicPublicKey = cached.trim();
      }
      final cachedMode = prefs.getBool(_testModePrefsKey);
      if (cachedMode != null) {
        _cachedTestMode = cachedMode;
      }
    } catch (_) {}
  }

  /// Queries the live Appwrite `app_settings` table for `paystack_public_key`,
  /// `paystack_test_mode`, `paystack_live_public_key`, and `paystack_test_public_key`.
  static Future<String> syncPublicKeyFromAppwrite() async {
    try {
      final tables = TablesDB(appwriteClient);
      final snapshot = await tables
          .listRows(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.appSettingsCollectionId,
            queries: [
              Query.limit(200),
            ],
          )
          .timeout(const Duration(seconds: 6));

      for (final rowObj in snapshot.rows) {
        final row = rowObj.data;
        final k = (row['key'] ?? row['setting_key'] ?? '').toString();
        final raw = row['value'] ?? row['setting_value'];

        if (k == 'paystack_test_mode') {
          final isEnabled = raw == true || raw.toString().toLowerCase() == 'true';
          setTestMode(isEnabled);
        } else if (k == 'paystack_public_key' && raw is String && raw.trim().startsWith('pk_')) {
          setDynamicPublicKey(raw.trim());
        } else if (k == 'paystack_live_public_key' && raw is String && raw.trim().startsWith('pk_live_')) {
          _livePublicKeyFromSettings = raw.trim();
        } else if (k == 'paystack_test_public_key' && raw is String && raw.trim().startsWith('pk_test_')) {
          _testPublicKeyFromSettings = raw.trim();
        }
      }
    } catch (_) {}
    return paystackPublicKey;
  }

  // Paystack Secret Keys - NEVER expose in client code
  // These are used server-side only in Appwrite Cloud Functions.

  // Dedicated always-on Unified API endpoint (Coolify Node server at
  // https://pay.alivenigeria.org). Checkout calls this zero-sleep endpoint
  // first and falls back automatically to the Appwrite `paystack_payments`
  // function if unreachable.
  static const String alwaysOnPaymentApiUrl = String.fromEnvironment(
    'PAYMENT_API_URL',
    defaultValue: AppwriteBackendConfig.alwaysOnApiUrl,
  );

  // Paystack Callback URLs
  static const String paystackCallbackUrl = String.fromEnvironment(
    'PAYSTACK_CALLBACK_URL',
    defaultValue: 'https://app.alivenigeria.org/payment/callback',
  );

  // Webhook URLs - For server-side processing
  static const String paystackWebhookUrl = String.fromEnvironment(
    'PAYSTACK_WEBHOOK_URL',
    defaultValue: 'https://pay.alivenigeria.org/webhooks/paystack',
  );

  // Payment channels to enable.
  //
  // IMPORTANT: `null` means "do not send the channels field at all", which lets
  // Paystack use every channel enabled on the merchant account. That is exactly
  // what the working web donation page (web/donation.html) does.
  static List<String>? get paystackChannels {
    const raw = String.fromEnvironment('PAYSTACK_CHANNELS', defaultValue: '');
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = trimmed
        .split(',')
        .map((channel) => channel.trim().toLowerCase())
        .where((channel) => channel.isNotEmpty)
        .toList();
    return parsed.isEmpty ? null : parsed;
  }

  // Currency code
  static const String currencyCode = 'NGN';

  // NOTE: monthly plans are created dynamically on the server for the donor's
  // chosen amount (see paystackPayments `initialize_subscription`). The old
  // static plan codes (`PAYSTACK_MONTHLY_PLAN_CODE_NGN` / `_USD`) were
  // removed — the plans they pointed at no longer exist in Paystack.
}
