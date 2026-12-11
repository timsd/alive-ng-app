import 'dart:async';
import 'dart:convert';
import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart' as models;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';
import '../models/app_models.dart';
import '../models/leadership_models.dart' show RoleHistoryRecord;
import '../utils/appwrite_upsert_helper.dart';
import 'auth_service.dart';
import 'channel_membership_sync_service.dart';
import 'chapter_service.dart';
import 'role_access_service.dart';

final appwriteProfileServiceProvider = Provider<AppwriteProfileService>((ref) {
  return AppwriteProfileService.instance;
});

class AppwriteProfileService {
  static final AppwriteProfileService _instance = AppwriteProfileService._internal();
  static AppwriteProfileService get instance => _instance;
  factory AppwriteProfileService() => _instance;

  late final TablesDB _tables;
  final StreamController<UserProfile> _userProfileUpdatedController =
      StreamController<UserProfile>.broadcast();

  /// Real-time stream of user profile & role modifications across the organization.
  Stream<UserProfile> get onUserProfileUpdated =>
      _userProfileUpdatedController.stream;

  RealtimeSubscription? _usersSubscription;
  String? _subscribedUserId;

  AppwriteProfileService._internal() {
    _tables = TablesDB(appwriteClient);
  }

  /// Initialize realtime listener for the specified authenticated user.
  void initRealtimeForUser(String userId) {
    if (userId.trim().isEmpty) return;
    if (_subscribedUserId == userId && _usersSubscription != null) return;
    stopRealtime();
    _subscribedUserId = userId;
    _initRealtime(userId);
  }

  void _initRealtime(String userId) {
    try {
      final dbId = AppwriteBackendConfig.databaseId;
      final usersTable = AppwriteBackendConfig.usersCollectionId;
      _usersSubscription = appwriteRealtime.subscribe([
        'tablesdb.$dbId.tables.$usersTable.rows.$userId',
      ]);
      _usersSubscription?.stream.listen(
        (event) {
          try {
            if (event.events.any((e) => e.contains('.update') || e.contains('.create'))) {
              final data = Map<String, dynamic>.from(event.payload);
              data[r'$tableId'] ??= data[r'$collectionId'] ?? usersTable;
              data[r'$databaseId'] ??= dbId;
              final userDoc = models.Row.fromMap(data);
              final updatedProfile = userProfileFromDocument(
                userDoc,
                fallbackEmail: (userDoc.data['email'] ?? '').toString(),
                fallbackFullName: (userDoc.data['fullName'] ?? userDoc.data['full_name'])?.toString(),
              );
              if (!_userProfileUpdatedController.isClosed) {
                _userProfileUpdatedController.add(updatedProfile);
              }

              // Update role cache immediately
              RoleAccessService.instance.notifyRoleChanged(updatedProfile);
            }
          } catch (e) {
            debugPrint('[AppwriteProfileService] Realtime sync notice: $e');
          }
        },
        onError: (err) {
          debugPrint('[AppwriteProfileService] Realtime subscription notice: $err');
          final errStr = err.toString().toLowerCase();
          if (errStr.contains('1008') ||
              errStr.contains('policy violation') ||
              errStr.contains('unauthorized')) {
            // Avoid reconnection storm on permissions/policy rejection
            stopRealtime();
          }
        },
        cancelOnError: false,
      );
    } catch (e) {
      debugPrint('[AppwriteProfileService] Realtime subscription init error: $e');
    }
  }

  /// Closes any active realtime subscription cleanly.
  void stopRealtime() {
    try {
      _usersSubscription?.close();
    } catch (_) {}
    _usersSubscription = null;
    _subscribedUserId = null;
  }

