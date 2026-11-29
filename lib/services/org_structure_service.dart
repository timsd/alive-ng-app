import 'dart:async';

import '../config/appwrite_backend_config.dart';
import '../config/org_structure.dart';
import 'appwrite_client.dart';
import '../utils/logger.dart';
import 'appwrite_facade.dart';

/// A single office definition loaded from Appwrite (or seed data).
///
/// This is the *office* (e.g. "Director of Evangelism"), not the person in it.
/// The person is in [holderName] and can change without touching the office.
class DynamicOrgOffice {
  final String id;
  final String title;
  final String iconName;
  final String? reportsTo;
  final String? holderName;
  final String? holderEmail;
  final String? holderUserId;
  final bool namesRestrictedToLeadership;
  final List<String> memberNames;

  const DynamicOrgOffice({
    required this.id,
    required this.title,
    required this.iconName,
    this.reportsTo,
    this.holderName,
    this.holderEmail,
    this.holderUserId,
    this.namesRestrictedToLeadership = false,
    this.memberNames = const [],
  });

  /// Build from Appwrite document (org_offices + org_office_holders merged).
  factory DynamicOrgOffice.fromDocument(Map<String, dynamic> doc) {
    return DynamicOrgOffice(
      id: (doc['office_id'] as String? ?? doc['\$id'] as String? ?? '').trim(),
      title: (doc['title'] as String? ?? doc['office_title'] as String? ?? '').trim(),
      iconName: (doc['icon_name'] as String? ?? 'work').trim(),
      reportsTo: _clean(doc['reports_to']),
      holderName: _clean(doc['holder_name'] ?? doc['full_name']),
      holderEmail: _clean(doc['holder_email'] ?? doc['email']),
      holderUserId: _clean(doc['holder_user_id'] ?? doc['user_id']),
      namesRestrictedToLeadership: doc['restricted_names'] == true,
      memberNames: _parseList(doc['member_names']),
    );
  }

  /// Build from the local seed constant.
  factory DynamicOrgOffice.fromSeed(OrgOffice seed) => DynamicOrgOffice(
        id: seed.id,
        title: seed.title,
        iconName: seed.iconName,
        reportsTo: seed.reportsTo,
        holderName: seed.holderName,
        namesRestrictedToLeadership: seed.namesRestrictedToLeadership,
        memberNames: seed.memberNames,
      );

