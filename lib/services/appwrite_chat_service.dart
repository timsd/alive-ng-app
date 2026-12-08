import 'dart:async';
import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart' as models;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';
import '../models/chat_models.dart';
import '../utils/app_exception.dart';
import '../utils/logger.dart';
import 'auth_service.dart';
import 'role_access_service.dart';
import 'org_structure_service.dart';
import 'channel_membership_sync_service.dart';

class AppwriteChatService extends ChangeNotifier {
  AppwriteChatService() {
    _tables = TablesDB(appwriteClient);
    _realtime = Realtime(appwriteClient);
  }

  late final TablesDB _tables;
  late final Realtime _realtime;
  RealtimeSubscription? _subscription;
  final Logger _logger = Logger('AppwriteChatService');
  final List<models.Document> _messageDocuments = [];

  List<models.Document> get messages => List.unmodifiable(_messageDocuments);

  static const String databaseId = AppwriteBackendConfig.databaseId;
  static const String channelsCollectionId =
      AppwriteBackendConfig.chatChannelsCollectionId;
  static const String messagesCollectionId =
      AppwriteBackendConfig.chatMessagesCollectionId;
  static const String messageTagsCollectionId =
      AppwriteBackendConfig.messageTagsCollectionId;

  Future<List<ChatChannel>> getUserChannels(String userId) async {
    // Admin, Super Admin, Board of Directors (BOD), Directors, and Trustees
    // have automatic organization-wide visibility across all channels,
    // except channels explicitly configured as private/secluded from leadership.
    final hasLeadershipPrivilege = RoleAccessService.instance.hasAllChannelsLeadershipAccess();

    if (hasLeadershipPrivilege) {
      try {
        final allActive = await getActiveChannels();
        return allActive.where((c) {
          if (c.excludeLeadership || c.isSecluded) {
            return c.members.contains(userId) || c.admins.contains(userId);
          }
          return true;
        }).toList();
      } catch (e) {
        _logger.warning('Leader channel access fetch note: $e');
      }
    }

    try {
      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: channelsCollectionId,
        queries: [
          Query.contains('members', [userId]),
          Query.equal('is_archived', false),
          Query.orderDesc('last_message_at'),
          Query.limit(100),
        ],
      );

      return response.rows.map(_channelFromRow).toList();
    } catch (e) {
      _logger.warning('Direct query for user channels failed, falling back to full list: $e');
      try {
        final fallback = await _tables.listRows(
          databaseId: databaseId,
          tableId: channelsCollectionId,
          queries: [Query.limit(100)],
        );
        final list = fallback.rows.map(_channelFromRow).where((c) {
          final isMember = c.members.contains(userId) || c.admins.contains(userId);
          return isMember && !c.isArchived;
        }).toList();
        return list;
      } catch (inner) {
        _logger.error('Error fetching Appwrite chat channels: $inner');
        throw DatabaseException('Unable to load conversations. Please try again.',
            originalError: inner);
      }
    }
  }

  /// Fetches all active non-archived chat channels (General, Singles, Married, BOD, custom channels)
  Future<List<ChatChannel>> getActiveChannels() async {
    try {
      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: channelsCollectionId,
        queries: [
          Query.equal('is_archived', false),
          Query.orderAsc('name'),
          Query.limit(100),
        ],
      );
      return response.rows.map(_channelFromRow).toList();
    } catch (e) {
      _logger.warning('Active channels query failed, falling back to full list: $e');
      try {
        final fallback = await _tables.listRows(
          databaseId: databaseId,
          tableId: channelsCollectionId,
          queries: [Query.limit(100)],
        );
        return fallback.rows
            .map(_channelFromRow)
            .where((c) => !c.isArchived)
            .toList();
      } catch (inner) {
        _logger.error('Error fetching all active channels: $inner');
        return [];
      }
    }
  }

  Future<List<ChatMessage>> getChannelMessages(
    String channelId, {
    int limit = 50,
    String? before,
  }) async {
    try {
      final queries = [
        Query.equal('channel_id', channelId),
        Query.orderDesc('timestamp'),
        Query.limit(limit),
      ];
      if (before != null) {
        // In DESC ordering, cursorAfter fetches older messages preceding `before`
        queries.add(Query.cursorAfter(before));
      }

      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: messagesCollectionId,
        queries: queries,
      );

      final chronologicalRows = response.rows.reversed.toList();
      _messageDocuments
        ..clear()
        ..addAll(chronologicalRows.map(_rowToDocument));
      notifyListeners();

      return chronologicalRows.map(_messageFromRow).toList();
    } catch (e) {
      _logger.error('Error loading Appwrite chat history: $e');
      throw DatabaseException('Unable to load messages. Please try again.',
          originalError: e);
    }
  }

  Future<void> loadMessageHistory(String roomId) async {
    await getChannelMessages(roomId);
  }

  models.Row _rowFromRealtimePayload(Map<String, dynamic> payload) {
    final normalized = Map<String, dynamic>.from(payload);
    normalized[r'$tableId'] ??=
        normalized[r'$collectionId'] ?? messagesCollectionId;
    normalized[r'$databaseId'] ??= databaseId;
    return models.Row.fromMap(normalized);
  }

  void subscribeToRoom(String roomId) {
    _subscription?.close();
    _logger.info('Opening Appwrite realtime channel for room: $roomId');

    _subscription = _realtime.subscribe([
      'tablesdb.$databaseId.tables.$messagesCollectionId.rows',
    ]);

    _subscription!.stream.listen(
      (event) {
        final isDelete = event.events.any((name) => name.endsWith('.delete'));
        final isCreateOrUpdate = event.events.any(
          (name) => name.endsWith('.create') || name.endsWith('.update'),
        );
        if (!isDelete && !isCreateOrUpdate) return;

        final document = _rowToDocument(_rowFromRealtimePayload(event.payload));
        final data = document.data;
        final messageRoomId = data['channel_id'] ?? data['roomId'];

        if (messageRoomId == roomId) {
          if (isDelete) {
            _messageDocuments.removeWhere((d) => d.$id == document.$id);
          } else {
            final idx = _messageDocuments.indexWhere((d) => d.$id == document.$id);
            if (idx >= 0) {
              _messageDocuments[idx] = document;
            } else {
              _messageDocuments.add(document);
            }
          }
          notifyListeners();
        }
      },
      onError: (err) {
        _logger.warning('Appwrite realtime room error: $err');
      },
      cancelOnError: false,
    );
  }

  Stream<List<ChatMessage>> subscribeToChannelMessages(String channelId) {
    final controller = StreamController<List<ChatMessage>>();
    final messages = <ChatMessage>[];

    void upsertSorted(ChatMessage msg) {
      final idx = messages.indexWhere((m) => m.id == msg.id);
      if (idx >= 0) {
        messages[idx] = msg;
      } else {
        messages.add(msg);
        messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      }
    }

    getChannelMessages(channelId).then((history) {
      if (!controller.isClosed) {
        for (final msg in history) {
          upsertSorted(msg);
        }
        controller.add(List<ChatMessage>.from(messages));
      }
    }).catchError((error) {
      if (!controller.isClosed) {
        controller.addError(error);
      }
    });

    final subscription = _realtime.subscribe([
      'tablesdb.$databaseId.tables.$messagesCollectionId.rows',
    ]);

    subscription.stream.listen(
      (event) {
        final isDelete = event.events.any((name) => name.endsWith('.delete'));
        final isCreateOrUpdate = event.events.any(
          (name) => name.endsWith('.create') || name.endsWith('.update'),
        );
        if (!isDelete && !isCreateOrUpdate) return;

        final row = _rowFromRealtimePayload(event.payload);
        final data = row.data;
        final messageRoomId = data['channel_id'] ?? data['roomId'];
        if (messageRoomId != channelId) return;

        if (isDelete) {
          messages.removeWhere((m) => m.id == row.$id);
        } else {
          upsertSorted(_messageFromRow(row));
        }
        if (!controller.isClosed) {
          controller.add(List<ChatMessage>.from(messages));
        }
      },
      onError: (err) {
        if (!controller.isClosed) {
          controller.addError(err);
        }
      },
    );

    controller.onCancel = () async {
      try {
        await subscription.close();
      } catch (_) {}
      if (!controller.isClosed) {
        await controller.close();
      }
    };

    return controller.stream;
  }

  Future<ChatMessage> sendMessage({
    required String channelId,
    required String content,
    MessageType type = MessageType.text,
    List<MessageTag> tags = const [],
    String? replyToId,
    List<String> attachments = const [],
  }) async {
    try {
      final user = AuthService.instance.currentUser;
      if (user == null) throw AuthException('User not authenticated');

      final taggedUsers = tags
          .where((tag) => tag.type == TagType.user)
          .map((tag) => tag.userId ?? tag.value)
          .toList();
      final taggedGroups = tags
          .where((tag) => tag.type != TagType.user)
          .map((tag) => tag.value)
          .toList();
      final now = DateTime.now();

      String senderAvatar = '';
      final authUser = AuthService.instance.currentUser;
      if (authUser?.photoUrl != null && authUser!.photoUrl!.trim().isNotEmpty) {
        senderAvatar = authUser.photoUrl!.trim();
      }
      if (senderAvatar.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final cached = prefs.getString('cached_avatar_url_${user.$id}');
          if (cached != null && cached.trim().isNotEmpty) {
            senderAvatar = cached.trim();
          }
        } catch (_) {}
      }
      if (senderAvatar.isEmpty) {
        try {
          final chatUser = await getChatUser(user.$id);
          if (chatUser?.avatar != null && chatUser!.avatar!.trim().isNotEmpty) {
            senderAvatar = chatUser.avatar!.trim();
          }
        } catch (_) {}
      }

      final row = await _tables.createRow(
        databaseId: databaseId,
        tableId: messagesCollectionId,
        rowId: ID.unique(),
        data: {
          'channel_id': channelId,
          'roomId': channelId,
          'sender_id': user.$id,
          'senderId': user.$id,
          'sender_name':
              user.name.isNotEmpty ? user.name : user.email.split('@').first,
          'sender_avatar': senderAvatar,
          'content': content,
          'messageText': content,
          'timestamp': now.millisecondsSinceEpoch,
          'type': type.name,
          'tagged_users': taggedUsers,
          'tagged_groups': taggedGroups,
          'reply_to_id': replyToId,
          'attachments': attachments,
          'is_edited': false,
        },
      );

      await _storeMessageTags(row.$id, tags);
      await _updateChannelLastMessage(channelId, content, user.$id);

      // If message tags a dedicated channel (like #bod, #coordinators, #field_workers, etc.)
      // and it was posted in a different channel, post an attention bridge notice into that target channel
      for (final group in taggedGroups) {
        final targetChannelId = _getChannelIdForRoleTag(group);
        if (targetChannelId != null && targetChannelId != channelId) {
          try {
            await _tables.createRow(
              databaseId: databaseId,
              tableId: messagesCollectionId,
              rowId: ID.unique(),
              data: {
                'channel_id': targetChannelId,
                'roomId': targetChannelId,
                'sender_id': user.$id,
                'senderId': user.$id,
                'sender_name': user.name.isNotEmpty
                    ? user.name
                    : user.email.split('@').first,
                'sender_avatar': senderAvatar,
                'content': '📢 [Attention #${group.toUpperCase()} from conversation]:\n"$content"',
                'messageText': '📢 [Attention #${group.toUpperCase()} from conversation]:\n"$content"',
                'timestamp': now.millisecondsSinceEpoch + 1,
                'type': MessageType.text.name,
                'tagged_users': taggedUsers,
                'tagged_groups': taggedGroups,
                'reply_to_id': null,
                'attachments': const <String>[],
                'is_edited': false,
              },
            );
            await _updateChannelLastMessage(targetChannelId, content, user.$id);
          } catch (bridgeErr) {
            _logger.warning('Could not bridge attention note to $targetChannelId: $bridgeErr');
          }
        }
      }

      return _messageFromRow(row);
    } catch (e) {
      _logger.error('Failed to send Appwrite chat message: $e');
      if (e is AuthException) rethrow;
      throw DatabaseException('Unable to send your message. Please try again.',
          originalError: e);
    }
  }

  Future<ChatMessage> sendTextMessage({
    required String roomId,
    required String senderId,
    required String text,
  }) async {
    return sendMessage(channelId: roomId, content: text);
  }

  Future<void> deleteMessage(String messageId) async {
    try {
      await _tables.deleteRow(
        databaseId: databaseId,
        tableId: messagesCollectionId,
        rowId: messageId,
      );
      _messageDocuments.removeWhere((d) => d.$id == messageId);
    } catch (e) {
      _logger.error('Failed to delete Appwrite chat message: $e');
      throw DatabaseException(
        'Unable to delete this message. Please try again.',
        originalError: e,
      );
    }
  }

  Future<ChatMessage> editMessage(String messageId, String newContent) async {
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final row = await _tables.updateRow(
        databaseId: databaseId,
        tableId: messagesCollectionId,
        rowId: messageId,
        data: {
          'content': newContent,
          'messageText': newContent,
          'is_edited': true,
          'edited_at': nowIso,
        },
      );
      final updatedDoc = _rowToDocument(row);
      final idx = _messageDocuments.indexWhere((d) => d.$id == messageId);
      if (idx >= 0) {
        _messageDocuments[idx] = updatedDoc;
      }
      return _messageFromRow(row);
    } catch (e) {
      _logger.error('Failed to edit Appwrite chat message: $e');
      throw DatabaseException(
        'Unable to update this message. Please try again.',
        originalError: e,
      );
    }
  }

  Future<ChatChannel> createChannel({
    required String name,
    required String description,
    required ChannelType type,
    required List<String> members,
    List<String> admins = const [],
    bool excludeLeadership = false,
  }) async {
    try {
      final user = AuthService.instance.currentUser;
      if (user == null) throw AuthException('User not authenticated');

      final now = DateTime.now().toIso8601String();
      final allMembers = <String>{user.uid, ...members};
      final allAdmins = <String>{user.uid, ...admins};

      // Auto-include organization leadership (Admin, Super Admin, BOD, Directors, Trustees)
      // unless this channel is explicitly secluded
      if (!excludeLeadership && type != ChannelType.direct) {
        try {
          final leadershipRows = await _tables.listRows(
            databaseId: databaseId,
            tableId: AppwriteBackendConfig.usersCollectionId,
            queries: [
              Query.equal('is_archived', false),
              Query.limit(100),
            ],
          );
          const leaderKeywords = {'admin', 'super_admin', 'bod', 'director', 'trustee', 'president'};
          for (final doc in leadershipRows.rows) {
            final role = (doc.data['role'] ?? '').toString().toLowerCase();
            final email = (doc.data['email'] ?? '').toString().toLowerCase();
            final isLeader = leaderKeywords.contains(role) ||
                role.contains('bod') ||
                role.contains('director') ||
                AppwriteBackendConfig.isSuperAdminEmail(email);
            if (isLeader) {
              allMembers.add(doc.$id);
              allAdmins.add(doc.$id);
            }
          }
        } catch (e) {
          _logger.warning('Could not auto-populate leadership members for new channel: $e');
        }
      }

      final channelSettings = <String, dynamic>{
        'exclude_leadership': excludeLeadership,
        'is_secluded': excludeLeadership,
      };

      final row = await _tables.createRow(
        databaseId: databaseId,
        tableId: channelsCollectionId,
        rowId: ID.unique(),
        data: {
          'name': name,
          'description': description,
          'type': type.name,
          'created_by': user.uid,
          'created_at': now,
          'updated_at': now,
          'is_archived': false,
          'members': allMembers.toList(),
          'admins': allAdmins.toList(),
          'last_message_at': now,
          'settings': jsonEncode(channelSettings),
        },
      );

      return _channelFromRow(row);
    } catch (e) {
      _logger.error('Error creating Appwrite chat channel: $e');
      if (e is AuthException) rethrow;
      throw DatabaseException('Unable to create channel. Please try again.',
          originalError: e);
    }
  }

  String? _getChannelIdForRoleTag(String tag) {
    final clean = tag.toLowerCase().replaceAll('#', '').replaceAll(' ', '_');
    switch (clean) {
      case 'bod':
      case 'board':
      case 'board_of_directors':
        return ChannelMembershipSyncService.channelBodId;
      case 'coordinator':
      case 'coordinators':
      case 'chap_coor':
        return ChannelMembershipSyncService.channelCoordinatorsId;
      case 'field_worker':
      case 'field_workers':
      case 'fieldwork':
        return ChannelMembershipSyncService.channelFieldWorkersId;
      case 'campus_missionary':
      case 'campus_missionaries':
      case 'campus_mission':
        return ChannelMembershipSyncService.channelCampusMissionariesId;
      case 'amtc':
      case 'amtc_team':
        return ChannelMembershipSyncService.channelAmtcId;
      case 'donor':
      case 'donors':
        return ChannelMembershipSyncService.channelDonorsId;
      default:
        return null;
    }
  }

  List<TaggedEntity>? _cachedUserEntities;
  DateTime? _cachedUserEntitiesTime;

  Future<List<TaggedEntity>> _loadAllUserEntities() async {
    final now = DateTime.now();
    if (_cachedUserEntities != null &&
        _cachedUserEntitiesTime != null &&
        now.difference(_cachedUserEntitiesTime!) < const Duration(minutes: 5)) {
      return _cachedUserEntities!;
    }

    try {
      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        queries: [
          Query.equal('is_archived', false),
          Query.limit(250),
        ],
      );

      final entities = <TaggedEntity>[];
      final seenNames = <String>{};

      // Also grab BOD and Leadership offices from OrgStructureService
      final bodOffices = await OrgStructureService.instance.getBodMembers();
      final bodHolders = bodOffices
          .where((o) => o.holderName != null && o.holderName!.isNotEmpty)
          .toList();

      for (final row in response.rows) {
        final data = row.data;
        final rawName = (data['fullName'] ??
                data['full_name'] ??
                data['name'] ??
                data['email'] ??
                'User')
            .toString()
            .trim();
        final displayName = rawName.contains('@')
            ? rawName.split('@').first
            : rawName;
        if (displayName.isEmpty) continue;

        final role = (data['role'] ?? '').toString().toLowerCase();
        final isBodUser = role == 'bod' ||
            role.contains('bod') ||
            bodHolders.any((b) =>
                b.holderUserId == row.$id ||
                (b.holderName != null &&
                    b.holderName!.toLowerCase() == displayName.toLowerCase()));

        String? subtitle;
        if (isBodUser) {
          subtitle = 'Board of Directors';
        } else if (role.contains('director')) {
          subtitle = 'Director';
        } else if (role.contains('coordinator')) {
          subtitle = 'Coordinator';
        } else if (role == 'admin' || role == 'super_admin') {
          subtitle = 'Admin';
        }

        final key = displayName.toLowerCase();
        if (seenNames.add(key)) {
          entities.add(
            TaggedEntity(
              id: row.$id,
              name: displayName,
              type: TagType.user,
              avatar: (data['avatar_url'] ?? data['photo_url']) as String?,
              subtitle: subtitle,
            ),
          );
        }
      }

      // Add any BOD members from OrgStructureService that weren't in the Appwrite rows
      for (final bod in bodHolders) {
        final name = bod.holderName!;
        final key = name.toLowerCase();
        if (seenNames.add(key)) {
          entities.insert(
            0,
            TaggedEntity(
              id: bod.holderUserId ?? 'bod_${bod.id}',
              name: name,
              type: TagType.user,
              subtitle: 'Board of Directors',
            ),
          );
        }
      }

      // Sort: BOD and Directors first, then alphabetically
      entities.sort((a, b) {
        final aIsBod = a.subtitle == 'Board of Directors';
        final bIsBod = b.subtitle == 'Board of Directors';
        if (aIsBod && !bIsBod) return -1;
        if (!aIsBod && bIsBod) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

      _cachedUserEntities = entities;
      _cachedUserEntitiesTime = now;
      return entities;
    } catch (e) {
      _logger.error('Error loading taggable entities: $e');
      return _cachedUserEntities ?? [];
    }
  }

  Future<List<TaggedEntity>> getTaggableEntities(String query,
      [TagType? tagType]) async {
    try {
      if (tagType != null && tagType != TagType.user) {
        return _getSpecialTags(query);
      }

      final allEntities = await _loadAllUserEntities();
      final q = query.trim().toLowerCase();
      if (q.isEmpty) {
        return allEntities.take(15).toList();
      }

      return allEntities.where((e) {
        return e.name.toLowerCase().contains(q) ||
            (e.subtitle != null && e.subtitle!.toLowerCase().contains(q));
      }).take(15).toList();
    } catch (e) {
      _logger.error('Error filtering taggable entities: $e');
      return [];
    }
  }

  Stream<List<ChatChannel>> subscribeToUserChannels(String userId) async* {
    yield await getUserChannels(userId);
  }

  Future<void> joinChannel(String channelId) async {
    final user = AuthService.instance.currentUser;
    if (user == null) throw AuthException('User not authenticated');
    final channel = await _getChannel(channelId);
    if (channel == null || channel.members.contains(user.$id)) return;
    await _tables.updateRow(
      databaseId: databaseId,
      tableId: channelsCollectionId,
      rowId: channelId,
      data: {
        'members': [...channel.members, user.$id]
      },
    );
  }

  Future<void> leaveChannel(String channelId) async {
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    final channel = await _getChannel(channelId);
    if (channel == null) return;
    await _tables.updateRow(
      databaseId: databaseId,
      tableId: channelsCollectionId,
      rowId: channelId,
      data: {
        'members': channel.members.where((id) => id != user.$id).toList(),
      },
    );
  }

  Future<void> addMemberToChannel(String channelId, String userId) async {
    final channel = await _getChannel(channelId);
    if (channel == null || channel.members.contains(userId)) return;
    final updatedMembers = [...channel.members, userId];
    await _tables.updateRow(
      databaseId: databaseId,
      tableId: channelsCollectionId,
      rowId: channelId,
      data: {
        'members': updatedMembers,
      },
    );
  }

  Future<void> removeMemberFromChannel(String channelId, String userId) async {
    final channel = await _getChannel(channelId);
    if (channel == null) return;
    final updatedMembers = channel.members.where((id) => id != userId).toList();
    await _tables.updateRow(
      databaseId: databaseId,
      tableId: channelsCollectionId,
      rowId: channelId,
      data: {
        'members': updatedMembers,
      },
    );
  }

  Future<List<ChatUser>> getAllCommunityUsers({int limit = 100}) async {
    try {
      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        queries: [
          Query.limit(limit),
        ],
      );
      return response.rows.map((row) {
        final data = row.data;
        return ChatUser(
          id: row.$id,
          name: (data['fullName'] ??
                  data['full_name'] ??
                  data['name'] ??
                  data['email'] ??
                  'Member')
              .toString(),
          email: (data['email'] ?? '').toString(),
          avatar: data['avatar_url'] as String?,
          role: UserRole.values.firstWhere(
            (role) => role.name == (data['role'] ?? 'member').toString(),
            orElse: () => UserRole.member,
          ),
          isOnline: data['is_online'] as bool? ?? false,
        );
      }).toList();
    } catch (e) {
      _logger.error('Error getting community users: $e');
      return [];
    }
  }

  Future<void> markMessagesAsRead(String channelId) async {
    _logger.debug('markMessagesAsRead pending Appwrite read-receipt schema.');
  }

  Future<int> getUnreadCount(String channelId) async => 0;

  Future<List<MessageTag>> getMessageTags(String messageId) async {
    try {
      final response = await _tables.listRows(
        databaseId: databaseId,
        tableId: messageTagsCollectionId,
        queries: [
          Query.equal('message_id', messageId),
          Query.limit(100),
        ],
      );
      return response.rows.map((row) {
        return MessageTag.fromJson({
          'id': row.$id,
          ...row.data,
        });
      }).toList();
    } catch (e) {
      _logger.error('Error fetching Appwrite message tags: $e');
      return [];
    }
  }

  Future<ChatUser?> getChatUser(String userId) async {
    try {
      final row = await _tables.getRow(
        databaseId: databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        rowId: userId,
      );
      final data = row.data;
      return ChatUser(
        id: row.$id,
        name: (data['fullName'] ?? data['full_name'] ?? data['email'] ?? 'User')
            .toString(),
        email: (data['email'] ?? '').toString(),
        avatar: data['avatar_url'] as String?,
        role: UserRole.values.firstWhere(
          (role) => role.name == (data['role'] ?? 'member').toString(),
          orElse: () => UserRole.member,
        ),
        isOnline: data['is_online'] as bool? ?? false,
        lastSeen: data['last_seen'] != null
            ? DateTime.tryParse(data['last_seen'].toString())
            : null,
      );
    } catch (e) {
      _logger.error('Error getting Appwrite chat user: $e');
      return null;
    }
  }

  Future<void> updateChatUserStatus({
    required String userId,
    required bool isOnline,
  }) async {
    // Presence attributes (`is_online`, `last_seen`) are not part of the
    // `users` Appwrite collection schema; skip writing unknown columns.
    return;
  }

  Future<List<ChatUser>> getOnlineChatUsers(String channelId) async {
    final channel = await _getChannel(channelId);
    if (channel == null) return [];

    final users = <ChatUser>[];
    for (final memberId in channel.members) {
      final user = await getChatUser(memberId);
      if (user != null && user.isOnline) users.add(user);
    }
    return users;
  }

  ChatChannel _channelFromRow(models.Row row) {
    return ChatChannel.fromJson({
      'id': row.$id,
      ...row.data,
    });
  }

  Future<ChatChannel?> _getChannel(String channelId) async {
    try {
      final row = await _tables.getRow(
        databaseId: databaseId,
        tableId: channelsCollectionId,
        rowId: channelId,
      );
      return _channelFromRow(row);
    } catch (e) {
      _logger.error('Error loading Appwrite chat channel: $e');
      return null;
    }
  }

  ChatMessage _messageFromRow(models.Row row) {
    final data = row.data;
    return ChatMessage.fromJson({
      'id': row.$id,
      'sender_id': data['sender_id'] ?? data['senderId'],
      'sender_name': data['sender_name'] ?? data['senderName'] ?? 'User',
      'sender_avatar': data['sender_avatar'] ?? data['senderAvatar'] ?? '',
      'content': data['content'] ?? data['messageText'] ?? '',
      'timestamp': data['timestamp'] ?? row.$createdAt,
      'type': data['type'] ?? MessageType.text.name,
      'tagged_users': data['tagged_users'] ?? const <String>[],
      'tagged_groups': data['tagged_groups'] ?? const <String>[],
      'reply_to_id': data['reply_to_id'],
      'attachments': data['attachments'] ?? const <String>[],
      'is_edited': data['is_edited'] ?? false,
      'edited_at': data['edited_at'],
    });
  }

  models.Document _rowToDocument(models.Row row) {
    return models.Document(
      $id: row.$id,
      $sequence: row.$sequence,
      $collectionId: row.$tableId,
      $databaseId: row.$databaseId,
      $createdAt: row.$createdAt,
      $updatedAt: row.$updatedAt,
      $permissions: row.$permissions,
      data: row.data,
    );
  }

  Future<void> _storeMessageTags(
      String messageId, List<MessageTag> tags) async {
    for (final tag in tags) {
      try {
        await _tables.createRow(
          databaseId: databaseId,
          tableId: messageTagsCollectionId,
          rowId: ID.unique(),
          data: {
            'message_id': messageId,
            ...tag.toJson(),
            'created_at': DateTime.now().toIso8601String(),
          },
        );
      } catch (e) {
        _logger.error('Error storing Appwrite message tag: $e');
      }
    }
  }

  Future<void> _updateChannelLastMessage(
    String channelId,
    String content,
    String senderId,
  ) async {
    try {
      await _tables.updateRow(
        databaseId: databaseId,
        tableId: channelsCollectionId,
        rowId: channelId,
        data: {
          'last_message': content,
          'last_message_at': DateTime.now().toIso8601String(),
          'last_message_sender_id': senderId,
        },
      );
    } catch (e) {
      _logger.error('Error updating Appwrite channel last message: $e');
    }
  }

  List<TaggedEntity> _getSpecialTags(String query) {
    const availableTags = {
      'all': 'All members',
      'online': 'Online members',
      'active': 'Active members',
      'new': 'New members',
      'meeting': 'Meeting participants',
      'conference': 'Conference attendees',
      'training': 'Training participants',
    };

    return availableTags.entries
        .where((entry) =>
            entry.key.toLowerCase().contains(query.toLowerCase()) ||
            entry.value.toLowerCase().contains(query.toLowerCase()))
        .map((entry) => TaggedEntity(
              id: entry.key,
              name: entry.value,
              type: TagType.special,
            ))
        .toList();
  }

  @override
  void dispose() {
    _subscription?.close();
    super.dispose();
  }
}
