import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/bible_verses.dart' show BibleVerse;
import '../constants/curated_verse_bundles.dart';
import '../models/bible_game_models.dart';
import 'appwrite_client.dart';
import 'bible_source.dart';
import 'offline_bible_service.dart';

/// Offline-first persistence & automatic cloud sync for the ALIVE Bible Game.
///
/// - **100% Offline-First:** All reads and writes hit [SharedPreferences]
///   immediately so the game never blocks on network connectivity.
/// - **Automatic Cloud Sync:** When the user is signed in and online, state is
///   merged with and backed up to Appwrite Account Preferences (`prefs.data`
///   under key `bible_game_sync_v1`), requiring zero extra database schema.
class BibleGamePreferencesService {
  BibleGamePreferencesService._();
  static final BibleGamePreferencesService instance =
      BibleGamePreferencesService._();

  static const String _localStorageKey = 'alive_bible_game_state_v1';
  static const String _cloudPrefsKey = 'bible_game_sync_v1';
  static const List<String> _supportedGameVersions = ['KJV', 'NKJV', 'NIV'];

  bool _initialized = false;
  bool _cloudSyncInFlight = false;

  BibleGameSettings _settings = BibleGameSettings.defaults();
  List<VersePackEntry> _myVersePack = [];
  List<String> _activeBundleIds = [];
  List<VerseBundle> _customBundles = [];
  Map<String, List<VersePackEntry>> _bundleExtraPassages = {};
  BibleGameLocalStats _stats = const BibleGameLocalStats();

  BibleGameSettings get settings => _settings;
  List<VersePackEntry> get myVersePack => List.unmodifiable(_myVersePack);
  List<String> get activeBundleIds => List.unmodifiable(_activeBundleIds);
  List<VerseBundle> get customBundles => List.unmodifiable(_customBundles);
  BibleGameLocalStats get localStats => _stats;

  /// Extra passages added by the user to a specific curated or custom bundle.
  List<VersePackEntry> extraPassagesForBundle(String bundleId) =>
      List.unmodifiable(_bundleExtraPassages[bundleId] ?? const []);

  /// All available bundles (built-in curated + user custom), with any
  /// user-added extra passages seamlessly merged in.
  List<VerseBundle> get allBundles => [
        ...CuratedVerseBundles.all,
        ..._customBundles,
      ].map((b) {
        final extras = _bundleExtraPassages[b.id];
        if (extras == null || extras.isEmpty) return b;
        return b.copyWith(passages: [...b.passages, ...extras]);
      }).toList();

  /// Only the bundles the user has added to their active library.
  List<VerseBundle> get activeBundles =>
      allBundles.where((b) => _activeBundleIds.contains(b.id)).toList();

  /// Initialize from local storage immediately, then kick off background cloud sync.
  Future<void> ensureLoaded({bool triggerCloudSync = true}) async {
    if (!_initialized) {
      await _loadFromLocal();
      _initialized = true;
    }
    if (triggerCloudSync) {
      unawaited(syncWithCloud());
    }
  }

  /// Reset in-memory state (useful for unit tests).
  @visibleForTesting
  void resetForTest() {
    _initialized = false;
    _cloudSyncInFlight = false;
    _settings = BibleGameSettings.defaults();
    _myVersePack = [];
    _activeBundleIds = [];
    _customBundles = [];
    _bundleExtraPassages = {};
    _stats = const BibleGameLocalStats();
  }