  static String? _clean(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static List<String> _parseList(dynamic value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    if (value is String && value.isNotEmpty) {
      return value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }
}

/// Loads the org-chart (offices + current holders) from Appwrite, falling back
/// to [kOrgOffices] when the server is unreachable.
///
/// **The office never changes; only the person holding it can change.**
///
/// Consumers should call e.g. [getDirectors], [getPresidentName],
/// [getOfficeHolder] instead of reading [kOrgOffices] directly.
class OrgStructureService {
  OrgStructureService._();
  static final OrgStructureService instance = OrgStructureService._();

  static final Logger _logger = Logger('OrgStructureService');
  static const Duration _cacheDuration = Duration(minutes: 5);

  static final TablesDB _tables = TablesDB(appwriteClient);

  List<DynamicOrgOffice>? _cache;
  List<Map<String, dynamic>>? _activeHolderRowsCache;
  DateTime? _cachedAt;
  bool _loading = false;
  Completer<List<DynamicOrgOffice>>? _inFlight;

  /// All offices, loaded from Appwrite or seed data.
  Future<List<DynamicOrgOffice>> getOffices({bool forceRefresh = false}) {
    return _load(forceRefresh: forceRefresh);
  }

  /// Pure helper that turns raw `org_office_holders` rows into grouped
  /// [OrgPerson] records matching the Leadership Directory exactly — even for
  /// leaders whose email/user account has not been linked yet.
  static List<OrgPerson> buildLeadershipPeopleFromHolderRows(
    List<Map<String, dynamic>> rawRows, {
    List<DynamicOrgOffice> officeDefs = const [],
  }) {
    final officeDefById = <String, DynamicOrgOffice>{
      for (final o in officeDefs) o.id.toLowerCase(): o,
    };

    final activeRows = rawRows.where((r) {
      final isCurrent = r['is_current'] != false && r['is_current'] != 'false';
      final status = (r['status'] ?? '').toString().toLowerCase().trim();
      return isCurrent && status != 'archived' && status != 'completed';
    }).toList();

    if (activeRows.isEmpty) return const [];

    // Group by normalized person name so dual-role leaders (e.g. Executive
    // President + Board of Directors) stay merged under one OrgPerson while
    // preserving their exact display casing.
    final displayNames = <String, String>{};
    final officesByPerson = <String, List<OrgOffice>>{};

    for (final row in activeRows) {
      final name = (row['full_name'] ?? row['holder_name'] ?? '')
          .toString()
          .trim();
      if (name.isEmpty) continue;

      final rawOid = (row['office_id'] ?? '').toString().trim();
      final oidLower = rawOid.toLowerCase();
      final isTrustee =
          oidLower == 'trustee' || oidLower == 'board_of_trustees';
      final isBod = oidLower == 'bod' || oidLower == 'board_of_directors';

      final def = officeDefById[oidLower];
      final seed = orgOfficeById(rawOid) ?? orgOfficeById(oidLower);

      final rawTitle = (row['office_title'] ?? '').toString().trim();
      final title = rawTitle.isNotEmpty
          ? rawTitle
          : (def?.title.isNotEmpty == true
              ? def!.title
              : (seed?.title ??
                  (isTrustee
                      ? 'Trustee'
                      : (isBod ? 'Board of Directors' : 'Director'))));

      final iconName = def?.iconName ??
          seed?.iconName ??
          (isTrustee
              ? (oidLower == 'board_of_trustees' ? 'shield' : 'verified_user')
              : (isBod ? 'business_center' : 'work'));

      final office = OrgOffice(
        id: rawOid.isNotEmpty ? oidLower : (isTrustee ? 'trustee' : (isBod ? 'bod' : 'director')),
        title: title,
        iconName: iconName,
        reportsTo: def?.reportsTo ?? seed?.reportsTo,
        holderName: name,
        namesRestrictedToLeadership: isTrustee || isBod,
      );

      final key = name.toLowerCase();
      displayNames.putIfAbsent(key, () => name);
      final list = officesByPerson.putIfAbsent(key, () => <OrgOffice>[]);
      final alreadyHasSameOffice = list.any(
        (o) =>
            o.id.toLowerCase() == office.id.toLowerCase() &&
            o.title.toLowerCase() == office.title.toLowerCase(),
      );
      if (!alreadyHasSameOffice) {
        list.add(office);
      }
    }

    return officesByPerson.entries
        .map((e) => OrgPerson(name: displayNames[e.key]!, offices: e.value))
        .toList(growable: false);
  }

  /// Grouped leadership roster built from live Appwrite `org_office_holders`
  /// (same source of truth as the Leadership Directory), falling back to
  /// `org_offices` / seed data only when `org_office_holders` has no active rows.
  Future<List<OrgPerson>> getLeadershipPeople({bool forceRefresh = false}) async {
    final offices = await _load(forceRefresh: forceRefresh);
    final liveHolders = _activeHolderRowsCache;
    if (liveHolders != null && liveHolders.isNotEmpty) {
      final fromHolders = buildLeadershipPeopleFromHolderRows(
        liveHolders,
        officeDefs: offices,
      );
      if (fromHolders.isNotEmpty) return fromHolders;
    }

    if (offices.isEmpty) return leadershipPeople;

    final people = <String, List<OrgOffice>>{};
    OrgOffice? findById(String id) {
      for (final o in offices) {
        if (o.id == id) {
          return OrgOffice(
            id: o.id,
            title: o.title,
            iconName: o.iconName,
            reportsTo: o.reportsTo,
            namesRestrictedToLeadership: o.namesRestrictedToLeadership,
          );
        }
      }
      return orgOfficeById(id);
    }

    void add(String name, OrgOffice office) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) return;
      final list = people.putIfAbsent(trimmed, () => <OrgOffice>[]);
      if (!list.any((o) => o.id == office.id)) list.add(office);
    }

    for (final office in offices) {
      final asOrgOffice = OrgOffice(
        id: office.id,
        title: office.title,
        iconName: office.iconName,
        reportsTo: office.reportsTo,
        namesRestrictedToLeadership: office.namesRestrictedToLeadership,
      );
      if (office.holderName != null && office.holderName!.trim().isNotEmpty) {
        add(office.holderName!, asOrgOffice);
      }
      if (office.memberNames.isEmpty) continue;

      final memberOffice = office.id == 'board_of_directors'
          ? (findById('bod') ??
              const OrgOffice(
                id: 'bod',
                title: 'Director (Board Member)',
                iconName: 'business_center',
                reportsTo: 'board_of_directors',
              ))
          : office.id == 'board_of_trustees'
              ? (findById('trustee') ??
                  const OrgOffice(
                    id: 'trustee',
                    title: 'Trustee (Board Member)',
                    iconName: 'verified_user',
                    reportsTo: null,
                    namesRestrictedToLeadership: true,
                  ))
              : null;

      if (memberOffice == null) continue;
      for (final member in office.memberNames) {
        if (member == office.holderName) continue;
        add(member, memberOffice);
      }
    }

    if (people.isEmpty) return leadershipPeople;
    return people.entries
        .map((e) => OrgPerson(name: e.key, offices: e.value))
        .toList(growable: false);
  }

