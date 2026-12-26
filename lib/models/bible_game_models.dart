import 'dart:convert';

/// Active verse pool source for the ALIVE Bible Game.
enum GameVerseSource {
  defaultPool('ALIVE Default Pool'),
  myVersePack('My Verse Pack'),
  activeBundles('My Verse Bundles'),
  combined('My Pack + Bundles');

  final String label;
  const GameVerseSource(this.label);

  static GameVerseSource fromName(String? raw) {
    return GameVerseSource.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => GameVerseSource.defaultPool,
    );
  }
}

/// Memorization mastery status for a user-saved or bundle passage.
enum PassageMasteryStatus {
  newPassage('New'),
  practicing('Practicing'),
  mastered('Mastered');

  final String label;
  const PassageMasteryStatus(this.label);

  static PassageMasteryStatus fromName(String? raw) {
    return PassageMasteryStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => PassageMasteryStatus.newPassage,
    );
  }
}

/// User-configurable Bible Game settings.
class BibleGameSettings {
  final bool meditationEnabled;
  final int meditationSeconds; // 10, 15, 20, 30
  final int fillGapHiddenPercent; // 15..100 (% of words hidden in Fill Gaps)
  final GameVerseSource activeSource;
  final String? selectedBundleId; // Optional focus on a single bundle
  final DateTime updatedAt;

  const BibleGameSettings({
    this.meditationEnabled = false,
    this.meditationSeconds = 15,
    this.fillGapHiddenPercent = 20,
    this.activeSource = GameVerseSource.defaultPool,
    this.selectedBundleId,
    required this.updatedAt,
  });

  factory BibleGameSettings.defaults() => BibleGameSettings(
        meditationEnabled: false,
        meditationSeconds: 15,
        fillGapHiddenPercent: 20,
        activeSource: GameVerseSource.defaultPool,
        selectedBundleId: null,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
      );

  String get fillGapDifficultyLabel {
    if (fillGapHiddenPercent >= 100) return 'Master (100%)';
    if (fillGapHiddenPercent >= 75) return 'Expert ($fillGapHiddenPercent%)';
    if (fillGapHiddenPercent >= 50) return 'Hard ($fillGapHiddenPercent%)';
    if (fillGapHiddenPercent >= 30) return 'Standard ($fillGapHiddenPercent%)';
    return 'Easy ($fillGapHiddenPercent%)';
  }

