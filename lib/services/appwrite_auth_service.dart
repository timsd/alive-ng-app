import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/enums.dart' as appwrite_enums;
import 'package:appwrite/models.dart' as models;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../config/appwrite_backend_config.dart';
import 'always_on_api_client.dart';
import 'appwrite_client.dart';
import '../utils/appwrite_upsert_helper.dart';
import '../utils/web_launch_params.dart';
import 'package:url_launcher/url_launcher.dart';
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

  static Future<void> _ensureGoogleSignInInitialized() async {
    final existing = _googleInitFuture;
    if (existing != null) return existing;
    final future = GoogleSignIn.instance.initialize(
      serverClientId: AppwriteBackendConfig.googleWebClientId,
    );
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
      _sharedCurrentUser = await _account.get();
      if (_sharedCurrentUser != null) {
        await verifyAndSyncAdminRights(_sharedCurrentUser!.$id);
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
    if (kIsWeb) {
      clearAppwriteCookieFallback();
    }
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
          'full_name': email.split('@').first,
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
        await _profileService.ensureUserProfile(
          userId: user.$id,
          email: user.email,
          fullName: user.name.isEmpty ? email.split('@').first : user.name,
          profileData: profileData,
        );
        await verifyAndSyncAdminRights(user.$id);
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

    if (kIsWeb) {
      clearAppwriteCookieFallback();
    }

    // 1. Flush in-memory role & profile cache
    try {
      RoleAccessService.instance.clearCache();
    } catch (e) {
      debugPrint('Error clearing RoleAccessService cache: $e');
    }

    // 2. Flush user storage & secure storage (preserves device theme/language/etc.)
    try {
      await StorageHelper.clearUserData();
    } catch (e) {
      debugPrint('Error clearing StorageHelper user data: $e');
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
    final user = _sharedCurrentUser;
    if (user == null) return;

    final resp = await AlwaysOnApiClient.instance.post(
      path: '/api/auth/delete-account',
      fallbackFunctionId: AppwriteBackendConfig.deleteAccountFunctionId,
      body: {
        'user_id': user.$id,
        'email': user.email,
      },
      timeout: const Duration(seconds: 20),
    );

    if (!resp.isOk && resp.errorMessage != null) {
      throw AppwriteException(
        resp.errorMessage!,
        resp.statusCode >= 400 ? resp.statusCode : 500,
        'delete_account_failed',
      );
    }
    AlwaysOnApiClient.instance.clearAuthCache();
  }

  Future<models.Token> sendPasswordRecovery(String email) {
    return _account.createRecovery(
      email: email,
      url: AppwriteBackendConfig.passwordRecoveryUrl,
    );
  }

  Future<models.Token> completePasswordRecovery({
    required String userId,
    required String secret,
    required String password,
  }) {
    return _account.updateRecovery(
      userId: userId,
      secret: secret,
      password: password,
    );
  }

  Future<Map<String, dynamic>> _exchangeGoogleIdToken(String idToken) async {
    final bodyJson = jsonEncode({'idToken': idToken});

    // 1. Primary path: Always-on zero-sleep API -> automatic Appwrite Function fallback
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
          throw Exception(resp.errorMessage);
        }
        return resp.data;
      }
    } catch (sdkErr) {
      debugPrint('google_native_auth primary note: $sdkErr; trying direct HTTP...');
    }

    // 2. Fallback: direct HTTP execution (avoids self-hosted SDK enum quirks)
    final uri = Uri.parse(
      '${appwriteClient.endPoint}/functions/${AppwriteBackendConfig.googleNativeAuthFunctionId}/executions',
    );
    final res = await http.post(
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
    );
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
    throw Exception('Could not complete Google Sign-In verification.');
  }

  Future<void> signInWithGoogle() async {
    await _clearStaleSessions();

    if (kIsWeb) {
      final successUrl = AppwriteBackendConfig.oauthSuccessUrl;
      final failureUrl = AppwriteBackendConfig.oauthFailureUrl;
      final oauthUrl =
          '${AppwriteBackendConfig.endpoint}/account/sessions/oauth2/google'
          '?project=${Uri.encodeComponent(AppwriteBackendConfig.projectId)}'
          '&success=${Uri.encodeComponent(successUrl)}'
          '&failure=${Uri.encodeComponent(failureUrl)}'
          '&scopes%5B%5D=email&scopes%5B%5D=profile';
      await launchUrl(Uri.parse(oauthUrl), webOnlyWindowName: '_self');
      return;
    }

    // Primary mobile path: 100% Native Google Sign-In (zero browser tabs, zero Appwrite redirect screen)
    String? nativeIdToken;
    bool nativeSucceeded = false;
    try {
      await _ensureGoogleSignInInitialized();
      // Clear cached Google selection lightly so the account picker lets users switch accounts
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}

      final googleUser = await GoogleSignIn.instance.authenticate(
        scopeHint: const ['email', 'profile'],
      );

      final googleAuth = googleUser.authentication;
      nativeIdToken = googleAuth.idToken;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        throw Exception('user_canceled');
      }
      debugPrint(
        'Native Google Sign-In unavailable (${e.code}: ${e.description}); falling back to branded OAuth2 flow...',
      );
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('user_canceled') ||
          msg.contains('canceled') ||
          msg.contains('cancelled')) {
        rethrow;
      }
      debugPrint(
        'Native Google Sign-In unavailable ($e); falling back to branded OAuth2 flow...',
      );
    }

    if (nativeIdToken != null && nativeIdToken.isNotEmpty) {
      final data = await _exchangeGoogleIdToken(nativeIdToken);
      final userId = data['userId']?.toString() ?? '';
      final secret = data['secret']?.toString() ?? '';
      if (userId.isEmpty || secret.isEmpty) {
        throw Exception('Google authentication did not return a session token.');
      }

      // Clear any stale current session before activating the new Google session
      try {
        await _account.deleteSession(sessionId: 'current');
      } catch (_) {}

      await _account.createSession(userId: userId, secret: secret);
      nativeSucceeded = true;
    }

    // Fallback for non-GMS devices (e.g. Huawei) or unconfigured Android SHA-1:
    // Omit custom app.alivenigeria.org URL so Android App Links never hijacks
    // the browser redirect before flutter_web_auth_2 receives the callback.
    if (!nativeSucceeded) {
      await _account.createOAuth2Session(
        provider: appwrite_enums.OAuthProvider.google,
        scopes: const ['email', 'profile'],
      );
    }

    await getCurrentUser();
    final user = _sharedCurrentUser;
    if (user != null) {
      await _profileService.ensureUserProfile(
        userId: user.$id,
        email: user.email,
        fullName: user.name.isEmpty ? user.email.split('@').first : user.name,
      );
      await verifyAndSyncAdminRights(user.$id);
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

  /// Send a verification email to the current user.
  Future<void> sendEmailVerification() async {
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
  /// Works whether or not the user is currently signed in on this device; when
  /// a session exists, refreshes [_sharedCurrentUser] so `emailVerification`
  /// flips to `true` immediately.
  Future<void> completeEmailVerification({
    required String userId,
    required String secret,
  }) async {
    try {
      await _account.updateEmailVerification(
        userId: userId.trim(),
        secret: secret.trim(),
      );
      try {
        _sharedCurrentUser = await _account.get();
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
