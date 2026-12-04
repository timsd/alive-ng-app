import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_models.dart';
import '../utils/logger.dart';
import 'auth_service.dart';
import 'appwrite_push_service.dart';
import '../config/appwrite_backend_config.dart';
import '../constants/chapters.dart';

/// Service for managing role-based access control throughout the app
class RoleAccessService {
  static final RoleAccessService _instance = RoleAccessService._internal();
  factory RoleAccessService() => _instance;
  RoleAccessService._internal();

  static RoleAccessService get instance => _instance;

  final Logger _logger = Logger('RoleAccessService');
  final AuthService _authService = AuthService.instance;

  UserProfile? _cachedUserProfile;
  DateTime? _cacheTimestamp;
  Future<UserProfile?>? _refreshInFlight;
  String? _offlineUserId;
  String? _offlineUserEmail;

  static const String _persistedProfileCacheKey =
      'role_access_cached_profile_v1';

  final StreamController<UserProfile> _roleChangeController =
      StreamController<UserProfile>.broadcast();

  /// Reactive stream that broadcasts whenever a user's role or profile is promoted/demoted/updated.
  Stream<UserProfile> get onRoleChanged => _roleChangeController.stream;

  Future<void> _persistProfileCache(UserProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _persistedProfileCacheKey,
        jsonEncode(profile.toJson()),
      );
    } catch (_) {}
  }

  /// Restores cached role metadata for [userId] from local storage when offline
  /// or during cold start before the network profile request finishes.
  Future<UserProfile?> restoreCachedProfileForUser(
    String userId, {
    String? email,
  }) async {
    _offlineUserId = userId;
    if (email != null && email.trim().isNotEmpty) {
      _offlineUserEmail = email.trim();
    }
    if (_cachedUserProfile != null && _cachedUserProfile!.id == userId) {
      return _cachedUserProfile;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_persistedProfileCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && decoded['id'] == userId) {
          final profile = UserProfile.fromJson(decoded);
          _cachedUserProfile = profile;
          _cacheTimestamp = DateTime.now();
          _offlineUserEmail ??= profile.email;
          return profile;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Proactively notifies the app that a user's role has updated, invalidating caches
  /// and pushing the new state without requiring force refresh or re-login.
  void notifyRoleChanged(UserProfile updatedProfile) {
    _cachedUserProfile = updatedProfile;
    _cacheTimestamp = DateTime.now();
    _offlineUserId = updatedProfile.id;
    _offlineUserEmail = updatedProfile.email;
    unawaited(_persistProfileCache(updatedProfile));
    _roleChangeController.add(updatedProfile);
    AppwritePushService.instance.subscribeAdminTopicsIfEligible();
  }

  static bool isLeadershipRole(String? role) {
    final normalized = (role ?? '').trim().toLowerCase().replaceAll('-', '_');
    if (normalized.isEmpty) return false;
    const leadershipRoles = {
      'coordinator',
      'chapter_leader',
      'leader',
      'director',
      'executive',
      'president',
      'bod',
      'trustee',
      'dietist',
      'kids_lead',
      'amtc_team',
      'admin',
      'super_admin',
    };
    return leadershipRoles.contains(normalized);
  }

  /// User roles in hierarchical order (lowest to highest privilege)
  ///
  /// `field_worker`, `campus_missionary`, `amtc_team`, and `dietist` sit directly
  /// above `member`: they are functional non-administrative roles that unlock
  /// dedicated mission chat channels, team badges, and targeted directives
  /// without granting any admin or financial privileges.
  static const List<String> _roleHierarchy = [
    'guest',
    'member',
    'field_worker',
    'campus_missionary',
    'amtc_team',
    'dietist',
    'kids_lead',
    'coordinator',
    'leader',
    'director',
    'bod',
    'trustee',
    'admin',
    'super_admin',
  ];

  /// Cache duration - standard 5 minutes for balanced performance
  static const Duration _cacheDuration = Duration(minutes: 5);

  /// Get current user's role
  String? getCurrentUserRole() {
    final user = _authService.currentUser;
    final activeEmail =
        user?.email ?? (_offlineUserId != null ? _offlineUserEmail : null);
    if (user == null && _offlineUserId == null) return null;

    if (AppwriteBackendConfig.isSuperAdminEmail(activeEmail)) {
      return 'super_admin';
    }

    // Get role from cached user profile or fetch from database
    final profile = _getCachedUserProfile();
    if (profile != null &&
        AppwriteBackendConfig.isSuperAdminEmail(profile.email)) {
      return 'super_admin';
    }

    if (profile != null) {
      final normalized = _normalizeRole(profile.role);
      // If a staff or coordinator role is pending approval, user operates
      // with standard member permissions until an admin approves the role.
      if (!profile.isApproved || profile.approvalStatus != 'approved') {
        const elevatedRoles = {
          'coordinator',
          'leader',
          'director',
          'bod',
          'trustee',
          'admin',
          'super_admin',
        };
        if (elevatedRoles.contains(normalized)) {
          return 'member';
        }
      }
      return normalized;
    }

    return null;
  }

  /// Whether the current user is registered as a guest (non-member)
  bool isGuest() {
    final role = getCurrentUserRole();
    return role == 'guest';
  }

  /// Whether the current user is a full ALIVE member or higher
  bool isMemberOrHigher() {
    return hasRole('member');
  }

  /// Get cached user profile or fetch from database
  UserProfile? _getCachedUserProfile() {
    final now = DateTime.now();

    // Return cached profile if it's still valid
    if (_cachedUserProfile != null &&
        _cacheTimestamp != null &&
        now.difference(_cacheTimestamp!) < _cacheDuration) {
      return _cachedUserProfile;
    }

    // Fetch fresh profile asynchronously and cache it
    _refreshUserProfileCache();

    // Return cached profile if available, otherwise null
    return _cachedUserProfile;
  }

  /// Update cached profile directly (e.g. from Riverpod provider)
  void updateCachedUserProfile(UserProfile profile) {
    _cachedUserProfile = profile;
    _cacheTimestamp = DateTime.now();
    _offlineUserId = profile.id;
    _offlineUserEmail = profile.email;
    unawaited(_persistProfileCache(profile));
  }

  /// Refresh user profile cache (deduplicated across concurrent callers)
  Future<void> _refreshUserProfileCache() async {
    await getCurrentUserProfile();
  }

  /// Get current user profile (async version, coalescing concurrent fetches)
  Future<UserProfile?> getCurrentUserProfile() async {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        final profile = await _authService.getCurrentUserProfile();
        if (profile != null) {
          _cachedUserProfile = profile;
          _cacheTimestamp = DateTime.now();
          _offlineUserId = profile.id;
          _offlineUserEmail = profile.email;
          unawaited(_persistProfileCache(profile));
        }
        return profile;
      } catch (e) {
        _logger.error('Failed to get current user profile: $e');
        if (_cachedUserProfile != null) return _cachedUserProfile;
        if (_offlineUserId != null) {
          return restoreCachedProfileForUser(
            _offlineUserId!,
            email: _offlineUserEmail,
          );
        }
        return null;
      }
    }();

    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    }
  }

  /// Check if current user has required role or higher
  bool hasRole(String requiredRole) {
    final currentRole = getCurrentUserRole();
    if (currentRole == null) return false;

    return hasRolePermission(currentRole, requiredRole);
  }

  /// Check if a role has permission for required role
  bool hasRolePermission(String userRole, String requiredRole) {
    final userIndex = _roleHierarchy.indexOf(_normalizeRole(userRole) ?? '');
    final requiredIndex =
        _roleHierarchy.indexOf(_normalizeRole(requiredRole) ?? '');

    if (userIndex == -1 || requiredIndex == -1) return false;

    return userIndex >= requiredIndex;
  }

  String? _normalizeRole(String? role) {
    if (role == null || role.trim().isEmpty) return null;
    final normalized = role.trim().toLowerCase().replaceAll('-', '_');
    if (normalized == 'superadmin') return 'super_admin';
    return normalized == 'user' ? 'member' : normalized;
  }

  /// Whether current user is a super admin
  bool isSuperAdmin() {
    final role = getCurrentUserRole();
    final normalized = _normalizeRole(role);
    if (normalized == 'super_admin') return true;
    final user = _authService.currentUser;
    return AppwriteBackendConfig.isSuperAdminEmail(
      user?.email ?? (_offlineUserId != null ? _offlineUserEmail : null),
    );
  }

  /// Check if user can access admin features
  bool canAccessAdmin() {
    if (isSuperAdmin()) return true;
    return hasRole('admin');
  }

  /// Check if the user may add/edit Health+ content (recipes and remedies).
  ///
  /// Deliberately WIDER than [canAccessAdmin] but NARROWER than
  /// [canAccessLeadership]: a `dietist` gets the Health+ editor and
  /// nothing else. Admins and the leadership roles keep their existing access.
  bool canManageHealthContent() {
    if (isSuperAdmin()) return true;
    final role = _normalizeRole(getCurrentUserRole());
    if (role == null) return false;
    return ChapterConstants.healthContentRoles.contains(role);
  }

  /// Check if the user may add/edit Kids area content (stories and missions).
  ///
  /// Deliberately WIDER than [canAccessAdmin] but NARROWER than
  /// [canAccessLeadership]: a `kids_lead` gets the Kids editors and
  /// nothing else. Admins and leadership roles keep their existing access.
  bool canManageKidsContent() {
    if (isSuperAdmin()) return true;
    final role = _normalizeRole(getCurrentUserRole());
    if (role == null) return false;
    return ChapterConstants.kidsContentRoles.contains(role);
  }

  /// Check if user can create chat channels (strictly admin-only)
  bool canCreateChannels() {
    return canAccessAdmin();
  }

  /// Check if user can access and manage Private Prayer Rooms
  /// (Admin, Super Admin, BOD, Trustees, Directors, Chapter Leaders).
  bool canAccessPrivatePrayerRoom() {
    if (canAccessAdmin() || isSuperAdmin()) return true;
    final raw = (getCurrentUserRole() ?? '').toLowerCase();
    final normalized = _normalizeRole(raw) ?? raw;
    const privatePrayerRoles = {
      'admin',
      'super_admin',
      'bod',
      'trustee',
      'coordinator',
      'chapter_leader',
      'director',
    };
    return privatePrayerRoles.contains(raw) ||
        privatePrayerRoles.contains(normalized);
  }

  /// Check if user has organization-wide leadership privilege
  /// (Admin, Super Admin, Board of Directors (BOD), Directors, Trustees).
  /// These roles have auto-access across all chapter and chat channels.
  bool hasAllChannelsLeadershipAccess() {
    if (canAccessAdmin() || isSuperAdmin()) return true;
    final role = _normalizeRole(getCurrentUserRole());
    if (role == null) return false;
    const allChannelsRoles = {
      'admin',
      'super_admin',
      'bod',
      'director',
      'trustee',
      'president',
    };
    return allChannelsRoles.contains(role);
  }

  /// Check if user can start/host an ALIVE Meet conference.
  /// Only leaders (coordinator, chapter leader, director, bod, trustee, admin, super_admin) can start a meeting.
  bool canStartConferencing() {
    if (canAccessAdmin() || isSuperAdmin()) return true;
    final role = getCurrentUserRole();
    if (role == null) return false;
    const conferenceLeaderRoles = {
      'coordinator',
      'leader',
      'director',
      'bod',
      'trustee',
      'admin',
      'super_admin',
    };
    return conferenceLeaderRoles.contains(role);
  }

  /// Check if user can access leadership features
  bool canAccessLeadership() {
    return hasRole('leader');
  }

  /// Check if user can access coordinator features
  bool canAccessCoordinator() {
    return hasRole('coordinator');
  }

  /// Check if user can manage other users
  /// Admin bypass: admins can manage everything in the app.
  /// Every granular check below keeps working for non-admins;
  /// admins return true before those checks run.
  bool canManageUsers() {
    if (hasRole('admin')) return true;
    return hasRole('leader');
  }

  /// Check if user can manage roles
  bool canManageRoles() {
    return hasRole('admin');
  }

  /// Check if user can access board documents
  bool canAccessBoardDocuments() {
    if (hasRole('admin')) return true;
    final currentRole = getCurrentUserRole();
    return currentRole == 'leader' ||
        currentRole == 'director' ||
        currentRole == 'bod' ||
        currentRole == 'trustee' ||
        _isUserBoardMember();
  }

  /// Check if user can access financial reports
  bool canAccessFinancialReports() {
    if (hasRole('admin')) return true;
    return hasRole('leader');
  }

  /// Check if user can manage donations
  bool canManageDonations() {
    if (hasRole('admin')) return true;
    return hasRole('coordinator');
  }

  /// Check if user can access user archives
  bool canAccessUserArchives() {
    if (hasRole('admin')) return true;
    return hasRole('leader');
  }

  /// Check if user can modify another user's role
  bool canModifyUserRole(String targetUserRole) {
    final currentRole = getCurrentUserRole()?.toLowerCase().trim();
    if (currentRole == null) return false;
    final target = targetUserRole.toLowerCase().trim();

    if (currentRole == 'super_admin') {
      return true;
    }

    // Admins can modify anyone except super_admins
    if (currentRole == 'admin') {
      return target != 'super_admin';
    }

    // Leaders can modify coordinators and members, but not other leaders or admins
    if (currentRole == 'leader') {
      return target == 'coordinator' || target == 'member';
    }

    // Coordinators and members cannot modify roles
    return false;
  }

  /// Check if user can assign a specific role
  bool canAssignRole(String roleToAssign) {
    final currentRole = getCurrentUserRole()?.toLowerCase().trim();
    if (currentRole == null) return false;
    final target = roleToAssign.toLowerCase().trim();

    if (currentRole == 'super_admin') {
      return true;
    }

    // Admins can assign any role except super_admin
    if (currentRole == 'admin') {
      return target != 'super_admin';
    }

    // Leaders can assign coordinator and member roles
    if (currentRole == 'leader') {
      return target == 'coordinator' || target == 'member';
    }

    // Others cannot assign roles
    return false;
  }

  /// Check if user is an approved, non-archived board member (BOD/Trustee/Director/Admin)
  bool _isUserBoardMember() {
    final profile = _getCachedUserProfile();
    if (profile == null || profile.isArchived) return false;
    final effectiveRole = getCurrentUserRole()?.toLowerCase().trim();
    if (effectiveRole == null) return false;

    return effectiveRole == 'leader' ||
        effectiveRole == 'director' ||
        effectiveRole == 'bod' ||
        effectiveRole == 'trustee' ||
        effectiveRole == 'admin' ||
        effectiveRole == 'super_admin';
  }

  /// Check if user is archived
  bool isUserArchived() {
    final profile = _getCachedUserProfile();
    return profile?.isArchived ?? false;
  }

  /// Check if user is a new convert
  bool isNewConvert() {
    final profile = _getCachedUserProfile();
    return profile?.isNewConvert ?? false;
  }

  /// Check if user can create content (missions, events, announcements)
  /// Admin bypass: admins can add/edit everywhere.
  /// Keep the granular checks for non-admins; admins return true early.
  bool canPostHealth() {
    if (hasRole('admin')) return true;
    final currentRole = getCurrentUserRole();
    if (currentRole == null) return false;
    const allowed = [
      'admin',
      'super_admin',
      'content_manager',
      'leader',
      'director',
      'president',
      'bod',
      'trustee',
      'dietist',
    ];
    return allowed.contains(currentRole);
  }

  bool canCreateContent() {
    if (hasRole('admin')) return true;
    final currentRole = getCurrentUserRole();
    if (currentRole == null) return false;

    // Only executives can create content: admin, content_manager, super_admin, directors, president
    const executiveRoles = [
      'admin',
      'super_admin',
      'content_manager',
      'director',
      'president'
    ];

    return executiveRoles.contains(currentRole);
  }

  /// Check if user can create missions
  bool canCreateMissions() {
    return canCreateContent();
  }

  /// Check if user can create events
  bool canCreateEvents() {
    return canCreateContent();
  }

  /// Check if user can create announcements
  bool canCreateAnnouncements() {
    return canCreateContent();
  }

  /// Check if user can access role-gated features
  bool canAccessRoleGatedFeatures() {
    final currentRole = getCurrentUserRole();
    // Administrators, super admins, directors, BOD, coordinators, and staff
    // are always considered approved — they manage approvals for everyone else,
    // so they must never be blocked by their own gate.
    if (currentRole == 'admin' ||
        currentRole == 'super_admin' ||
        currentRole == 'staff' ||
        currentRole == 'director' ||
        currentRole == 'bod' ||
        currentRole == 'coordinator' ||
        canAccessAdmin() ||
        isSuperAdmin()) {
      return true;
    }
    // For all other roles the Appwrite profile approval flag governs access.
    final profile = _getCachedUserProfile();
    return (profile?.isApproved ?? false) && !isUserArchived();
  }

  /// Get user's chapter ID
  String? getUserChapterId() {
    final profile = _getCachedUserProfile();
    return profile?.chapterId;
  }

  /// Get accessible routes for current user
  List<String> getAccessibleRoutes() {
    final currentRole = getCurrentUserRole();
    if (currentRole == null) return [];

    // Check if user is approved for role-gated features
    if (!canAccessRoleGatedFeatures()) {
      // Return only basic routes for unapproved users
      return [
        '/home',
        '/profile',
        '/about',
      ];
    }

    final routes = <String>[
      '/home',
      '/study',
      '/daily',
      '/prayer',
      '/profile',
      '/health',
      '/missions',
      '/bible-game',
      '/chat',
      '/events',
      '/testimonies',
      '/library',
      '/books-tracts',
      '/tracts',
    ];

    if (canCreateContent()) {
      routes.add('/content-management');
    }

    // Add role-specific routes
    if (hasRole('coordinator')) {
      routes.addAll([
        '/donations',
        '/reports',
      ]);
    }

    if (hasRole('leader')) {
      routes.addAll([
        '/user-management',
        '/financial-reports',
        '/board-documents',
        '/user-archive',
      ]);
    }

    if (hasRole('admin')) {
      routes.addAll([
        '/admin',
        '/role-management',
        '/system-settings',
        '/admin-approval',
      ]);
    }

    return routes;
  }

  /// Check if user can access a specific route
  bool canAccessRoute(String route) {
    return getAccessibleRoutes().contains(route);
  }

  /// Get user's permission level for content access
  String getContentAccessLevel() {
    final currentRole = getCurrentUserRole();

    switch (currentRole) {
      case 'admin':
        return 'admin_only';
      case 'leader':
        return 'trustees_only';
      case 'coordinator':
        return 'board_only';
      default:
        return 'public';
    }
  }

  /// Log access attempt for audit purposes
  void logAccessAttempt(String resource, bool granted) {
    final currentRole = getCurrentUserRole();
    final userId = _authService.currentUser?.uid;
    final profile = _getCachedUserProfile();

    _logger.info(
        'Access attempt: User($userId) Role($currentRole) Resource($resource) Granted($granted)');

    _storeAccessLog(userId, currentRole, resource, granted, profile?.fullName);
  }

  /// Store access log in database
  Future<void> _storeAccessLog(String? userId, String? role, String resource,
      bool granted, String? userName) async {
    if (userId == null) return;

    try {
      _logger.info(
        'Access log pending Appwrite audit collection: '
        'user=$userId name=${userName ?? 'Unknown'} role=${role ?? 'unknown'} '
        'resource=$resource granted=$granted',
      );
    } catch (e) {
      _logger.error('Failed to store access log: $e');
    }
  }

  /// Clear cached user profile (call when user profile is updated)
  void clearCache() {
    _cachedUserProfile = null;
    _cacheTimestamp = null;
    _refreshInFlight = null;
    _offlineUserId = null;
    _offlineUserEmail = null;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_persistedProfileCacheKey);
      } catch (_) {}
    }());
  }

  /// Force refresh the user profile cache
  /// Call this when you need immediate fresh data (e.g., after admin approval)
  Future<UserProfile?> forceRefreshCache() async {
    final prevOfflineId = _offlineUserId;
    final prevOfflineEmail = _offlineUserEmail;
    _cachedUserProfile = null;
    _cacheTimestamp = null;
    _refreshInFlight = null;
    _cachedUserProfile = await _authService.getCurrentUserProfile();
    if (_cachedUserProfile != null) {
      _cacheTimestamp = DateTime.now();
      _offlineUserId = _cachedUserProfile!.id;
      _offlineUserEmail = _cachedUserProfile!.email;
      unawaited(_persistProfileCache(_cachedUserProfile!));
    } else if (prevOfflineId != null) {
      await restoreCachedProfileForUser(prevOfflineId, email: prevOfflineEmail);
    }
    return _cachedUserProfile;
  }

  /// Synchronously read the cached approval status (`pending`/`approved`/`rejected`).
  /// Returns null when no profile is cached yet — callers should treat null as
  /// "unknown, still loading" rather than as pending.
  String? getCachedApprovalStatus() => _cachedUserProfile?.approvalStatus;

  /// Synchronously check the cached approval flag. Null-safe: returns false
  /// when no profile is cached yet.
  bool isCachedUserApproved() => _cachedUserProfile?.isApproved ?? false;

  /// Async: fetch the fresh profile then return its approval status.
  Future<String?> getUserApprovalStatus() async {
    final profile = await getCurrentUserProfile();
    return profile?.approvalStatus;
  }

  /// Async: fetch the fresh profile then return whether the user is approved.
  Future<bool> isUserApproved() async {
    final profile = await getCurrentUserProfile();
    return profile?.isApproved ?? false;
  }

  /// Validate access and throw exception if denied
  void requireRole(String requiredRole, {String? resource}) {
    if (!hasRole(requiredRole)) {
      final currentRole = getCurrentUserRole();
      logAccessAttempt(resource ?? 'unknown', false);
      throw UnauthorizedAccessException(
          'Access denied. Required role: $requiredRole, Current role: $currentRole');
    }

    logAccessAttempt(resource ?? 'unknown', true);
  }
}

/// Exception thrown when user lacks required permissions
class UnauthorizedAccessException implements Exception {
  final String message;

  const UnauthorizedAccessException(this.message);

  @override
  String toString() => 'UnauthorizedAccessException: $message';
}