  Future<void> _loadFromLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_localStorageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final payload = BibleGameSyncPayload.fromJsonString(raw);
        _settings = payload.settings;
        _myVersePack = payload.myVersePack;
        _activeBundleIds = payload.activeBundleIds;
        _customBundles = payload.customBundles;
        _bundleExtraPassages = Map<String, List<VersePackEntry>>.from(
          payload.bundleExtraPassages,
        );
        _stats = payload.stats;
      }
    } catch (e) {
      debugPrint('BibleGamePreferencesService local load warning: $e');
    }
  }

  BibleGameSyncPayload _currentPayload() => BibleGameSyncPayload(
        settings: _settings,
        myVersePack: _myVersePack,
        activeBundleIds: _activeBundleIds,
        customBundles: _customBundles,
        bundleExtraPassages: _bundleExtraPassages,
        stats: _stats,
      );

  Future<void> _saveLocalAndQueueCloud({bool pushCloud = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localStorageKey, _currentPayload().toJsonString());
    } catch (e) {
      debugPrint('BibleGamePreferencesService local save warning: $e');
    }
    if (pushCloud) {
      unawaited(_pushToCloudSilent());
    }
  }

  /// Two-way merge with Appwrite Account Prefs. Fails silently when offline or guest.
  Future<bool> syncWithCloud() async {
    if (_cloudSyncInFlight) return false;
    _cloudSyncInFlight = true;
    try {
      final remotePrefs = await appwriteAccount.getPrefs();
      final remoteRaw = remotePrefs.data[_cloudPrefsKey];
      if (remoteRaw is String && remoteRaw.trim().isNotEmpty) {
        final remote = BibleGameSyncPayload.fromJsonString(remoteRaw);
        _mergePayload(remote);
        await _saveLocalAndQueueCloud(pushCloud: false);
      }
      await _pushToCloudSilent(existingPrefsData: remotePrefs.data);
      return true;
    } catch (_) {
      // Offline, guest mode, or Appwrite not initialized (e.g., unit tests).
      return false;
    } finally {
      _cloudSyncInFlight = false;
    }
  }

  Future<void> _pushToCloudSilent({
    Map<String, dynamic>? existingPrefsData,
  }) async {
    try {
      final currentData = Map<String, dynamic>.from(
        existingPrefsData ?? (await appwriteAccount.getPrefs()).data,
      );
      currentData[_cloudPrefsKey] = _currentPayload().toJsonString();
      await appwriteAccount.updatePrefs(prefs: currentData);
    } catch (_) {
      // Silently ignore when offline or signed out; local storage stays authoritative.
    }
  }

  /// Conflict-free merge between local and cloud state.
  @visibleForTesting
  void mergePayloadForTest(BibleGameSyncPayload remote) => _mergePayload(remote);

  void _mergePayload(BibleGameSyncPayload remote) {
    // 1. Settings: newest timestamp wins
    if (remote.settings.updatedAt.isAfter(_settings.updatedAt)) {
      _settings = remote.settings;
    }

    // 2. My Verse Pack: union by canonicalKey, keeping higher mastery/practiceCount
    final packByKey = <String, VersePackEntry>{
      for (final e in _myVersePack) e.canonicalKey: e,
    };
    for (final r in remote.myVersePack) {
      final existing = packByKey[r.canonicalKey];
      if (existing == null) {
        packByKey[r.canonicalKey] = r;
      } else {
        final mergedStatus =
            r.status.index > existing.status.index ? r.status : existing.status;
        packByKey[r.canonicalKey] = existing.copyWith(
          status: mergedStatus,
          practiceCount: max(existing.practiceCount, r.practiceCount),
          bestAccuracy: max(existing.bestAccuracy, r.bestAccuracy),
        );
      }
    }
    _myVersePack = packByKey.values.toList()
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));

    // 3. Active Bundle IDs: union
    final mergedBundleIds = <String>{
      ..._activeBundleIds,
      ...remote.activeBundleIds,
    };
    _activeBundleIds = mergedBundleIds.toList();

    // 4. Custom Bundles: union by ID (keeping larger passage list if conflict)
    final customById = <String, VerseBundle>{
      for (final b in _customBundles) b.id: b,
    };
    for (final rb in remote.customBundles) {
      final existing = customById[rb.id];
      if (existing == null || rb.passages.length > existing.passages.length) {
        customById[rb.id] = rb;
      }
    }
    _customBundles = customById.values.toList();

    // 4b. User-added extra passages per bundle: union by canonicalKey
    final mergedExtras = <String, List<VersePackEntry>>{
      for (final e in _bundleExtraPassages.entries)
        e.key: List<VersePackEntry>.from(e.value),
    };
    remote.bundleExtraPassages.forEach((bundleId, list) {
      final current = mergedExtras.putIfAbsent(bundleId, () => []);
      final seen = current.map((p) => p.canonicalKey).toSet();
      for (final p in list) {
        if (seen.add(p.canonicalKey)) {
          current.add(p);
        }
      }
    });
    _bundleExtraPassages = mergedExtras;

    // 5. Stats: monotonic max per counter
    _stats = _stats.mergeMax(remote.stats);
  }

  // ---------------------------------------------------------------------------
  // Mutations
  // ---------------------------------------------------------------------------

  Future<void> updateSettings(BibleGameSettings updated) async {
    await ensureLoaded(triggerCloudSync: false);
    _settings = updated.copyWith(updatedAt: DateTime.now().toUtc());
    await _saveLocalAndQueueCloud();
  }

  Future<bool> addPassageToPack(VersePackEntry entry) async {
    await ensureLoaded(triggerCloudSync: false);
    final exists =
        _myVersePack.any((e) => e.canonicalKey == entry.canonicalKey);
    if (exists) return false;
    _myVersePack = [entry, ..._myVersePack];
    _stats = _stats.copyWith(
      customVersesAdded: max(_stats.customVersesAdded + 1, _myVersePack.length),
    );
    await _saveLocalAndQueueCloud();
    return true;
  }

  Future<void> removePassageFromPack(String entryId) async {
    await ensureLoaded(triggerCloudSync: false);
    _myVersePack = _myVersePack.where((e) => e.id != entryId).toList();
    if (_myVersePack.isEmpty &&
        _settings.activeSource == GameVerseSource.myVersePack) {
      _settings = _settings.copyWith(
        activeSource: GameVerseSource.defaultPool,
      );
    }
    await _saveLocalAndQueueCloud();
  }

  Future<void> toggleBundleActive(String bundleId) async {
    await ensureLoaded(triggerCloudSync: false);
    if (_activeBundleIds.contains(bundleId)) {
      _activeBundleIds =
          _activeBundleIds.where((id) => id != bundleId).toList();
      if (_settings.selectedBundleId == bundleId) {
        _settings = _settings.copyWith(clearSelectedBundleId: true);
      }
      if (_activeBundleIds.isEmpty &&
          _settings.activeSource == GameVerseSource.activeBundles) {
        _settings = _settings.copyWith(
          activeSource: GameVerseSource.defaultPool,
        );
      }
    } else {
      _activeBundleIds = [..._activeBundleIds, bundleId];
      _stats = _stats.copyWith(
        bundlesAdded: max(_stats.bundlesAdded + 1, _activeBundleIds.length),
      );
    }
    await _saveLocalAndQueueCloud();
  }

  Future<void> addCustomBundle(VerseBundle bundle) async {
    await ensureLoaded(triggerCloudSync: false);
    _customBundles = [bundle, ..._customBundles];
    if (!_activeBundleIds.contains(bundle.id)) {
      _activeBundleIds = [..._activeBundleIds, bundle.id];
      _stats = _stats.copyWith(
        bundlesAdded: max(_stats.bundlesAdded + 1, _activeBundleIds.length),
      );
    }
    await _saveLocalAndQueueCloud();
  }

  Future<void> deleteCustomBundle(String bundleId) async {
    await ensureLoaded(triggerCloudSync: false);
    _customBundles = _customBundles.where((b) => b.id != bundleId).toList();
    _activeBundleIds = _activeBundleIds.where((id) => id != bundleId).toList();
    _bundleExtraPassages.remove(bundleId);
    if (_settings.selectedBundleId == bundleId) {
      _settings = _settings.copyWith(clearSelectedBundleId: true);
    }
    await _saveLocalAndQueueCloud();
  }

  /// Add an extra passage to ANY bundle (curated or custom), deduplicated by
  /// canonical reference. Synced offline + cloud.
  Future<bool> addPassageToBundle(String bundleId, VersePackEntry entry) async {
    await ensureLoaded(triggerCloudSync: false);
    final bundle = allBundles.where((b) => b.id == bundleId).firstOrNull;
    if (bundle == null) return false;
    if (bundle.passages.any((p) => p.canonicalKey == entry.canonicalKey)) {
      return false;
    }

    if (bundle.isCustom) {
      _customBundles = _customBundles.map((b) {
        if (b.id == bundleId) {
          return b.copyWith(passages: [...b.passages, entry]);
        }
        return b;
      }).toList();
    } else {
      final current = List<VersePackEntry>.from(
        _bundleExtraPassages[bundleId] ?? const [],
      );
      current.add(entry);
      _bundleExtraPassages[bundleId] = current;
    }

    _stats = _stats.copyWith(customVersesAdded: _stats.customVersesAdded + 1);
    await _saveLocalAndQueueCloud();
    return true;
  }

  /// Remove a user-added passage from a curated or custom bundle.
  Future<void> removePassageFromBundle(String bundleId, String entryId) async {
    await ensureLoaded(triggerCloudSync: false);
    final isCustom = _customBundles.any((b) => b.id == bundleId);
    if (isCustom) {
      _customBundles = _customBundles.map((b) {
        if (b.id == bundleId) {
          return b.copyWith(
            passages: b.passages.where((p) => p.id != entryId).toList(),
          );
        }
        return b;
      }).toList();
    } else {
      final current = _bundleExtraPassages[bundleId];
      if (current != null) {
        _bundleExtraPassages[bundleId] =
            current.where((p) => p.id != entryId).toList();
      }
    }
    await _saveLocalAndQueueCloud();
  }

  /// Record a completed verse challenge and update mastery + achievement stats.
  /// Returns newly unlocked achievement IDs (if any).
  Future<List<String>> recordVerseCompletion({
    required String reference,
    required bool isVoiceMode,
    required bool usedMeditation,
    required int accuracyPercent,
    required int currentScore,
  }) async {
    await ensureLoaded(triggerCloudSync: false);
    final beforeStats = _stats;

    // Update mastery status if this reference lives in My Verse Pack
    final normalizedRef = reference.toLowerCase().trim();
    _myVersePack = _myVersePack.map((entry) {
      if (entry.reference.toLowerCase().trim() == normalizedRef ||
          entry.reference
                  .toLowerCase()
                  .replaceFirst('psalms ', 'psalm ')
                  .trim() ==
              normalizedRef.replaceFirst('psalms ', 'psalm ')) {
        final nextCount = entry.practiceCount + 1;
        final nextBest = max(entry.bestAccuracy, accuracyPercent);
        final nextStatus = (nextCount >= 3 || nextBest >= 95)
            ? PassageMasteryStatus.mastered
            : PassageMasteryStatus.practicing;
        return entry.copyWith(
          status: nextStatus,
          practiceCount: nextCount,
          bestAccuracy: nextBest,
        );
      }
      return entry;
    }).toList();

    _stats = _stats.copyWith(
      versesCompleted: _stats.versesCompleted + 1,
      meditationCompletions:
          _stats.meditationCompletions + (usedMeditation ? 1 : 0),
      perfectScores: _stats.perfectScores + (accuracyPercent >= 98 ? 1 : 0),
      voiceCompletions: _stats.voiceCompletions + (isVoiceMode ? 1 : 0),
      fillGapCompletions: _stats.fillGapCompletions + (isVoiceMode ? 0 : 1),
      highestScore: max(_stats.highestScore, currentScore),
    );

    await _saveLocalAndQueueCloud();

    // Detect newly crossed Bible Game achievement thresholds
    final newlyUnlocked = <String>[];
    if (beforeStats.versesCompleted < 1 && _stats.versesCompleted >= 1) {
      newlyUnlocked.add('game_first');
    }
    if (beforeStats.meditationCompletions < 5 &&
        _stats.meditationCompletions >= 5) {
      newlyUnlocked.add('game_meditator');
    }
    if (beforeStats.perfectScores < 1 && _stats.perfectScores >= 1) {
      newlyUnlocked.add('game_perfect');
    }
    if (beforeStats.versesCompleted < 10 && _stats.versesCompleted >= 10) {
      newlyUnlocked.add('game_ten');
    }
    if (beforeStats.versesCompleted < 25 && _stats.versesCompleted >= 25) {
      newlyUnlocked.add('game_champion');
    }
    return newlyUnlocked;
  }

  // ---------------------------------------------------------------------------
  // Offline Passage Resolution (SQLite bible.db -> BibleSource fallback)
  // ---------------------------------------------------------------------------

  /// Returns the active list of [VersePackEntry]s for non-default sources.
  List<VersePackEntry> getActiveCustomEntries() {
    switch (_settings.activeSource) {
      case GameVerseSource.defaultPool:
        return const [];
      case GameVerseSource.myVersePack:
        return _myVersePack;
      case GameVerseSource.activeBundles:
        if (_settings.selectedBundleId != null) {
          final focused = allBundles
              .where((b) => b.id == _settings.selectedBundleId)
              .toList();
          if (focused.isNotEmpty) return focused.first.passages;
        }
        return _dedupeEntries(activeBundles.expand((b) => b.passages));
      case GameVerseSource.combined:
        return _dedupeEntries([
          ..._myVersePack,
          ...activeBundles.expand((b) => b.passages),
        ]);
    }
  }

  List<VersePackEntry> _dedupeEntries(Iterable<VersePackEntry> entries) {
    final seen = <String>{};
    final result = <VersePackEntry>[];
    for (final e in entries) {
      if (seen.add(e.canonicalKey)) {
        result.add(e);
      }
    }
    return result;
  }

  /// Resolves a [VersePackEntry] into a full [BibleVerse] across KJV/NKJV/NIV
  /// completely offline using [OfflineBibleService] (`bible.db`), falling back
  /// to [BibleSource] if needed.
  Future<BibleVerse?> resolveEntryToBibleVerse(
    VersePackEntry entry, {
    String preferredVersion = 'KJV',
  }) async {
    final textMap = <String, String>{};
    final versionsToLoad = <String>{
      preferredVersion,
      ..._supportedGameVersions,
    };

    for (final version in versionsToLoad) {
      final resolved = await resolvePassageText(
        book: entry.book,
        chapter: entry.chapter,
        startVerse: entry.startVerse,
        endVerse: entry.endVerse,
        version: version,
      );
      if (resolved != null && resolved.trim().isNotEmpty) {
        textMap[version] = resolved.trim();
      }
    }

    // Fallback: check bundled BibleSource corpus by reference
    if (textMap.isEmpty) {
      final targetRef = entry.reference.toLowerCase();
      final altRef = targetRef.replaceFirst('psalms ', 'psalm ');
      for (final v in BibleSource.instance.dailyCorpus) {
        final vRef = v.reference.toLowerCase();
        if (vRef == targetRef || vRef == altRef) {
          return v;
        }
      }
      return null;
    }

    // Ensure every game version key has a fallback value if a translation lacked that book
    final fallbackText =
        textMap[preferredVersion] ?? textMap['KJV'] ?? textMap.values.first;
    for (final v in _supportedGameVersions) {
      textMap.putIfAbsent(v, () => fallbackText);
    }

    return BibleVerse(
      reference: entry.reference,
      text: textMap,
    );
  }

  /// Fetch plain concatenated text for a single verse or verse range offline.
  Future<String?> resolvePassageText({
    required String book,
    required int chapter,
    required int startVerse,
    required int endVerse,
    required String version,
  }) async {
    try {
      final bibleChapter = await OfflineBibleService().getBibleChapter(
        book: book,
        chapter: chapter,
        version: version,
        language: 'en',
        prefetch: false,
      );
      if (bibleChapter == null || bibleChapter.verses.isEmpty) return null;

      final selected = bibleChapter.verses
          .where((v) => v.number >= startVerse && v.number <= endVerse)
          .toList()
        ..sort((a, b) => a.number.compareTo(b.number));

      if (selected.isEmpty) return null;
      return selected
          .map((v) => v.text.replaceAll(RegExp(r'\s+'), ' ').trim())
          .where((t) => t.isNotEmpty)
          .join(' ');
    } catch (e) {
      debugPrint('resolvePassageText($book $chapter:$startVerse-$endVerse, $version) error: $e');
      return null;
    }
  }
}