  /// Directors: offices whose [reportsTo] is 'executive_president'.
  Future<List<DynamicOrgOffice>> getDirectors() async {
    final offices = await _load();
    return offices
        .where((o) => o.reportsTo == 'executive_president' && o.id != 'executive_president')
        .toList();
  }

  /// The full list of director *titles* (for dropdowns).
  Future<List<String>> getDirectorTitles() async {
    final dirs = await getDirectors();
    return dirs.map((d) => d.title).toList();
  }

  /// Returns the name of whoever currently holds the given office.
  Future<String?> getOfficeHolderName(String officeId) async {
    final offices = await _load();
    for (final o in offices) {
      if (o.id == officeId) return o.holderName;
    }
    return null;
  }

  /// Current Executive President name.
  Future<String> getPresidentName() async {
    final name = await getOfficeHolderName('executive_president');
    return name ?? 'Executive President';
  }

  /// Check if a user holds the Executive President office (by userId or name).
  Future<bool> isPresident({String? userId, String? name}) async {
    final offices = await _load();
    for (final o in offices) {
      if (o.id != 'executive_president') continue;
      if (userId != null && userId.isNotEmpty && o.holderUserId == userId) {
        return true;
      }
      if (name != null && name.isNotEmpty && o.holderName != null) {
        if (o.holderName!.toLowerCase().contains(name.toLowerCase())) {
          return true;
        }
      }
    }
    return false;
  }

  /// All Board of Directors members.
  Future<List<DynamicOrgOffice>> getBodMembers() async {
    final offices = await _load();
    return offices
        .where((o) =>
            o.id == 'board_of_directors' ||
            o.id == 'bod' ||
            o.reportsTo == 'board_of_directors')
        .toList();
  }

