import 'dart:async';
import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart' as models;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appwrite_backend_config.dart';
import 'always_on_api_client.dart';
import 'appwrite_client.dart';
import '../utils/appwrite_cookie_cleaner.dart';
import '../utils/appwrite_upsert_helper.dart';
import '../utils/web_launch_params.dart';
import '../utils/web_redirect.dart';
import 'package:flutter/painting.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'appwrite_profile_service.dart';
import 'role_access_service.dart';
import 'storage_service.dart';
import '../widgets/in_app_pdf_viewer.dart';

/// Provider to access the Appwrite authentication service instance.
final appwriteAuthServiceProvider = Provider<AppwriteAuthService>((ref) {
  return AppwriteAuthService();
});

/// Tracks the current logged-in Appwrite user.
final appwriteUserProvider =
    NotifierProvider<AppwriteUserNotifier, models.User?>(
  AppwriteUserNotifier.new,
);

class AppwriteAuthService {
  late final Account _account;
  late final TablesDB _tables;
  late final Teams _teams;
  late final AppwriteProfileService _profileService;
  static models.User? _sharedCurrentUser;
  static Future<void>? _googleInitFuture;
  static const String _lastAuthProviderKey = 'alive_last_auth_provider';
  static const String _lastAuthEmailKey = 'alive_last_auth_email';

