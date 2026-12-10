import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/event_models.dart';
import '../services/notification_service.dart';
import '../services/notification_settings_service.dart';
import '../services/storage_service.dart';
import '../utils/logger.dart';

/// A single scheduled reminder trigger for a ministry event or dated program
/// announcement (1 week before, 1 day before, or at commencement).
class ProgramReminderTrigger {
  final String itemId;
  final String kind; // 'event' | 'announcement'
  final String stage; // '7d' | '1d' | 'start'
  final String title;
  final String body;
  final DateTime fireAt;
  final String route;
  final int notificationId;

  const ProgramReminderTrigger({
    required this.itemId,
    required this.kind,
    required this.stage,
    required this.title,
    required this.body,
    required this.fireAt,
    required this.route,
    required this.notificationId,
  });
}

enum ReminderType {
  dailyVerse('daily_verse'),
  prayer('prayer'),
  healthTracking('health_tracking'),
  study('study'),
  mission('mission'),
  bibleGameStreak('bible_game_streak');

  const ReminderType(this.value);
  final String value;

  static ReminderType fromString(String value) {
    return ReminderType.values.firstWhere(
      (type) => type.value == value,
      orElse: () => ReminderType.dailyVerse,
    );
  }
}

class ReminderConfig {
  final ReminderType type;
  final String title;
  final String body;
  final TimeOfDay time;
  final bool enabled;

  const ReminderConfig({
    required this.type,
    required this.title,
    required this.body,
    required this.time,
    required this.enabled,
  });

  factory ReminderConfig.fromJson(Map<String, dynamic> json) {
    final timeString = json['time'] as String;
    final timeParts = timeString.split(':');
    final hour = int.parse(timeParts[0]);
    final minute = int.parse(timeParts[1]);

    return ReminderConfig(
      type: ReminderType.fromString(json['type'] as String),
      title: json['title'] as String,
      body: json['body'] as String,
      time: TimeOfDay(hour: hour, minute: minute),
      enabled: json['enabled'] as bool,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'title': title,
      'body': body,
      'time':
          '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
      'enabled': enabled,
    };
  }

  ReminderConfig copyWith({
    ReminderType? type,
    String? title,
    String? body,
    TimeOfDay? time,
    bool? enabled,
  }) {
    return ReminderConfig(
      type: type ?? this.type,
      title: title ?? this.title,
      body: body ?? this.body,
      time: time ?? this.time,
      enabled: enabled ?? this.enabled,
    );
  }
}

class ReminderService {
  static final ReminderService _instance = ReminderService._internal();
  factory ReminderService() => _instance;
  ReminderService._internal();

  static final Logger _logger = Logger('ReminderService');

  static int notificationIdForValue(String value) {
    switch (value) {
      case 'daily_verse':
        return 1001;
      case 'prayer':
        return 1002;
      case 'health_tracking':
        return 1003;
      case 'study':
        return 1004;
      case 'mission':
        return 1005;
      case 'bible_game_streak':
        return 1006;
      default:
        // Deterministic FNV-1a 32-bit hash (unlike String.hashCode across restarts)
        var hash = 0x811c9dc5;
        for (final unit in value.codeUnits) {
          hash ^= unit;
          hash = (hash * 0x01000193) & 0x7FFFFFFF;
        }
        return hash;
    }
  }

  static int notificationIdFor(ReminderType type) =>
      notificationIdForValue(type.value);

  /// Shares the single initialized [FlutterLocalNotificationsPlugin] from
  /// [NotificationService] so notification tap callbacks never overwrite each other.
  FlutterLocalNotificationsPlugin get _plugin =>
      NotificationService.instance.localNotificationsPlugin;

  bool _isInitialized = false;

  Future<void> initialize() async {
    if (_isInitialized) return;
    await NotificationService.configureLocalTimeZoneAsync();
    await NotificationService.instance.initialize();
    _isInitialized = true;
  }

  Future<bool> requestPermission({bool requestExactAlarms = false}) async {
    await initialize();
    return NotificationService.instance.requestPermissions(
      requestExactAlarms: requestExactAlarms,
    );
  }

