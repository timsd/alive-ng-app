import '../utils/appwrite_id_utils.dart';
import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart' as models;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appwrite_backend_config.dart';
import '../config/payment_config.dart';
import 'always_on_api_client.dart';
import 'appwrite_client.dart';
import 'payment_service.dart';
import 'ports/payment_gateway.dart';
import '../models/donation_models.dart';
import '../models/project_model.dart';
import '../utils/logger.dart';
import '../utils/app_exception.dart';
import '../utils/error_handler.dart';
import 'auth_service.dart';

class DonationService {
  static final DonationService _instance = DonationService._internal();
  factory DonationService() => _instance;
  DonationService._internal() : _paymentService = PaymentService();

  DonationService.withPaymentGateway(PaymentGateway gateway)
      : _paymentService = PaymentService(gateway);

  final PaymentService _paymentService;

  late final TablesDB _tables = TablesDB(appwriteClient);
  final Map<String, DonationRecord> _checkoutDrafts = {};
  final Logger _logger = Logger('DonationService');

  String get _databaseId => AppwriteBackendConfig.databaseId;
  String get _donationsCollectionId =>
      AppwriteBackendConfig.donationRecordsCollectionId;
  String get _materialsCollectionId =>
      AppwriteBackendConfig.downloadableMaterialsCollectionId;
  String get _downloadsCollectionId =>
      AppwriteBackendConfig.materialDownloadsCollectionId;
  String get _projectsCollectionId =>
      AppwriteBackendConfig.projectsCollectionId;
  String get _settingsCollectionId =>
      AppwriteBackendConfig.appSettingsCollectionId;

  Map<String, dynamic> _rowData(models.Row row) {
    return {
      ...Map<String, dynamic>.from(row.data),
      'id': row.$id,
    };
  }

  List<String> _queriesWithLimit(List<String> queries, int? limit) {
    if (limit == null) return queries;
    return [...queries, Query.limit(limit)];
  }

  List<String> _queriesWithOffset(
      List<String> queries, int? limit, int? offset) {
    final built = _queriesWithLimit(queries, limit);
    if (offset == null) return built;
    return [...built, Query.offset(offset)];
  }

  Map<String, dynamic> _appwriteData(Map<String, dynamic> data) {
    final copy = Map<String, dynamic>.from(data)..remove('id');
    copy.removeWhere((_, value) => value == null);
    if (copy['metadata'] is Map) {
      copy['metadata'] = jsonEncode(copy['metadata']);
    }
    return copy;
  }

  Map<String, dynamic>? _parseMetadata(dynamic value) {
    if (value == null) return null;
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String && value.trim().isNotEmpty) {
      final decoded = jsonDecode(value);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return null;
  }

