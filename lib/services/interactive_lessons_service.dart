import 'dart:async';
import 'dart:convert';
import 'package:appwrite/appwrite.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';
import '../utils/appwrite_id_utils.dart';
import '../utils/appwrite_upsert_helper.dart';

class InteractiveLessonItem {
  final String id;
  final String title;
  final String description;
  final String category;
  final String level;
  final String duration;
  final String content;
  final String? tractId;
  final String? coverImage;
  final bool isFavorite;
  final double progress;
  final bool isCompleted;
  final bool isActive;
  final bool shareWithDisciplePath;
  final List<Map<String, dynamic>> interactiveSections;
  final Map<String, dynamic>? lessonJson;

  const InteractiveLessonItem({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.level,
    required this.duration,
    required this.content,
    this.tractId,
    this.coverImage,
    this.isFavorite = false,
    this.progress = 0.0,
    this.isCompleted = false,
    this.isActive = true,
    this.shareWithDisciplePath = true,
    this.interactiveSections = const [],
    this.lessonJson,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'category': category,
        'level': level,
        'duration': duration,
        'content': content,
        'tractId': tractId,
        'coverImage': coverImage,
        'isFavorite': isFavorite,
        'progress': progress,
        'isCompleted': isCompleted,
        'isActive': isActive,
        'shareWithDisciplePath': shareWithDisciplePath,
        if (interactiveSections.isNotEmpty)
          'interactiveSections': interactiveSections,
        if (lessonJson != null) 'lessonJson': lessonJson,
      };

  factory InteractiveLessonItem.fromJson(Map<String, dynamic> json) {
    final rawSections = json['interactiveSections'];
    return InteractiveLessonItem(
      id: json['id'] as String? ??
          'lesson_${DateTime.now().millisecondsSinceEpoch}',
      title: json['title'] as String? ?? 'Untitled Lesson',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? 'Bible Study',
      level: json['level'] as String? ?? 'Beginner',
      duration: json['duration'] as String? ?? '30 min',
      content: json['content'] as String? ?? '',
      tractId: json['tractId'] as String?,
      coverImage: json['coverImage'] as String? ??
          json['cover_image'] as String? ??
          json['imageUrl'] as String?,
      isFavorite: json['isFavorite'] as bool? ?? false,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      isCompleted: json['isCompleted'] as bool? ?? false,
      isActive: json['isActive'] as bool? ?? true,
      shareWithDisciplePath: json['shareWithDisciplePath'] as bool? ??
          json['share_with_disciple_path'] as bool? ??
          true,
      interactiveSections: rawSections is List
          ? rawSections
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList()
          : const [],
      lessonJson: json['lessonJson'] is Map
          ? Map<String, dynamic>.from(json['lessonJson'] as Map)
          : null,
    );
  }

  InteractiveLessonItem copyWith({
    String? id,
    String? title,
    String? description,
    String? category,
    String? level,
    String? duration,
    String? content,
    String? tractId,
    String? coverImage,
    bool? isFavorite,
    double? progress,
    bool? isCompleted,
    bool? isActive,
    bool? shareWithDisciplePath,
    List<Map<String, dynamic>>? interactiveSections,
    Map<String, dynamic>? lessonJson,
  }) {
    return InteractiveLessonItem(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      level: level ?? this.level,
      duration: duration ?? this.duration,
      content: content ?? this.content,
      tractId: tractId ?? this.tractId,
      coverImage: coverImage ?? this.coverImage,
      isFavorite: isFavorite ?? this.isFavorite,
      progress: progress ?? this.progress,
      isCompleted: isCompleted ?? this.isCompleted,
      isActive: isActive ?? this.isActive,
      shareWithDisciplePath:
          shareWithDisciplePath ?? this.shareWithDisciplePath,
      interactiveSections: interactiveSections ?? this.interactiveSections,
      lessonJson: lessonJson ?? this.lessonJson,
    );
  }
}

class InteractiveLessonsService extends ChangeNotifier {
  static final InteractiveLessonsService _instance =
      InteractiveLessonsService._internal();
  factory InteractiveLessonsService() => _instance;
  static InteractiveLessonsService get instance => _instance;

  InteractiveLessonsService._internal() {
    _loadLessons();
  }