  /// Persists the sign-in method (`google` or `email`) and email locally so
  /// returning users can see how they previously signed in.
  static Future<void> saveLastSignInMethod({
    required String provider,
    String? email,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastAuthProviderKey, provider);
      final cleanEmail = email?.trim() ?? '';
      if (cleanEmail.isNotEmpty) {
        await prefs.setString(_lastAuthEmailKey, cleanEmail);
      }
    } catch (e) {
      debugPrint('saveLastSignInMethod note: $e');
    }
  }

  /// Reads the last used sign-in method (`google` or `email`) and email hint.
  static Future<({String? provider, String? email})> getLastSignInMethod() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final provider = prefs.getString(_lastAuthProviderKey)?.trim();
      final email = prefs.getString(_lastAuthEmailKey)?.trim();
      return (
        provider: (provider != null && provider.isNotEmpty) ? provider : null,
        email: (email != null && email.isNotEmpty) ? email : null,
      );
    } catch (_) {
      return (provider: null, email: null);
    }
  }

  /// Resolves the active session's sign-in method (`google` or `email`) from
  /// Appwrite's current session, falling back to the cached local hint.
  Future<String> resolveActiveSignInProvider() async {
    final cached = await getLastSignInMethod();
    try {
      final session = await _account
          .getSession(sessionId: 'current')
          .timeout(const Duration(seconds: 6));
      final p = session.provider.toLowerCase().trim();
      if (p.contains('google') || p.contains('oauth')) {
        await saveLastSignInMethod(
          provider: 'google',
          email: _sharedCurrentUser?.email ?? cached.email,
        );
        return 'google';
      }
      if (p == 'email' || p == 'password') {
        await saveLastSignInMethod(
          provider: 'email',
          email: _sharedCurrentUser?.email ?? cached.email,
        );
        return 'email';
      }
      // Native Google Sign-In creates an Appwrite `token` session via our
      // googleNativeAuth function; preserve the cached `'google'` provider.
      if (p == 'token' && cached.provider == 'google') {
        return 'google';
      }
    } catch (_) {}
    return cached.provider ?? 'email';
  }

  static Future<void> _ensureGoogleSignInInitialized() async {
    final existing = _googleInitFuture;
    if (existing != null) return existing;
    final future = GoogleSignIn.instance
        .initialize(
          serverClientId: AppwriteBackendConfig.googleWebClientId,
        )
        .timeout(const Duration(seconds: 10));
    _googleInitFuture = future;
    try {
      await future;
    } catch (_) {
      if (identical(_googleInitFuture, future)) {
        _googleInitFuture = null;
      }
      rethrow;
    }
  }

  static const String databaseId = AppwriteBackendConfig.databaseId;
  static const String usersCollectionId =
      AppwriteBackendConfig.usersCollectionId;

  AppwriteAuthService() {
    _account = Account(appwriteClient);
    _tables = TablesDB(appwriteClient);
    _teams = Teams(appwriteClient);
    _profileService = AppwriteProfileService();
  }

  /// Get the currently authenticated user details.
  Future<models.User?> getCurrentUser() async {
    try {
      _sharedCurrentUser =
          await _account.get().timeout(const Duration(seconds: 12));
      if (_sharedCurrentUser != null) {
        try {
          await verifyAndSyncAdminRights(_sharedCurrentUser!.$id);
        } catch (syncErr) {
          debugPrint('verifyAndSyncAdminRights non-fatal note: $syncErr');
        }
      }
      return _sharedCurrentUser;
    } on AppwriteException catch (e) {
      // A 401 / session error means a stale session is poisoning requests.
      // Clean it up so the next auth attempt starts fresh.
      if (e.code == 401 ||
          e.type == 'user_unauthorized' ||
          (e.type?.contains('session') ?? false)) {
        await _clearStaleSessions();
        debugPrint('No active Appwrite session found: $e');
        _sharedCurrentUser = null;
    AlwaysOnApiClient.instance.clearAuthCache();
        return null;
      }
      // Network/transient error (e.g. code == 0 offline): rethrow so
      // AppwriteAuthGateway restores the persisted offline user cleanly.
      rethrow;
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('socket') ||
          msg.contains('clientexception') ||
          msg.contains('timeout') ||
          msg.contains('failed host lookup') ||
          msg.contains('network')) {
        rethrow;
      }
      debugPrint('No active Appwrite session found: $e');
      _sharedCurrentUser = null;
    AlwaysOnApiClient.instance.clearAuthCache();
      return null;
    }
  }

  // ignore: unnecessary_getters_setters
  models.User? get currentUser => _sharedCurrentUser;
  // ignore: unnecessary_getters_setters
  set currentUser(models.User? user) => _sharedCurrentUser = user;
  bool get isAuthenticated => _sharedCurrentUser != null;

  /// Kills ALL active sessions (not just the current one) and clears the web
  /// fallback cookie so a stale browser session can never block a fresh login
  /// with `appwrite_user_session_already_exists`.
  Future<void> _clearStaleSessions() async {
    try {
      await _account.deleteSessions();
    } catch (e) {
      // No active session (e.g. user_unauthorized) is fine — log for diagnosis.
      debugPrint('Pre-auth session cleanup (non-fatal): $e');
    }
    await clearLocalAppwriteCookies(appwriteClient);
  }

  Future<void> verifyAndSyncAdminRights(String userId) async {
    try {
      final email = _sharedCurrentUser?.email.toLowerCase() ?? '';
      final isSuperAdmin = AppwriteBackendConfig.isSuperAdminEmail(email);

      bool isInAdminTeam = false;
      try {
        final teamList = await _teams.list();
        isInAdminTeam = teamList.teams.any(
          (team) => team.$id == AppwriteBackendConfig.adminTeamId,
        );
      } catch (te) {
        debugPrint('Appwrite team check skipped: $te');
      }

      bool isExistingAdminRow = false;
      String currentRole = '';
      try {
        final row = await _tables.getRow(
          databaseId: databaseId,
          tableId: usersCollectionId,
          rowId: userId,
        );
        currentRole = (row.data['role'] ?? '').toString().toLowerCase();
        if (currentRole == 'admin') {
          isExistingAdminRow = true;
        }
      } catch (_) {}

      final isAdmin = isSuperAdmin || isInAdminTeam || isExistingAdminRow;

      if (!isAdmin) {
        if (RoleAccessService.isLeadershipRole(currentRole)) {
          await RoleAccessService.instance.forceRefreshCache();
        }
        return;
      }

      final nowIso = DateTime.now().toIso8601String();
      final adminData = {
        'role': 'admin',
        'approval_status': 'approved',
        'is_approved': true,
        'approved_by': isSuperAdmin
            ? 'super_admin_email:$email'
            : isInAdminTeam
                ? 'appwrite_team:${AppwriteBackendConfig.adminTeamId}'
                : 'database_role:admin',
        'approved_at': nowIso,
        'updated_at': nowIso,
      };
      await AppwriteUpsertHelper.updateOrCreateRow(
        _tables,
        databaseId: databaseId,
        tableId: usersCollectionId,
        rowId: userId,
        data: adminData,
        createData: {
          ...adminData,
          'user_id': userId,
          'email': email,
          'fullName': (_sharedCurrentUser?.name.trim().isNotEmpty ?? false)
              ? _sharedCurrentUser!.name.trim()
              : email.split('@').first,
          'full_name': (_sharedCurrentUser?.name.trim().isNotEmpty ?? false)
              ? _sharedCurrentUser!.name.trim()
              : email.split('@').first,
          'created_at': nowIso,
        },
      );
      debugPrint('Admin privileges synced for: $userId ($email)');
      // Immediately warm the RoleAccessService cache so the UI reflects the
      // admin role without waiting for the next scheduled cache refresh.
      await RoleAccessService.instance.forceRefreshCache();
    } catch (e) {
      debugPrint('Skipping Appwrite admin sync: $e');
    }
  }

  /// Email and password sign up.
  Future<models.User> signUpWithEmail({
    required String email,
    required String password,
    required String name,
    Map<String, dynamic>? profileData,
  }) async {
    try {
      final user = await _account.create(
        userId: ID.unique(),
        email: email,
        password: password,
        name: name,
      );

                        final augmentedProfileData = <String, dynamic>{
        ...?profileData,
        'is_profile_completed': true,
        'profile_setup_completed': true,
      };

      await loginWithEmail(
        email: email,
        password: password,
        profileData: augmentedProfileData,
      );

      // Email sign-ups collect the profile form during registration, so the
      // account is already treated as profile-complete and should NOT be
      // redirected to /profile-completion. Only social (Google) sign-ins leave
      // this preference unset, which lets the router guard redirect them to the
      // setup flow. Merge (preserve) any existing prefs rather than clobbering.
      try {
        final existingPrefs = await _account.getPrefs();
        await _account.updatePrefs(prefs: {
          ...existingPrefs.data,
          'profile_setup_completed': true,
        });
      } catch (pe) {
        debugPrint('Prefs update on signup (non-fatal): $pe');
      }

      // Automatically dispatch a real Appwrite verification email so new
      // email/password accounts can flip to Verified with a single tap.
      // Best-effort: never block signup if SMTP is temporarily unavailable.
      try {
        await sendEmailVerification();
      } catch (ve) {
        debugPrint('Auto email verification send on signup (non-fatal): $ve');
      }
      return user;
    } catch (e) {
      debugPrint('Appwrite Sign Up Error: $e');
      rethrow;
    }
  }

  /// Email and password login.
  Future<models.Session> loginWithEmail({
    required String email,
    required String password,
    Map<String, dynamic>? profileData,
  }) async {
    try {
      // Session-proof: remove every leftover session + the web fallback cookie
      // before creating a new one, so a stale session can never trigger
      // `appwrite_user_session_already_exists`.
      await _clearStaleSessions();
      final session = await _account.createEmailPasswordSession(
        email: email,
        password: password,
      );
      final user = await getCurrentUser();
      if (user != null) {
        final fallbackName = user.name.trim().isNotEmpty
            ? user.name.trim()
            : ((profileData?['full_name'] ?? profileData?['fullName'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty
                ? (profileData?['full_name'] ?? profileData?['fullName'])
                    .toString()
                    .trim()
                : email.split('@').first);
        final row = await _profileService.ensureUserProfile(
          userId: user.$id,
          email: user.email,
          fullName: fallbackName,
          profileData: profileData,
        );
        await _syncAuthNameIfMissing(user, row);
        await verifyAndSyncAdminRights(user.$id);
        await saveLastSignInMethod(provider: 'email', email: user.email);
      }
      return session;
    } catch (e) {
      debugPrint('Appwrite Login Error: $e');
      rethrow;
    }
  }

  /// Log out of the current session and thoroughly flush all local user data,
  /// in-memory state caches, and image memory/disk caches.
  Future<void> logout() async {
    try {
      await _account.deleteSession(sessionId: 'current');
    } catch (e) {
      debugPrint('Appwrite deleteSession notice: $e');
    }

    if (!kIsWeb) {
      try {
        await _ensureGoogleSignInInitialized();
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }

    _sharedCurrentUser = null;
    AlwaysOnApiClient.instance.clearAuthCache();

    await clearLocalAppwriteCookies(appwriteClient);

    // 1. Flush in-memory role & profile cache
    try {
      RoleAccessService.instance.clearCache();
    } catch (e) {
      debugPrint('Error clearing RoleAccessService cache: $e');
    }

    // Preserve last sign-in method hint across logout so returning users
    // remember whether they signed up with Google or Email & Password.
    final preservedHint = await getLastSignInMethod();

    // 2. Flush user storage & secure storage (preserves device theme/language/etc.)
    try {
      await StorageHelper.clearUserData();
    } catch (e) {
      debugPrint('Error clearing StorageHelper user data: $e');
    }
    if (preservedHint.provider != null) {
      await saveLastSignInMethod(
        provider: preservedHint.provider!,
        email: preservedHint.email,
      );
    }

    // 3. Flush image memory cache so previous user's avatars/media are not retained in memory
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (e) {
      debugPrint('Error clearing image memory cache: $e');
    }

    // 4. Flush disk image cache (cached_network_image) & in-memory PDF cache
    try {
      await DefaultCacheManager().emptyCache();
    } catch (e) {
      debugPrint('Error clearing DefaultCacheManager cache: $e');
    }
    try {
      InAppPdfViewerScreen.clearCache();
    } catch (_) {}
  }

  Future<void> signOut() => logout();

  /// Deletes the caller's own Appwrite auth account.
  ///
  /// The Flutter `appwrite` SDK (26.x) has no `Account.delete()`, so this runs
  /// the `delete_account` Appwrite Function: Appwrite authenticates the
  /// execution as the session user (the `x-appwrite-user-id` header), the
  /// function verifies that the target matches the caller, and removes the
  /// user row server-side using its `users.write` scoped key.
  Future<void> deleteAuthAccount() async {
    var user = _sharedCurrentUser;
    if (user == null) {
      try {
        user = await _account.get().timeout(const Duration(seconds: 10));
        _sharedCurrentUser = user;
      } catch (_) {}
    }
    if (user == null) {
      throw AppwriteException(
        'Your session has expired. Please sign in again to delete your account.',
        401,
        'user_unauthorized',
      );
    }

    final resp = await AlwaysOnApiClient.instance.post(
      path: '/api/auth/delete-account',
      fallbackFunctionId: AppwriteBackendConfig.deleteAccountFunctionId,
      body: {
        'user_id': user.$id,
        'email': user.email,
      },
      timeout: const Duration(seconds: 25),
    );

    if (!resp.isOk) {
      throw AppwriteException(
        resp.errorMessage ?? 'Account deletion failed (status ${resp.statusCode}).',
        resp.statusCode >= 400 ? resp.statusCode : 500,
        'delete_account_failed',
      );
    }
    _sharedCurrentUser = null;
    AlwaysOnApiClient.instance.clearAuthCache();
    await clearLocalAppwriteCookies(appwriteClient);
    if (!kIsWeb) {
      try {
        await _ensureGoogleSignInInitialized();
        await GoogleSignIn.instance.signOut().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    // Clear cached sign-in hint so a deleted account's email is not retained on /auth.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_lastAuthProviderKey);
      await prefs.remove(_lastAuthEmailKey);
    } catch (_) {}
  }

  Future<models.Token> sendPasswordRecovery(String email) async {
    final normalized = email.trim();
    if (AlwaysOnApiClient.instance.isConfigured) {
      try {
        final resp = await AlwaysOnApiClient.instance.post(
          path: '/api/auth/send-recovery',
          fallbackFunctionId: '',
          body: {'email': normalized},
          includeAuth: false,
          timeout: const Duration(seconds: 15),
        );
        if (resp.isOk) {
          final nowIso = DateTime.now().toIso8601String();
          return models.Token(
            $id: 'always_on_recovery',
            $createdAt: nowIso,
            userId: '',
            secret: 'sent_via_resend',
            expire: nowIso,
            phrase: '',
          );
        }
      } catch (e) {
        debugPrint('Branded password recovery fallback to Appwrite: $e');
      }
    }
    return _account.createRecovery(
      email: normalized,
      url: AppwriteBackendConfig.passwordRecoveryUrl,
    );
  }

  Future<models.Token> completePasswordRecovery({
    required String userId,
    required String secret,
    required String password,
  }) async {
    final trimmedUserId = userId.trim();
    final trimmedSecret = secret.trim();
    if (trimmedSecret.startsWith('ar1.')) {
      final resp = await AlwaysOnApiClient.instance.post(
        path: '/api/auth/confirm-recovery',
        fallbackFunctionId: '',
        body: {
          'userId': trimmedUserId,
          'secret': trimmedSecret,
          'password': password,
        },
        includeAuth: false,
        timeout: const Duration(seconds: 15),
      );
      if (!resp.isOk) {
        throw AppwriteException(
          resp.errorMessage ?? 'Unable to reset password.',
          resp.statusCode >= 400 ? resp.statusCode : 400,
          'user_invalid_token',
        );
      }
      final nowIso = DateTime.now().toIso8601String();
      return models.Token(
        $id: 'always_on_recovery_done',
        $createdAt: nowIso,
        userId: trimmedUserId,
        secret: '',
        expire: nowIso,
        phrase: '',
      );
    }
    return _account.updateRecovery(
      userId: trimmedUserId,
      secret: trimmedSecret,
      password: password,
    );
  }

  Future<Map<String, dynamic>> _exchangeGoogleIdToken(String idToken) async {
    final bodyJson = jsonEncode({'idToken': idToken});

    // 1. Primary path: Always-on zero-sleep API -> automatic Appwrite Function fallback
    Exception? clientFailure;
    try {
      final resp = await AlwaysOnApiClient.instance.post(
        path: '/api/auth/google',
        fallbackFunctionId: AppwriteBackendConfig.googleNativeAuthFunctionId,
        body: {'idToken': idToken},
        includeAuth: false,
        timeout: const Duration(seconds: 15),
      );
      if (resp.data.isNotEmpty) {
        if (resp.errorMessage != null) {
          clientFailure = Exception(resp.errorMessage);
          // Do not swallow definitive 4xx auth rejections.
          if (resp.statusCode >= 400 && resp.statusCode < 500) {
            throw clientFailure;
          }
        } else {
          return resp.data;
        }
      }
    } catch (sdkErr) {
      if (identical(sdkErr, clientFailure)) rethrow;
      debugPrint('google_native_auth primary note: $sdkErr; trying direct HTTP...');
    }

    // 2. Fallback: direct HTTP execution (avoids self-hosted SDK enum quirks)
    final uri = Uri.parse(
      '${appwriteClient.endPoint}/functions/${AppwriteBackendConfig.googleNativeAuthFunctionId}/executions',
    );
    final res = await http
        .post(
          uri,
          headers: {
            'X-Appwrite-Project': AppwriteBackendConfig.projectId,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'body': bodyJson,
            'async': false,
            'method': 'POST',
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final execMap = jsonDecode(res.body);
      if (execMap is Map<String, dynamic>) {
        final respBody = execMap['responseBody']?.toString() ??
            execMap['response']?.toString() ??
            '';
        if (respBody.trim().isNotEmpty) {
          final decoded = jsonDecode(respBody);
          if (decoded is Map<String, dynamic>) {
            if (decoded['error'] != null) {
              throw Exception(decoded['error'].toString());
            }
            return decoded;
          }
        }
      }
    }
    if (clientFailure != null) throw clientFailure;
    throw Exception('Could not complete Google Sign-In verification.');
  }

  Future<void> signInWithGoogle() async {
    if (kIsWeb) {
      // Clear local cookie fallback synchronously and navigate in the exact
      // click tick so Safari/strict browsers never strip post-async navigation.
      unawaited(saveLastSignInMethod(provider: 'google'));
      clearAppwriteCookieFallback();
      final origin = (Uri.base.hasScheme &&
              (Uri.base.scheme == 'https' || Uri.base.scheme == 'http') &&
              Uri.base.host.isNotEmpty)
          ? Uri.base.origin
          : 'https://app.alivenigeria.org';
      final successUrl = '$origin/home';
      final failureUrl = '$origin/auth';
      final oauthUrl =
          '${AppwriteBackendConfig.endpoint}/account/sessions/oauth2/google'
          '?project=${Uri.encodeComponent(AppwriteBackendConfig.projectId)}'
          '&success=${Uri.encodeComponent(successUrl)}'
          '&failure=${Uri.encodeComponent(failureUrl)}'
          '&scopes%5B%5D=email&scopes%5B%5D=profile';
      if (!redirectWebPage(oauthUrl)) {
        throw Exception('Could not open Google Sign-In redirect.');
      }
      return;
    }

    await _clearStaleSessions().timeout(
      const Duration(seconds: 6),
      onTimeout: () {},
    );

    // Primary mobile path: 100% Native Google Sign-In (zero browser tabs, zero Appwrite redirect screen)
    String? nativeIdToken;
    bool nativeSucceeded = false;
    final nativeStartedAt = DateTime.now();
    try {
      await _ensureGoogleSignInInitialized();

      final googleUser = await GoogleSignIn.instance
          .authenticate(scopeHint: const ['email', 'profile'])
          .timeout(const Duration(seconds: 45));

      final googleAuth = googleUser.authentication;
      nativeIdToken = googleAuth.idToken;
    } on GoogleSignInException catch (e) {
      final elapsedMs = DateTime.now().difference(nativeStartedAt).inMilliseconds;
      final desc = (e.description ?? '').toLowerCase();
      // Android Credential Manager (`google_sign_in` 7.x) maps several device /
      // SHA-1 / NoCredential / reauth errors to `GoogleSignInExceptionCode.canceled`
      // almost immediately (< 1.2s) before the user can even dismiss a picker.
      // Only treat it as a true user cancel when the picker stayed open long
      // enough for human dismissal and the description does not indicate a
      // Credential Manager / OAuth configuration failure.
      final isSystemOrConfigFailure = desc.contains('reauth') ||
          desc.contains('no credential') ||
          desc.contains('cannot find') ||
          desc.contains('developer') ||
          desc.contains('not configured') ||
          desc.contains('sha') ||
          desc.contains('signature') ||
          desc.contains('play services') ||
          desc.contains('client') ||
          desc.contains('28444') ||
          desc.contains('28436') ||
          desc.contains('[16]') ||
          desc.contains('16:') ||
          elapsedMs < 1200;

      if (e.code == GoogleSignInExceptionCode.canceled &&
          !isSystemOrConfigFailure) {
        throw Exception('user_canceled');
      }
      debugPrint(
        'Native Google Sign-In unavailable (${e.code}, ${elapsedMs}ms: ${e.description}); falling back to OAuth2 flow...',
      );
    } catch (e) {
      final elapsedMs = DateTime.now().difference(nativeStartedAt).inMilliseconds;
      final msg = e.toString().toLowerCase();
      final isLikelyUserCancel = elapsedMs >= 1200 &&
          (msg.contains('user_canceled') ||
              msg.contains('activity is cancelled by the user'));
      if (isLikelyUserCancel) {
        throw Exception('user_canceled');
      }
      debugPrint(
        'Native Google Sign-In unavailable (${elapsedMs}ms: $e); falling back to OAuth2 flow...',
      );
    }

    if (nativeIdToken != null && nativeIdToken.isNotEmpty) {
      try {
        final data = await _exchangeGoogleIdToken(nativeIdToken);
        final userId = data['userId']?.toString() ?? '';
        final secret = data['secret']?.toString() ?? '';
        if (userId.isEmpty || secret.isEmpty) {
          throw Exception('Google authentication did not return a session token.');
        }

        // Clear any stale session & local cookie jar before activating the new Google session
        try {
          await _account
              .deleteSession(sessionId: 'current')
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
        await clearLocalAppwriteCookies(appwriteClient);

        await _account
            .createSession(userId: userId, secret: secret)
            .timeout(const Duration(seconds: 15));
        nativeSucceeded = true;
      } catch (e) {
        debugPrint(
          'Native Google token exchange failed ($e); falling back to OAuth2 flow...',
        );
      }
    }

    // Universal OAuth2 Token fallback (non-GMS devices or Credential Manager
    // mismatch): routes through ALIVE's verified Google OAuth credentials and
    // returns to ALIVE Nigeria's unique `aliveng://oauth` scheme (zero scheme
    // collision with ALIVE Meet or Disciple Path).
    if (!nativeSucceeded) {
      const successUrl =
          'https://app.alivenigeria.org/oauth-callback.html?app=alive_ng';
      const failureUrl =
          'https://app.alivenigeria.org/oauth-callback.html?app=alive_ng&error=failed';
      final oauthUrl =
          '${AppwriteBackendConfig.endpoint}/account/tokens/oauth2/google'
          '?project=${Uri.encodeComponent(AppwriteBackendConfig.projectId)}'
          '&success=${Uri.encodeComponent(successUrl)}'
          '&failure=${Uri.encodeComponent(failureUrl)}'
          '&scopes%5B%5D=email&scopes%5B%5D=profile';
      final String callbackResult;
      try {
        callbackResult = await FlutterWebAuth2.authenticate(
          url: oauthUrl,
          callbackUrlScheme: 'aliveng',
        ).timeout(const Duration(seconds: 90));
      } catch (e) {
        if (e.toString().toLowerCase().contains('cancel')) {
          throw Exception('user_canceled');
        }
        rethrow;
      }
      final callbackUri = Uri.parse(callbackResult);
      final userId = callbackUri.queryParameters['userId']?.trim() ?? '';
      final secret = callbackUri.queryParameters['secret']?.trim() ?? '';
      if (userId.isEmpty || secret.isEmpty) {
        throw Exception(
          'Google sign-in could not be completed. Please try again.',
        );
      }
      // Clear any stale session & local cookie jar before activating the new Google session
      try {
        await _account
            .deleteSession(sessionId: 'current')
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
      await clearLocalAppwriteCookies(appwriteClient);
      await _account
          .createSession(userId: userId, secret: secret)
          .timeout(const Duration(seconds: 15));
    }

    // Give package:appwrite's fire-and-forget CookieManager._saveCookies() a
    // brief moment to finish writing PersistCookieJar to disk, then retry
    // _account.get() with backoff before syncing profile data.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    models.User? user;
    Object? lastGetError;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        user = await _account.get().timeout(const Duration(seconds: 10));
        _sharedCurrentUser = user;
        break;
      } catch (e) {
        lastGetError = e;
        if (attempt < 3) {
          await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
        } else {
          debugPrint('Post-Google-session _account.get() failed: $e');
        }
      }
    }
    user ??= await getCurrentUser();
    if (user == null && lastGetError != null) {
      throw Exception('Google sign-in session could not be verified: $lastGetError');
    }
    if (user != null) {
      try {
        await verifyAndSyncAdminRights(user.$id);
      } catch (_) {}
      try {
        final row = await _profileService
            .ensureUserProfile(
              userId: user.$id,
              email: user.email,
              fullName:
                  user.name.isEmpty ? user.email.split('@').first : user.name,
            )
            .timeout(const Duration(seconds: 15));
        await _syncAuthNameIfMissing(user, row);
      } catch (e) {
        debugPrint('Post-Google profile sync non-fatal note: $e');
      }
      await saveLastSignInMethod(provider: 'google', email: user.email);
    }
  }

  /// Ensures Appwrite Auth `user.name` is never left blank when the user's DB
  /// profile already has a display name (or email prefix fallback).
  Future<void> _syncAuthNameIfMissing(
    models.User user,
    models.Row profileRow,
  ) async {
    if (user.name.trim().isNotEmpty) return;
    final dbName = (profileRow.data['full_name'] ??
            profileRow.data['fullName'] ??
            '')
        .toString()
        .trim();
    final targetName =
        dbName.isNotEmpty ? dbName : user.email.split('@').first.trim();
    if (targetName.isEmpty) return;
    try {
      _sharedCurrentUser = await _account.updateName(name: targetName);
    } catch (e) {
      debugPrint('Backfill Appwrite Auth name note: $e');
    }
  }

  /// Update the current user's password.
  /// Requires the user to have an active session.
  Future<void> updatePassword(String newPassword) async {
    try {
      await _account.updatePassword(password: newPassword);
    } catch (e) {
      debugPrint('Appwrite Update Password Error: $e');
      rethrow;
    }
  }

  /// Update the current user's email.
  /// Requires the user to have an active session and current password.
  Future<void> updateEmail(String newEmail, {String password = ''}) async {
    try {
      await _account.updateEmail(email: newEmail, password: password);
    } catch (e) {
      debugPrint('Appwrite Update Email Error: $e');
      rethrow;
    }
  }

  /// Send a verification email to the current user (branded ALIVE Nigeria App
  /// HTML via Resend on Core API, with automatic Appwrite fallback).
  Future<void> sendEmailVerification() async {
    if (AlwaysOnApiClient.instance.isConfigured) {
      try {
        final resp = await AlwaysOnApiClient.instance.post(
          path: '/api/auth/send-verification',
          fallbackFunctionId: '',
          body: const {},
          timeout: const Duration(seconds: 15),
        );
        if (resp.isOk) return;
      } catch (e) {
        debugPrint('Branded verification fallback to Appwrite: $e');
      }
    }
    try {
      await _account.createEmailVerification(
        url: AppwriteBackendConfig.emailVerificationUrl,
      );
    } catch (e) {
      debugPrint('Appwrite Email Verification Error: $e');
      rethrow;
    }
  }

  /// Complete an email verification link (`?userId=...&secret=...`).
  ///
  /// Supports both ALIVE Core API signed tokens (`av1.*`) and legacy Appwrite
  /// tokens, refreshing [_sharedCurrentUser] when a session exists.
  Future<void> completeEmailVerification({
    required String userId,
    required String secret,
  }) async {
    final trimmedUserId = userId.trim();
    final trimmedSecret = secret.trim();
    try {
      if (trimmedSecret.startsWith('av1.')) {
        final resp = await AlwaysOnApiClient.instance.post(
          path: '/api/auth/confirm-verification',
          fallbackFunctionId: '',
          body: {
            'userId': trimmedUserId,
            'secret': trimmedSecret,
          },
          includeAuth: false,
          timeout: const Duration(seconds: 15),
        );
        if (!resp.isOk) {
          throw AppwriteException(
            resp.errorMessage ?? 'Verification token is invalid or expired.',
            resp.statusCode >= 400 ? resp.statusCode : 401,
            'user_invalid_token',
          );
        }
      } else {
        await _account.updateEmailVerification(
          userId: trimmedUserId,
          secret: trimmedSecret,
        );
      }
      try {
        _sharedCurrentUser =
            await _account.get().timeout(const Duration(seconds: 10));
      } catch (_) {
        // User may have opened the verification link on a device/browser
        // without an active session — the account is still verified on server.
      }
    } catch (e) {
      debugPrint('Appwrite Complete Email Verification Error: $e');
      rethrow;
    }
  }
}

/// Manages the reactive state of the authenticated Appwrite user.
class AppwriteUserNotifier extends Notifier<models.User?> {
  AppwriteAuthService get _authService => ref.watch(appwriteAuthServiceProvider);

  @override
  models.User? build() {
    Future.microtask(_initUser);
    return null;
  }

  Future<void> _initUser() async {
    try {
      final user = await _authService.getCurrentUser();
      if (ref.mounted) state = user;
    } catch (e) {
      debugPrint('AppwriteUserNotifier init skipped: $e');
    }
  }

  Future<void> refresh() async {
    try {
      final user = await _authService.getCurrentUser();
      if (ref.mounted) state = user;
    } catch (e) {
      debugPrint('AppwriteUserNotifier refresh skipped: $e');
    }
  }

  Future<void> login(String email, String password) async {
    await _authService.loginWithEmail(email: email, password: password);
    final user = await _authService.getCurrentUser();
    if (ref.mounted) state = user;
  }

  Future<void> signInWithGoogle() async {
    await _authService.signInWithGoogle();
    if (!kIsWeb) {
      final user = await _authService.getCurrentUser();
      if (ref.mounted) state = user;
    }
  }

  Future<void> logout() async {
    await _authService.logout();
    if (ref.mounted) state = null;
  }
}