  Future<models.Row?> getUserProfile(
    String userId, {
    bool createIfMissing = true,
  }) async {
    try {
      return await _tables.getRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        rowId: userId,
      );
    } on AppwriteException catch (e) {
      if (e.code == 404) {
        if (!createIfMissing) return null;
        final currentAuthUser = AuthService.instance.currentUser;
        if (currentAuthUser != null && currentAuthUser.uid == userId) {
          try {
            final now = DateTime.now().toUtc().toIso8601String();
            final rawName = currentAuthUser.displayName?.trim();
            final name = (rawName != null && rawName.isNotEmpty)
                ? rawName
                : currentAuthUser.email.split('@').first;
            return await _tables.createRow(
              databaseId: AppwriteBackendConfig.databaseId,
              tableId: AppwriteBackendConfig.usersCollectionId,
              rowId: userId,
              data: {
                'email': currentAuthUser.email,
                'fullName': name,
                'full_name': name,
                'role': 'member',
                'is_approved': true,
                'approval_status': 'approved',
                'created_at': now,
                'updated_at': now,
              },
            );
          } catch (_) {}
        }
        return null;
      }
      debugPrint('Appwrite profile load error: $e');
      return null;
    } catch (e) {
      debugPrint('General profile load error: $e');
      return null;
    }
  }

  Future<UserProfile?> getUserProfileModel(String userId) async {
    final document = await getUserProfile(userId);
    if (document == null) return null;
    return userProfileFromDocument(
      document,
      fallbackEmail: (document.data['email'] ?? '').toString(),
      fallbackFullName:
          (document.data['fullName'] ?? document.data['full_name'])?.toString(),
    );
  }

  Future<List<UserProfile>> getAllUsers() async {
    final response = await _tables.listRows(
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      queries: [
        Query.limit(500),
      ],
    );

    return response.rows.map((document) {
      return userProfileFromDocument(
        document,
        fallbackEmail: (document.data['email'] ?? '').toString(),
        fallbackFullName:
            (document.data['fullName'] ?? document.data['full_name'])
                ?.toString(),
      );
    }).toList();
  }

  Future<void> updateUserRole(String userId, String newRole) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final data = {
      'role': newRole,
      'updated_at': now,
    };
    await AppwriteUpsertHelper.updateOrCreateRow(
      _tables,
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      rowId: userId,
      data: data,
      createData: {
        ...data,
        'created_at': now,
      },
    );

    // Proactively fetch updated user profile and broadcast for zero-latency local updates
    try {
      final updated = await getUserProfileModel(userId);
      if (updated != null) {
        if (!_userProfileUpdatedController.isClosed) {
          _userProfileUpdatedController.add(updated);
        }
        final currentAuthUser = AuthService.instance.currentUser;
        if (currentAuthUser != null && updated.id == currentAuthUser.uid) {
          RoleAccessService.instance.notifyRoleChanged(updated);
        }
        // Sync channel memberships across general, coordinators, bod, leadership
        await ChannelMembershipSyncService.instance.syncUserChannels(updated);
      }
    } catch (_) {}
  }

  /// Atomically approve a member and activate their chapter membership.
  Future<void> approveUserAndChapter({
    required String userId,
    required String approverUserId,
    String? targetRole,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final updateData = <String, dynamic>{
      'is_approved': true,
      'approval_status': 'approved',
      'is_chapter_verified': true,
      'chapter_approval_status': 'approved',
      'approved_by': approverUserId,
      'approved_at': now,
      'updated_at': now,
    };
    if (targetRole != null && targetRole.trim().isNotEmpty) {
      updateData['role'] = targetRole.trim();
    }

    await AppwriteUpsertHelper.updateOrCreateRow(
      _tables,
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      rowId: userId,
      data: updateData,
      createData: {
        ...updateData,
        'created_at': now,
      },
    );

    final updated = await getUserProfileModel(userId);
    if (updated != null) {
      if (!_userProfileUpdatedController.isClosed) {
        _userProfileUpdatedController.add(updated);
      }
      final currentAuthUser = AuthService.instance.currentUser;
      if (currentAuthUser != null && updated.id == currentAuthUser.uid) {
        RoleAccessService.instance.notifyRoleChanged(updated);
      }

      // Activate chapter membership in chapter_members table
      final chapterIdOrName = updated.chapterId ?? updated.localChapter;
      if (chapterIdOrName != null && chapterIdOrName.trim().isNotEmpty) {
        try {
          final chapterService = ChapterService();
          await chapterService.activateMemberByUserId(
            userId: userId,
            chapterIdentifier: chapterIdOrName.trim(),
          );
        } catch (_) {}
      }

      // Sync chat channels across general, chapter, leadership
      await ChannelMembershipSyncService.instance.syncUserChannels(updated);
    }
  }

  /// Reject a member and deactivate/remove their chapter membership.
  Future<void> rejectUserAndChapter({
    required String userId,
    required String approverUserId,
    required String reason,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final updateData = <String, dynamic>{
      'is_approved': false,
      'approval_status': 'rejected',
      'is_chapter_verified': false,
      'chapter_approval_status': 'rejected',
      'rejection_reason': reason.trim(),
      'approved_by': approverUserId,
      'approved_at': now,
      'updated_at': now,
    };

    await AppwriteUpsertHelper.updateOrCreateRow(
      _tables,
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      rowId: userId,
      data: updateData,
      createData: {
        ...updateData,
        'created_at': now,
      },
    );

    final updated = await getUserProfileModel(userId);
    if (updated != null) {
      if (!_userProfileUpdatedController.isClosed) {
        _userProfileUpdatedController.add(updated);
      }
      final currentAuthUser = AuthService.instance.currentUser;
      if (currentAuthUser != null && updated.id == currentAuthUser.uid) {
        RoleAccessService.instance.notifyRoleChanged(updated);
      }

      // Deactivate chapter membership
      final chapterIdOrName = updated.chapterId ?? updated.localChapter;
      if (chapterIdOrName != null && chapterIdOrName.trim().isNotEmpty) {
        try {
          final chapterService = ChapterService();
          await chapterService.deactivateMemberByUserId(
            userId: userId,
            chapterIdentifier: chapterIdOrName.trim(),
          );
        } catch (_) {}
      }

      await ChannelMembershipSyncService.instance.syncUserChannels(updated);
    }
  }

  Future<void> archiveUser(String userId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final data = {
      'is_archived': true,
      'updated_at': now,
    };
    await AppwriteUpsertHelper.updateOrCreateRow(
      _tables,
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      rowId: userId,
      data: data,
      createData: {
        ...data,
        'created_at': now,
      },
    );
  }

  Future<void> deleteUserProfile(String userId) async {
    try {
      await _tables.deleteRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        rowId: userId,
      );
    } catch (_) {
      await archiveUser(userId);
    }
  }

  Future<void> archiveLeadershipRole(RoleHistoryRecord record) async {
    await _tables.createRow(
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.leadershipHistoryCollectionId,
      rowId: record.id,
      data: record.toJson()..remove('id'),
    );
  }

  Future<List<RoleHistoryRecord>> getLeadershipHistory(String userId) async {
    final response = await _tables.listRows(
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.leadershipHistoryCollectionId,
      queries: [
        Query.equal('user_id', userId),
        Query.limit(100),
      ],
    );

    final records = response.rows.map((document) {
      return RoleHistoryRecord.fromJson({
        'id': document.$id,
        ...document.data,
      });
    }).toList();
    records.sort((a, b) => b.endDate.compareTo(a.endDate));
    return records;
  }

  Future<models.Row> ensureUserProfile({
    required String userId,
    required String email,
    required String fullName,
    String role = 'member',
    Map<String, dynamic>? profileData,
  }) async {
    // Do NOT auto-create a bare row inside getUserProfile before we have a
    // chance to persist registration profileData (phone, chapter, etc.).
    final existing = await getUserProfile(userId, createIfMissing: false);
    if (existing != null) {
      final existingName = (existing.data['full_name'] ??
              existing.data['fullName'] ??
              '')
          .toString()
          .trim();
      final incomingName = fullName.trim();
      final needsNameBackfill = existingName.isEmpty && incomingName.isNotEmpty;
      final hasExtraProfileData =
          profileData != null && profileData.isNotEmpty;
      if (needsNameBackfill || hasExtraProfileData) {
        try {
          return await updateUserProfile(
            userId: userId,
            fullName: needsNameBackfill ? incomingName : null,
            profileData: profileData,
          );
        } catch (e) {
          debugPrint('ensureUserProfile merge note: $e');
        }
      }
      return existing;
    }

    final resolvedRole = (profileData != null && profileData['role'] != null)
        ? profileData['role'].toString()
        : role;

    return createUserProfile(
      userId: userId,
      email: email,
      fullName: fullName,
      role: resolvedRole,
      profileData: profileData,
    );
  }

  Future<models.Row> createUserProfile({
    required String userId,
    required String email,
    required String fullName,
    String role = 'member',
    Map<String, dynamic>? profileData,
  }) {
    return _tables.createRow(
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: AppwriteBackendConfig.usersCollectionId,
      rowId: userId,
      data: _buildProfileData(
        email: email,
        fullName: fullName,
        role: role,
        profileData: profileData,
        includeDefaults: true,
      ),
    );
  }

  Future<models.Row> updateUserProfile({
    required String userId,
    String? email,
    String? fullName,
    String? role,
    Map<String, dynamic>? profileData,
  }) async {
    final normalizedProfileData = profileData != null
        ? Map<String, dynamic>.from(profileData)
        : <String, dynamic>{};

    // Keep avatar_url and photo_url synchronized whenever either is updated.
    if (normalizedProfileData.containsKey('avatar_url') ||
        normalizedProfileData.containsKey('photo_url')) {
      final rawAvatar =
          (normalizedProfileData['avatar_url'] ?? normalizedProfileData['photo_url'] ?? '')
              .toString()
              .trim();
      normalizedProfileData['avatar_url'] = rawAvatar;
      normalizedProfileData['photo_url'] = rawAvatar;

      // Best-effort sync to Appwrite Account prefs ONLY when editing the signed-in user's own profile.
      if (AuthService.instance.currentUser?.uid == userId) {
        try {
          final account = Account(appwriteClient);
          final existingPrefs = await account.getPrefs();
          await account.updatePrefs(prefs: {
            ...existingPrefs.data,
            'avatar_url': rawAvatar,
            'photo_url': rawAvatar,
          });
          // Refresh local auth user so prefs take effect in memory immediately
          await AuthService.instance.getCurrentUser();
        } catch (e) {
          debugPrint('Account prefs avatar sync note: $e');
        }
      }
    }

    // Keep Appwrite Auth account name in sync whenever the signed-in user updates their name.
    final resolvedIncomingName = (fullName ??
            normalizedProfileData['full_name'] ??
            normalizedProfileData['fullName'] ??
            '')
        .toString()
        .trim();
    if (resolvedIncomingName.isNotEmpty &&
        AuthService.instance.currentUser?.uid == userId) {
      try {
        await Account(appwriteClient).updateName(name: resolvedIncomingName);
      } catch (e) {
        debugPrint('Account name sync note: $e');
      }
    }

    final data = _buildProfileData(
      email: email,
      fullName: fullName,
      role: role,
      profileData: normalizedProfileData,
      includeDefaults: false,
    );

    // Preserve existing additional_profile keys during partial updates so saving
    // one field (e.g. bio or skills) never wipes sibling additional_profile data.
    if (data['additional_profile'] is String) {
      try {
        final currentRow =
            await getUserProfile(userId, createIfMissing: false);
        final rawExistingAdd = currentRow?.data['additional_profile'];
        Map<String, dynamic> existingAddMap = {};
        if (rawExistingAdd is Map<String, dynamic>) {
          existingAddMap = Map<String, dynamic>.from(rawExistingAdd);
        } else if (rawExistingAdd is String &&
            rawExistingAdd.trim().isNotEmpty) {
          final dec = jsonDecode(rawExistingAdd);
          if (dec is Map<String, dynamic>) existingAddMap = dec;
        }
        final incomingAdd = jsonDecode(data['additional_profile'] as String);
        if (incomingAdd is Map<String, dynamic> && existingAddMap.isNotEmpty) {
          data['additional_profile'] = jsonEncode({
            ...existingAddMap,
            ...incomingAdd,
          });
        }
      } catch (_) {}
    }

    try {
      return await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        rowId: userId,
        data: data,
      );
    } on AppwriteException catch (e) {
      if (e.code == 404) {
        return await createUserProfile(
          userId: userId,
          email: email ?? (normalizedProfileData['email'] ?? '').toString(),
          fullName: fullName ??
              (normalizedProfileData['fullName'] ??
                      normalizedProfileData['full_name'] ??
                      'Member')
                  .toString(),
          role: role ?? (normalizedProfileData['role'] ?? 'member').toString(),
          profileData: normalizedProfileData,
        );
      }
      rethrow;
    }
  }

  UserProfile userProfileFromDocument(
    models.Row document, {
    required String fallbackEmail,
    String? fallbackFullName,
    bool? isEmailVerified,
    bool? isAnonymous,
    String? photoUrl,
  }) {
    final data = document.data;

    Map<String, dynamic>? additionalProfile;
    final rawAdditional = data['additional_profile'];
    if (rawAdditional is Map<String, dynamic>) {
      additionalProfile = rawAdditional;
    } else if (rawAdditional is String && rawAdditional.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAdditional);
        if (decoded is Map<String, dynamic>) {
          additionalProfile = decoded;
        }
      } catch (_) {}
    }

    final resolvedAvatar = _stringValue(data, 'avatar_url') ??
        _stringValue(data, 'photo_url') ??
        (additionalProfile != null
            ? (_stringValue(additionalProfile, 'avatar_url') ??
                _stringValue(additionalProfile, 'photo_url'))
            : null) ??
        (photoUrl != null && photoUrl.trim().isNotEmpty ? photoUrl.trim() : null);

    return UserProfile(
      id: document.$id,
      email: _stringValue(data, 'email') ?? fallbackEmail,
      fullName: _stringValue(data, 'fullName') ??
          _stringValue(data, 'full_name') ??
          fallbackFullName,
      avatarUrl: resolvedAvatar,
      photoUrl: _stringValue(data, 'photo_url') ?? resolvedAvatar,
      isEmailVerified: _boolValue(data, 'is_email_verified') ?? isEmailVerified,
      isAnonymous: _boolValue(data, 'is_anonymous') ?? isAnonymous,
      provider: _stringValue(data, 'provider') ?? 'appwrite',
      dateOfBirth: _calendarDateValue(data, 'date_of_birth'),
      phoneNumber: _stringValue(data, 'phone_number'),
      address: _stringValue(data, 'address'),
      bio: _stringValue(data, 'bio') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'bio') : null),
      chapterId: _stringValue(data, 'chapter_id'),
      maritalStatus: _stringValue(data, 'marital_status') ?? 'single',
      role: _stringValue(data, 'role') ?? 'member',
      isArchived: _boolValue(data, 'is_archived') ?? false,
      isNewConvert: _boolValue(data, 'is_new_convert') ?? false,
      convertDate: _dateValue(data, 'convert_date'),
      isApproved: _boolValue(data, 'is_approved') ?? true,
      approvedBy: _stringValue(data, 'approved_by'),
      approvedAt: _dateValue(data, 'approved_at'),
      approvalStatus: _stringValue(data, 'approval_status') ?? 'approved',
      rejectionReason: _stringValue(data, 'rejection_reason') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'rejection_reason') : null),
      requestedRole: _stringValue(data, 'requested_role') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'requested_role') : null),
      location: _stringValue(data, 'location'),
      localChurch: _stringValue(data, 'local_church'),
      occupation: _stringValue(data, 'occupation'),
      skills: _stringValue(data, 'skills') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'skills') : null),
      // work_contact / home_contact removed -- see UserProfile.fromJson.
      generalInfo: _stringValue(data, 'general_info') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'general_info') : null),
      localChapter: _stringValue(data, 'local_chapter') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'to_join_chapter') : null),
      isChapterVerified: _boolValue(data, 'is_chapter_verified') ?? false,
      isChurchVerified: _boolValue(data, 'is_church_verified') ?? false,
      commitmentType: _stringValue(data, 'commitment_type'),
      financialCommitment: _doubleValue(data, 'financial_commitment'),
      availabilityCommitment: _stringValue(data, 'availability_commitment') ??
          (additionalProfile != null ? _stringValue(additionalProfile, 'availability_commitment') : null),
      commitmentDetails: _mapValue(data, 'commitment_details') ??
          (data['commitment_details'] is String
              ? () {
                  try {
                    final d = jsonDecode(data['commitment_details']);
                    return d is Map<String, dynamic> ? d : null;
                  } catch (_) {
                    return null;
                  }
                }()
              : null) ??
          const <String, dynamic>{},
      totalReadingTime: _intValue(data, 'total_reading_time'),
      chaptersRead: _intValue(data, 'chapters_read'),
      versesRead: _intValue(data, 'verses_read'),
      prayersOffered: _intValue(data, 'prayers_offered'),
      studySessionsCompleted: _intValue(data, 'study_sessions_completed'),
      statsStartDate: _dateValue(data, 'stats_start_date'),
      createdAt:
          _dateValue(data, 'created_at') ?? DateTime.parse(document.$createdAt),
      updatedAt:
          _dateValue(data, 'updated_at') ?? DateTime.parse(document.$updatedAt),
    );
  }

  static const Set<String> _allowedUserAttributes = {
    'email',
    'fullName',
    'full_name',
    'avatar_url',
    'photo_url',
    'is_email_verified',
    'is_anonymous',
    'provider',
    'date_of_birth',
    'phone_number',
    'address',
    'chapter_id',
    'role',
    'is_archived',
    'is_new_convert',
    'convert_date',
    'is_approved',
    'approved_by',
    'approved_at',
    'approval_status',
    'location',
    'local_church',
    'occupation',
    'local_chapter',
    'rejection_reason',
    'requested_role',
    'is_chapter_verified',
    'is_church_verified',
    'commitment_type',
    'financial_commitment',
    'commitment_details',
    'total_reading_time',
    'chapters_read',
    'verses_read',
    'prayers_offered',
    'study_sessions_completed',
    'session_count',
    'total_study_time',
    'total_app_time',
    'last_chapter_read',
    'last_verse_read',
    'last_prayer_type',
    'last_reading_date',
    'last_prayer_date',
    'last_study_date',
    'last_session_start',
    'last_activity',
    'stats_start_date',
    'is_online',
    'last_seen',
    'created_at',
    'updated_at',
    'last_study_session_type',
    'additional_profile',
    'marital_status',
  };

  Map<String, dynamic> userProfileToAppwriteData(UserProfile profile) {
    final profileData = Map<String, dynamic>.from(profile.toJson());
    // Strip out client-only and document ID properties
    profileData.remove('id');
    profileData.remove('\$id');
    profileData.remove('\$createdAt');
    profileData.remove('\$updatedAt');
    profileData.remove('\$permissions');
    profileData.remove('\$databaseId');
    profileData.remove('\$collectionId');

    // Keep avatar_url + photo_url in sync, and only wipe if explicitly cleared to empty string.
    final String? resolvedPhoto =
        (profile.avatarUrl != null && profile.avatarUrl!.trim().isNotEmpty)
            ? profile.avatarUrl!.trim()
            : ((profile.photoUrl != null && profile.photoUrl!.trim().isNotEmpty)
                ? profile.photoUrl!.trim()
                : (profile.avatarUrl == '' || profile.photoUrl == '' ? '' : null));
    if (resolvedPhoto != null) {
      profileData['avatar_url'] = resolvedPhoto;
      profileData['photo_url'] = resolvedPhoto;
    } else {
      profileData.remove('avatar_url');
      profileData.remove('photo_url');
    }
    return _buildProfileData(
      email: profile.email,
      fullName: profile.fullName,
      role: profile.role,
      profileData: profileData,
      includeDefaults: false,
    );
  }

  Map<String, dynamic> _buildProfileData({
    String? email,
    String? fullName,
    String? role,
    Map<String, dynamic>? profileData,
    required bool includeDefaults,
  }) {
    final data = <String, dynamic>{};
    final isSuper =
        email != null && AppwriteBackendConfig.isSuperAdminEmail(email);
    if (includeDefaults) {
      data['role'] = isSuper ? 'admin' : (role ?? 'member');
      data['provider'] = 'appwrite';
      data['is_approved'] = true;
      data['approval_status'] = 'approved';
      data['created_at'] = DateTime.now().toIso8601String();
      data['updated_at'] = DateTime.now().toIso8601String();
    }

    void put(String key, dynamic value) {
      if (value != null) data[key] = value;
    }

    put('email', email);
    put('fullName', fullName);
    put('full_name', fullName);
    put('role', isSuper ? 'admin' : role);
    if (isSuper) {
      put('approval_status', 'approved');
      put('is_approved', true);
    }

    final extraFields = <String, dynamic>{};

    if (profileData != null) {
      // Existing additional_profile handling
      Map<String, dynamic> existingAdditional = {};
      final rawAdditional = profileData['additional_profile'];
      if (rawAdditional is Map<String, dynamic>) {
        existingAdditional.addAll(rawAdditional);
      } else if (rawAdditional is String && rawAdditional.trim().isNotEmpty) {
        try {
          final dec = jsonDecode(rawAdditional);
          if (dec is Map<String, dynamic>) existingAdditional.addAll(dec);
        } catch (_) {}
      }

      for (final entry in profileData.entries) {
        final k = entry.key;
        final v = entry.value;

        // Never pass document IDs or system fields as document attributes
        if (k == 'id' || k == '\$id' || k.startsWith('\$')) continue;

        if (_allowedUserAttributes.contains(k)) {
          if (k == 'commitment_details' && v is Map) {
            put(k, jsonEncode(v));
          } else {
            put(k, v);
          }
        } else if (v != null) {
          extraFields[k] = v;
        }
      }

      if (profileData['fullName'] == null && profileData['full_name'] != null) {
        put('fullName', profileData['full_name']);
      }
      if (profileData['full_name'] == null && profileData['fullName'] != null) {
        put('full_name', profileData['fullName']);
      }

      if (extraFields.isNotEmpty || existingAdditional.isNotEmpty) {
        final merged = {...existingAdditional, ...extraFields};
        data['additional_profile'] = jsonEncode(merged);
      }
    }

    data['updated_at'] = DateTime.now().toIso8601String();
    return data;
  }

  String? _stringValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is String && value.trim().isNotEmpty ? value : null;
  }

  bool? _boolValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is bool ? value : null;
  }

  int? _intValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is int
        ? value
        : value is num
            ? value.toInt()
            : null;
  }

  double? _doubleValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is num ? value.toDouble() : null;
  }

  Map<String, dynamic>? _mapValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is Map<String, dynamic> ? value : null;
  }

  DateTime? _dateValue(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is String ? DateTime.tryParse(value) : null;
  }

  /// Parses date-only calendar fields (like `date_of_birth`) in local time so
  /// UTC midnight shifts (e.g. `2000-05-19T23:00:00Z` in UTC+1) restore the exact day.
  DateTime? _calendarDateValue(Map<String, dynamic> data, String key) {
    final raw = data[key];
    if (raw is! String) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    return DateTime(local.year, local.month, local.day);
  }
}