  static const String _storageKey = 'interactive_lessons_list';
  static const String _progressPrefix = 'lesson_progress_';
  final TablesDB _tables = TablesDB(appwriteClient);

  List<InteractiveLessonItem> _lessons = [];
  bool _isLoaded = false;
  bool _isSyncing = false;
  DateTime? _lastRemoteSync;

  List<InteractiveLessonItem> get lessons => List.unmodifiable(_lessons);
  List<InteractiveLessonItem> get activeLessons =>
      _lessons.where((l) => l.isActive).toList();
  bool get isLoaded => _isLoaded;

  Future<void> _loadLessons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedJsonList = prefs.getStringList(_storageKey);

      if (savedJsonList != null && savedJsonList.isNotEmpty) {
        _lessons = savedJsonList
            .map((s) => InteractiveLessonItem.fromJson(jsonDecode(s)))
            .toList();
        // Purge legacy demo / mock items so the screen is 100% production-ready
        _lessons.removeWhere((l) =>
            l.id == 'lesson_intro_prayer' ||
            l.id == 'lesson_faith_works' ||
            l.id == 'lesson_gospel_peace' ||
            l.id.contains('_demo_') ||
            l.title.toLowerCase().contains('demo'));

        // Deduplicate loaded lessons by ID, tractId, or Lesson #
        _lessons = deduplicateLessons(_lessons);

        // Ensure standard default lessons (like Lesson 1) are present only if no matching lesson exists
        for (final defaultLesson in _defaultLessons.reversed) {
          final existingIdx =
              _lessons.indexWhere((l) => isSameLesson(l, defaultLesson));
          if (existingIdx == -1) {
            _lessons.insert(0, defaultLesson);
          } else {
            // Update tractId or metadata if changed, but keep remote / admin custom content
            final existing = _lessons[existingIdx];
            _lessons[existingIdx] = existing.copyWith(
              tractId: existing.tractId ?? defaultLesson.tractId,
              category: existing.category.isNotEmpty
                  ? existing.category
                  : defaultLesson.category,
            );
          }
        }
        _lessons = deduplicateLessons(_lessons);
      } else {
        _lessons = List.from(_defaultLessons);
        await _persistLessons();
      }

      // Sync member progress stored locally
      for (int i = 0; i < _lessons.length; i++) {
        final prog = prefs.getDouble('$_progressPrefix${_lessons[i].id}');
        if (prog != null) {
          _lessons[i] = _lessons[i].copyWith(
            progress: prog,
            isCompleted: prog >= 1.0,
          );
        }
      }

