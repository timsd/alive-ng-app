import '../utils/appwrite_id_utils.dart';
import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:intl/intl.dart';

import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';
import '../models/discipleship_models.dart';
import '../utils/app_exception.dart';
import '../utils/display_name_utils.dart';
import '../utils/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'prayer_requests_service.dart';

class DiscipleshipService {
  static final DiscipleshipService _instance = DiscipleshipService._internal();
  factory DiscipleshipService() => _instance;
  static DiscipleshipService get instance => _instance;
  DiscipleshipService._internal();

  final Logger _logger = Logger('DiscipleshipService');
  final TablesDB _tables = TablesDB(appwriteClient);

  static const _contactsCollection =
      AppwriteBackendConfig.discipleshipContactsCollectionId;
  static const _interactionsCollection =
      AppwriteBackendConfig.contactInteractionsCollectionId;
  static const _studySessionsCollection =
      AppwriteBackendConfig.discipleshipStudySessionsCollectionId;
  static const _prayerRequestsCollection =
      AppwriteBackendConfig.discipleshipPrayerRequestsCollectionId;
  static const _milestonesCollection =
      AppwriteBackendConfig.progressMilestonesCollectionId;
  static const _reportsCollection =
      AppwriteBackendConfig.discipleshipReportsCollectionId;

  Future<List<DiscipleshipContact>> getContacts({
    String? discipleMakerId,
    DiscipleshipLevel? level,
    bool? isActive,
    String? searchQuery,
  }) async {
    try {
      final queries = <String>[
        Query.orderDesc('updated_at'),
        Query.limit(500),
      ];
      if (discipleMakerId != null) {
        queries.add(Query.equal('disciple_maker_id', discipleMakerId));
      }
      if (level != null) {
        queries.add(Query.equal('current_level', level.name));
      }
      if (isActive != null) {
        queries.add(Query.equal('is_active', isActive));
      }

      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        queries: queries,
      );

      var contacts = response.rows.map(_contactFromDocument).toList();
      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        final q = searchQuery.trim().toLowerCase();
        contacts = contacts.where((contact) {
          return contact.fullName.toLowerCase().contains(q) ||
              (contact.notes ?? '').toLowerCase().contains(q);
        }).toList();
      }