  /// Synchronous check from memory cache if a user is a BOD member.
  bool isBodMemberSync({String? userId, String? name}) {
    final list = _cache;
    if (list == null) return false;
    for (final o in list) {
      if (o.id == 'board_of_directors' ||
          o.id == 'bod' ||
          o.reportsTo == 'board_of_directors') {
        if (userId != null && userId.isNotEmpty && o.holderUserId == userId) {
          return true;
        }
        if (name != null && name.isNotEmpty && o.holderName != null) {
          if (o.holderName!.toLowerCase().contains(name.toLowerCase())) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// All Trustees.
  Future<List<DynamicOrgOffice>> getTrustees() async {
    final offices = await _load();
    return offices
        .where((o) =>
            o.id == 'board_of_trustees' || o.id == 'trustee')
        .toList();
  }

  /// Lookup a single office by its stable ID.
  Future<DynamicOrgOffice?> getOffice(String officeId) async {
    final offices = await _load();
    for (final o in offices) {
      if (o.id == officeId) return o;
    }
    return null;
  }

  /// Discards the cache; call after an admin changes an assignment.
  void invalidate() {
    _cache = null;
    _activeHolderRowsCache = null;
    _cachedAt = null;
  }

  Future<List<DynamicOrgOffice>> _load({bool forceRefresh = false}) {
    final cached = _cache;
    final at = _cachedAt;
    final fresh = cached != null &&
        at != null &&
        DateTime.now().difference(at) < _cacheDuration;
    if (fresh && !forceRefresh) return Future.value(cached);
    if (_loading && _inFlight != null) return _inFlight!.future;

    final completer = Completer<List<DynamicOrgOffice>>();
    _inFlight = completer;
    _loading = true;

    () async {
      try {
        // 1. Load office definitions from org_offices (non-fatal if empty/unreadable)
        List<dynamic> officeRows = const [];
        try {
          final officesResponse = await _tables.listRows(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.orgOfficesCollectionId,
            queries: [Query.limit(200)],
          );
          officeRows = officesResponse.rows;
        } catch (e) {
          _logger.warning('org_offices read skipped; relying on org_office_holders + seed: $e');
        }

        // 2. Load current holders from org_office_holders (same source of truth
        //    as Leadership Directory — filter out archived/completed rows).
        final holdersResponse = await _tables.listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.orgOfficeHoldersCollectionId,
          queries: [Query.limit(200)],
        );

        final activeHolderRows = holdersResponse.rows
            .map((r) => Map<String, dynamic>.from(r.data))
            .where((d) {
              final isCurrent =
                  d['is_current'] != false && d['is_current'] != 'false';
              final status =
                  (d['status'] ?? '').toString().toLowerCase().trim();
              return isCurrent && status != 'archived' && status != 'completed';
            })
            .toList();

        _activeHolderRowsCache = activeHolderRows;

        // Group active holders by office_id (supporting multi-holder offices
        // like BOD and Trustees without overwriting previous members!)
        final holdersByOfficeId = <String, List<Map<String, dynamic>>>{};
        for (final data in activeHolderRows) {
          final oid = (data['office_id'] as String? ?? '').trim().toLowerCase();
          if (oid.isNotEmpty) {
            holdersByOfficeId.putIfAbsent(oid, () => []).add(data);
          }
        }

        final allBodNames = <String>[
          for (final h in [
            ...?holdersByOfficeId['board_of_directors'],
            ...?holdersByOfficeId['bod'],
          ])
            if ((h['full_name'] ?? h['holder_name'] ?? '')
                .toString()
                .trim()
                .isNotEmpty)
              (h['full_name'] ?? h['holder_name']).toString().trim(),
        ];
        final allTrusteeNames = <String>[
          for (final h in [
            ...?holdersByOfficeId['board_of_trustees'],
            ...?holdersByOfficeId['trustee'],
          ])
            if ((h['full_name'] ?? h['holder_name'] ?? '')
                .toString()
                .trim()
                .isNotEmpty)
              (h['full_name'] ?? h['holder_name']).toString().trim(),
        ];

        // Single-entry override map for seed fallback compatibility
        final holderMap = <String, Map<String, dynamic>>{
          for (final entry in holdersByOfficeId.entries)
            if (entry.value.isNotEmpty) entry.key: entry.value.first,
        };

        // Merge: office definition + active holder(s)
        final result = <DynamicOrgOffice>[];
        for (final row in officeRows) {
          final officeData = Map<String, dynamic>.from(row.data);
          final oid = (officeData['office_id'] as String? ??
                  officeData['\$id'] as String? ??
                  '')
              .trim()
              .toLowerCase();

          final matchedHolders = holdersByOfficeId[oid];
          if (matchedHolders != null && matchedHolders.isNotEmpty) {
            final primary = matchedHolders.first;
            officeData['holder_name'] =
                primary['full_name'] ?? primary['holder_name'];
            officeData['holder_email'] =
                primary['email'] ?? primary['holder_email'];
            officeData['holder_user_id'] =
                primary['user_id'] ?? primary['holder_user_id'];
          }

          if ((oid == 'board_of_directors' || oid == 'bod') &&
              allBodNames.isNotEmpty) {
            officeData['member_names'] = allBodNames.toSet().toList();
          } else if ((oid == 'board_of_trustees' || oid == 'trustee') &&
              allTrusteeNames.isNotEmpty) {
            officeData['member_names'] = allTrusteeNames.toSet().toList();
          }

          result.add(DynamicOrgOffice.fromDocument(officeData));
        }

        if (result.isNotEmpty) {
          _cache = result;
          _cachedAt = DateTime.now();
          if (!completer.isCompleted) completer.complete(result);
          return;
        }

        // If Appwrite org_offices returned empty, fall back to seed + live holders
        _logger.info('org_offices collection empty; using seed data from kOrgOffices');
        _completeSeed(completer, holderMap);
      } catch (e, s) {
        _logger.error('Failed to load org offices from Appwrite; using seed data', e, s);
        _completeSeed(completer, const {});
      } finally {
        _loading = false;
        _inFlight = null;
      }
    }();

    return completer.future;
  }

  void _completeSeed(Completer<List<DynamicOrgOffice>> completer, Map<String, Map<String, dynamic>> holderOverrides) {
    final seedOffices = kOrgOffices.map((seed) {
      final o = DynamicOrgOffice.fromSeed(seed);
      // Override holder with Appwrite data if available
      if (holderOverrides.containsKey(o.id)) {
        final h = holderOverrides[o.id]!;
        return DynamicOrgOffice(
          id: o.id,
          title: o.title,
          iconName: o.iconName,
          reportsTo: o.reportsTo,
          holderName: DynamicOrgOffice._clean(h['full_name'] ?? h['holder_name']) ?? o.holderName,
          holderEmail: DynamicOrgOffice._clean(h['email'] ?? h['holder_email']),
          holderUserId: DynamicOrgOffice._clean(h['user_id'] ?? h['holder_user_id']),
          namesRestrictedToLeadership: o.namesRestrictedToLeadership,
          memberNames: o.memberNames,
        );
      }
      return o;
    }).toList();

    _cache = seedOffices;
    _cachedAt = DateTime.now();
    if (!completer.isCompleted) completer.complete(seedOffices);
  }
}

