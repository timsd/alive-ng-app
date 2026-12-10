import 'package:appwrite/appwrite.dart' hide Permission;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart';
import '../models/notification_settings.dart';
import '../utils/toast_utils.dart';
import '../utils/logger.dart';
import 'auth_service.dart';
import 'appwrite_push_service.dart';
import 'notification_service.dart' hide NotificationSettings;
import 'reminder_service.dart';
import 'storage_service.dart';

class NotificationSettingsService {
  static final TablesDB _tables = TablesDB(appwriteClient);
  static final _logger = Logger('NotificationSettingsService');
  static const String _databaseId = AppwriteBackendConfig.databaseId;
  static const String _collectionId =
      AppwriteBackendConfig.notificationSettingsCollectionId;
  static const String _gameStreakPrefKey = 'bible_game_streak_reminder_enabled';

  static Future<bool> _getLocalGameStreakPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_gameStreakPrefKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> _setLocalGameStreakPref(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_gameStreakPrefKey, enabled);
    } catch (_) {}
  }

  static Future<NotificationSettings?> fetchSettings({bool silent = false}) async {
    try {
      final user = AuthService.instance.currentUser;
      final localGameStreak = await _getLocalGameStreakPref();
      if (user == null) {
        // Guests and offline cold-start sessions still get local reminders
        // from cached preferences (or sane defaults if never customized).
        final local = await StorageHelper.getNotificationSettings();
        if (local != null) {
          return NotificationSettings.fromJson({
            ...local,
            if (!local.containsKey('bible_game_streak_reminder'))
              'bible_game_streak_reminder': localGameStreak,
          });
        }
        return NotificationSettings(
          userId: 'local_guest',
          dailyVerseReminder: true,
          prayerReminder: true,
          healthTrackingReminder: true,
          studyReminder: true,
          missionReminder: true,
          bibleGameStreakReminder: localGameStreak,
          reminderTime: '07:00, 20:00',
          pushNotificationsEnabled: true,
        );
      }

      try {
        final row = await _tables.getRow(
          databaseId: _databaseId,
          tableId: _collectionId,
          rowId: user.uid,
        );
        final settings = NotificationSettings.fromJson({
          ...row.data,
          if (!row.data.containsKey('bible_game_streak_reminder'))
            'bible_game_streak_reminder': localGameStreak,
        });
        await StorageHelper.setNotificationSettings(settings.toLocalJson());
        return settings;
      } on AppwriteException catch (e) {
        if (e.code != 404) rethrow;

        final defaultSettings = NotificationSettings(
          userId: user.uid,
          dailyVerseReminder: true,
          prayerReminder: true,
          healthTrackingReminder: true,
          studyReminder: true,
          missionReminder: true,
          bibleGameStreakReminder: localGameStreak,
          reminderTime: '07:00, 20:00',
          pushNotificationsEnabled: true,
        );

        await _tables.createRow(
          databaseId: _databaseId,
          tableId: _collectionId,
          rowId: user.uid,
          data: {
            ...defaultSettings.toJson(),
            ..._legacyTopicFlags(defaultSettings),
            'updated_at': DateTime.now().toIso8601String(),
          },
        );
        await StorageHelper.setNotificationSettings(
          defaultSettings.toLocalJson(),
        );

        return defaultSettings;
      }
    } catch (error) {
      _logger.error('Error fetching notification settings: $error');
      // Fall back cleanly to locally cached settings so offline/new accounts
      // still have working reminders.
      try {
        final local = await StorageHelper.getNotificationSettings();
        if (local != null) {
          return NotificationSettings.fromJson(local);
        }
      } catch (_) {}
      if (!silent) {
        ToastUtils.showError('Could not load notification preferences');
      }
      return null;
    }
  }

  static TimeOfDay _parseTimeStr(
    String timeStr, {
    required int defaultHour,
    required int defaultMinute,
  }) {
    final parts = timeStr.split(':');
    final hour =
        parts.isNotEmpty ? int.tryParse(parts[0]) ?? defaultHour : defaultHour;
    final minute = parts.length > 1
        ? int.tryParse(parts[1]) ?? defaultMinute
        : defaultMinute;
    return TimeOfDay(hour: hour, minute: minute);
  }

  static TimeOfDay _offsetTime(TimeOfDay base, int addMinutes) {
    final total = (base.hour * 60 + base.minute + addMinutes) % (24 * 60);
    return TimeOfDay(hour: total ~/ 60, minute: total % 60);
  }

  /// Synchronizes OS-level daily local reminders from [settings].
  /// Staggers simultaneous morning/evening reminders slightly so Android Doze
  /// never batches or drops multiple alarms competing for the exact same second.
  static Future<void> syncReminderSchedules(
    NotificationSettings settings,
  ) async {
    if (kIsWeb) return;
    final morningTime = _parseTimeStr(
      settings.morningReminderTime,
      defaultHour: 7,
      defaultMinute: 0,
    );
    final eveningTime = _parseTimeStr(
      settings.eveningReminderTime,
      defaultHour: 20,
      defaultMinute: 0,
    );

    final reminders = <ReminderConfig>[
      ReminderConfig(
        type: ReminderType.dailyVerse,
        title: 'Daily Verse Reminder',
        body: 'Start your day with God\'s Word. Your daily verse is ready.',
        time: morningTime,
        enabled:
            settings.pushNotificationsEnabled && settings.dailyVerseReminder,
      ),
      ReminderConfig(
        type: ReminderType.study,
        title: 'Study Reminder',
        body: 'Continue your Bible study progress today.',
        time: _offsetTime(morningTime, 2),
        enabled: settings.pushNotificationsEnabled && settings.studyReminder,
      ),
      ReminderConfig(
        type: ReminderType.mission,
        title: 'Mission Reminder',
        body: 'Check your mission and outreach activities.',
        time: _offsetTime(morningTime, 4),
        enabled: settings.pushNotificationsEnabled && settings.missionReminder,
      ),
      ReminderConfig(
        type: ReminderType.prayer,
        title: 'Prayer Reminder',
        body: 'Take a moment this evening to pray.',
        time: eveningTime,
        enabled: settings.pushNotificationsEnabled && settings.prayerReminder,
      ),
      ReminderConfig(
        type: ReminderType.healthTracking,
        title: 'Health Reminder',
        body: 'Log your daily health and wellness check-in.',
        time: _offsetTime(eveningTime, 2),
        enabled:
            settings.pushNotificationsEnabled && settings.healthTrackingReminder,
      ),
      ReminderConfig(
        type: ReminderType.bibleGameStreak,
        title: 'Keep Your Bible Game Streak Alive!',
        body:
            'Practice a memory verse today to keep your daily Bible Game momentum going.',
        time: _offsetTime(eveningTime, 4),
        enabled: settings.pushNotificationsEnabled &&
            settings.bibleGameStreakReminder,
      ),
    ];

    await ReminderService().scheduleAllReminders(reminders);
  }

  static Future<bool> updateSettings(NotificationSettings settings) async {
    // Always persist locally and schedule OS reminders first so new/offline
    // accounts never lose reminder preferences on a transient remote failure.
    await _setLocalGameStreakPref(settings.bibleGameStreakReminder);
    await StorageHelper.setNotificationSettings(settings.toLocalJson());
    await syncReminderSchedules(settings);

    try {
      final user = AuthService.instance.currentUser;
      if (user == null) {
        ToastUtils.showError('Please log in to update settings');
        return false;
      }

      try {
        await _tables.updateRow(
          databaseId: _databaseId,
          tableId: _collectionId,
          rowId: user.uid,
          data: {
            ...settings.toJson(),
            ..._legacyTopicFlags(settings),
            'updated_at': DateTime.now().toIso8601String(),
          },
        );
      } on AppwriteException catch (e) {
        if (e.code != 404) rethrow;
        await _tables.createRow(
          databaseId: _databaseId,
          tableId: _collectionId,
          rowId: user.uid,
          data: {
            ...settings.toJson(),
            ..._legacyTopicFlags(settings),
            'updated_at': DateTime.now().toIso8601String(),
          },
        );
      }

      if (!kIsWeb) {
        if (settings.pushNotificationsEnabled) {
          await NotificationService.instance.ensurePushRegistered(
            userId: user.uid,
            userEmail: user.email,
            requestPermission: true,
            force: true,
          );
        } else {
          await AppwritePushService.instance.unsubscribeCurrentTarget('all_users');
          await AppwritePushService.instance.unsubscribeCurrentTarget('admins');
          await AppwritePushService.instance.unsubscribeCurrentTarget('approvals');
          AppwritePushService.instance.closeNativeAppwritePushFallback();
          await NotificationService.instance.updateAdminTopicSubscriptions(null);
        }
      }
      ToastUtils.showSuccess('Your notification preferences have been saved');
      return true;
    } catch (error) {
      _logger.error('Error updating notification settings: $error');
      ToastUtils.showError('Saved locally, but could not sync preferences online');
      return false;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    try {
      final user = AuthService.instance.currentUser;
      if (user == null) {
        ToastUtils.showError('Please log in to enable push notifications');
        return false;
      }

      // On web, permission_handler cannot request OS-level notification
      // permission. Skip the OS prompt and directly enable notifications
      // in the Appwrite settings record.
      if (kIsWeb) {
        final currentSettings = await fetchSettings();
        if (currentSettings != null) {
          await updateSettings(
            currentSettings.copyWith(pushNotificationsEnabled: true),
          );
        }
        ToastUtils.showSuccess(
            "You'll receive reminders for your daily activities");
        return true;
      }

      // Native: request OS-level permission first
      final status = await Permission.notification.request();

      if (status.isGranted || status.isProvisional) {
        await NotificationService.instance.ensurePushRegistered(
          requestPermission: true,
          force: true,
        );

        _logger.info(
          'Notification permission granted and push target registered.',
        );

        ToastUtils.showSuccess(
            "You'll receive reminders for your daily activities");
        return true;
      } else if (status.isPermanentlyDenied) {
        ToastUtils.showError(
            'Notification permission is disabled in settings. Opening app settings...');
        await openAppSettings();
        return false;
      } else {
        ToastUtils.showError(
            'Please enable notifications in your device settings');
        return false;
      }
    } catch (error) {
      _logger.error('Error requesting notification permission: $error');
      ToastUtils.showError('Could not set up push notifications');
      return false;
    }
  }

  static Future<bool> disableNotifications() async {
    try {
      final currentSettings = await fetchSettings();
      if (currentSettings != null) {
        final updatedSettings = currentSettings.copyWith(
          pushNotificationsEnabled: false,
        );
        return await updateSettings(updatedSettings);
      }
      return false;
    } catch (error) {
      _logger.error('Error disabling notifications: $error');
      return false;
    }
  }

  static Future<bool> updateReminderTime(String time) async {
    try {
      final currentSettings = await fetchSettings();
      if (currentSettings != null) {
        final updatedSettings = currentSettings.copyWith(
          reminderTime: time,
        );
        return await updateSettings(updatedSettings);
      }
      return false;
    } catch (error) {
      _logger.error('Error updating reminder time: $error');
      return false;
    }
  }

  static Future<bool> toggleReminder(String reminderType, bool enabled) async {
    try {
      final currentSettings = await fetchSettings();
      if (currentSettings == null) return false;

      NotificationSettings updatedSettings;

      switch (reminderType) {
        case 'daily_verse':
          updatedSettings =
              currentSettings.copyWith(dailyVerseReminder: enabled);
          break;
        case 'prayer':
          updatedSettings = currentSettings.copyWith(prayerReminder: enabled);
          break;
        case 'health_tracking':
          updatedSettings =
              currentSettings.copyWith(healthTrackingReminder: enabled);
          break;
        case 'study':
          updatedSettings = currentSettings.copyWith(studyReminder: enabled);
          break;
        case 'mission':
          updatedSettings = currentSettings.copyWith(missionReminder: enabled);
          break;
        case 'bible_game_streak':
          updatedSettings =
              currentSettings.copyWith(bibleGameStreakReminder: enabled);
          break;
        default:
          return false;
      }

      return await updateSettings(updatedSettings);
    } catch (error) {
      _logger.error('Error toggling reminder: $error');
      return false;
    }
  }

  static Future<PermissionStatus> checkNotificationPermission() async {
    if (kIsWeb) return PermissionStatus.granted;
    return await Permission.notification.status;
  }

  static Map<String, dynamic> _legacyTopicFlags(
    NotificationSettings settings,
  ) {
    return {
      'prayer': settings.prayerReminder,
      'study': settings.studyReminder,
      'health': settings.healthTrackingReminder,
      'events': settings.missionReminder,
      'chat': settings.pushNotificationsEnabled,
      'donations': settings.pushNotificationsEnabled,
      'kids': settings.missionReminder,
    };
  }
}
