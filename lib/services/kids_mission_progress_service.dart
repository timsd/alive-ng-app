import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'appwrite_client.dart';
import '../utils/logger.dart';

/// Offline-first per-user progress for Kids Missions with automatic Appwrite
/// Account Preferences cloud sync (`kids_mission_progress_v1`).
///
/// - **Offline-First:** Reads and writes hit [SharedPreferences] immediately so
///   kids' progress works offline and for guests without blocking the UI.
/// - **Cloud Sync:** When signed in and online, completed mission IDs, points,
///   and per-mission best scores merge conflict-free into Appwrite Account
///   Preferences so progress is never lost on uninstall or device switch.
class KidsMissionProgressService {
  static final KidsMissionProgressService _instance =
      KidsMissionProgressService._internal();
  factory KidsMissionProgressService() => _instance;
  KidsMissionProgressService._internal();

  static final Logger _logger = Logger('KidsMissionProgress');

  static const String _completedKey = 'kids_missions_completed';
  static const String _pointsKey = 'kids_missions_points';
  static const String _scoresKey = 'kids_missions_scores';
  static const String _cloudPrefsKey = 'kids_mission_progress_v1';

  Set<String> _completedIds = {};
  int _totalPoints = 0;
  Map<String, int> _bestScores = {};
  bool _loaded = false;
  bool _cloudSyncInFlight = false;

  Set<String> get completedIds => _completedIds;
  int get totalPoints => _totalPoints;

  bool isCompleted(String missionId) => _completedIds.contains(missionId);

  int bestScore(String missionId) => _bestScores[missionId] ?? 0;

  @visibleForTesting
  void resetForTest() {
    _completedIds = {};
    _totalPoints = 0;
    _bestScores = {};
    _loaded = false;
    _cloudSyncInFlight = false;
  }

  @visibleForTesting
  void mergeRemoteForTest(Map<String, dynamic> remote) => _mergeRemoteMap(remote);

  Future<void> load({bool triggerCloudSync = true}) async {
    if (!_loaded) {
      try {
        final prefs = await SharedPreferences.getInstance();
        _completedIds = (prefs.getStringList(_completedKey) ?? []).toSet();
        _totalPoints = prefs.getInt(_pointsKey) ?? 0;
        final raw = prefs.getString(_scoresKey);
        if (raw != null && raw.isNotEmpty) {
          _bestScores = (json.decode(raw) as Map<String, dynamic>)
              .map((k, v) => MapEntry(k, (v as num).toInt()));
        }
        _loaded = true;
      } catch (e) {
        _logger.error('Failed to load mission progress: $e');
        _loaded = true;
      }
    }
    if (triggerCloudSync) {
      unawaited(syncWithCloud());
    }
  }

  Map<String, dynamic> _toCloudPayload() => {
        'completed_ids': _completedIds.toList()..sort(),
        'total_points': _totalPoints,
        'best_scores': _bestScores,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

  Future<void> _saveLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_completedKey, _completedIds.toList());
    await prefs.setInt(_pointsKey, _totalPoints);
    await prefs.setString(_scoresKey, json.encode(_bestScores));
  }

  void _mergeRemoteMap(Map<String, dynamic> remote) {
    final rawCompleted = remote['completed_ids'];
    if (rawCompleted is List) {
      for (final item in rawCompleted) {
        final id = item?.toString().trim() ?? '';
        if (id.isNotEmpty) _completedIds.add(id);
      }
    }
    final remotePoints = (remote['total_points'] as num?)?.toInt() ?? 0;
    _totalPoints = max(_totalPoints, remotePoints);

    final rawScores = remote['best_scores'];
    if (rawScores is Map) {
      rawScores.forEach((k, v) {
        final key = k.toString();
        final score = (v as num?)?.toInt() ?? 0;
        if (score > (_bestScores[key] ?? 0)) {
          _bestScores[key] = score;
        }
      });
    }
  }

  /// Two-way merge with Appwrite Account Preferences. Fails silently when
  /// offline or in guest mode.
  Future<bool> syncWithCloud() async {
    if (_cloudSyncInFlight) return false;
    _cloudSyncInFlight = true;
    try {
      final remotePrefs = await appwriteAccount.getPrefs();
      final remoteRaw = remotePrefs.data[_cloudPrefsKey];
      if (remoteRaw is String && remoteRaw.trim().isNotEmpty) {
        final decoded = json.decode(remoteRaw);
        if (decoded is Map<String, dynamic>) {
          _mergeRemoteMap(decoded);
          await _saveLocal();
        }
      } else if (remoteRaw is Map) {
        _mergeRemoteMap(Map<String, dynamic>.from(remoteRaw));
        await _saveLocal();
      }
      await _pushToCloudSilent(existingPrefsData: remotePrefs.data);
      return true;
    } catch (_) {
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
      currentData[_cloudPrefsKey] = json.encode(_toCloudPayload());
      await appwriteAccount.updatePrefs(prefs: currentData);
    } catch (_) {
      // Silently ignore when offline or signed out; local storage stays authoritative.
    }
  }

  /// Marks a mission complete and awards its points. Returns true when this
  /// was the first completion (points awarded), false if already done.
  Future<bool> completeMission(String missionId, int points,
      {int? score}) async {
    await load(triggerCloudSync: false);
    if (_completedIds.contains(missionId)) return false;
    try {
      _completedIds.add(missionId);
      _totalPoints += points;
      if (score != null && score > bestScore(missionId)) {
        _bestScores[missionId] = score;
      }
      await _saveLocal();
      unawaited(_pushToCloudSilent());
      return true;
    } catch (e) {
      _logger.error('Failed to persist mission progress: $e');
      return false;
    }
  }

  /// Records a recitation/quiz attempt without completing the mission
  /// (used when the child did not reach the pass threshold).
  Future<void> recordAttempt(String missionId, int score) async {
    await load(triggerCloudSync: false);
    if (score <= bestScore(missionId)) return;
    try {
      _bestScores[missionId] = score;
      await _saveLocal();
      unawaited(_pushToCloudSilent());
    } catch (_) {}
  }
}
