class NotificationSettings {
  final String userId;
  final bool dailyVerseReminder;
  final bool prayerReminder;
  final bool healthTrackingReminder;
  final bool studyReminder;
  final bool missionReminder;
  final bool bibleGameStreakReminder;
  final String reminderTime;
  final bool pushNotificationsEnabled;
  final bool soundEnabled;

  NotificationSettings({
    required this.userId,
    required this.dailyVerseReminder,
    required this.prayerReminder,
    required this.healthTrackingReminder,
    required this.studyReminder,
    required this.missionReminder,
    this.bibleGameStreakReminder = true,
    required this.reminderTime,
    required this.pushNotificationsEnabled,
    this.soundEnabled = true,
  });

  factory NotificationSettings.fromJson(Map<String, dynamic> json) {
    return NotificationSettings(
      userId: json['user_id'] ?? '',
      dailyVerseReminder: json['daily_verse_reminder'] ?? true,
      prayerReminder: json['prayer_reminder'] ?? true,
      healthTrackingReminder: json['health_tracking_reminder'] ?? true,
      studyReminder: json['study_reminder'] ?? true,
      missionReminder: json['mission_reminder'] ?? true,
      bibleGameStreakReminder: json['bible_game_streak_reminder'] ?? true,
      reminderTime: json['reminder_time'] ?? '07:00, 20:00',
      pushNotificationsEnabled: json['push_notifications_enabled'] ?? true,
      soundEnabled: json['sound_enabled'] ?? true,
    );
  }

  /// Morning reminder time (defaults to 07:00 / 7:00 AM)
  String get morningReminderTime {
    final times = reminderTime.split(RegExp(r'[,|&]|\s+and\s+'));
    final morning = times.isNotEmpty ? times[0].trim() : '07:00';
    return morning.isNotEmpty ? morning : '07:00';
  }

  /// Evening reminder time (defaults to 20:00 / 8:00 PM)
  String get eveningReminderTime {
    final times = reminderTime.split(RegExp(r'[,|&]|\s+and\s+'));
    if (times.length > 1) {
      final evening = times[1].trim();
      if (evening.isNotEmpty) return evening;
    }
    return '20:00';
  }

  static String formatDualReminderTime(String morning, String evening) {
    return '${morning.trim()}, ${evening.trim()}';
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'daily_verse_reminder': dailyVerseReminder,
      'prayer_reminder': prayerReminder,
      'health_tracking_reminder': healthTrackingReminder,
      'study_reminder': studyReminder,
      'mission_reminder': missionReminder,
      'reminder_time': reminderTime,
      'push_notifications_enabled': pushNotificationsEnabled,
      'sound_enabled': soundEnabled,
    };
  }

  /// Local cache JSON including device-level preferences (such as Bible Game
  /// streak reminder) without risking unknown-attribute errors on Appwrite.
  Map<String, dynamic> toLocalJson() {
    return {
      ...toJson(),
      'bible_game_streak_reminder': bibleGameStreakReminder,
    };
  }

  NotificationSettings copyWith({
    String? userId,
    bool? dailyVerseReminder,
    bool? prayerReminder,
    bool? healthTrackingReminder,
    bool? studyReminder,
    bool? missionReminder,
    bool? bibleGameStreakReminder,
    String? reminderTime,
    bool? pushNotificationsEnabled,
    bool? soundEnabled,
  }) {
    return NotificationSettings(
      userId: userId ?? this.userId,
      dailyVerseReminder: dailyVerseReminder ?? this.dailyVerseReminder,
      prayerReminder: prayerReminder ?? this.prayerReminder,
      healthTrackingReminder: healthTrackingReminder ?? this.healthTrackingReminder,
      studyReminder: studyReminder ?? this.studyReminder,
      missionReminder: missionReminder ?? this.missionReminder,
      bibleGameStreakReminder:
          bibleGameStreakReminder ?? this.bibleGameStreakReminder,
      reminderTime: reminderTime ?? this.reminderTime,
      pushNotificationsEnabled: pushNotificationsEnabled ?? this.pushNotificationsEnabled,
      soundEnabled: soundEnabled ?? this.soundEnabled,
    );
  }
}