  /// Resolves the most reliable Android alarm mode: uses `exactAllowWhileIdle`
  /// whenever exact alarms are permitted on Android 12–16, gracefully falling
  /// back to `inexactAllowWhileIdle` so scheduling never crashes.
  Future<AndroidScheduleMode> _resolveAndroidScheduleMode() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
    try {
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final canExact = await androidPlugin?.canScheduleExactNotifications();
      if (canExact == true) {
        return AndroidScheduleMode.exactAllowWhileIdle;
      }
    } catch (_) {}
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// Deterministic FNV-1a 32-bit hash (unlike Dart's `String.hashCode`, which
  /// is randomized per process restart and creates duplicate OS alarms).
  static int _stableHash32(String input) {
    int hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7FFFFFFF;
    }
    return hash == 0 ? 1 : hash;
  }

  Future<bool> scheduleReminder(ReminderConfig config) async {
    if (!config.enabled || kIsWeb) {
      return false;
    }

    await initialize();

    // Clear existing reminder if any
    await clearReminder(config.type.value);

    try {
      await NotificationService.configureLocalTimeZoneAsync();
      final now = tz.TZDateTime.now(tz.local);
      var scheduledDate = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        config.time.hour,
        config.time.minute,
      );

      // If the time has passed today, schedule for tomorrow
      if (scheduledDate.isBefore(now)) {
        scheduledDate = scheduledDate.add(const Duration(days: 1));
      }

      // Schedule OS-level daily repeating notification (survives app close & reboot)
      await _scheduleLocalNotification(config, scheduledDate);
      return true;
    } catch (error) {
      _logger.error('Error scheduling reminder', error);
      return false;
    }
  }

  static const Color _aliveGreen = Color(0xFF0F9A07);

  AndroidNotificationDetails _buildAndroidDetails({
    required String channelId,
    required String channelName,
    required String channelDescription,
    Importance importance = Importance.high,
    Priority priority = Priority.high,
    bool playSound = true,
    bool showWhen = false,
    bool autoCancel = false,
    bool enableVibration = false,
    bool includeLargeIcon = true,
  }) {
    return AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      icon: 'ic_notification',
      largeIcon: includeLargeIcon
          ? const DrawableResourceAndroidBitmap('ic_notification_large')
          : null,
      color: _aliveGreen,
      importance: importance,
      priority: priority,
      playSound: playSound,
      showWhen: showWhen,
      autoCancel: autoCancel,
      enableVibration: enableVibration,
    );
  }

  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (kIsWeb) return;
    await initialize();

    NotificationDetails buildDetails({required bool includeLargeIcon}) {
      final androidDetails = _buildAndroidDetails(
        channelId: 'alive_ng_notifications',
        channelName: 'ALIVE Nigeria Notifications',
        channelDescription: 'Ministry updates, broadcasts, and ALIVE Meet alerts',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        includeLargeIcon: includeLargeIcon,
      );
      const iosDetails = DarwinNotificationDetails();
      return NotificationDetails(android: androidDetails, iOS: iosDetails);
    }

    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: buildDetails(includeLargeIcon: true),
        payload: payload,
      );
    } on PlatformException catch (e) {
      if (e.code == 'invalid_large_icon') {
        await _plugin.show(
          id: id,
          title: title,
          body: body,
          notificationDetails: buildDetails(includeLargeIcon: false),
          payload: payload,
        );
      } else {
        rethrow;
      }
    }
  }

  Future<void> _scheduleLocalNotification(
    ReminderConfig config,
    tz.TZDateTime scheduledDate,
  ) async {
    final savedSettings = await StorageHelper.getNotificationSettings();
    final soundEnabled =
        (savedSettings?['sound_enabled'] as bool?) ?? true;

    NotificationDetails buildDetails({required bool includeLargeIcon}) {
      final androidDetails = _buildAndroidDetails(
        channelId: soundEnabled ? 'reminder_channel' : 'reminder_channel_silent',
        channelName: soundEnabled ? 'Reminders' : 'Reminders (Silent)',
        channelDescription: 'Daily reminders for ALIVE Nigeria app',
        importance: Importance.high,
        priority: Priority.high,
        showWhen: true,
        autoCancel: true,
        playSound: soundEnabled,
        enableVibration: true,
        includeLargeIcon: includeLargeIcon,
      );

      final iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: soundEnabled,
      );

      return NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );
    }

    final payload = jsonEncode({
      'type': config.type.value,
      'route': _getRouteForType(config.type),
    });

    final scheduleMode = await _resolveAndroidScheduleMode();

    Future<void> runSchedule({
      required bool includeLargeIcon,
      required AndroidScheduleMode mode,
    }) {
      return _plugin.zonedSchedule(
        id: notificationIdFor(config.type),
        title: config.title,
        body: config.body,
        scheduledDate: scheduledDate,
        notificationDetails: buildDetails(includeLargeIcon: includeLargeIcon),
        androidScheduleMode: mode,
        matchDateTimeComponents: DateTimeComponents.time,
        payload: payload,
      );
    }

    try {
      await runSchedule(includeLargeIcon: true, mode: scheduleMode);
    } on PlatformException catch (e) {
      if (e.code == 'exact_alarms_not_permitted' &&
          scheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
        try {
          await runSchedule(
            includeLargeIcon: true,
            mode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        } on PlatformException catch (e2) {
          if (e2.code == 'invalid_large_icon') {
            await runSchedule(
              includeLargeIcon: false,
              mode: AndroidScheduleMode.inexactAllowWhileIdle,
            );
          } else {
            rethrow;
          }
        }
      } else if (e.code == 'invalid_large_icon') {
        await runSchedule(includeLargeIcon: false, mode: scheduleMode);
      } else {
        rethrow;
      }
    }
  }

  Future<void> _showLocalNotification(ReminderConfig config) async {
    if (kIsWeb) return;
    await initialize();
    final savedSettings = await StorageHelper.getNotificationSettings();
    final soundEnabled =
        (savedSettings?['sound_enabled'] as bool?) ?? true;

    NotificationDetails buildDetails({required bool includeLargeIcon}) {
      final androidDetails = _buildAndroidDetails(
        channelId: soundEnabled ? 'reminder_channel' : 'reminder_channel_silent',
        channelName: soundEnabled ? 'Reminders' : 'Reminders (Silent)',
        channelDescription: 'Daily reminders for ALIVE Nigeria app',
        importance: Importance.high,
        priority: Priority.high,
        autoCancel: true,
        playSound: soundEnabled,
        enableVibration: true,
        includeLargeIcon: includeLargeIcon,
      );

      final iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: soundEnabled,
      );

      return NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );
    }

    final payload = jsonEncode({
      'type': config.type.value,
      'route': _getRouteForType(config.type),
    });

    try {
      await _plugin.show(
        id: config.type.value.hashCode,
        title: config.title,
        body: config.body,
        notificationDetails: buildDetails(includeLargeIcon: true),
        payload: payload,
      );
    } on PlatformException catch (e) {
      if (e.code == 'invalid_large_icon') {
        await _plugin.show(
          id: notificationIdFor(config.type),
          title: config.title,
          body: config.body,
          notificationDetails: buildDetails(includeLargeIcon: false),
          payload: payload,
        );
      } else {
        rethrow;
      }
    }
  }

  String _getRouteForType(ReminderType type) {
    switch (type) {
      case ReminderType.dailyVerse:
        return '/daily';
      case ReminderType.prayer:
        return '/prayer';
      case ReminderType.healthTracking:
        return '/health';
      case ReminderType.study:
        return '/study';
      case ReminderType.mission:
        return '/missions';
      case ReminderType.bibleGameStreak:
        return '/bible-game';
    }
  }

  Future<void> clearReminder(String type) async {
    if (kIsWeb) return;
    await initialize();
    await _plugin.cancel(id: notificationIdForValue(type));
    // Also clean up any legacy hashCode-keyed schedules
    await _plugin.cancel(id: type.hashCode);
  }

  Future<void> clearAllReminders() async {
    if (kIsWeb) return;
    await initialize();
    for (final type in ReminderType.values) {
      await _plugin.cancel(id: notificationIdFor(type));
      await _plugin.cancel(id: type.value.hashCode);
    }
  }

  List<ReminderConfig> getDefaultReminders() {
    return [
      const ReminderConfig(
        type: ReminderType.dailyVerse,
        title: 'Daily Verse Reminder',
        body: '📖 Start your day with God\'s Word. Your daily verse is ready!',
        time: TimeOfDay(hour: 7, minute: 0),
        enabled: true,
      ),
      const ReminderConfig(
        type: ReminderType.prayer,
        title: 'Prayer Time',
        body: '🙏 Take a moment to pray and connect with God.',
        time: TimeOfDay(hour: 18, minute: 0),
        enabled: true,
      ),
      const ReminderConfig(
        type: ReminderType.healthTracking,
        title: 'Health Check-in',
        body:
            '💚 Log your daily health activities - water, exercise, and wellness.',
        time: TimeOfDay(hour: 20, minute: 0),
        enabled: true,
      ),
      const ReminderConfig(
        type: ReminderType.study,
        title: 'Bible Study Time',
        body: '📚 Continue your Bible study journey and grow in faith.',
        time: TimeOfDay(hour: 19, minute: 0),
        enabled: true,
      ),
      const ReminderConfig(
        type: ReminderType.mission,
        title: 'Mission Reminder',
        body: '🌟 Share God\'s love today. Check your mission activities.',
        time: TimeOfDay(hour: 12, minute: 0),
        enabled: true,
      ),
      const ReminderConfig(
        type: ReminderType.bibleGameStreak,
        title: 'Keep Your Bible Game Streak Alive!',
        body:
            '🔥 Practice a memory verse today to keep your Bible Game momentum going!',
        time: TimeOfDay(hour: 20, minute: 0),
        enabled: true,
      ),
    ];
  }

  Future<void> scheduleAllReminders(List<ReminderConfig> reminders) async {
    if (kIsWeb) return;
    await initialize();
    await clearAllReminders();

    for (final reminder in reminders) {
      if (reminder.enabled) {
        await scheduleReminder(reminder);
      }
    }
  }

  Future<void> scheduleTestReminder({
    required ReminderType type,
    int delaySeconds = 5,
  }) async {
    final config = ReminderConfig(
      type: type,
      title: 'Test Reminder',
      body: 'This is a test notification from ALIVE Nigeria',
      time: const TimeOfDay(hour: 0, minute: 0),
      enabled: true,
    );

    Timer(Duration(seconds: delaySeconds), () {
      _showLocalNotification(config);
    });
  }

  // Persistence methods
  Future<void> saveReminders(List<ReminderConfig> reminders) async {
    final prefs = await SharedPreferences.getInstance();
    final remindersJson = reminders.map((r) => r.toJson()).toList();
    await prefs.setString('reminders', jsonEncode(remindersJson));
  }

  Future<List<ReminderConfig>> loadReminders() async {
    final prefs = await SharedPreferences.getInstance();
    final remindersString = prefs.getString('reminders');

    if (remindersString == null) {
      return getDefaultReminders();
    }

    try {
      final remindersJson = jsonDecode(remindersString) as List<dynamic>;
      return remindersJson
          .map((json) => ReminderConfig.fromJson(json as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _logger.error('Error loading reminders', e);
      return getDefaultReminders();
    }
  }

  /// Builds the 3-stage reminder schedule (1 week before, 1 day before, and at
  /// commencement) for all upcoming events and dated announcements.
  static List<ProgramReminderTrigger> computeProgramReminderSchedule({
    required List<Event> events,
    List<Announcement> announcements = const [],
    DateTime? now,
    String languageCode = 'en',
  }) {
    final current = now ?? DateTime.now();
    final lang = languageCode.toLowerCase();
    final triggers = <ProgramReminderTrigger>[];

    void addThreeStages({
      required String id,
      required String kind,
      required String itemTitle,
      required DateTime? start,
      String? location,
    }) {
      if (id.trim().isEmpty || start == null || !start.isAfter(current)) return;
      final cleanTitle = itemTitle.trim().isEmpty ? 'ALIVE Nigeria Program' : itemTitle.trim();
      final locSuffix = (location != null && location.trim().isNotEmpty)
          ? ' • ${location.trim()}'
          : '';
      final tab = kind == 'announcement' ? 'announcements' : 'events';
      final route = '/events?tab=$tab&id=${Uri.encodeComponent(id)}';

      final stages = <(String, DateTime)>[
        ('7d', start.subtract(const Duration(days: 7))),
        ('1d', start.subtract(const Duration(days: 1))),
        ('start', start),
      ];

      for (final (stage, fireAt) in stages) {
        if (!fireAt.isAfter(current)) continue;
        final (title, body) = _localizedProgramCopy(
          lang: lang,
          stage: stage,
          itemTitle: cleanTitle,
          locSuffix: locSuffix,
        );
        final notifId = _stableHash32('prog_rem_${kind}_${id}_$stage');
        triggers.add(
          ProgramReminderTrigger(
            itemId: id,
            kind: kind,
            stage: stage,
            title: title,
            body: body,
            fireAt: fireAt,
            route: route,
            notificationId: notifId,
          ),
        );
      }
    }

    for (final e in events) {
      addThreeStages(
        id: e.id,
        kind: 'event',
        itemTitle: e.title,
        start: e.scheduledTime,
        location: e.location,
      );
    }

    for (final a in announcements) {
      addThreeStages(
        id: a.id,
        kind: 'announcement',
        itemTitle: a.title,
        start: a.eventDate,
      );
    }

    triggers.sort((a, b) => a.fireAt.compareTo(b.fireAt));
    return triggers;
  }

  static (String, String) _localizedProgramCopy({
    required String lang,
    required String stage,
    required String itemTitle,
    required String locSuffix,
  }) {
    switch (lang) {
      case 'yo':
        return switch (stage) {
          '7d' => (
              'Ọ̀sẹ̀ kan kù: $itemTitle',
              'Ìránnilétí: $itemTitle yóò bẹ̀rẹ̀ ní ọ̀sẹ̀ kan sí ìsinsìnyí$locSuffix.',
            ),
          '1d' => (
              'Ọ̀la ni: $itemTitle',
              'Múra sílẹ̀! $itemTitle yóò wáyé ní ọ̀la$locSuffix.',
            ),
          _ => (
              'Ó ń bẹ̀rẹ̀ báyìí: $itemTitle',
              '$itemTitle ti bẹ̀rẹ̀ báyìí$locSuffix. Darapọ̀ mọ́ wa!',
            ),
        };
      case 'ig':
        return switch (stage) {
          '7d' => (
              'Otu izu fọdụrụ: $itemTitle',
              'Ncheta: $itemTitle ga-amalite n\'otu izu site ugbu a$locSuffix.',
            ),
          '1d' => (
              'Echi ka ọ bụ: $itemTitle',
              'Kwadebe! $itemTitle ga-eme echi$locSuffix.',
            ),
          _ => (
              'Ọ na-amalite ugbu a: $itemTitle',
              '$itemTitle amalitela ugbu a$locSuffix. Soro anyị!',
            ),
        };
      case 'ha':
        return switch (stage) {
          '7d' => (
              'Saura mako ɗaya: $itemTitle',
              'Tunatarwa: $itemTitle zai fara nan da mako ɗaya$locSuffix.',
            ),
          '1d' => (
              'Gobe ne: $itemTitle',
              'Ku shirya! $itemTitle zai gudana gobe$locSuffix.',
            ),
          _ => (
              'Yana farawa yanzu: $itemTitle',
              '$itemTitle ya fara yanzu$locSuffix. Ku shiga tare da mu!',
            ),
        };
      default:
        return switch (stage) {
          '7d' => (
              '1 Week Away: $itemTitle',
              'Reminder: $itemTitle begins in 1 week$locSuffix. Plan to attend!',
            ),
          '1d' => (
              'Tomorrow: $itemTitle',
              'Get ready! $itemTitle starts tomorrow$locSuffix.',
            ),
          _ => (
              'Starting Now: $itemTitle',
              '$itemTitle is commencing now$locSuffix. Join us!',
            ),
        };
    }
  }

  /// Schedules OS-level local reminders for every upcoming event and dated
  /// announcement (1 week before, 1 day before, and at commencement).
  Future<int> scheduleEventAndAnnouncementReminders({
    required List<Event> events,
    List<Announcement> announcements = const [],
    String? languageCode,
  }) async {
    if (kIsWeb) return 0;
    try {
      await initialize();
      NotificationService.configureLocalTimeZone();
      final prefs = await SharedPreferences.getInstance();
      final lang = languageCode ??
          prefs.getString('selected_language') ??
          prefs.getString('language') ??
          'en';
      final settings = await NotificationSettingsService.fetchSettings();
      if (settings != null && !settings.pushNotificationsEnabled) return 0;
      final soundEnabled = settings?.soundEnabled ?? true;

      final triggers = computeProgramReminderSchedule(
        events: events,
        announcements: announcements,
        languageCode: lang,
      );

      // Cap to 45 upcoming reminders to respect Android/iOS OS alarm limits
      final capped = triggers.take(45).toList();
      final scheduleMode = await _resolveAndroidScheduleMode();
      int scheduled = 0;

      for (final trigger in capped) {
        final tzFire = tz.TZDateTime.from(trigger.fireAt, tz.local);
        if (!tzFire.isAfter(tz.TZDateTime.now(tz.local))) continue;

        NotificationDetails buildProgDetails({required bool includeLargeIcon}) {
          final androidDetails = _buildAndroidDetails(
            channelId: soundEnabled
                ? 'event_program_reminders'
                : 'event_program_reminders_silent',
            channelName: 'Event & Program Reminders',
            channelDescription:
                'Automatic 1-week, 1-day, and commencement reminders for ALIVE Nigeria events and programs',
            importance: Importance.high,
            priority: Priority.high,
            showWhen: true,
            autoCancel: true,
            playSound: soundEnabled,
            enableVibration: true,
            includeLargeIcon: includeLargeIcon,
          );
          final iosDetails = DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: soundEnabled,
          );
          return NotificationDetails(android: androidDetails, iOS: iosDetails);
        }
        final payload = jsonEncode({
          'type': 'program_reminder',
          'kind': trigger.kind,
          'stage': trigger.stage,
          'item_id': trigger.itemId,
          'route': trigger.route,
        });

        try {
          await _plugin.zonedSchedule(
            id: trigger.notificationId,
            title: trigger.title,
            body: trigger.body,
            scheduledDate: tzFire,
            notificationDetails: buildProgDetails(includeLargeIcon: true),
            androidScheduleMode: scheduleMode,
            payload: payload,
          );
          scheduled++;
        } on PlatformException catch (e) {
          if (e.code == 'exact_alarms_not_permitted' ||
              e.code == 'invalid_large_icon') {
            try {
              await _plugin.zonedSchedule(
                id: trigger.notificationId,
                title: trigger.title,
                body: trigger.body,
                scheduledDate: tzFire,
                notificationDetails: buildProgDetails(
                  includeLargeIcon: e.code != 'invalid_large_icon',
                ),
                androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
                payload: payload,
              );
              scheduled++;
            } catch (e2) {
              _logger.warning(
                'Could not schedule ${trigger.stage} reminder for ${trigger.itemId}: $e2',
              );
            }
          } else {
            _logger.warning(
              'Could not schedule ${trigger.stage} reminder for ${trigger.itemId}: $e',
            );
          }
        } catch (e) {
          _logger.warning(
            'Could not schedule ${trigger.stage} reminder for ${trigger.itemId}: $e',
          );
        }
      }
      return scheduled;
    } catch (e) {
      _logger.warning('Event reminder sync skipped: $e');
      return 0;
    }
  }

  /// Returns localized daily reminder copy for [ReminderService.getDefaultReminders].
  static List<ReminderConfig> getLocalizedDefaultReminders(String languageCode) {
    final code = languageCode.toLowerCase();
    if (code == 'yo') {
      return const [
        ReminderConfig(
          type: ReminderType.dailyVerse,
          title: 'Ìránnilétí Ẹsẹ Ojoojúmọ́',
          body: '📖 Bẹ̀rẹ̀ ọjọ́ rẹ pẹ̀lú Ọ̀rọ̀ Ọlọ́run. Ẹsẹ òní ti ṣetán!',
          time: TimeOfDay(hour: 7, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.prayer,
          title: 'Àkókò Àdúrà',
          body: '🙏 Gba àkókò láti gbàdúrà kí o sì súnmọ́ Ọlọ́run.',
          time: TimeOfDay(hour: 18, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.healthTracking,
          title: 'Àyẹ̀wò Ìlera',
          body: '💚 Kọ àwọn ìgbòkègbodò ìlera rẹ fún òní — omi, eré ìdárayá àti ìsinmi.',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.study,
          title: 'Àkókò Ìkẹ́kọ̀ọ́ Bíbélì',
          body: '📚 Tẹ̀síwájú nínú ìkẹ́kọ̀ọ́ Bíbélì rẹ kí o sì dàgbà nínú ìgbàgbọ́.',
          time: TimeOfDay(hour: 19, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.mission,
          title: 'Ìránnilétí Iṣẹ́ Ìránṣẹ́',
          body: '🌟 Pin ìfẹ́ Ọlọ́run lónìí. Wo àwọn iṣẹ́ ìránṣẹ́ rẹ.',
          time: TimeOfDay(hour: 12, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.bibleGameStreak,
          title: 'Mú Eré Bíbélì Rẹ Wà Láàyè!',
          body: '🔥 Kọ́ ẹsẹ ìrántí kan lónìí láti mú kí ìtẹ̀síwájú rẹ má ṣe já!',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
      ];
    }
    if (code == 'ig') {
      return const [
        ReminderConfig(
          type: ReminderType.dailyVerse,
          title: 'Ncheta Amaokwu Kwa Ụbọchị',
          body: '📖 Jiri Okwu Chineke malite ụbọchị gị. Amaokwu taa adịla njikere!',
          time: TimeOfDay(hour: 7, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.prayer,
          title: 'Oge Ekpere',
          body: '🙏 Wepụta oge ikpe ekpere ma bịaruo Chineke nso.',
          time: TimeOfDay(hour: 18, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.healthTracking,
          title: 'Nlele Ahụike',
          body: '💚 Dekọọ omume ahụike gị taa — mmiri, mmega ahụ na izuike.',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.study,
          title: 'Oge Ọmụmụ Baịbụl',
          body: '📚 Gaa n\'ihu n\'ọmụmụ Baịbụl gị ma too n\'okwukwe.',
          time: TimeOfDay(hour: 19, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.mission,
          title: 'Ncheta Ozi Ọma',
          body: '🌟 Kesaa ịhụnanya Chineke taa. Lelee ọrụ ozi ọma gị.',
          time: TimeOfDay(hour: 12, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.bibleGameStreak,
          title: 'Debe Egwuregwu Baịbụl Gị Ndụ!',
          body: '🔥 Mụta amaokwu ncheta taa ka usoro gị ghara ịkwụsị!',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
      ];
    }
    if (code == 'ha') {
      return const [
        ReminderConfig(
          type: ReminderType.dailyVerse,
          title: 'Tunatarwar Ayar Yau',
          body: '📖 Fara ranarka da Kalmar Allah. Ayar yau ta shirya!',
          time: TimeOfDay(hour: 7, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.prayer,
          title: 'Lokacin Addu\'a',
          body: '🙏 Ɗauki lokaci don yin addu\'a da kusantar Allah.',
          time: TimeOfDay(hour: 18, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.healthTracking,
          title: 'Binciken Lafiya',
          body: '💚 Rubuta ayyukan lafiyarka na yau — ruwa, motsa jiki da hutu.',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.study,
          title: 'Lokacin Nazarin Baibul',
          body: '📚 Ci gaba da nazarin Littafi Mai Tsarki kuma ka ƙara bangaskiya.',
          time: TimeOfDay(hour: 19, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.mission,
          title: 'Tunatarwar Aikin Bishara',
          body: '🌟 Raba ƙaunar Allah a yau. Duba ayyukan bishararka.',
          time: TimeOfDay(hour: 12, minute: 0),
          enabled: true,
        ),
        ReminderConfig(
          type: ReminderType.bibleGameStreak,
          title: 'Ci Gaba da Wasannin Baibul!',
          body: '🔥 Haddace aya guda a yau don kiyaye ci gabanka!',
          time: TimeOfDay(hour: 20, minute: 0),
          enabled: true,
        ),
      ];
    }
    return ReminderService().getDefaultReminders();
  }

  Future<void> updateReminder(ReminderConfig reminder) async {
    final reminders = await loadReminders();
    final index = reminders.indexWhere((r) => r.type == reminder.type);

    if (index != -1) {
      reminders[index] = reminder;
    } else {
      reminders.add(reminder);
    }

    await saveReminders(reminders);

    // Reschedule the reminder
    if (reminder.enabled) {
      await scheduleReminder(reminder);
    } else {
      await clearReminder(reminder.type.value);
    }
  }
}

// Global instance
final reminderService = ReminderService();
