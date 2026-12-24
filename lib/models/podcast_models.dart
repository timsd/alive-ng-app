class Podcast {
  final String id;
  final String title;
  final String description;
  final PodcastCategory category;
  final String? customCategory;
  final String host;
  final int episodes;
  final double rating;
  final bool isSubscribed;
  final List<String> tags;
  final String? coverImage;
  final String? audioUrl;
  final String? notes;
  final String? transcript;

  String get categoryDisplayName =>
      customCategory?.isNotEmpty == true ? customCategory! : category.displayName;

  const Podcast({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    this.customCategory,
    required this.host,
    required this.episodes,
    required this.rating,
    required this.isSubscribed,
    required this.tags,
    this.coverImage,
    this.audioUrl,
    this.notes,
    this.transcript,
  });

  factory Podcast.fromJson(Map<String, dynamic> json) {
    final categoryName = (json['category'] ?? '').toString();
    final matchedCategory = PodcastCategory.values.firstWhere(
      (e) =>
          e.name.toLowerCase() == categoryName.toLowerCase() ||
          e.displayName.toLowerCase() == categoryName.toLowerCase(),
      orElse: () => PodcastCategory.devotional,
    );
    return Podcast(
      id: (json['id'] ?? json[r'$id'] ?? '').toString(),
      title: json['title'] as String? ?? 'Podcast',
      description: json['description'] as String? ?? '',
      category: matchedCategory,
      customCategory: categoryName.isNotEmpty ? categoryName : null,
      host: json['host'] as String? ?? '',
      episodes: _int(json['episodes']),
      rating: _double(json['rating']),
      isSubscribed: json['isSubscribed'] as bool? ??
          json['is_subscribed'] as bool? ??
          false,
      tags: _stringList(json['tags']),
      coverImage: json['coverImage'] as String? ?? json['cover_image'] as String?,
      audioUrl: json['audioUrl'] as String? ?? json['audio_url'] as String?,
      notes: json['notes'] as String?,
      transcript: json['transcript'] as String? ?? json['transcription'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'category': customCategory ?? category.displayName,
      'host': host,
      'episodes': episodes,
      'rating': rating,
      'isSubscribed': isSubscribed,
      'tags': tags,
      'coverImage': coverImage,
      'audioUrl': audioUrl,
      'notes': notes,
      'transcript': transcript,
    };
  }

  Podcast copyWith({
    String? id,
    String? title,
    String? description,
    PodcastCategory? category,
    String? customCategory,
    String? host,
    int? episodes,
    double? rating,
    bool? isSubscribed,
    List<String>? tags,
    String? coverImage,
    String? audioUrl,
    String? notes,
    String? transcript,
  }) {
    return Podcast(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      customCategory: customCategory ?? this.customCategory,
      host: host ?? this.host,
      episodes: episodes ?? this.episodes,
      rating: rating ?? this.rating,
      isSubscribed: isSubscribed ?? this.isSubscribed,
      tags: tags ?? this.tags,
      coverImage: coverImage ?? this.coverImage,
      audioUrl: audioUrl ?? this.audioUrl,
      notes: notes ?? this.notes,
      transcript: transcript ?? this.transcript,
    );
  }
}

class PodcastEpisode {
  final String id;
  final String title;
  final String podcastId;
  final String podcastTitle;
  final String description;
  final String duration;
  final String audioUrl;
  final DateTime publishDate;
  final bool isDownloaded;
  final String? localPath;
  final String? transcript;
  final String? notes;
  final String? compressedAudioUrl;
  final String? audioFormat;
  final String? audioBitrate;
  final int? originalFileSize;
  final int? compressedFileSize;
  final double? compressionRatio;
  final String? compressionStatus;
  final String? speakerName;
  final String? speakerImage;
  final String? speakerBio;

  /// Returns the highest-efficiency playable audio URL (preferring compressed Opus/HE-AAC if available).
  String get playableAudioUrl {
    final compressed = compressedAudioUrl?.trim();
    if (compressed != null && compressed.isNotEmpty) {
      return compressed;
    }
    return audioUrl;
  }

  const PodcastEpisode({
    required this.id,
    required this.title,
    required this.podcastId,
    required this.podcastTitle,
    required this.description,
    required this.duration,
    required this.audioUrl,
    required this.publishDate,
    required this.isDownloaded,
    this.localPath,
    this.transcript,
    this.notes,
    this.compressedAudioUrl,
    this.audioFormat,
    this.audioBitrate,
    this.originalFileSize,
    this.compressedFileSize,
    this.compressionRatio,
    this.compressionStatus,
    this.speakerName,
    this.speakerImage,
    this.speakerBio,
  });

  factory PodcastEpisode.fromJson(Map<String, dynamic> json) {
    return PodcastEpisode(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Episode',
      podcastId: json['podcastId'] as String? ??
          json['podcast_id'] as String? ??
          '',
      podcastTitle: json['podcastTitle'] as String? ??
          json['podcast_title'] as String? ??
          '',
      description: json['description'] as String? ?? '',
      duration: json['duration'] as String? ?? '',
      audioUrl: json['audioUrl'] as String? ?? json['audio_url'] as String? ?? '',
      publishDate: _date(json['publishDate'] ?? json['publish_date']),
      isDownloaded: json['isDownloaded'] as bool? ??
          json['is_downloaded'] as bool? ??
          false,
      localPath: json['localPath'] as String? ?? json['local_path'] as String?,
      transcript: json['transcript'] as String? ?? json['transcription'] as String?,
      notes: json['notes'] as String?,
      compressedAudioUrl: json['compressedAudioUrl'] as String? ??
          json['compressed_audio_url'] as String?,
      audioFormat: json['audioFormat'] as String? ??
          json['audio_format'] as String?,
      audioBitrate: json['audioBitrate'] as String? ??
          json['audio_bitrate'] as String?,
      originalFileSize: json['original_file_size'] != null
          ? _int(json['original_file_size'])
          : null,
      compressedFileSize: json['compressed_file_size'] != null
          ? _int(json['compressed_file_size'])
          : null,
      compressionRatio: json['compression_ratio'] != null
          ? _double(json['compression_ratio'])
          : null,
      compressionStatus: json['compression_status'] as String?,
      speakerName: json['speakerName'] as String? ??
          json['speaker_name'] as String?,
      speakerImage: json['speakerImage'] as String? ??
          json['speaker_image'] as String?,
      speakerBio: json['speakerBio'] as String? ??
          json['speaker_bio'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'podcastId': podcastId,
      'podcastTitle': podcastTitle,
      'description': description,
      'duration': duration,
      'audioUrl': audioUrl,
      'publishDate': publishDate.toIso8601String(),
      'isDownloaded': isDownloaded,
      'localPath': localPath,
      'transcript': transcript,
      'notes': notes,
      'compressedAudioUrl': compressedAudioUrl,
      'audioFormat': audioFormat,
      'audioBitrate': audioBitrate,
      'originalFileSize': originalFileSize,
      'compressedFileSize': compressedFileSize,
      'compressionRatio': compressionRatio,
      'compressionStatus': compressionStatus,
      'speakerName': speakerName,
      'speakerImage': speakerImage,
      'speakerBio': speakerBio,
    };
  }
}

enum PodcastCategory {
  mec('MEC'),
  retreat('Retreat'),
  devotional('Devotional'),
  bibleStudy('Bible Study'),
  youth('Youth'),
  health('Health'),
  missions('Missions'),
  sabbathSchool('Sabbath School'),
  christianLiving('Christian Living'),
  prophecy('Prophecy');

  const PodcastCategory(this.displayName);
  final String displayName;
}

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

double _double(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}

List<String> _stringList(dynamic value) {
  if (value is List) return value.map((item) => item.toString()).toList();
  if (value is String && value.trim().isNotEmpty) return [value.trim()];
  return const [];
}

DateTime _date(dynamic value) {
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
  return DateTime.now();
}