  BibleGameSettings copyWith({
    bool? meditationEnabled,
    int? meditationSeconds,
    int? fillGapHiddenPercent,
    GameVerseSource? activeSource,
    String? selectedBundleId,
    bool clearSelectedBundleId = false,
    DateTime? updatedAt,
  }) {
    return BibleGameSettings(
      meditationEnabled: meditationEnabled ?? this.meditationEnabled,
      meditationSeconds: meditationSeconds ?? this.meditationSeconds,
      fillGapHiddenPercent: (fillGapHiddenPercent ?? this.fillGapHiddenPercent)
          .clamp(15, 100),
      activeSource: activeSource ?? this.activeSource,
      selectedBundleId: clearSelectedBundleId
          ? null
          : (selectedBundleId ?? this.selectedBundleId),
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
        'meditationEnabled': meditationEnabled,
        'meditationSeconds': meditationSeconds,
        'fillGapHiddenPercent': fillGapHiddenPercent,
        'activeSource': activeSource.name,
        'selectedBundleId': selectedBundleId,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory BibleGameSettings.fromJson(Map<String, dynamic> json) {
    final rawPct = (json['fillGapHiddenPercent'] as num?)?.toInt() ?? 20;
    return BibleGameSettings(
      meditationEnabled: json['meditationEnabled'] as bool? ?? false,
      meditationSeconds: (json['meditationSeconds'] as num?)?.toInt() ?? 15,
      fillGapHiddenPercent: rawPct.clamp(15, 100),
      activeSource: GameVerseSource.fromName(json['activeSource'] as String?),
      selectedBundleId: json['selectedBundleId'] as String?,
      updatedAt: json['updatedAt'] != null
          ? (DateTime.tryParse(json['updatedAt'] as String) ??
              DateTime.fromMillisecondsSinceEpoch(0))
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// A single verse or same-chapter verse range (e.g., Proverbs 3:5-6).
class VersePackEntry {
  final String id;
  final String book;
  final int chapter;
  final int startVerse;
  final int endVerse;
  final PassageMasteryStatus status;
  final int practiceCount;
  final int bestAccuracy;
  final DateTime addedAt;

  const VersePackEntry({
    required this.id,
    required this.book,
    required this.chapter,
    required this.startVerse,
    required this.endVerse,
    this.status = PassageMasteryStatus.newPassage,
    this.practiceCount = 0,
    this.bestAccuracy = 0,
    required this.addedAt,
  });

  /// Canonical human-readable reference (e.g., "John 3:16" or "Proverbs 3:5-6").
  String get reference => endVerse > startVerse
      ? '$book $chapter:$startVerse-$endVerse'
      : '$book $chapter:$startVerse';

  /// Unique canonical key for deduplication across packs and devices.
  String get canonicalKey =>
      '${book.toLowerCase().trim()}_${chapter}_${startVerse}_$endVerse';

  VersePackEntry copyWith({
    PassageMasteryStatus? status,
    int? practiceCount,
    int? bestAccuracy,
  }) {
    return VersePackEntry(
      id: id,
      book: book,
      chapter: chapter,
      startVerse: startVerse,
      endVerse: endVerse,
      status: status ?? this.status,
      practiceCount: practiceCount ?? this.practiceCount,
      bestAccuracy: bestAccuracy ?? this.bestAccuracy,
      addedAt: addedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'book': book,
        'chapter': chapter,
        'startVerse': startVerse,
        'endVerse': endVerse,
        'status': status.name,
        'practiceCount': practiceCount,
        'bestAccuracy': bestAccuracy,
        'addedAt': addedAt.toUtc().toIso8601String(),
      };

  factory VersePackEntry.fromJson(Map<String, dynamic> json) {
    final start = (json['startVerse'] as num?)?.toInt() ?? 1;
    final end = (json['endVerse'] as num?)?.toInt() ?? start;
    return VersePackEntry(
      id: json['id'] as String? ??
          '${json['book']}_${json['chapter']}_${start}_$end',
      book: json['book'] as String? ?? 'John',
      chapter: (json['chapter'] as num?)?.toInt() ?? 1,
      startVerse: start,
      endVerse: end < start ? start : end,
      status: PassageMasteryStatus.fromName(json['status'] as String?),
      practiceCount: (json['practiceCount'] as num?)?.toInt() ?? 0,
      bestAccuracy: (json['bestAccuracy'] as num?)?.toInt() ?? 0,
      addedAt: json['addedAt'] != null
          ? (DateTime.tryParse(json['addedAt'] as String) ?? DateTime.now())
          : DateTime.now(),
    );
  }
}

/// Curated or user-created topical collection of Bible passages.
class VerseBundle {
  final String id;
  final String title;
  final String category; // Faith, Gospel, Prayer, Marriage, Giving, Peace, Wisdom, Mission, Custom
  final String description;
  final String iconKey;
  final bool isCustom;
  final List<VersePackEntry> passages;

  const VerseBundle({
    required this.id,
    required this.title,
    required this.category,
    required this.description,
    required this.iconKey,
    this.isCustom = false,
    required this.passages,
  });

  VerseBundle copyWith({
    String? title,
    String? category,
    String? description,
    String? iconKey,
    List<VersePackEntry>? passages,
  }) {
    return VerseBundle(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      description: description ?? this.description,
      iconKey: iconKey ?? this.iconKey,
      isCustom: isCustom,
      passages: passages ?? this.passages,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'description': description,
        'iconKey': iconKey,
        'isCustom': isCustom,
        'passages': passages.map((p) => p.toJson()).toList(),
      };

  factory VerseBundle.fromJson(Map<String, dynamic> json) {
    final rawPassages = (json['passages'] as List<dynamic>? ?? const []);
    return VerseBundle(
      id: json['id'] as String? ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
      title: json['title'] as String? ?? 'Custom Bundle',
      category: json['category'] as String? ?? 'Custom',
      description: json['description'] as String? ?? '',
      iconKey: json['iconKey'] as String? ?? 'bookmark',
      isCustom: json['isCustom'] as bool? ?? true,
      passages: rawPassages
          .whereType<Map<String, dynamic>>()
          .map(VersePackEntry.fromJson)
          .toList(),
    );
  }
}

/// Classification of each word in the Word-by-Word Verse Analysis.
enum WordDiffKind {
  accurate,
  missed,
  extra,
}

class WordDiffToken {
  final String word;
  final WordDiffKind kind;

  const WordDiffToken({
    required this.word,
    required this.kind,
  });
}

/// Complete accuracy & token diff result for Voice or Fill-in-the-Gap review.
class VerseAnalysisResult {
  final int accuracyPercent;
  final List<WordDiffToken> tokens;
  final int accurateCount;
  final int missedCount;
  final int extraCount;

  const VerseAnalysisResult({
    required this.accuracyPercent,
    required this.tokens,
    required this.accurateCount,
    required this.missedCount,
    required this.extraCount,
  });

  String get encouragementLabel {
    if (accuracyPercent >= 95) return 'Word Perfect!';
    if (accuracyPercent >= 78) return 'Great Job!';
    if (accuracyPercent >= 50) return 'Keep Going!';
    return 'Keep Practicing!';
  }
}

/// Offline-first & cloud-synced Bible Game achievement counters.
class BibleGameLocalStats {
  final int versesCompleted;
  final int meditationCompletions;
  final int perfectScores;
  final int voiceCompletions;
  final int fillGapCompletions;
  final int customVersesAdded;
  final int bundlesAdded;
  final int highestScore;

  const BibleGameLocalStats({
    this.versesCompleted = 0,
    this.meditationCompletions = 0,
    this.perfectScores = 0,
    this.voiceCompletions = 0,
    this.fillGapCompletions = 0,
    this.customVersesAdded = 0,
    this.bundlesAdded = 0,
    this.highestScore = 0,
  });

  BibleGameLocalStats copyWith({
    int? versesCompleted,
    int? meditationCompletions,
    int? perfectScores,
    int? voiceCompletions,
    int? fillGapCompletions,
    int? customVersesAdded,
    int? bundlesAdded,
    int? highestScore,
  }) {
    return BibleGameLocalStats(
      versesCompleted: versesCompleted ?? this.versesCompleted,
      meditationCompletions:
          meditationCompletions ?? this.meditationCompletions,
      perfectScores: perfectScores ?? this.perfectScores,
      voiceCompletions: voiceCompletions ?? this.voiceCompletions,
      fillGapCompletions: fillGapCompletions ?? this.fillGapCompletions,
      customVersesAdded: customVersesAdded ?? this.customVersesAdded,
      bundlesAdded: bundlesAdded ?? this.bundlesAdded,
      highestScore: highestScore ?? this.highestScore,
    );
  }

  BibleGameLocalStats mergeMax(BibleGameLocalStats other) {
    return BibleGameLocalStats(
      versesCompleted: versesCompleted > other.versesCompleted
          ? versesCompleted
          : other.versesCompleted,
      meditationCompletions:
          meditationCompletions > other.meditationCompletions
              ? meditationCompletions
              : other.meditationCompletions,
      perfectScores: perfectScores > other.perfectScores
          ? perfectScores
          : other.perfectScores,
      voiceCompletions: voiceCompletions > other.voiceCompletions
          ? voiceCompletions
          : other.voiceCompletions,
      fillGapCompletions: fillGapCompletions > other.fillGapCompletions
          ? fillGapCompletions
          : other.fillGapCompletions,
      customVersesAdded: customVersesAdded > other.customVersesAdded
          ? customVersesAdded
          : other.customVersesAdded,
      bundlesAdded: bundlesAdded > other.bundlesAdded
          ? bundlesAdded
          : other.bundlesAdded,
      highestScore: highestScore > other.highestScore
          ? highestScore
          : other.highestScore,
    );
  }

  Map<String, dynamic> toJson() => {
        'versesCompleted': versesCompleted,
        'meditationCompletions': meditationCompletions,
        'perfectScores': perfectScores,
        'voiceCompletions': voiceCompletions,
        'fillGapCompletions': fillGapCompletions,
        'customVersesAdded': customVersesAdded,
        'bundlesAdded': bundlesAdded,
        'highestScore': highestScore,
      };

  factory BibleGameLocalStats.fromJson(Map<String, dynamic> json) {
    return BibleGameLocalStats(
      versesCompleted: (json['versesCompleted'] as num?)?.toInt() ?? 0,
      meditationCompletions:
          (json['meditationCompletions'] as num?)?.toInt() ?? 0,
      perfectScores: (json['perfectScores'] as num?)?.toInt() ?? 0,
      voiceCompletions: (json['voiceCompletions'] as num?)?.toInt() ?? 0,
      fillGapCompletions: (json['fillGapCompletions'] as num?)?.toInt() ?? 0,
      customVersesAdded: (json['customVersesAdded'] as num?)?.toInt() ?? 0,
      bundlesAdded: (json['bundlesAdded'] as num?)?.toInt() ?? 0,
      highestScore: (json['highestScore'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Serializable envelope synced between SharedPreferences and Appwrite prefs.
class BibleGameSyncPayload {
  final BibleGameSettings settings;
  final List<VersePackEntry> myVersePack;
  final List<String> activeBundleIds;
  final List<VerseBundle> customBundles;
  final Map<String, List<VersePackEntry>> bundleExtraPassages;
  final BibleGameLocalStats stats;

  const BibleGameSyncPayload({
    required this.settings,
    required this.myVersePack,
    required this.activeBundleIds,
    required this.customBundles,
    this.bundleExtraPassages = const {},
    required this.stats,
  });

  String toJsonString() => jsonEncode({
        'v': 2,
        'settings': settings.toJson(),
        'myVersePack': myVersePack.map((e) => e.toJson()).toList(),
        'activeBundleIds': activeBundleIds,
        'customBundles': customBundles.map((b) => b.toJson()).toList(),
        'bundleExtraPassages': bundleExtraPassages.map(
          (k, list) => MapEntry(k, list.map((e) => e.toJson()).toList()),
        ),
        'stats': stats.toJson(),
      });

  factory BibleGameSyncPayload.fromJsonString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final rawExtras =
        map['bundleExtraPassages'] as Map<String, dynamic>? ?? const {};
    final parsedExtras = <String, List<VersePackEntry>>{};
    rawExtras.forEach((key, val) {
      if (val is List) {
        parsedExtras[key] = val
            .whereType<Map<String, dynamic>>()
            .map(VersePackEntry.fromJson)
            .toList();
      }
    });

    return BibleGameSyncPayload(
      settings: map['settings'] is Map<String, dynamic>
          ? BibleGameSettings.fromJson(map['settings'] as Map<String, dynamic>)
          : BibleGameSettings.defaults(),
      myVersePack: (map['myVersePack'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(VersePackEntry.fromJson)
          .toList(),
      activeBundleIds: (map['activeBundleIds'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      customBundles: (map['customBundles'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(VerseBundle.fromJson)
          .toList(),
      bundleExtraPassages: parsedExtras,
      stats: map['stats'] is Map<String, dynamic>
          ? BibleGameLocalStats.fromJson(map['stats'] as Map<String, dynamic>)
          : const BibleGameLocalStats(),
    );
  }
}