      return contacts;
    } catch (e) {
      _logger.error('Failed to fetch contacts', e);
      throw DatabaseException('Failed to fetch contacts', originalError: e);
    }
  }

  Future<DiscipleshipContact> getContactById(String contactId) async {
    try {
      final document = await _tables.getRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        rowId: AppwriteIdUtils.toValidUid(contactId),
      );
      return _contactFromDocument(document);
    } on AppwriteException catch (e) {
      if (e.code == 404) throw NotFoundException('Contact not found');
      _logger.error('Failed to get contact by id', e);
      throw DatabaseException('Failed to get contact', originalError: e);
    } catch (e) {
      if (e is AppException) rethrow;
      _logger.error('Failed to get contact by id', e);
      throw DatabaseException('Failed to get contact', originalError: e);
    }
  }

  Future<DiscipleshipContact> createContact(DiscipleshipContact contact) async {
    try {
      final now = DateTime.now().toUtc();
      final newContact = contact.copyWith(
        id: contact.id.isNotEmpty ? contact.id : AppwriteIdUtils.uniqueId(),
        createdAt: now,
        updatedAt: now,
      );

      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        rowId: AppwriteIdUtils.toValidUid(newContact.id),
        data: _contactData(newContact),
      );
      return _contactFromDocument(document);
    } catch (e) {
      _logger.error('Failed to create contact', e);
      throw DatabaseException('Failed to create contact', originalError: e);
    }
  }

  Future<DiscipleshipContact> updateContact(DiscipleshipContact contact) async {
    try {
      final updatedContact =
          contact.copyWith(updatedAt: DateTime.now().toUtc());
      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        rowId: AppwriteIdUtils.toValidUid(updatedContact.id),
        data: _contactData(updatedContact),
      );
      return _contactFromDocument(document);
    } catch (e) {
      _logger.error('Failed to update contact', e);
      throw DatabaseException('Failed to update contact', originalError: e);
    }
  }

  Future<void> deleteContact(String contactId) async {
    try {
      await _tables.deleteRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        rowId: AppwriteIdUtils.toValidUid(contactId),
      );
    } catch (e) {
      _logger.error('Failed to delete contact', e);
      throw DatabaseException('Failed to delete contact', originalError: e);
    }
  }

  Future<DiscipleshipContact> updateContactLevel(
      String contactId, DiscipleshipLevel newLevel) async {
    try {
      final contact = await getContactById(contactId);
      final now = DateTime.now().toUtc();

      if (contact.currentLevel != newLevel) {
        await createProgressMilestone(ProgressMilestone(
          id: AppwriteIdUtils.uniqueId(),
          contactId: contactId,
          fromLevel: contact.currentLevel,
          toLevel: newLevel,
          date: now,
          createdAt: now,
        ));
      }

      return await updateContact(contact.copyWith(
        currentLevel: newLevel,
        lastContact: now,
        baptismDate:
            newLevel == DiscipleshipLevel.baptized ? now : contact.baptismDate,
      ));
    } catch (e) {
      if (e is AppException) rethrow;
      _logger.error('Failed to update contact level', e);
      throw DatabaseException('Failed to update contact level',
          originalError: e);
    }
  }

  Future<List<ContactInteraction>> getInteractions({
    String? contactId,
    String? discipleMakerId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final queries = _dateRangeQueries(
        orderKey: 'date',
        startDate: startDate,
        endDate: endDate,
      );
      if (contactId != null) queries.add(Query.equal('contact_id', contactId));
      if (discipleMakerId != null) {
        queries.add(Query.equal('disciple_maker_id', discipleMakerId));
      }

      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _interactionsCollection,
        queries: queries,
      );
      return response.rows.map(_interactionFromDocument).toList();
    } catch (e) {
      _logger.error('Failed to fetch interactions', e);
      throw DatabaseException('Failed to fetch interactions', originalError: e);
    }
  }

  Future<ContactInteraction> createInteraction(
      ContactInteraction interaction) async {
    try {
      final newInteraction = ContactInteraction(
        id: interaction.id.isNotEmpty ? interaction.id : AppwriteIdUtils.uniqueId(),
        contactId: interaction.contactId,
        discipleMakerId: interaction.discipleMakerId,
        method: interaction.method,
        title: interaction.title,
        description: interaction.description,
        date: interaction.date,
        durationMinutes: interaction.durationMinutes,
        outcome: interaction.outcome,
        nextSteps: interaction.nextSteps,
        attachments: interaction.attachments,
        createdAt: DateTime.now().toUtc(),
      );

      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _interactionsCollection,
        rowId: AppwriteIdUtils.toValidUid(newInteraction.id),
        data: _interactionData(newInteraction),
      );

      await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _contactsCollection,
        rowId: AppwriteIdUtils.toValidUid(interaction.contactId),
        data: {
          'last_contact': _iso(interaction.date),
          'updated_at': _iso(DateTime.now()),
        },
      );

      return _interactionFromDocument(document);
    } catch (e) {
      _logger.error('Failed to create interaction', e);
      throw DatabaseException('Failed to create interaction', originalError: e);
    }
  }

  Future<List<StudySession>> getStudySessions({
    String? contactId,
    String? discipleMakerId,
    StudyType? type,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final queries = _dateRangeQueries(
        orderKey: 'date',
        startDate: startDate,
        endDate: endDate,
      );
      if (contactId != null) queries.add(Query.equal('contact_id', contactId));
      if (discipleMakerId != null) {
        queries.add(Query.equal('disciple_maker_id', discipleMakerId));
      }
      if (type != null) queries.add(Query.equal('type', type.name));

      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _studySessionsCollection,
        queries: queries,
      );
      return response.rows.map(_studySessionFromDocument).toList();
    } catch (e) {
      _logger.error('Failed to fetch study sessions', e);
      throw DatabaseException('Failed to fetch study sessions',
          originalError: e);
    }
  }

  Future<StudySession> createStudySession(StudySession session) async {
    try {
      final newSession = StudySession(
        id: session.id.isNotEmpty ? session.id : AppwriteIdUtils.uniqueId(),
        contactId: session.contactId,
        discipleMakerId: session.discipleMakerId,
        type: session.type,
        title: session.title,
        topic: session.topic,
        bibleTexts: session.bibleTexts,
        date: session.date,
        durationMinutes: session.durationMinutes,
        notes: session.notes,
        homework: session.homework,
        rating: session.rating,
        completed: session.completed,
        createdAt: DateTime.now().toUtc(),
      );

      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _studySessionsCollection,
        rowId: AppwriteIdUtils.toValidUid(newSession.id),
        data: _studySessionData(newSession),
      );
      return _studySessionFromDocument(document);
    } catch (e) {
      _logger.error('Failed to create study session', e);
      throw DatabaseException('Failed to create study session',
          originalError: e);
    }
  }

  Future<StudySession> updateStudySession(StudySession session) async {
    try {
      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _studySessionsCollection,
        rowId: AppwriteIdUtils.toValidUid(session.id),
        data: _studySessionData(session),
      );
      return _studySessionFromDocument(document);
    } catch (e) {
      _logger.error('Failed to update study session', e);
      throw DatabaseException('Failed to update study session',
          originalError: e);
    }
  }

  Future<List<PrayerRequest>> getPrayerRequests({
    String? contactId,
    String? discipleMakerId,
    PrayerRequestStatus? status,
  }) async {
    try {
      final queries = <String>[
        Query.orderDesc('date_requested'),
        Query.limit(500),
      ];
      if (contactId != null) queries.add(Query.equal('contact_id', contactId));
      if (discipleMakerId != null) {
        queries.add(Query.equal('disciple_maker_id', discipleMakerId));
      }
      if (status != null) queries.add(Query.equal('status', status.name));

      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _prayerRequestsCollection,
        queries: queries,
      );
      return response.rows.map(_prayerRequestFromDocument).toList();
    } catch (e) {
      _logger.error('Failed to fetch prayer requests', e);
      throw DatabaseException('Failed to fetch prayer requests',
          originalError: e);
    }
  }

  Future<PrayerRequest> getPrayerRequestById(String requestId) async {
    try {
      final document = await _tables.getRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _prayerRequestsCollection,
        rowId: AppwriteIdUtils.toValidUid(requestId),
      );
      return _prayerRequestFromDocument(document);
    } catch (e) {
      _logger.error('Failed to get prayer request by id', e);
      throw DatabaseException('Failed to get prayer request', originalError: e);
    }
  }

  Future<PrayerRequest> createPrayerRequest(PrayerRequest request, {String? creatorName}) async {
    try {
      final now = DateTime.now().toUtc();
      final initialHistory = request.history.isNotEmpty
          ? request.history
          : [
              PrayerHistoryEntry(
                id: AppwriteIdUtils.uniqueId(),
                action: 'created',
                status: request.status,
                note: 'Prayer request created',
                actorName: creatorName,
                timestamp: now,
              ),
            ];
      final newRequest = PrayerRequest(
        id: request.id.isNotEmpty ? request.id : AppwriteIdUtils.uniqueId(),
        contactId: request.contactId,
        discipleMakerId: request.discipleMakerId,
        request: request.request,
        category: request.category,
        status: request.status,
        isPublicOnPrayerWall: request.isPublicOnPrayerWall,
        dateRequested: request.dateRequested,
        dateAnswered: request.dateAnswered,
        answer: request.answer,
        notes: request.notes,
        history: initialHistory,
        createdAt: now,
        updatedAt: now,
      );

      dynamic document;
      try {
        document = await _tables.createRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: _prayerRequestsCollection,
          rowId: AppwriteIdUtils.toValidUid(newRequest.id),
          data: _prayerRequestData(newRequest),
        );
      } catch (e) {
        // Graceful fallback if database collection lacks is_public_on_prayer_wall attribute
        final fallbackData = _prayerRequestData(newRequest);
        fallbackData.remove('is_public_on_prayer_wall');
        document = await _tables.createRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: _prayerRequestsCollection,
          rowId: AppwriteIdUtils.toValidUid(newRequest.id),
          data: fallbackData,
        );
      }
      return _prayerRequestFromDocument(document);
    } catch (e) {
      _logger.error('Failed to create prayer request', e);
      throw DatabaseException('Failed to create prayer request',
          originalError: e);
    }
  }

  Future<PrayerRequest> updatePrayerRequestStatus(
      String requestId, PrayerRequestStatus status, {String? note, String? actorName}) async {
    return updatePrayerStatusAndNotes(
      requestId: requestId,
      status: status,
      note: note,
      actorName: actorName,
    );
  }

  Future<PrayerRequest> markPrayerAnswered({
    required String requestId,
    required String testimony,
    String? actorName,
  }) async {
    final now = DateTime.now().toUtc();
    PrayerRequest? current;

    // 1. Try finding in discipleship_prayer_requests
    try {
      current = await getPrayerRequestById(requestId);
    } catch (e) {
      _logger.info('Prayer $requestId not found in discipleship collection, checking general prayer wall: $e');
    }

    // 2. If not found, attempt to find in prayer_requests (general prayer wall)
    if (current == null) {
      try {
        final row = await _tables.getRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.prayerRequestsCollectionId,
          rowId: AppwriteIdUtils.toValidUid(requestId),
        );
        final rowData = _documentData(row);
        current = PrayerRequest(
          id: requestId,
          contactId: '',
          discipleMakerId: rowData['user_id']?.toString() ?? '',
          request: rowData['description']?.toString() ??
              rowData['title']?.toString() ??
              '',
          category: rowData['category']?.toString() ?? 'General',
          status: PrayerRequestStatus.answered,
          isPublicOnPrayerWall: true,
          dateRequested: rowData['created_at'] != null
              ? DateTime.tryParse(rowData['created_at'].toString())?.toUtc() ?? now
              : now,
          dateAnswered: now,
          answer: testimony,
          createdAt: now,
          updatedAt: now,
        );
      } catch (_) {
        // Fallback minimal request model if direct get fails everywhere
        current = PrayerRequest(
          id: requestId,
          contactId: '',
          discipleMakerId: '',
          request: '',
          category: 'other',
          status: PrayerRequestStatus.answered,
          dateRequested: now,
          dateAnswered: now,
          answer: testimony,
          createdAt: now,
          updatedAt: now,
        );
      }
    }

    final newHistory = List<PrayerHistoryEntry>.from(current.history)
      ..add(PrayerHistoryEntry(
        id: AppwriteIdUtils.uniqueId(),
        action: 'answered',
        status: PrayerRequestStatus.answered,
        note: testimony.isNotEmpty ? testimony : 'Marked as answered',
        actorName: actorName,
        timestamp: now,
      ));

    final updated = current.copyWith(
      status: PrayerRequestStatus.answered,
      dateAnswered: now,
      answer: testimony,
      history: newHistory,
      updatedAt: now,
    );

    // Also mirror to public prayer wall service if applicable
    try {
      await PrayerRequestsService.instance.markPrayerAnswered(
        requestId: requestId,
      );
    } catch (_) {}

    try {
      return await updatePrayerRequest(updated);
    } catch (e) {
      _logger.warning('Remote update failed for prayer $requestId, applying optimistic local success: $e');
      return updated;
    }
  }

  Future<PrayerRequest> updatePrayerStatusAndNotes({
    required String requestId,
    required PrayerRequestStatus status,
    String? note,
    String? actorName,
  }) async {
    try {
      final current = await getPrayerRequestById(requestId);
      final now = DateTime.now().toUtc();
      final newHistory = List<PrayerHistoryEntry>.from(current.history)
        ..add(PrayerHistoryEntry(
          id: AppwriteIdUtils.uniqueId(),
          action: 'status_updated',
          status: status,
          note: note,
          actorName: actorName,
          timestamp: now,
        ));
      final updated = current.copyWith(
        status: status,
        notes: (note != null && note.isNotEmpty) ? note : current.notes,
        dateAnswered: status == PrayerRequestStatus.answered
            ? (current.dateAnswered ?? now)
            : current.dateAnswered,
        history: newHistory,
        updatedAt: now,
      );
      return await updatePrayerRequest(updated);
    } catch (e) {
      _logger.error('Failed to update prayer status and notes', e);
      throw DatabaseException('Failed to update prayer status', originalError: e);
    }
  }

  Future<PrayerRequest> updatePrayerRequest(PrayerRequest request) async {
    final updatedRequest = request.copyWith(
      updatedAt: DateTime.now().toUtc(),
    );
    final rowId = AppwriteIdUtils.toValidUid(updatedRequest.id);
    final data = _prayerRequestData(updatedRequest);

    // 1. Attempt full update with schema-valid fields on discipleship collection
    try {
      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _prayerRequestsCollection,
        rowId: rowId,
        data: data,
      );
      return _prayerRequestFromDocument(document);
    } catch (e) {
      _logger.warning(
          'Discipleship prayer full update failed, retrying without optional schema fields: $e');

      // 2. Fallback 1: remove optional columns that may not exist on older schemas
      final fallbackData = Map<String, dynamic>.from(data)
        ..remove('is_public_on_prayer_wall')
        ..remove('history');
      try {
        final document = await _tables.updateRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: _prayerRequestsCollection,
          rowId: rowId,
          data: fallbackData,
        );
        return _prayerRequestFromDocument(document);
      } catch (e2) {
        _logger.warning(
            'Fallback 1 failed, retrying with core discipleship schema attributes: $e2');

        // 3. Fallback 2: essential attributes only (schema-valid for discipleship_prayer_requests)
        final coreData = <String, dynamic>{
          'status': updatedRequest.status.name,
          'updated_at': _iso(updatedRequest.updatedAt),
        };
        if (updatedRequest.dateAnswered != null) {
          coreData['date_answered'] = _iso(updatedRequest.dateAnswered!);
        }
        if (updatedRequest.answer != null && updatedRequest.answer!.isNotEmpty) {
          coreData['answer'] = updatedRequest.answer;
        }

        try {
          final document = await _tables.updateRow(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: _prayerRequestsCollection,
            rowId: rowId,
            data: coreData,
          );
          return _prayerRequestFromDocument(document);
        } catch (e3) {
          _logger.warning(
              'Discipleship table update failed, attempting general prayer_requests table: $e3');

          // 4. Fallback 3: Try general prayer_requests collection (for mirrored/prayer-wall requests)
          try {
            final isAns = updatedRequest.status == PrayerRequestStatus.answered;
            final generalData = <String, dynamic>{
              'status': updatedRequest.status.name,
              'is_answered': isAns,
              'updated_at': _iso(updatedRequest.updatedAt),
            };
            if (updatedRequest.dateAnswered != null) {
              generalData['answered_at'] = _iso(updatedRequest.dateAnswered!);
            }
            await _tables.updateRow(
              databaseId: AppwriteBackendConfig.databaseId,
              tableId: AppwriteBackendConfig.prayerRequestsCollectionId,
              rowId: rowId,
              data: generalData,
            );
            return updatedRequest;
          } catch (e4) {
            _logger.error(
                'All remote attempts to update prayer request failed', e4);
            throw DatabaseException(
              'Failed to update prayer request',
              originalError: e4,
            );
          }
        }
      }
    }
  }

  Future<List<ProgressMilestone>> getProgressMilestones(
      String contactId) async {
    try {
      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _milestonesCollection,
        queries: [
          Query.equal('contact_id', contactId),
          Query.orderDesc('date'),
          Query.limit(500),
        ],
      );
      return response.rows.map(_milestoneFromDocument).toList();
    } catch (e) {
      _logger.error('Failed to fetch progress milestones', e);
      throw DatabaseException('Failed to fetch progress milestones',
          originalError: e);
    }
  }

  Future<ProgressMilestone> createProgressMilestone(
      ProgressMilestone milestone) async {
    try {
      final id = milestone.id.isNotEmpty ? milestone.id : AppwriteIdUtils.uniqueId();
      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _milestonesCollection,
        rowId: AppwriteIdUtils.toValidUid(id),
        data: _milestoneData(milestone),
      );
      return _milestoneFromDocument(document);
    } catch (e) {
      _logger.error('Failed to create progress milestone', e);
      throw DatabaseException('Failed to create progress milestone',
          originalError: e);
    }
  }

  Future<List<DiscipleshipReport>> getReports({
    String? discipleMakerId,
    String? supervisorId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final queries = _dateRangeQueries(
        orderKey: 'created_at',
        startKey: 'report_period_start',
        endKey: 'report_period_end',
        startDate: startDate,
        endDate: endDate,
      );
      if (discipleMakerId != null) {
        queries.add(Query.equal('disciple_maker_id', discipleMakerId));
      }
      if (supervisorId != null) {
        queries.add(Query.equal('supervisor_id', supervisorId));
      }

      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        queries: queries,
      );
      return response.rows.map(_reportFromDocument).toList();
    } catch (e) {
      _logger.error('Failed to fetch reports', e);
      throw DatabaseException('Failed to fetch reports', originalError: e);
    }
  }

  Future<String?> _resolveDiscipleMakerName(
    String discipleMakerId,
    String? providedName,
  ) async {
    final cleaned = providedName?.trim() ?? '';
    if (cleaned.isNotEmpty && !looksLikeRawUserId(cleaned)) {
      return cleaned;
    }
    try {
      final row = await _tables.getRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.usersCollectionId,
        rowId: discipleMakerId,
      );
      final resolved = extractProfileDisplayName(row.data);
      if (resolved.isNotEmpty) return resolved;
    } catch (_) {}
    return null;
  }

  Future<DiscipleshipReport> generateReport({
    required String discipleMakerId,
    String? discipleMakerName,
    String? supervisorId,
    required DateTime startDate,
    required DateTime endDate,
    required ReportFrequency frequency,
    String? highlights,
    String? challenges,
    String? prayerRequests,
    String? goals,
  }) async {
    try {
      final snapshottedName =
          await _resolveDiscipleMakerName(discipleMakerId, discipleMakerName);
      final contacts = await getContacts(discipleMakerId: discipleMakerId);
      final interactions = await getInteractions(
        discipleMakerId: discipleMakerId,
        startDate: startDate,
        endDate: endDate,
      );
      final studySessions = await getStudySessions(
        discipleMakerId: discipleMakerId,
        startDate: startDate,
        endDate: endDate,
      );

      final endInclusive = endDate.add(const Duration(days: 1));
      final report = DiscipleshipReport(
        id: AppwriteIdUtils.uniqueId(),
        discipleMakerId: discipleMakerId,
        discipleMakerName: snapshottedName,
        supervisorId: supervisorId,
        reportPeriodStart: startDate,
        reportPeriodEnd: endDate,
        totalContacts: contacts.length,
        activeContacts: contacts.where((c) => c.isActive).length,
        newContacts: contacts
            .where((c) =>
                c.firstContact.isAfter(startDate) &&
                c.firstContact.isBefore(endInclusive))
            .length,
        baptisms: contacts
            .where((c) =>
                c.baptismDate != null &&
                c.baptismDate!.isAfter(startDate) &&
                c.baptismDate!.isBefore(endInclusive))
            .length,
        studySessions: studySessions.length,
        interactions: interactions.length,
        highlights: highlights,
        challenges: challenges,
        prayerRequests: prayerRequests,
        goals: goals,
        frequency: frequency,
        createdAt: DateTime.now().toUtc(),
      );

      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(report.id),
        data: _reportData(report),
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to generate report', e);
      throw DatabaseException('Failed to generate report', originalError: e);
    }
  }

  Future<DiscipleshipReport> submitReport(String reportId) async {
    try {
      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
        data: {'submitted_at': _iso(DateTime.now())},
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to submit report', e);
      throw DatabaseException('Failed to submit report', originalError: e);
    }
  }

  Future<DiscipleshipReport> generateAndSubmitReport({
    required String discipleMakerId,
    String? discipleMakerName,
    String? supervisorId,
    String? routedOfficerId,
    String? routedOfficeTitle,
    String? routedOfficerName,
    required DateTime startDate,
    required DateTime endDate,
    required ReportFrequency frequency,
    String? highlights,
    String? challenges,
    String? prayerRequests,
    String? goals,
  }) async {
    try {
      // De-duplication guard: if an identical report was submitted in the last 2 minutes, return it
      final existingReports = await getReports(discipleMakerId: discipleMakerId);
      final recentDuplicate = existingReports.where((r) {
        final sameStart = r.reportPeriodStart.year == startDate.year &&
            r.reportPeriodStart.month == startDate.month &&
            r.reportPeriodStart.day == startDate.day;
        final sameEnd = r.reportPeriodEnd.year == endDate.year &&
            r.reportPeriodEnd.month == endDate.month &&
            r.reportPeriodEnd.day == endDate.day;
        final sameOffice = r.routedOfficeTitle == routedOfficeTitle;
        final submittedRecently =
            DateTime.now().difference(r.createdAt).inMinutes < 2;
        return sameStart && sameEnd && sameOffice && submittedRecently;
      }).firstOrNull;

      if (recentDuplicate != null) {
        _logger.info(
            'Duplicate report detected within 2 minutes. Returning existing report #${recentDuplicate.id}');
        return recentDuplicate;
      }

      final snapshottedName =
          await _resolveDiscipleMakerName(discipleMakerId, discipleMakerName);
      final contacts = await getContacts(discipleMakerId: discipleMakerId);
      final interactions = await getInteractions(
        discipleMakerId: discipleMakerId,
        startDate: startDate,
        endDate: endDate,
      );
      final studySessions = await getStudySessions(
        discipleMakerId: discipleMakerId,
        startDate: startDate,
        endDate: endDate,
      );

      final endInclusive = endDate.add(const Duration(days: 1));
      final now = DateTime.now().toUtc();
      final report = DiscipleshipReport(
        id: AppwriteIdUtils.uniqueId(),
        discipleMakerId: discipleMakerId,
        discipleMakerName: snapshottedName,
        supervisorId: supervisorId,
        routedOfficerId: routedOfficerId,
        routedOfficeTitle: routedOfficeTitle,
        routedOfficerName: routedOfficerName,
        reportPeriodStart: startDate,
        reportPeriodEnd: endDate,
        totalContacts: contacts.length,
        activeContacts: contacts.where((c) => c.isActive).length,
        newContacts: contacts
            .where((c) =>
                c.firstContact.isAfter(startDate) &&
                c.firstContact.isBefore(endInclusive))
            .length,
        baptisms: contacts
            .where((c) =>
                c.baptismDate != null &&
                c.baptismDate!.isAfter(startDate) &&
                c.baptismDate!.isBefore(endInclusive))
            .length,
        studySessions: studySessions.length,
        interactions: interactions.length,
        highlights: highlights,
        challenges: challenges,
        prayerRequests: prayerRequests,
        goals: goals,
        status: 'submitted',
        frequency: frequency,
        createdAt: now,
        submittedAt: now,
      );

      final document = await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(report.id),
        data: _reportData(report),
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to generate and submit report', e);
      throw DatabaseException('Failed to generate and submit report',
          originalError: e);
    }
  }

  Future<bool> deleteReport(String reportId) async {
    try {
      await _tables.deleteRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
      );
      return true;
    } catch (e) {
      _logger.error('Failed to delete discipleship report', e);
      throw DatabaseException('Failed to delete discipleship report',
          originalError: e);
    }
  }

  /// Marks a discipleship report as `'done'` so subsequent exports exclude it.
  Future<DiscipleshipReport> markReportDone(String reportId) async {
    try {
      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
        data: {
          'status': 'done',
        },
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to mark discipleship report as done', e);
      throw DatabaseException('Failed to mark discipleship report as done',
          originalError: e);
    }
  }

  /// Marks multiple discipleship reports as `'done'`.
  Future<void> markReportsDone(List<String> reportIds) async {
    for (final id in reportIds) {
      await markReportDone(id);
    }
  }

  Future<List<DiscipleshipReport>> getReportsForOfficer({
    required String officerId,
    String? officeTitle,
  }) async {
    try {
      final allReports = await getReports();
      return allReports.where((r) =>
          r.routedOfficerId == officerId ||
          r.supervisorId == officerId ||
          (officeTitle != null && r.routedOfficeTitle == officeTitle)).toList();
    } catch (e) {
      _logger.error('Failed to fetch officer reports', e);
      return [];
    }
  }

  Future<DiscipleshipReport> submitReportFeedback({
    required String reportId,
    required String feedback,
    required String officerName,
  }) async {
    try {
      final now = DateTime.now().toUtc();
      final dateStr = DateFormat('MMM d, yyyy h:mm a').format(now.toLocal());

      // Fetch existing report to preserve conversation thread
      String combinedFeedback;
      try {
        final currentDoc = await _tables.getRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: _reportsCollection,
          rowId: AppwriteIdUtils.toValidUid(reportId),
        );
        final currentReport = _reportFromDocument(currentDoc);
        final existing = (currentReport.feedback ?? '').trim();
        final newEntry = '--- Officer Feedback ($dateStr) by $officerName ---\n${feedback.trim()}';
        if (existing.isEmpty) {
          combinedFeedback = newEntry;
        } else if (existing.contains('--- Officer Feedback') || existing.contains('--- Disciple Maker Response')) {
          combinedFeedback = '$existing\n\n$newEntry';
        } else {
          // Wrap legacy plain text feedback as the initial officer entry, then append new entry
          combinedFeedback = '--- Officer Feedback by ${currentReport.feedbackOfficerName ?? officerName} ---\n$existing\n\n$newEntry';
        }
      } catch (_) {
        combinedFeedback = '--- Officer Feedback ($dateStr) by $officerName ---\n${feedback.trim()}';
      }

      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
        data: {
          'feedback': combinedFeedback,
          'feedback_officer_name': officerName,
          'feedback_at': _iso(now),
          'status': 'reviewed',
        },
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to submit report feedback', e);
      throw DatabaseException('Failed to submit report feedback',
          originalError: e);
    }
  }

  /// Allows a disciple maker to reply to an officer's review feedback.
  Future<DiscipleshipReport> submitUserReplyToFeedback({
    required String reportId,
    required String userReply,
    required String userName,
  }) async {
    try {
      final now = DateTime.now().toUtc();
      final currentDoc = await _tables.getRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
      );
      final currentReport = _reportFromDocument(currentDoc);
      final existingFeedback = (currentReport.feedback ?? '').trim();
      final dateStr = DateFormat('MMM d, yyyy h:mm a').format(now.toLocal());
      final newReply = '--- Disciple Maker Response ($dateStr) by $userName ---\n${userReply.trim()}';

      String updatedFeedback;
      if (existingFeedback.isEmpty) {
        updatedFeedback = newReply;
      } else if (existingFeedback.contains('--- Officer Feedback') || existingFeedback.contains('--- Disciple Maker Response')) {
        updatedFeedback = '$existingFeedback\n\n$newReply';
      } else {
        // Wrap legacy plain text feedback as the initial officer entry, then append new reply
        final officerName = currentReport.feedbackOfficerName ?? 'Officer';
        updatedFeedback = '--- Officer Feedback by $officerName ---\n$existingFeedback\n\n$newReply';
      }

      final document = await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: _reportsCollection,
        rowId: AppwriteIdUtils.toValidUid(reportId),
        data: {
          'feedback': updatedFeedback,
        },
      );
      return _reportFromDocument(document);
    } catch (e) {
      _logger.error('Failed to submit user reply to feedback', e);
      throw DatabaseException('Failed to submit response to officer feedback',
          originalError: e);
    }
  }

  // Officer Office Assignment mapping
  static const _officerAssignmentsKey = 'alive_officer_office_assignments';

  Future<List<OfficerOfficeAssignment>> getOfficerAssignments() async {
    try {
      bool remoteRowMissing = false;
      try {
        final row = await _tables.getRow(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.appSettingsCollectionId,
          rowId: AppwriteIdUtils.toValidUid(_officerAssignmentsKey),
        );
        final rawJson =
            (row.data['value'] ?? row.data['setting_value'] ?? '').toString();
        if (rawJson.trim().isNotEmpty) {
          final decoded = jsonDecode(rawJson);
          if (decoded is List && decoded.isNotEmpty) {
            final parsed = decoded
                .map((e) => OfficerOfficeAssignment.fromJson(
                    Map<String, dynamic>.from(e as Map)))
                .toList();
            final prefs = await SharedPreferences.getInstance();
            await prefs.setStringList(
              _officerAssignmentsKey,
              parsed.map((e) => jsonEncode(e.toJson())).toList(),
            );
            return parsed;
          }
        }
      } on AppwriteException catch (e) {
        if (e.code == 404) {
          remoteRowMissing = true;
        } else {
          _logger.warning(
              'Transient Appwrite error reading officer assignments (${e.code}); using local fallback without overwriting remote settings.');
        }
      } catch (e) {
        _logger.warning(
            'Transient error reading officer assignments; using local fallback without overwriting remote settings: $e');
      }

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_officerAssignmentsKey);
      if (raw != null && raw.isNotEmpty) {
        return raw
            .map((s) => OfficerOfficeAssignment.fromJson(
                jsonDecode(s) as Map<String, dynamic>))
            .toList();
      }
      final defaults = [
        OfficerOfficeAssignment(
          id: 'def-dir-evang',
          officerId: 'dir-evang',
          officerName: 'Director of Evangelism',
          officerEmail: 'evangelism@alivenigeria.org',
          officeTitle: 'Director of Evangelism',
          officeType: 'director',
          assignedAt: DateTime.now().toUtc(),
        ),
        OfficerOfficeAssignment(
          id: 'def-amtc-coord',
          officerId: 'amtc-coord',
          officerName: 'AMTC Coordinator',
          officerEmail: 'training@alivenigeria.org',
          officeTitle: 'AMTC Coordinator',
          officeType: 'coordinator',
          assignedAt: DateTime.now().toUtc(),
        ),
        OfficerOfficeAssignment(
          id: 'def-chpt-coord',
          officerId: 'chpt-coord',
          officerName: 'Chapter Coordinators',
          officerEmail: 'chpt-coordinator@alivenigeria.org',
          officeTitle: 'All Chapter Coordinator',
          officeType: 'coordinator',
          assignedAt: DateTime.now().toUtc(),
        ),
      ];
      // Only seed shared app_settings if the row genuinely does not exist (404),
      // never on transient network/offline failures.
      if (remoteRowMissing) {
        await _saveOfficerAssignments(defaults);
      }
      return defaults;
    } catch (e) {
      _logger.error('Failed to get officer assignments', e);
      return [];
    }
  }

  Future<void> _saveOfficerAssignments(
      List<OfficerOfficeAssignment> list) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = list.map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_officerAssignmentsKey, raw);
    final payloadJson = jsonEncode(list.map((e) => e.toJson()).toList());
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final data = {
      'key': _officerAssignmentsKey,
      'setting_key': _officerAssignmentsKey,
      'display_name': 'Discipleship Officer Assignments',
      'category': 'app',
      'type': 'json',
      'data_type': 'json',
      'value': payloadJson,
      'setting_value': payloadJson,
      'is_public': true,
      'is_active': true,
      'updated_at': nowIso,
    };
    try {
      await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.appSettingsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(_officerAssignmentsKey),
        data: data,
      );
    } on AppwriteException catch (e) {
      if (e.code == 404) {
        try {
          await _tables.createRow(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.appSettingsCollectionId,
            rowId: AppwriteIdUtils.toValidUid(_officerAssignmentsKey),
            data: {...data, 'created_at': nowIso},
          );
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<OfficerOfficeAssignment> assignOfficerToOffice({
    String? existingId,
    required String officerId,
    required String officerName,
    required String officerEmail,
    required String officeTitle,
    required String officeType,
  }) async {
    final list = await getOfficerAssignments();
    final newAssignment = OfficerOfficeAssignment(
      id: (existingId != null && existingId.trim().isNotEmpty)
          ? existingId.trim()
          : AppwriteIdUtils.uniqueId(),
      officerId: officerId,
      officerName: officerName,
      officerEmail: officerEmail,
      officeTitle: officeTitle,
      officeType: officeType,
      assignedAt: DateTime.now().toUtc(),
    );

    final updatedList = <OfficerOfficeAssignment>[];
    var replaced = false;
    for (final a in list) {
      final matchesId = existingId != null &&
          existingId.trim().isNotEmpty &&
          a.id == existingId.trim();
      final matchesTitle = existingId == null &&
          a.officeTitle.trim().toLowerCase() ==
              officeTitle.trim().toLowerCase();
      if (matchesId || matchesTitle) {
        if (!replaced) {
          updatedList.add(newAssignment);
          replaced = true;
        }
      } else {
        updatedList.add(a);
      }
    }
    if (!replaced) {
      updatedList.add(newAssignment);
    }

    await _saveOfficerAssignments(updatedList);
    return newAssignment;
  }

  Future<void> removeOfficerAssignment(String assignmentId) async {
    final list = await getOfficerAssignments();
    final updatedList = list.where((a) => a.id != assignmentId).toList();
    await _saveOfficerAssignments(updatedList);
  }

  // Disciple Deletion Request Queue
  static const _deletionRequestsKey = 'alive_disciple_deletion_requests';

  Future<bool> checkContactHasActivity(String contactId) async {
    try {
      final interactions = await getInteractions(contactId: contactId);
      if (interactions.isNotEmpty) return true;
      final studySessions = await getStudySessions(contactId: contactId);
      if (studySessions.isNotEmpty) return true;
      final prayers = await getPrayerRequests(contactId: contactId);
      if (prayers.isNotEmpty) return true;
      final milestones = await getProgressMilestones(contactId);
      if (milestones.isNotEmpty) return true;
      return false;
    } catch (_) {
      return true;
    }
  }

  Future<List<DiscipleDeletionRequest>> getDeletionRequests() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_deletionRequestsKey);
      if (raw != null) {
        return raw
            .map((s) => DiscipleDeletionRequest.fromJson(
                jsonDecode(s) as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      _logger.error('Failed to get deletion requests', e);
      return [];
    }
  }

  Future<void> _saveDeletionRequest(DiscipleDeletionRequest req) async {
    final requests = await getDeletionRequests();
    final idx = requests.indexWhere((r) => r.id == req.id);
    if (idx >= 0) {
      requests[idx] = req;
    } else {
      requests.insert(0, req);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _deletionRequestsKey,
      requests.map((r) => jsonEncode(r.toJson())).toList(),
    );
  }

  Future<DiscipleDeletionRequest> requestContactDeletion({
    required DiscipleshipContact contact,
    required String requesterId,
    required String requesterName,
    required String requesterRole,
    required String reason,
  }) async {
    final hasActivity = await checkContactHasActivity(contact.id);
    if (hasActivity) {
      throw ValidationException(
          'Cannot request deletion: Disciple has attached activity records.');
    }
    final req = DiscipleDeletionRequest(
      id: AppwriteIdUtils.uniqueId(),
      contactId: contact.id,
      contactName: contact.fullName,
      requesterId: requesterId,
      requesterName: requesterName,
      requesterRole: requesterRole,
      reason: reason,
      status: DeletionRequestStatus.pending,
      createdAt: DateTime.now().toUtc(),
    );
    await _saveDeletionRequest(req);
    return req;
  }

  Future<void> approveDeletionRequest(String requestId,
      {String? adminNotes}) async {
    final requests = await getDeletionRequests();
    final req = requests.firstWhere((r) => r.id == requestId);
    await deleteContact(req.contactId);
    final updated = DiscipleDeletionRequest(
      id: req.id,
      contactId: req.contactId,
      contactName: req.contactName,
      requesterId: req.requesterId,
      requesterName: req.requesterName,
      requesterRole: req.requesterRole,
      reason: req.reason,
      status: DeletionRequestStatus.approved,
      adminReviewNotes: adminNotes,
      createdAt: req.createdAt,
      reviewedAt: DateTime.now().toUtc(),
    );
    await _saveDeletionRequest(updated);
  }

  Future<void> rejectDeletionRequest(String requestId,
      {String reason = 'Request declined by administrator'}) async {
    final requests = await getDeletionRequests();
    final req = requests.firstWhere((r) => r.id == requestId);
    final effectiveReason = reason.trim().isNotEmpty
        ? reason.trim()
        : 'Request declined by administrator';
    final updated = DiscipleDeletionRequest(
      id: req.id,
      contactId: req.contactId,
      contactName: req.contactName,
      requesterId: req.requesterId,
      requesterName: req.requesterName,
      requesterRole: req.requesterRole,
      reason: req.reason,
      status: DeletionRequestStatus.rejected,
      adminReviewNotes: effectiveReason,
      createdAt: req.createdAt,
      reviewedAt: DateTime.now().toUtc(),
    );
    await _saveDeletionRequest(updated);
  }

  /// Unified review method supporting callers expecting reviewDeletionRequest
  Future<void> reviewDeletionRequest(
    String requestId, {
    required bool approved,
    String? adminNotes,
    String? reason,
    String? notes,
  }) async {
    final effectiveNotes = (adminNotes?.trim().isNotEmpty == true)
        ? adminNotes!.trim()
        : ((reason?.trim().isNotEmpty == true)
            ? reason!.trim()
            : (notes?.trim().isNotEmpty == true ? notes!.trim() : null));

    if (approved) {
      await approveDeletionRequest(requestId, adminNotes: effectiveNotes);
    } else {
      await rejectDeletionRequest(
        requestId,
        reason: effectiveNotes ?? 'Request declined by administrator',
      );
    }
  }

  Future<DiscipleshipStatistics> getDiscipleshipStatistics(
      String discipleMakerId) async {
    try {
      final contacts = await getContacts(discipleMakerId: discipleMakerId);
      final interactions =
          await getInteractions(discipleMakerId: discipleMakerId);
      final studySessions =
          await getStudySessions(discipleMakerId: discipleMakerId);
      final prayerRequests =
          await getPrayerRequests(discipleMakerId: discipleMakerId);

      final levelCounts = <String, int>{};
      for (final level in DiscipleshipLevel.values) {
        levelCounts[level.name] =
            contacts.where((c) => c.currentLevel == level).length;
      }

      final thirtyDaysAgo = DateTime.now().subtract(const Duration(days: 30));
      final recentInteractions =
          interactions.where((i) => i.date.isAfter(thirtyDaysAgo)).length;
      final recentStudySessions =
          studySessions.where((s) => s.date.isAfter(thirtyDaysAgo)).length;
      final ratedSessions = studySessions.where((s) => s.rating != null);

      return DiscipleshipStatistics(
        totalContacts: contacts.length,
        activeContacts: contacts.where((c) => c.isActive).length,
        totalBaptisms: contacts
            .where((c) =>
                c.currentLevel == DiscipleshipLevel.baptized ||
                c.currentLevel == DiscipleshipLevel.disciple)
            .length,
        levelDistribution: levelCounts,
        totalInteractions: interactions.length,
        totalStudySessions: studySessions.length,
        totalPrayerRequests: prayerRequests.length,
        answeredPrayers: prayerRequests
            .where((p) => p.status == PrayerRequestStatus.answered)
            .length,
        recentInteractions: recentInteractions,
        recentStudySessions: recentStudySessions,
        averageStudyRating: ratedSessions.isEmpty
            ? 0.0
            : ratedSessions.map((s) => s.rating!).reduce((a, b) => a + b) /
                ratedSessions.length,
      );
    } catch (e) {
      _logger.error('Failed to get discipleship statistics', e);
      throw DatabaseException('Failed to get discipleship statistics',
          originalError: e);
    }
  }

  String getNextStepsForLevel(DiscipleshipLevel level) {
    return DiscipleshipConstants.nextSteps[level] ??
        'Continue building relationship';
  }

  String getLevelDescription(DiscipleshipLevel level) {
    return DiscipleshipConstants.levelDescriptions[level] ?? 'Unknown level';
  }

  List<String> getStudyTopics() => DiscipleshipConstants.studyTopics;

  List<String> getPrayerCategories() => DiscipleshipConstants.prayerCategories;

  String getBibleVerse(String key) =>
      DiscipleshipConstants.bibleVerses[key] ?? '';

  DiscipleshipContact _contactFromDocument(dynamic document) {
    final data = _documentData(document);
    data['custom_fields'] = _decodeJsonMap(data['custom_fields']);
    data['tags'] = _stringList(data['tags']);
    return DiscipleshipContact.fromJson(data);
  }

  ContactInteraction _interactionFromDocument(dynamic document) {
    final data = _documentData(document);
    data['attachments'] = _stringList(data['attachments']);
    return ContactInteraction.fromJson(data);
  }

  StudySession _studySessionFromDocument(dynamic document) {
    return StudySession.fromJson(_documentData(document));
  }

  PrayerRequest _prayerRequestFromDocument(dynamic document) {
    final data = _documentData(document);
    if (data['history'] is String && (data['history'] as String).isNotEmpty) {
      try {
        data['history'] = jsonDecode(data['history'] as String);
      } catch (_) {}
    }
    return PrayerRequest.fromJson(data);
  }

  ProgressMilestone _milestoneFromDocument(dynamic document) {
    return ProgressMilestone.fromJson(_documentData(document));
  }

  DiscipleshipReport _reportFromDocument(dynamic document) {
    return DiscipleshipReport.fromJson(_documentData(document));
  }

  Map<String, dynamic> _contactData(DiscipleshipContact contact) {
    return _stripNulls({
      'disciple_maker_id': contact.discipleMakerId,
      'first_name': contact.firstName,
      'last_name': contact.lastName,
      'email': contact.email,
      'phone': contact.phone,
      'address': contact.address,
      'date_of_birth': _nullableIso(contact.dateOfBirth),
      'occupation': contact.occupation,
      'interests': contact.interests,
      'current_level': contact.currentLevel.name,
      'first_contact': _iso(contact.firstContact),
      'last_contact': _nullableIso(contact.lastContact),
      'baptism_date': _nullableIso(contact.baptismDate),
      'notes': contact.notes,
      'is_active': contact.isActive,
      'tags': contact.tags,
      'custom_fields': jsonEncode(contact.customFields),
      'created_at': _iso(contact.createdAt),
      'updated_at': _iso(contact.updatedAt),
    });
  }

  Map<String, dynamic> _interactionData(ContactInteraction interaction) {
    return _stripNulls({
      'contact_id': interaction.contactId,
      'disciple_maker_id': interaction.discipleMakerId,
      'method': interaction.method.name,
      'title': interaction.title,
      'description': interaction.description,
      'date': _iso(interaction.date),
      'duration_minutes': interaction.durationMinutes,
      'outcome': interaction.outcome,
      'next_steps': interaction.nextSteps,
      'attachments': interaction.attachments,
      'created_at': _iso(interaction.createdAt),
    });
  }

  Map<String, dynamic> _studySessionData(StudySession session) {
    return _stripNulls({
      'contact_id': session.contactId,
      'disciple_maker_id': session.discipleMakerId,
      'type': session.type.name,
      'title': session.title,
      'topic': session.topic,
      'bible_texts': session.bibleTexts,
      'date': _iso(session.date),
      'duration_minutes': session.durationMinutes,
      'notes': session.notes,
      'homework': session.homework,
      'rating': session.rating,
      'completed': session.completed,
      'created_at': _iso(session.createdAt),
    });
  }

  Map<String, dynamic> _prayerRequestData(PrayerRequest request) {
    return _stripNulls({
      'contact_id': request.contactId,
      'disciple_maker_id': request.discipleMakerId,
      'request': request.request,
      'category': request.category,
      'status': request.status.name,
      'is_public_on_prayer_wall': request.isPublicOnPrayerWall,
      'date_requested': _iso(request.dateRequested),
      'date_answered': _nullableIso(request.dateAnswered),
      'answer': request.answer,
      'notes': request.notes,
      'history': jsonEncode(request.history.map((e) => e.toJson()).toList()),
      'created_at': _iso(request.createdAt),
      'updated_at': _iso(request.updatedAt),
    });
  }

  Map<String, dynamic> _milestoneData(ProgressMilestone milestone) {
    return _stripNulls({
      'contact_id': milestone.contactId,
      'from_level': milestone.fromLevel.name,
      'to_level': milestone.toLevel.name,
      'date': _iso(milestone.date),
      'notes': milestone.notes,
      'celebration_plan': milestone.celebrationPlan,
      'created_at': _iso(milestone.createdAt),
    });
  }

  Map<String, dynamic> _reportData(DiscipleshipReport report) {
    return _stripNulls({
      'disciple_maker_id': report.discipleMakerId,
      'disciple_maker_name': report.discipleMakerName,
      'supervisor_id': report.supervisorId,
      'routed_officer_id': report.routedOfficerId,
      'routed_office_title': report.routedOfficeTitle,
      'routed_officer_name': report.routedOfficerName,
      'report_period_start': _iso(report.reportPeriodStart),
      'report_period_end': _iso(report.reportPeriodEnd),
      'total_contacts': report.totalContacts,
      'active_contacts': report.activeContacts,
      'new_contacts': report.newContacts,
      'baptisms': report.baptisms,
      'study_sessions': report.studySessions,
      'interactions': report.interactions,
      'highlights': report.highlights,
      'challenges': report.challenges,
      'prayer_requests': report.prayerRequests,
      'goals': report.goals,
      'feedback': report.feedback,
      'feedback_officer_name': report.feedbackOfficerName,
      'feedback_at': _nullableIso(report.feedbackAt),
      'status': report.status,
      'frequency': report.frequency.name,
      'created_at': _iso(report.createdAt),
      'submitted_at': _nullableIso(report.submittedAt),
    });
  }

  Map<String, dynamic> _documentData(dynamic document) {
    final data = Map<String, dynamic>.from(document.data as Map);
    data['id'] = document.$id;
    return data;
  }

  List<String> _dateRangeQueries({
    required String orderKey,
    String? startKey,
    String? endKey,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final queries = <String>[
      Query.orderDesc(orderKey),
      Query.limit(500),
    ];
    if (startDate != null) {
      queries
          .add(Query.greaterThanEqual(startKey ?? orderKey, _iso(startDate)));
    }
    if (endDate != null) {
      queries.add(Query.lessThanEqual(endKey ?? orderKey, _iso(endDate)));
    }
    return queries;
  }

  Map<String, dynamic> _stripNulls(Map<String, dynamic> data) {
    return Map<String, dynamic>.fromEntries(
      data.entries.where((entry) => entry.value != null),
    );
  }

  String _iso(DateTime date) => date.toUtc().toIso8601String();

  String? _nullableIso(DateTime? date) => date == null ? null : _iso(date);

  Map<String, dynamic> _decodeJsonMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String && value.trim().isNotEmpty) {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return <String, dynamic>{};
  }

  List<String> _stringList(dynamic value) {
    if (value is List) return value.map((item) => item.toString()).toList();
    return <String>[];
  }
}