      _isLoaded = true;
      notifyListeners();
      // Sync latest lessons from Appwrite (tracts + dynamic_content) in background.
      syncFromRemote();
    } catch (e) {
      debugPrint('Failed to load interactive lessons: $e');
      _lessons = List.from(_defaultLessons);
      _isLoaded = true;
      notifyListeners();
    }
  }

  /// Syncs interactive lessons from Appwrite (`dynamic_content` + `tracts`/`tract_contents`)
  /// so newly uploaded tract lessons and admin edits appear everywhere as a single source of truth.
  Future<void> syncFromRemote({bool force = false}) async {
    if (_isSyncing) return;
    if (!force &&
        _lastRemoteSync != null &&
        DateTime.now().difference(_lastRemoteSync!) < const Duration(minutes: 2)) {
      return;
    }
    _isSyncing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existingById = {for (final l in _lessons) l.id: l};
      final existingByTractId = {
        for (final l in _lessons)
          if (l.tractId != null && l.tractId!.isNotEmpty) l.tractId!: l,
      };

      final merged = <String, InteractiveLessonItem>{};
      var tractsSynced = false;
      var dynamicSynced = false;

      // 1. Load tract-based interactive lessons from `tracts` + `tract_contents`
      try {
        final tractsRes = await _tables.listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.tractsCollectionId,
          queries: [Query.limit(250)],
        );
        final contentsRes = await _tables.listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.tractContentsCollectionId,
          queries: [Query.limit(250)],
        );
        tractsSynced = true;
        final contentByTractId = <String, String>{};
        final metaByTractId = <String, Map<String, dynamic>>{};
        for (final row in contentsRes.rows) {
          final tid = (row.data['tract_id'] ?? row.$id).toString();
          final body = (row.data['content'] ?? '').toString();
          if (tid.isNotEmpty && body.trim().isNotEmpty) {
            contentByTractId[tid] = body;
          }
          final rawMeta = row.data['metadata'];
          if (tid.isNotEmpty && rawMeta is String && rawMeta.trim().isNotEmpty) {
            try {
              final decoded = jsonDecode(rawMeta);
              if (decoded is Map) {
                metaByTractId[tid] = Map<String, dynamic>.from(decoded);
              }
            } catch (_) {}
          } else if (tid.isNotEmpty && rawMeta is Map) {
            metaByTractId[tid] = Map<String, dynamic>.from(rawMeta);
          }
        }

        for (final row in tractsRes.rows) {
          final tractId = row.$id;
          final remoteContent = contentByTractId[tractId] ??
              (row.data['content'] ?? '').toString();
          final existing = existingByTractId[tractId];
          // Include if it has interactive lesson content in tract_contents or is already linked
          if (remoteContent.trim().isEmpty && existing == null) continue;

          final lessonId = existing?.id ?? 'lesson_$tractId';
          final title = (row.data['title'] ?? existing?.title ?? 'Untitled Lesson').toString();
          final description = (row.data['description'] ?? existing?.description ?? '').toString();
          final category = (row.data['category'] ?? existing?.category ?? 'Bible Study').toString();
          final coverImage = (row.data['cover_image'] ??
                  row.data['image_url'] ??
                  existing?.coverImage)
              ?.toString();
          final resolvedContent = remoteContent.trim().isNotEmpty
              ? remoteContent
              : (existing?.content ?? '');

          final meta = metaByTractId[tractId];
          final rawSections = meta?['interactive_sections'] ?? meta?['interactiveSections'];
          final parsedSections = rawSections is List
              ? rawSections
                  .whereType<Map>()
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList()
              : (existing?.interactiveSections ?? const <Map<String, dynamic>>[]);
          final rawLessonJson = meta?['lesson_json'] ?? meta?['lessonJson'];
          final parsedLessonJson = rawLessonJson is Map
              ? Map<String, dynamic>.from(rawLessonJson)
              : existing?.lessonJson;
          final studyTime = (parsedLessonJson?['study_time'] ??
                  existing?.duration ??
                  '25 min')
              .toString();

          merged[lessonId] = InteractiveLessonItem(
            id: lessonId,
            title: title,
            description: description,
            category: category.isNotEmpty ? category : 'Bible Study',
            level: existing?.level ?? 'Beginner',
            duration: studyTime,
            content: resolvedContent,
            tractId: tractId,
            coverImage: coverImage,
            isFavorite: existing?.isFavorite ?? false,
            progress: existing?.progress ?? 0.0,
            isCompleted: existing?.isCompleted ?? false,
            isActive: existing?.isActive ?? true,
            shareWithDisciplePath: meta?['share_with_disciple_path'] as bool? ??
                meta?['shareWithDisciplePath'] as bool? ??
                existing?.shareWithDisciplePath ??
                true,
            interactiveSections: parsedSections,
            lessonJson: parsedLessonJson,
          );
        }
      } catch (e) {
        debugPrint('Tract-lesson sync note: $e');
      }

      // 2. Load admin-managed lessons from `dynamic_content` (`type = interactive_lesson`)
      try {
        final dynRes = await _tables.listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.dynamicContentCollectionId,
          queries: [
            Query.equal('type', 'interactive_lesson'),
            Query.limit(250),
          ],
        );
        dynamicSynced = true;
        for (final row in dynRes.rows) {
          final data = row.data;
          Map<String, dynamic> meta = {};
          final rawMeta = data['metadata'];
          if (rawMeta is String && rawMeta.trim().isNotEmpty) {
            try {
              meta = Map<String, dynamic>.from(jsonDecode(rawMeta) as Map);
            } catch (_) {}
          } else if (rawMeta is Map) {
            meta = Map<String, dynamic>.from(rawMeta);
          }

          final lessonId = (meta['lessonId'] ?? row.$id).toString();
          final tractId = meta['tractId']?.toString();
          final prev = existingById[lessonId] ??
              (tractId != null ? existingByTractId[tractId] : null);
          final targetId = prev?.id ?? lessonId;

          final rawDynSections = meta['interactiveSections'];
          final dynSections = rawDynSections is List
              ? rawDynSections
                  .whereType<Map>()
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList()
              : (prev?.interactiveSections ?? const <Map<String, dynamic>>[]);
          final dynLessonJson = meta['lessonJson'] is Map
              ? Map<String, dynamic>.from(meta['lessonJson'] as Map)
              : prev?.lessonJson;

          merged[targetId] = InteractiveLessonItem(
            id: targetId,
            title: (data['title'] ?? prev?.title ?? 'Untitled Lesson').toString(),
            description: (meta['description'] ?? prev?.description ?? '').toString(),
            category: (meta['category'] ?? prev?.category ?? 'Bible Study').toString(),
            level: (meta['level'] ?? prev?.level ?? 'Beginner').toString(),
            duration: (meta['duration'] ?? prev?.duration ?? '30 min').toString(),
            content: (data['content'] ?? prev?.content ?? '').toString(),
            tractId: tractId ?? prev?.tractId,
            coverImage: (meta['coverImage'] ?? prev?.coverImage)?.toString(),
            isFavorite: prev?.isFavorite ?? false,
            progress: prev?.progress ?? 0.0,
            isCompleted: prev?.isCompleted ?? false,
            isActive: data['is_active'] as bool? ?? prev?.isActive ?? true,
            shareWithDisciplePath: meta['shareWithDisciplePath'] as bool? ??
                meta['share_with_disciple_path'] as bool? ??
                prev?.shareWithDisciplePath ??
                true,
            interactiveSections: dynSections,
            lessonJson: dynLessonJson,
          );
        }
      } catch (e) {
        debugPrint('Dynamic-content lesson sync note: $e');
      }

      // Preserve cached items only for any remote source that failed to respond.
      if (!tractsSynced || !dynamicSynced) {
        for (final prev in _lessons) {
          final isTractLesson = prev.tractId != null && prev.tractId!.isNotEmpty;
          if ((isTractLesson && !tractsSynced) || (!isTractLesson && !dynamicSynced)) {
            merged.putIfAbsent(prev.id, () => prev);
          }
        }
      }

      final result = deduplicateLessons(merged.values.toList());
      for (int i = 0; i < result.length; i++) {
        final prog = prefs.getDouble('$_progressPrefix${result[i].id}');
        if (prog != null) {
          result[i] = result[i].copyWith(
            progress: prog,
            isCompleted: prog >= 1.0,
          );
        }
      }

      _lessons = result;
      _lastRemoteSync = DateTime.now();
      await _persistLessons();
      notifyListeners();
    } catch (e) {
      debugPrint('Remote lesson sync error: $e');
    } finally {
      _isSyncing = false;
    }
  }

  /// Identifies whether two lesson items refer to the same logical study lesson
  /// by comparing their ID, tractId, exact title, or Lesson number (e.g. Lesson 1).
  static bool isSameLesson(InteractiveLessonItem a, InteractiveLessonItem b) {
    if (a.id == b.id) return true;
    if (a.tractId != null && b.tractId != null && a.tractId == b.tractId) {
      return true;
    }
    final tA = a.title.trim().toLowerCase();
    final tB = b.title.trim().toLowerCase();
    if (tA == tB) return true;
    final numA = RegExp(r'^Lesson\s+(\d+)', caseSensitive: false)
        .firstMatch(tA)
        ?.group(1);
    final numB = RegExp(r'^Lesson\s+(\d+)', caseSensitive: false)
        .firstMatch(tB)
        ?.group(1);
    if (numA != null && numB != null && numA == numB) return true;
    return false;
  }

  /// Removes duplicate lessons, preserving the richest item (with pre-parsed
  /// sections or custom content) while preserving progress and favorites.
  static List<InteractiveLessonItem> deduplicateLessons(
      List<InteractiveLessonItem> list) {
    final result = <InteractiveLessonItem>[];
    for (final item in list) {
      final existingIdx = result.indexWhere((r) => isSameLesson(r, item));
      if (existingIdx == -1) {
        result.add(item);
      } else {
        final existing = result[existingIdx];
        final richer = (item.interactiveSections.isNotEmpty &&
                existing.interactiveSections.isEmpty) ||
            (item.content.length > existing.content.length) ||
            (item.lessonJson != null && existing.lessonJson == null);
        final base = richer ? item : existing;
        final other = richer ? existing : item;
        result[existingIdx] = base.copyWith(
          progress: base.progress > 0 ? base.progress : other.progress,
          isCompleted: base.isCompleted || other.isCompleted,
          isFavorite: base.isFavorite || other.isFavorite,
          tractId: base.tractId ?? other.tractId,
          coverImage: base.coverImage ?? other.coverImage,
          interactiveSections: base.interactiveSections.isNotEmpty
              ? base.interactiveSections
              : other.interactiveSections,
          lessonJson: base.lessonJson ?? other.lessonJson,
        );
      }
    }
    return result;
  }

  Future<void> _persistLessons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _lessons.map((l) => jsonEncode(l.toJson())).toList();
      await prefs.setStringList(_storageKey, list);
    } catch (e) {
      debugPrint('Failed to persist lessons: $e');
    }
  }

  Future<void> saveLesson(InteractiveLessonItem lesson) async {
    final idx = _lessons.indexWhere((l) => l.id == lesson.id);
    if (idx != -1) {
      _lessons[idx] = lesson;
    } else {
      _lessons.insert(0, lesson);
    }
    await _persistLessons();
    notifyListeners();
    await _syncLessonToRemote(lesson);
  }

  Future<void> _syncLessonToRemote(InteractiveLessonItem lesson) async {
    final docId = AppwriteIdUtils.toValidUid(lesson.id);
    final payload = {
      'key': docId,
      'type': 'interactive_lesson',
      'title': lesson.title,
      'content': lesson.content,
      'is_active': lesson.isActive,
      'metadata': jsonEncode({
        'lessonId': lesson.id,
        'description': lesson.description,
        'category': lesson.category,
        'level': lesson.level,
        'duration': lesson.duration,
        'tractId': lesson.tractId,
        'coverImage': lesson.coverImage,
        'shareWithDisciplePath': lesson.shareWithDisciplePath,
        if (lesson.interactiveSections.isNotEmpty)
          'interactiveSections': lesson.interactiveSections,
        if (lesson.lessonJson != null) 'lessonJson': lesson.lessonJson,
      }),
      'updated_at': DateTime.now().toIso8601String(),
    };
    try {
      await _tables.updateRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.dynamicContentCollectionId,
        rowId: docId,
        data: payload,
      );
    } on AppwriteException catch (e) {
      if (e.code == 404) {
        try {
          await _tables.createRow(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.dynamicContentCollectionId,
            rowId: docId,
            data: {
              ...payload,
              'created_at': DateTime.now().toIso8601String(),
            },
          );
        } catch (createErr) {
          debugPrint('Remote lesson create note: $createErr');
        }
      } else {
        debugPrint('Remote lesson update note: $e');
      }
    } catch (e) {
      debugPrint('Remote lesson sync note: $e');
    }

    // Keep linked tract & tract_contents in sync if tractId is set
    final tractId = lesson.tractId;
    if (tractId != null && tractId.isNotEmpty) {
      try {
        final tractPayload = {
          'title': lesson.title,
          'description': lesson.description,
          'category': lesson.category,
          if (lesson.coverImage != null) 'cover_image': lesson.coverImage,
        };
        await AppwriteUpsertHelper.updateOrCreateRow(
          _tables,
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.tractsCollectionId,
          rowId: AppwriteIdUtils.toValidUid(tractId),
          data: tractPayload,
          createData: {
            ...tractPayload,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        );
      } catch (_) {}
      if (lesson.content.trim().isNotEmpty) {
        try {
          await AppwriteUpsertHelper.updateOrCreateRow(
            _tables,
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.tractContentsCollectionId,
            rowId: AppwriteIdUtils.toValidUid(tractId),
            data: {'content': lesson.content},
            createData: {
              'tract_id': tractId,
              'content': lesson.content,
            },
          );
        } catch (_) {}
      }
    }

    // Notify Disciple Path's public lesson cache to refresh immediately (non-blocking).
    unawaited(_notifyDisciplePathLessonFeed());
  }

  static const String _disciplePathLessonsRefreshUrl = String.fromEnvironment(
    'DP_LESSONS_REFRESH_URL',
    defaultValue: 'https://dp-api.alivenigeria.org/v1/lessons?refresh=1',
  );

  Future<void> _notifyDisciplePathLessonFeed() async {
    if (_disciplePathLessonsRefreshUrl.trim().isEmpty) return;
    try {
      await http
          .get(Uri.parse(_disciplePathLessonsRefreshUrl))
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      // Strictly non-blocking: ALIVE Main App never depends on Disciple Path API.
    }
  }

  Future<void> deleteLesson(String lessonId) async {
    _lessons.removeWhere((l) => l.id == lessonId);
    await _persistLessons();
    notifyListeners();
    try {
      await _tables.deleteRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.dynamicContentCollectionId,
        rowId: AppwriteIdUtils.toValidUid(lessonId),
      );
    } catch (_) {}
    unawaited(_notifyDisciplePathLessonFeed());
  }

  Future<void> toggleFavorite(String lessonId) async {
    final idx = _lessons.indexWhere((l) => l.id == lessonId);
    if (idx != -1) {
      final cur = _lessons[idx];
      _lessons[idx] = cur.copyWith(isFavorite: !cur.isFavorite);
      await _persistLessons();
      notifyListeners();
    }
  }

  Future<void> updateLessonProgress(String lessonId, double progress) async {
    final clamped = progress.clamp(0.0, 1.0);
    final idx = _lessons.indexWhere((l) => l.id == lessonId);
    if (idx != -1) {
      _lessons[idx] = _lessons[idx].copyWith(
        progress: clamped,
        isCompleted: clamped >= 1.0,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('$_progressPrefix$lessonId', clamped);
      await _persistLessons();
      notifyListeners();
    }
  }

  // Pre-populated Curated Production Lessons
  static final List<InteractiveLessonItem> _defaultLessons = [
    const InteractiveLessonItem(
      id: 'lesson_something_we_can_trust',
      title: 'Lesson 1: Something We Can Trust',
      description: 'What The Bible Says Series - Lesson 1. An interactive study on the truth, inspiration, and evidence of God\'s Word.',
      category: 'What the Bible Says',
      level: 'Beginner',
      duration: '20 min',
      tractId: 'tract_lesson_1',
      coverImage: 'assets/images/series/what_the_bible_says_lesson_1.jpg',
      content: '''# Lesson 1: Something We Can Trust

## 1. What does the Bible claim about itself?
"All scripture is given by inspiration of God." (2 Timothy 3:16)
"Prophecy came not in old time by the will of man: but holy men of God spake as they were moved by the Holy Ghost." (2 Peter 1:21)
"The scripture cannot be broken." (John 10:35)

## 2. How did Jesus demonstrate His confidence in Scripture?
Jesus quoted Scripture when meeting the temptations of Satan: "It is written, Man shall not live by bread alone." (Matthew 4:4, 7, 10). He also stated that God's Word is truth (John 17:17).

## 3. Fulfilled Prophecies
Bible predictions confirm inspiration as they come to pass:
* Four world empires: Babylon, Medo-Persia, Greece, and Rome (Daniel 2, 7, 8)
* Cyrus named 150 years beforehand (Isaiah 45:1-3)
* Babylon destroyed, never inhabited again (Isaiah 13:19, 20)

## 4. Scientific Accuracy
* Earth hung upon nothing: Job 26:7
* Earth is a sphere: Isaiah 40:22
* Atomic power holding together: Colossians 1:17

## 5. Transformed Lives
"Therefore if any man be in Christ, he is a new creature: old things are passed away; behold, all things are become new." (2 Corinthians 5:17)

## 6. Messianic Prophecies
More than 125 Old Testament prophecies were fulfilled in Jesus Christ (Luke 24:27; Acts 18:28).

## 7. Advantage of Accepting God's Word
"I understand more than the ancients, because I keep thy precepts." (Psalms 119:100)

## 8. Universal Appeal
The Bible answers life's three most puzzling questions: Where did I come from? Why am I here? What does the future hold for me? (Psalms 119:105; Galatians 3:26; John 14:1-3)''',
      isFavorite: true,
      progress: 0.0,
      isCompleted: false,
      isActive: true,
    ),
  ];
}