  Future<String?> getAppSettingValue(String key) async {
    try {
      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _settingsCollectionId,
        queries: [
          Query.equal('key', key),
          Query.limit(1),
        ],
      );
      if (snapshot.rows.isEmpty) {
        final fallback = await _tables.listRows(
          databaseId: _databaseId,
          tableId: _settingsCollectionId,
          queries: [
            Query.equal('setting_key', key),
            Query.limit(1),
          ],
        );
        if (fallback.rows.isEmpty) return null;
        return (fallback.rows.first.data['value'] ??
                fallback.rows.first.data['setting_value'])
            ?.toString();
      }

      return (snapshot.rows.first.data['value'] ??
              snapshot.rows.first.data['setting_value'])
          ?.toString();
    } catch (e) {
      _logger.error('Failed to fetch app setting $key', e);
      return null;
    }
  }

  Future<Project?> getProject(String projectId) async {
    try {
      final row = await _tables.getRow(
        databaseId: _databaseId,
        tableId: _projectsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(projectId),
      );
      return Project.fromJson(_rowData(row));
    } catch (_) {
      return null;
    }
  }

  static const String _projectsCacheKey = 'donation_projects_cache_v1';

  Future<List<Project>> getDonationProjects() async {
    try {
      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _projectsCollectionId,
        queries: [
          Query.orderAsc('priority'),
          Query.limit(100),
        ],
      );
      final projects = snapshot.rows
          .map((row) => Project.fromJson(_rowData(row)))
          .toList();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _projectsCacheKey,
          jsonEncode(projects.map((p) => p.toJson()).toList()),
        );
      } catch (_) {}
      return projects;
    } catch (e) {
      _logger.error('Failed to fetch donation projects, using cache if available', e);
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_projectsCacheKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw) as List<dynamic>;
          return decoded
              .whereType<Map>()
              .map((m) => Project.fromJson(Map<String, dynamic>.from(m)))
              .toList();
        }
      } catch (_) {}
      return [];
    }
  }

  Future<AppUser?> _currentUser() async {
    final cached = AuthService.instance.currentUser;
    if (cached != null) return cached;
    try {
      final appUser = await AuthService.instance.getCurrentUser();
      if (appUser != null) return appUser;
    } catch (_) {}

    try {
      final raw = await appwriteAccount.get();
      return AppUser(
        uid: raw.$id,
        email: raw.email,
        displayName: raw.name.isEmpty ? null : raw.name,
        isEmailVerified: raw.emailVerification,
        isAnonymous: false,
      );
    } catch (_) {
      return null;
    }
  }

  String _resolveMaterialUrl(String path) {
    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }

    var bucketId = AppwriteBackendConfig.tractFilesBucketId;
    var fileId = trimmed;
    if (trimmed.contains(':')) {
      final parts = trimmed.split(':');
      bucketId = parts.first;
      fileId = parts.sublist(1).join(':');
    } else if (trimmed.contains('/')) {
      final parts = trimmed.split('/');
      bucketId = parts.first;
      fileId = parts.sublist(1).join('/');
    }

    return '${AppwriteBackendConfig.endpoint}/storage/buckets/'
        '${Uri.encodeComponent(bucketId)}/files/${Uri.encodeComponent(fileId)}'
        '/view?project=${Uri.encodeComponent(AppwriteBackendConfig.projectId)}';
  }

  // Get all downloadable materials
  Future<List<DownloadableMaterial>> getMaterials({
    String? category,
    bool? requiresDonation,
    int? limit,
    int? offset,
  }) async {
    try {
      final queries = <String>[Query.equal('is_active', true)];
      if (category != null) {
        queries.add(Query.equal('category', category));
      }

      if (requiresDonation != null) {
        queries.add(Query.equal('requires_donation', requiresDonation));
      }
      queries.add(Query.orderDesc('created_at'));

      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _materialsCollectionId,
        queries: _queriesWithOffset(queries, limit, offset),
      );
      return snapshot.rows
          .map((row) => DownloadableMaterial.fromJson(_rowData(row)))
          .toList();
    } catch (e) {
      throw DatabaseException('Failed to fetch materials', originalError: e);
    }
  }

  // Get material by ID
  Future<DownloadableMaterial> getMaterialById(String materialId) async {
    try {
      final row = await _tables.getRow(
        databaseId: _databaseId,
        tableId: _materialsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(materialId),
      );
      final data = _rowData(row);
      if (data['is_active'] != true) {
        throw NotFoundException('Material not found or inactive');
      }
      return DownloadableMaterial.fromJson(data);
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to fetch material', originalError: e);
    }
  }

  // Search materials
  Future<List<DownloadableMaterial>> searchMaterials({
    required String query,
    String? category,
    int? limit,
  }) async {
    try {
      final queries = <String>[Query.equal('is_active', true)];

      if (category != null) {
        queries.add(Query.equal('category', category));
      }

      queries.add(Query.orderDesc('download_count'));
      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _materialsCollectionId,
        queries: _queriesWithLimit(queries, limit),
      );
      final lower = query.toLowerCase();
      return snapshot.rows
          .map((row) => DownloadableMaterial.fromJson(_rowData(row)))
          .where((m) =>
              (m.title.toLowerCase().contains(lower)) ||
              (m.description.toLowerCase().contains(lower)))
          .toList();
    } catch (e) {
      throw DatabaseException('Failed to search materials', originalError: e);
    }
  }

  // Get material categories
  Future<List<String>> getMaterialCategories() async {
    try {
      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _materialsCollectionId,
        queries: [Query.equal('is_active', true), Query.limit(5000)],
      );
      final categories = snapshot.rows
          .map((row) => row.data['category'] as String?)
          .whereType<String>()
          .toSet()
          .toList();

      categories.sort();
      return categories;
    } catch (e) {
      throw DatabaseException('Failed to fetch categories', originalError: e);
    }
  }

  // Check if user can download material (has made required donation)
  Future<bool> canUserDownloadMaterial(String materialId) async {
    try {
      final user = await _currentUser();
      final userId = user?.uid;
      if (userId == null) throw AuthException('User not authenticated');

      final material = await getMaterialById(materialId);

      // If material doesn't require donation, user can download
      if (!material.requiresDonation) return true;

      // Check if user has made a successful donation for this material (NGN or USD)
      final donationSnap = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        queries: [
          Query.equal('user_id', userId),
          Query.equal('material_id', materialId),
          Query.equal('status', ['completed', 'success']),
          Query.limit(20),
        ],
      );
      for (final row in donationSnap.rows) {
        final data = row.data;
        final amount = (data['amount'] as num?)?.toDouble() ?? 0;
        final currency = (data['currency'] ?? 'NGN').toString().toUpperCase();
        final requiredMin = currency == 'USD'
            ? DonationConstants.minimumTractDonation
            : material.minimumDonation;
        if (amount >= requiredMin) return true;
      }
      return false;
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to check download permission',
          originalError: e);
    }
  }

  // Create donation record
  Future<DonationRecord> createDonation({
    required DonationType type,
    required double amount,
    required String currency,
    required PaymentMethod paymentMethod,
    String? materialId,
    String? materialTitle,
    String? notes,
    Map<String, dynamic>? metadata,
    String? guestName,
    String? guestEmail,
  }) async {
    try {
      final user = await _currentUser();
      final isGuest = user == null;

      String userId;
      String userName;
      String userEmail;

      if (!isGuest) {
        userId = user.uid;
        userName = user.displayName ?? (user.email.isNotEmpty ? user.email.split('@').first : 'Donor');
        userEmail = user.email.isNotEmpty ? user.email : (guestEmail ?? '');
      } else {
        userId = 'guest-${AppwriteIdUtils.uniqueId()}';
        userName = (guestName ?? 'Guest Donor');
        userEmail = (guestEmail ?? '');
        if (userEmail.isEmpty) {
          throw ValidationException('Email is required for guest donations');
        }
      }

      final resolvedPurpose = metadata?['purpose'] as String? ??
          metadata?['fund_designation'] as String? ??
          (type == DonationType.tractProduction && materialTitle != null && materialTitle.isNotEmpty
              ? 'Tract Production: $materialTitle'
              : (metadata?['project_title'] as String?));

      final meta = Map<String, dynamic>.from(metadata ?? {});
      meta['is_test'] = PaymentConfig.isTestMode;
      meta['mode'] = PaymentConfig.isTestMode ? 'test' : 'live';
      if (materialTitle != null && materialTitle.isNotEmpty) {
        meta['material_title'] = materialTitle;
      }
      if (materialId != null && materialId.isNotEmpty) {
        meta['material_id'] = materialId;
      }

      final donation = DonationRecord(
        id: AppwriteIdUtils.uniqueId(),
        userId: userId,
        userName: userName,
        userEmail: userEmail,
        type: type,
        amount: amount,
        currency: currency,
        status: DonationStatus.pending,
        paymentMethod: paymentMethod,
        materialId: materialId,
        materialTitle: materialTitle,
        notes: notes,
        purpose: resolvedPurpose,
        projectTitle: metadata?['project_title'] as String? ?? resolvedPurpose,
        metadata: meta,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      if (paymentMethod == PaymentMethod.paystack) {
        // Persist a pending row immediately so the admin finance report can
        // see the attempt even before the Paystack webhook confirms it.
        // The server webhook later flips status -> completed.
        try {
          final data = _appwriteData(donation.toJson());
          data['reference'] = donation.id;
          data['amount_kobo'] = (donation.amount * 100).round();
          data['userId'] = donation.userId;
          data['full_name'] = donation.userName;
          data['email'] = donation.userEmail;
          data['is_test'] = PaymentConfig.isTestMode;
          data.remove('mode');
          try {
            await _tables.createRow(
              databaseId: _databaseId,
              tableId: _donationsCollectionId,
              rowId: AppwriteIdUtils.toValidUid(donation.id),
              data: data,
            );
          } catch (createErr) {
            if (createErr.toString().contains('is_test')) {
              final withoutTest = Map<String, dynamic>.from(data)..remove('is_test');
              await _tables.createRow(
                databaseId: _databaseId,
                tableId: _donationsCollectionId,
                rowId: AppwriteIdUtils.toValidUid(donation.id),
                data: withoutTest,
              );
            } else {
              rethrow;
            }
          }
        } catch (e) {
          _logger.error('Failed to persist pending paystack donation', e);
        }
        _checkoutDrafts[donation.id] = donation;
        return donation;
      }

      final data = _appwriteData(donation.toJson());
      data['reference'] = donation.id;
      data['amount_kobo'] = (donation.amount * 100).round();
      data['userId'] = donation.userId;
      data['full_name'] = donation.userName;
      data['email'] = donation.userEmail;
      data.remove('is_test');
      data.remove('mode');

      await _tables.createRow(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(donation.id),
        data: data,
      );

      return donation;
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to create donation', originalError: e);
    }
  }

  // Update donation status
  Future<DonationRecord> updateDonationStatus(
    String donationId,
    DonationStatus status, {
    String? paymentIntentId,
    String? transactionId,
    Map<String, dynamic>? metadata,
  }) async {
    try {
      final Map<String, dynamic> updates = {
        'status': status.name,
        'updated_at': DateTime.now().toIso8601String(),
      };

      if (paymentIntentId != null) {
        updates['payment_intent_id'] = paymentIntentId;
      }

      if (transactionId != null) {
        updates['transaction_id'] = transactionId;
      }

      if (metadata != null) {
        final existing = await _tables.getRow(
          databaseId: _databaseId,
          tableId: _donationsCollectionId,
          rowId: AppwriteIdUtils.toValidUid(donationId),
        );
        updates['metadata'] = jsonEncode({
          ...?_parseMetadata(existing.data['metadata']),
          ...metadata,
        });
      }

      if (status == DonationStatus.completed) {
        updates['completed_at'] = DateTime.now().toIso8601String();
      }

      await _tables.updateRow(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(donationId),
        data: updates,
      );
      final row = await _tables.getRow(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(donationId),
      );
      return DonationRecord.fromJson(_rowData(row));
    } catch (e) {
      throw DatabaseException('Failed to update donation status',
          originalError: e);
    }
  }

  /// Look up a donation record by id or reference.
  Future<DonationRecord?> getDonation(String donationId) async {
    final draft = _checkoutDrafts[donationId];
    if (draft != null) return draft;
    try {
      final row = await _tables.getRow(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(donationId),
      );
      return DonationRecord.fromJson(_rowData(row));
    } catch (_) {
      try {
        final byRef = await _tables.listRows(
          databaseId: _databaseId,
          tableId: _donationsCollectionId,
          queries: [Query.equal('reference', donationId), Query.limit(1)],
        );
        if (byRef.rows.isNotEmpty) {
          return DonationRecord.fromJson(_rowData(byRef.rows.first));
        }
      } catch (_) {}
      return null;
    }
  }

  // Generate download URL for material
  Future<String> generateDownloadUrl(String materialId) async {
    try {
      final user = await _currentUser();
      final userId = user?.uid;
      if (userId == null) throw AuthException('User not authenticated');

      // Check if user can download
      final canDownload = await canUserDownloadMaterial(materialId);
      if (!canDownload) {
        throw ValidationException(
            'Donation required to download this material');
      }

      final material = await getMaterialById(materialId);

      final path = material.fileUrl;
      final downloadUrl = _resolveMaterialUrl(path);
      await recordDownload(materialId, material.title);

      await _tables.updateRow(
        databaseId: _databaseId,
        tableId: _materialsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(materialId),
        data: {
          'download_count': material.downloadCount + 1,
          'updated_at': DateTime.now().toIso8601String(),
        },
      );

      return downloadUrl;
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to generate download URL',
          originalError: e);
    }
  }

  // Record user download
  Future<void> recordDownload(
    String materialId, [
    String materialTitle = '',
    String? donationId,
    double? donationAmount,
  ]) async {
    try {
      final user = await _currentUser();
      final userId = user?.uid;
      if (userId == null) return;

      String? resolvedDonationId = donationId;
      double? resolvedDonationAmount = donationAmount;

      if (resolvedDonationId == null || resolvedDonationAmount == null) {
        // Find associated donation if any
        final donationsSnap = await _tables.listRows(
          databaseId: _databaseId,
          tableId: _donationsCollectionId,
          queries: [
            Query.equal('user_id', userId),
            Query.equal('material_id', materialId),
            Query.equal('status', DonationStatus.completed.name),
            Query.limit(100),
          ],
        );
        final donationDataList = donationsSnap.rows.map(_rowData).toList();
        donationDataList.sort((a, b) {
          final ad = a['completed_at'] as String?;
          final bd = b['completed_at'] as String?;
          final at = ad != null
              ? DateTime.parse(ad)
              : DateTime.fromMillisecondsSinceEpoch(0);
          final bt = bd != null
              ? DateTime.parse(bd)
              : DateTime.fromMillisecondsSinceEpoch(0);
          return bt.compareTo(at);
        });
        final donation =
            donationDataList.isNotEmpty ? donationDataList.first : null;
        resolvedDonationId ??= donation != null ? donation['id'] as String? : null;
        resolvedDonationAmount ??=
            donation != null ? (donation['amount'] as num?)?.toDouble() : null;
      }

      final download = UserDownload(
        id: AppwriteIdUtils.uniqueId(),
        userId: userId,
        materialId: materialId,
        materialTitle: materialTitle,
        donationId: resolvedDonationId,
        donationAmount: resolvedDonationAmount,
        downloadedAt: DateTime.now(),
      );

      await _tables.createRow(
        databaseId: _databaseId,
        tableId: _downloadsCollectionId,
        rowId: AppwriteIdUtils.toValidUid(download.id),
        data: _appwriteData(download.toJson()),
      );
    } catch (e) {
      // Log error but don't throw - download should still work
      _logger.error('Failed to record download', e);
    }
  }

  // Get user's donation history
  Future<List<DonationRecord>> getUserDonations() async {
    try {
      final user = await _currentUser();
      final userId = user?.uid;
      if (userId == null) throw AuthException('User not authenticated');

      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        queries: [
          Query.equal('user_id', userId),
          Query.orderDesc('created_at'),
          Query.limit(500),
        ],
      );
      return snapshot.rows
          .map((row) => DonationRecord.fromJson(_rowData(row)))
          .toList();
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to fetch user donations',
          originalError: e);
    }
  }

  // Get user's download history
  Future<List<UserDownload>> getUserDownloads() async {
    try {
      final user = await _currentUser();
      final userId = user?.uid;
      if (userId == null) return [];

      final snapshot = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _downloadsCollectionId,
        queries: [
          Query.equal('user_id', userId),
          Query.orderDesc('downloaded_at'),
          Query.limit(500),
        ],
      );
      return snapshot.rows
          .map((row) => UserDownload.fromJson(_rowData(row)))
          .toList();
    } catch (e) {
      if (e is AppException) rethrow;
      throw DatabaseException('Failed to fetch user downloads',
          originalError: e);
    }
  }

  // Get donation statistics (admin)
  Future<Map<String, dynamic>> getDonationStatistics() async {
    try {
      // Completed live donations snapshot (excludes test transactions)
      final completedSnap = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        queries: [
          Query.equal('status', ['completed', 'success']),
          Query.limit(500),
        ],
      );

      double totalAmountNgn = 0;
      double totalAmountUsd = 0;
      int liveCompletedCount = 0;
      final donationsByType = <String, int>{
        for (final type in DonationType.values) type.name: 0,
      };
      for (final row in completedSnap.rows) {
        final data = _rowData(row);
        final isTest = data['is_test'] == true || data['is_test'] == 'true';
        if (isTest) continue;
        liveCompletedCount++;
        final amount = (data['amount'] as num?)?.toDouble() ?? 0;
        final currency = (data['currency'] ?? 'NGN').toString().toUpperCase();
        if (currency == 'USD') {
          totalAmountUsd += amount;
        } else {
          totalAmountNgn += amount;
        }
        final typeKey = (data['type'] ?? '').toString();
        if (donationsByType.containsKey(typeKey)) {
          donationsByType[typeKey] = (donationsByType[typeKey] ?? 0) + 1;
        }
      }

      // Recent donations
      final recentSnap = await _tables.listRows(
        databaseId: _databaseId,
        tableId: _donationsCollectionId,
        queries: [
          Query.equal('status', ['completed', 'success']),
          Query.orderDesc('completed_at'),
          Query.limit(20),
        ],
      );
      final recentDonations = recentSnap.rows
          .map((row) => _rowData(row))
          .where((d) => d['is_test'] != true && d['is_test'] != 'true')
          .take(10)
          .toList();

      return {
        'total_amount': totalAmountNgn,
        'total_amount_ngn': totalAmountNgn,
        'total_amount_usd': totalAmountUsd,
        'total_donations': liveCompletedCount,
        'donations_by_type': donationsByType,
        'recent_donations': recentDonations,
      };
    } catch (e) {
      throw DatabaseException('Failed to fetch donation statistics',
          originalError: e);
    }
  }

  // Validate minimum donation amount with currency awareness
  bool validateDonationAmount(DonationType type, double amount,
      {String currency = DonationConstants.defaultCurrency}) {
    final minimumAmount = getMinimumDonationAmount(type, currency: currency);
    return amount >= minimumAmount;
  }

  // Get minimum donation amount for type with currency awareness
  double getMinimumDonationAmount(DonationType type,
      {String currency = DonationConstants.defaultCurrency}) {
    // Get region code from currency
    String? regionCode;
    DonationConstants.currencyByRegion.forEach((region, curr) {
      if (curr == currency) {
        regionCode = region;
      }
    });

    // Default to US if region not found
    regionCode ??= 'US';

    switch (type) {
      case DonationType.tractProduction:
        // Tract download / share donations use the configured
        // regional tract production minimum.
        return DonationConstants.tractDonationByRegion[regionCode] ??
            DonationConstants.minimumTractDonation;
      case DonationType.generalSupport:
      case DonationType.appMaintenance:
        switch (currency.toUpperCase()) {
          case 'NGN':
            // Standard production minimum donation


            return 7500.0;
          case 'USD':
          default:
            return 5.0;
        }
    }
  }

  // Process payment with Paystack
  Future<Map<String, dynamic>> processPaystackPayment({
    required BuildContext context,
    required String donationId,
    required double amount,
    required String currency,
    required String email,
    bool isRecurringMonthly = false,
    double? exchangeRateUsdNgn,
  }) async {
    try {
      // Get the donation record
      var donation = _checkoutDrafts[donationId];
      if (donation == null) {
        try {
          final row = await _tables.getRow(
            databaseId: _databaseId,
            tableId: _donationsCollectionId,
            rowId: AppwriteIdUtils.toValidUid(donationId),
          );
          donation = DonationRecord.fromJson(_rowData(row));
        } catch (e) {
          // APK guest checkouts may use an in-memory draft when the earlier
          // TablesDB write was denied; never block Paystack on this lookup.
          _logger.error('Donation draft lookup failed; using fallback', e);
          donation = null;
        }
      }

      // Ensure context is still valid before using it across async boundary
      if (!context.mounted) {
        return {
          'success': false,
          'message': 'Context not mounted',
          'donation_id': donationId,
        };
      }
      // Use PaymentService to process the payment
      final donorName = donation?.metadata?['donor_name'] as String? ??
          ((donation?.userName.isNotEmpty ?? false)
              ? donation!.userName
              : null) ??
          donation?.userEmail ??
          email;
      final baseMetadata = {
        'app_id': 'alive_nigeria_app',
        'source': 'alive_ng_app',
        'donation_id': donationId,
        'appwrite_user_id': donation?.userId ?? 'guest',
        'donation_type': donation?.type.name ?? 'generalSupport',
        'material_title': donation?.materialTitle,
        'donor_name': donorName,
        'donor_email': donation?.userEmail ?? email,
        'amount': amount,
        'amount_minor': (amount * 100).round(),
        if (currency.toUpperCase() == 'NGN') 'amount_ngn': amount,
        if (donation?.metadata?['purpose_id'] != null)
          'purpose_id': donation!.metadata!['purpose_id'],
        if (donation?.metadata?['project_title'] != null)
          'project_title': donation!.metadata!['project_title'],
        if (donation?.metadata?['project_id'] != null)
          'project_id': donation!.metadata!['project_id'],
        if (donation?.metadata?['project_ids'] != null)
          'project_ids': donation!.metadata!['project_ids'],
        if (donation?.metadata?['fund_designation'] != null)
          'fund_designation': donation!.metadata!['fund_designation'],
        if (donation?.metadata?['fund_designations'] != null)
          'fund_designations': donation!.metadata!['fund_designations'],
        if (donation?.metadata?['split_count'] != null)
          'split_count': donation!.metadata!['split_count'],
        if (donation?.metadata?['split_percent'] != null)
          'split_percent': donation!.metadata!['split_percent'],
        'currency': currency,
        'recurring': isRecurringMonthly,
        if (donation?.materialId != null) 'material_id': donation!.materialId,
        // Fresh display rate so the server bills the donor-visible USD->NGN
        // conversion instead of a stale hardcoded value.
        if (exchangeRateUsdNgn != null)
          'exchange_rate_usd_ngn': exchangeRateUsdNgn,
      };
      final paymentResult = isRecurringMonthly
          ? await _paymentService.processMonthlyDonation(
              amount: amount,
              email: email,
              currency: currency,
              reference: donationId,
              metadata: baseMetadata,
            )
          : await _paymentService.processDonation(
              amount: amount,
              email: email,
              currency: currency,
              reference: donationId,
              metadata: baseMetadata,
            );

      _checkoutDrafts.remove(donationId);

      // When the payment gateway confirms success inline (e.g. native SDK
      // checkout completed or dev-mode simulation), mark the donation as
      // completed immediately and trigger server-side receipt dispatch.
      if (paymentResult.success) {
        try {
          await updateDonationStatus(
            donationId,
            DonationStatus.completed,
            transactionId: paymentResult.reference,
          );
        } catch (e) {
          _logger.error('Failed to mark donation completed', e);
        }

        // Trigger server-side verification which also sends the Resend receipt
        try {
          await AlwaysOnApiClient.instance.postFireAndForget(
            path: '/api/paystack',
            fallbackFunctionId: AppwriteBackendConfig.paystackPaymentsFunctionId,
            body: {
              'action': 'verify_transaction',
              // Paystack verifies by ITS reference, not our local donation id.
              'reference': paymentResult.reference ?? donationId,
            },
          );
        } catch (e) {
          _logger.warning('Functions SDK verification note: $e. Using direct HTTP fallback...');
          try {
            final uri = Uri.parse(
              '${appwriteClient.endPoint}/functions/${AppwriteBackendConfig.paystackPaymentsFunctionId}/executions',
            );
            final client = http.Client();
            try {
              await client.post(
                uri,
                headers: {
                  'X-Appwrite-Project': AppwriteBackendConfig.projectId,
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'body': jsonEncode({
                    'action': 'verify_transaction',
                    'reference': paymentResult.reference ?? donationId,
                  }),
                  'async': true,
                  'method': 'POST',
                }),
              );
            } finally {
              client.close();
            }
          } catch (httpErr) {
            _logger.error('Failed to trigger server-side verification', httpErr);
          }
        }

        return {
          'success': true,
          'initialized': true,
          'message': paymentResult.message,
          'donation_id': donationId,
          'transaction_id': paymentResult.reference,
        };
      }

      // Update the local row truthfully: only mark `initialized` if checkout
      // actually opened; otherwise record `cancelled` or `failed`.
      final nextStatus = paymentResult.initialized
          ? 'initialized'
          : (paymentResult.cancelled ? 'cancelled' : 'failed');
      try {
        await _tables.updateRow(
          databaseId: _databaseId,
          tableId: _donationsCollectionId,
          rowId: AppwriteIdUtils.toValidUid(donationId),
          data: {
            'status': nextStatus,
            'updated_at': DateTime.now().toIso8601String(),
          },
        );
      } catch (e) {
        _logger.error('Failed to mark donation $nextStatus', e);
      }
      return {
        'success': false,
        'initialized': paymentResult.initialized,
        'cancelled': paymentResult.cancelled,
        'message': paymentResult.message,
        'donation_id': donationId,
        'reference': paymentResult.reference ?? donationId,
      };
    } catch (e) {
      _logger.error('Error processing Paystack payment', e);
      return {
        'success': false,
        'message': ErrorHandler.getUserFriendlyMessage(
          e,
          'Unable to complete donation. Please check your internet connection and try again.',
        ),
        'donation_id': donationId,
        'initialized': false,
      };
    }
  }

  /// Verifies a Paystack transaction against the backend by [reference].
  Future<Map<String, dynamic>> verifyPaystackTransaction(
    String reference,
  ) async {
    final cleanRef = reference.trim();
    if (cleanRef.isEmpty) {
      return {
        'success': false,
        'message': 'Missing payment reference.',
      };
    }
    try {
      Map<String, dynamic>? payload;
      try {
        final resp = await AlwaysOnApiClient.instance.post(
          path: '/api/paystack',
          fallbackFunctionId: AppwriteBackendConfig.paystackPaymentsFunctionId,
          body: {
            'action': 'verify_transaction',
            'reference': cleanRef,
          },
          timeout: const Duration(seconds: 18),
        );
        if (resp.data.isNotEmpty) {
          payload = resp.data;
        }
      } catch (e) {
        _logger.warning('AlwaysOn verify note: $e; trying direct HTTP...');
      }

      if (payload == null) {
        final uri = Uri.parse(
          '${appwriteClient.endPoint}/functions/${AppwriteBackendConfig.paystackPaymentsFunctionId}/executions',
        );
        final client = http.Client();
        try {
          final response = await client
              .post(
                uri,
                headers: {
                  'X-Appwrite-Project': AppwriteBackendConfig.projectId,
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'body': jsonEncode({
                    'action': 'verify_transaction',
                    'reference': cleanRef,
                  }),
                  'async': false,
                  'method': 'POST',
                }),
              )
              .timeout(const Duration(seconds: 20));
          if (response.statusCode >= 200 && response.statusCode < 300) {
            final execMap = jsonDecode(response.body);
            if (execMap is Map<String, dynamic>) {
              final respBody = execMap['responseBody']?.toString() ??
                  execMap['response']?.toString() ??
                  '';
              if (respBody.trim().isNotEmpty) {
                final decoded = jsonDecode(respBody);
                if (decoded is Map<String, dynamic>) {
                  payload = decoded;
                }
              }
            }
          }
        } finally {
          client.close();
        }
      }

      final isSuccess = payload != null &&
          (payload['status'] == 'success' ||
              payload['status'] == true ||
              payload['success'] == true ||
              payload['data']?['status'] == 'success');
      return {
        'success': isSuccess,
        'message': payload?['message']?.toString() ??
            (isSuccess
                ? 'Payment verified successfully.'
                : 'Payment is not yet confirmed. If you completed checkout, wait a moment and tap Verify again.'),
        if (payload != null) 'data': payload,
      };
    } catch (e) {
      return {
        'success': false,
        'message': ErrorHandler.getUserFriendlyMessage(
          e,
          'Could not verify payment right now. Please check your connection and try again.',
        ),
      };
    }
  }

  Future<void> submitGiftContribution({
    required String giftType,
    required String fullName,
    required String email,
    required String phone,
    String? itemType,
    String? quantity,
    String? estimatedValue,
    String? deliveryPreference,
    String? location,
    String? skillsOrService,
    String? availability,
    String? description,
  }) async {
    try {
      final user = await _currentUser();
      await _tables.createRow(
        databaseId: _databaseId,
        tableId: AppwriteBackendConfig.giftSubmissionsCollectionId,
        rowId: ID.unique(),
        data: _appwriteData({
          'gift_type': giftType,
          'user_id': user?.uid,
          'full_name': fullName,
          'email': email,
          'phone': phone,
          if (itemType != null && itemType.trim().isNotEmpty)
            'item_type': itemType,
          if (quantity != null && quantity.trim().isNotEmpty)
            'quantity': quantity,
          if (estimatedValue != null && estimatedValue.trim().isNotEmpty)
            'estimated_value': estimatedValue,
          if (deliveryPreference != null &&
              deliveryPreference.trim().isNotEmpty)
            'delivery_preference': deliveryPreference,
          if (location != null && location.trim().isNotEmpty)
            'location': location,
          if (skillsOrService != null && skillsOrService.trim().isNotEmpty)
            'skills_or_service': skillsOrService,
          if (availability != null && availability.trim().isNotEmpty)
            'availability': availability,
          if (description != null && description.trim().isNotEmpty)
            'description': description,
          'status': 'submitted',
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        }),
      );
    } catch (e) {
      throw DatabaseException('Failed to submit gift contribution',
          originalError: e);
    }
  }
}
