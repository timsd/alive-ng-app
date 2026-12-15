import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/appwrite_facade.dart';
import '../config/appwrite_backend_config.dart';
import '../services/appwrite_client.dart';
import '../models/podcast_models.dart';

class PodcastNotifier extends Notifier<List<Podcast>> {
  final TablesDB _tables = TablesDB(appwriteClient);
  static const String _cacheKey = 'podcast_list_cache_v1';
  static const String _episodesCachePrefix = 'podcast_episodes_cache_v1_';
  static const Duration _networkTimeout = Duration(seconds: 12);
  int _loadGeneration = 0;

  @override
  List<Podcast> build() {
    Future.microtask(loadPodcasts);
    return const [];
  }

  Future<void> loadPodcasts() async {
    final gen = ++_loadGeneration;
    if (state.isEmpty) {
      await _loadFromCache(expectedGeneration: gen);
      if (!ref.mounted || gen != _loadGeneration) return;
    }
    try {
      final response = await _tables
          .listRows(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.podcastsCollectionId,
            queries: [Query.orderDesc('created_at'), Query.limit(250)],
          )
          .timeout(_networkTimeout);
      if (!ref.mounted || gen != _loadGeneration) return;
      final podcasts = response.rows
          .map((row) => Podcast.fromJson({...row.data, 'id': row.$id}))
          .toList();
      state = podcasts;
      await _saveToCache(podcasts);
    } catch (e) {
      if (!ref.mounted || gen != _loadGeneration) return;
      if (state.isEmpty) {
        await _loadFromCache(expectedGeneration: gen);
      }
    }
  }

  Future<void> _loadFromCache({int? expectedGeneration}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (expectedGeneration != null && expectedGeneration != _loadGeneration) {
        return;
      }
      if (state.isNotEmpty) return;
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as List<dynamic>;
      state = decoded
          .whereType<Map>()
          .map((e) => Podcast.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {}
  }

  Future<void> _saveToCache(List<Podcast> podcasts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode(podcasts.map((p) => p.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<List<PodcastEpisode>> getEpisodesForPodcast(String podcastId) async {
    final cacheKey = '$_episodesCachePrefix$podcastId';
    try {
      final response = await _tables
          .listRows(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.podcastEpisodesCollectionId,
            queries: [
              Query.equal('podcast_id', podcastId),
              Query.orderDesc('publish_date'),
              Query.limit(250),
            ],
          )
          .timeout(_networkTimeout);
      final episodesData =
          response.rows.map((row) => {...row.data, 'id': row.$id}).toList();
      final episodes = episodesData.map(PodcastEpisode.fromJson).toList();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, jsonEncode(episodesData));
      } catch (_) {}
      return episodes;
    } catch (e) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(cacheKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw) as List<dynamic>;
          return decoded
              .whereType<Map>()
              .map((m) => PodcastEpisode.fromJson(Map<String, dynamic>.from(m)))
              .toList();
        }
      } catch (_) {}
      return [];
    }
  }

  void updatePodcast(Podcast updated) {
    final idx = state.indexWhere((p) => p.id == updated.id);
    if (idx != -1) {
      final newList = List<Podcast>.from(state);
      newList[idx] = updated;
      state = newList;
    }
  }
}

final podcastProvider = NotifierProvider<PodcastNotifier, List<Podcast>>(
  PodcastNotifier.new,
);

/// Synced podcast category names from Appwrite `podcast_categories`, merged
/// with any categories already present on loaded podcasts so admin changes
/// reflect immediately in the user-facing Podcasts screen.
final podcastCategoriesProvider = FutureProvider<List<String>>((ref) async {
  final podcasts = ref.watch(podcastProvider);
  final seenLower = <String>{};
  final result = <String>[];

  void addCategory(String? raw) {
    final clean = (raw ?? '').trim();
    if (clean.isEmpty) return;
    if (seenLower.add(clean.toLowerCase())) {
      result.add(clean);
    }
  }

  try {
    final tables = TablesDB(appwriteClient);
    final response = await tables
        .listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.podcastCategoriesCollectionId,
          queries: [Query.orderAsc('order'), Query.limit(100)],
        )
        .timeout(const Duration(seconds: 10));
    for (final row in response.rows) {
      final isActive = row.data['is_active'];
      if (isActive == false) continue;
      addCategory(row.data['name']?.toString());
    }
  } catch (_) {}

  for (final podcast in podcasts) {
    addCategory(podcast.categoryDisplayName);
  }

  if (result.isEmpty) {
    for (final fallback in [
      'MEC',
      'Devotional',
      'Prophecy',
      'Health',
      'Youth',
      'Family',
      'Leadership',
      'Evangelism',
    ]) {
      addCategory(fallback);
    }
  }

  return result;
});

final podcastEpisodesProvider =
    FutureProvider.family<List<PodcastEpisode>, String>(
  (ref, podcastId) async {
    final podcastNotifier = ref.read(podcastProvider.notifier);
    return await podcastNotifier.getEpisodesForPodcast(podcastId);
  },
);
