import 'dart:convert';
import 'dart:io' show Platform;
import 'package:appwrite/appwrite.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/appwrite_backend_config.dart';
import 'appwrite_client.dart' show appwriteClient;
import '../utils/navigation_keys.dart';

class InAppUpdateService {
  static bool _updateDialogShown = false;
  static bool _isChecking = false;
  static String? _cachedInstallerPackage;
  static bool _installerLookedUp = false;

  static const MethodChannel _nativeChannel =
      MethodChannel('com.alive.alivengandroidapp/native');
  static const String _distributionChannel =
      String.fromEnvironment('DISTRIBUTION_CHANNEL', defaultValue: '');

  static const String playStorePackageName = 'com.alive.alivengandroidapp';
  static const String playStoreMarketUri =
      'market://details?id=$playStorePackageName';
  static const String playStoreWebUri =
      'https://play.google.com/store/apps/details?id=$playStorePackageName';
  static const String webApkDownloadUri =
      'https://app.alivenigeria.org/downloads/alive-ng-app.apk';

  /// Returns true only when Android reports Google Play Store as the installer.
  @visibleForTesting
  static bool isPlayStoreInstaller(String? installerPackage) =>
      installerPackage?.trim() == 'com.android.vending';

  /// Only invoke Play Core InAppUpdate on genuine Play Store installs.
  /// Sideloaded APKs (website download, Xender/Sender, WhatsApp, Files) skip
  /// Play Core so Google Play never intercepts launch with a sideload block.
  @visibleForTesting
  static bool shouldUsePlayInAppUpdate({
    required String? installerPackage,
    required String distributionChannel,
  }) =>
      distributionChannel.trim().toLowerCase() != 'direct' &&
      isPlayStoreInstaller(installerPackage);

  /// Shows the direct APK update action whenever the user installed outside
  /// Google Play or the build was packaged as a direct APK.
  @visibleForTesting
  static bool shouldOfferDirectApk({
    required bool isPlayStoreInstall,
    required String distributionChannel,
    required String updateUrl,
  }) =>
      updateUrl.trim().isNotEmpty &&
      (!isPlayStoreInstall ||
          distributionChannel.trim().toLowerCase() != 'play_store');

  static Future<String?> _getInstallSource() async {
    if (_installerLookedUp) return _cachedInstallerPackage;
    _installerLookedUp = true;
    try {
      final source = await _nativeChannel.invokeMethod<String>('getInstallSource');
      _cachedInstallerPackage = source?.trim();
    } catch (e) {
      debugPrint('Could not query Android install source: $e');
      _cachedInstallerPackage = null;
    }
    return _cachedInstallerPackage;
  }

  static Future<void> _launchExternalApkDownload(String primaryUrl) async {
    final candidates = <String>[
      if (primaryUrl.trim().isNotEmpty) primaryUrl.trim(),
      webApkDownloadUri,
    ];
    for (final raw in candidates) {
      final uri = Uri.tryParse(raw);
      if (uri == null) continue;
      try {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) return;
      } catch (e) {
        debugPrint('Failed launching APK update URL ($raw): $e');
      }
    }
  }

  /// Launches Google Play Store directly to the app listing page.
  static Future<bool> openPlayStore() async {
    try {
      final marketUri = Uri.parse(playStoreMarketUri);
      if (await canLaunchUrl(marketUri)) {
        return await launchUrl(marketUri, mode: LaunchMode.externalApplication);
      }
      final webUri = Uri.parse(playStoreWebUri);
      return await launchUrl(webUri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Failed to open Play Store via market URI: $e');
      try {
        final webUri = Uri.parse(playStoreWebUri);
        return await launchUrl(webUri, mode: LaunchMode.externalApplication);
      } catch (_) {
        return false;
      }
    }
  }

  /// Automatically checks for updates on Google Play Store, falling back to
  /// Appwrite remote version control.
  static Future<void> checkForUpdates([
    BuildContext? context,
    bool manual = false,
  ]) async {
    if (kIsWeb) return;
    if (!Platform.isAndroid) return;
    if (_isChecking) return;

    _isChecking = true;
    try {
      var googlePlayHandled = false;
      var playStoreUpToDate = false;
      final installer = await _getInstallSource();
      final isPlayInstall = isPlayStoreInstaller(installer);

      // 1. Google Play In-App Updates API — ONLY for authentic Play Store installs.
      // Calling Play Core on APKs shared via Xender/Sender or downloaded from the
      // website triggers Google Play's unrecognised-app/redirect dialog.
      if (shouldUsePlayInAppUpdate(
        installerPackage: installer,
        distributionChannel: _distributionChannel,
      )) {
        try {
          final info = await InAppUpdate.checkForUpdate();
          debugPrint(
            'InAppUpdate info: availability=${info.updateAvailability}, '
            'immediateAllowed=${info.immediateUpdateAllowed}, '
            'flexibleAllowed=${info.flexibleUpdateAllowed}, '
            'installStatus=${info.installStatus}',
          );

          if (info.updateAvailability == UpdateAvailability.updateNotAvailable) {
            playStoreUpToDate = true;
          }

          // A. If an update was previously downloaded via flexible mode, complete it
          if (info.installStatus == InstallStatus.downloaded) {
            await InAppUpdate.completeFlexibleUpdate();
            googlePlayHandled = true;
            return;
          }

          // B. If an immediate update is already in progress, resume it
          if (info.updateAvailability ==
              UpdateAvailability.developerTriggeredUpdateInProgress) {
            await InAppUpdate.performImmediateUpdate();
            googlePlayHandled = true;
            return;
          }

          // C. An update is available on Google Play
          if (info.updateAvailability == UpdateAvailability.updateAvailable) {
            if (info.immediateUpdateAllowed == true) {
              await InAppUpdate.performImmediateUpdate();
              googlePlayHandled = true;
              return;
            } else if (info.flexibleUpdateAllowed == true) {
              final result = await InAppUpdate.startFlexibleUpdate();
              if (result == AppUpdateResult.success) {
                await InAppUpdate.completeFlexibleUpdate();
                googlePlayHandled = true;
                final ctx = context ?? rootNavigatorKey.currentContext;
                if (ctx != null && ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('App updated successfully')),
                  );
                }
                return;
              }
              googlePlayHandled = true;
              return;
            } else {
              final ctx = context ?? rootNavigatorKey.currentContext;
              if (ctx != null && ctx.mounted && !_updateDialogShown) {
                _updateDialogShown = true;
                _showPlayStoreUpdatePrompt(ctx);
                googlePlayHandled = true;
                return;
              }
            }
          }
        } catch (e) {
          debugPrint('Google Play in-app update check skipped/failed: $e');
        }
      }

      // 2. Appwrite-managed OTA check (primary path for Website & Xender/Sender APKs,
      // and fallback when Play Core is unavailable — skip automatic nagging if
      // Play Core already confirmed no Play update is live for this user yet).
      final resolvedCtx = context ?? rootNavigatorKey.currentContext;
      if (!googlePlayHandled &&
          !(playStoreUpToDate && !manual) &&
          resolvedCtx != null &&
          resolvedCtx.mounted) {
        await _checkRemoteAppUpdate(
          resolvedCtx,
          manual,
          isPlayInstall,
        );
      }
    } finally {
      _isChecking = false;
    }
  }

  static void _showPlayStoreUpdatePrompt(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        final cs = Theme.of(dialogCtx).colorScheme;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            title: Row(
              children: [
                Icon(Icons.system_update_rounded, color: cs.primary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Update Available',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    _updateDialogShown = false;
                    Navigator.of(dialogCtx).pop();
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Later'),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'A newer version of ALIVE Nigeria is available on Google Play.',
                  style: Theme.of(dialogCtx).textTheme.bodyMedium,
                ),
                const SizedBox(height: 10),
                Text(
                  'Please update to the latest version to ensure continuous access to community, study, and meeting features.',
                  style: Theme.of(dialogCtx).textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.7),
                      ),
                ),
              ],
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            actions: [
              SizedBox(
                width: double.maxFinite,
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.shop_two_rounded, size: 17),
                        onPressed: () async {
                          _updateDialogShown = false;
                          Navigator.of(dialogCtx).pop();
                          await openPlayStore();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: cs.onSurface,
                          side: BorderSide(color: cs.outlineVariant),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        label: const Text('Google Play'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ).whenComplete(() {
      _updateDialogShown = false;
    });
  }

  static Future<void> _checkRemoteAppUpdate([
    BuildContext? context,
    bool manual = false,
    bool isPlayStoreInstall = false,
  ]) async {
    if (_updateDialogShown) return;

    try {
      final tables = TablesDB(appwriteClient);
      final doc = await tables
          .getRow(
            databaseId: AppwriteBackendConfig.databaseId,
            tableId: AppwriteBackendConfig.appSettingsCollectionId,
            rowId: 'app_version',
          )
          .timeout(const Duration(seconds: 10));

      final dynamic rawValue = doc.data['value'] ?? doc.data['setting_value'];
      if (rawValue == null) return;

      final Map<String, dynamic> data = rawValue is String
          ? jsonDecode(rawValue) as Map<String, dynamic>
          : Map<String, dynamic>.from(rawValue as Map);

      final latestVersion = (data['latest_version'] as String?)?.trim();
      final forceUpdate = data['force_update'] == true;
      final rawUpdateUrl = (data['update_url'] as String?)?.trim() ?? '';
      final updateUrl = rawUpdateUrl.isNotEmpty
          ? rawUpdateUrl
          : 'https://pay.alivenigeria.org/downloads/alive-ng-app.apk';

      if (latestVersion == null || latestVersion.isEmpty) return;

      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version.trim();
      final currentBuildNumber = int.tryParse(packageInfo.buildNumber) ?? 0;
      final latestBuildNumber = data['build_number'] is int
          ? data['build_number'] as int
          : (int.tryParse(data['build_number']?.toString() ?? '') ?? 0);

      final isNewerVersion = _isVersionNewer(latestVersion, currentVersion);
      final isNewerBuild =
          latestBuildNumber > 0 && latestBuildNumber > currentBuildNumber;

      if (isNewerVersion || isNewerBuild) {
        final ctx = context ?? rootNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          _updateDialogShown = true;
          _showOtaUpdateDialog(
            ctx,
            latestVersion: latestVersion,
            currentVersion: currentVersion,
            updateUrl: updateUrl,
            forceUpdate: forceUpdate,
            isPlayStoreInstall: isPlayStoreInstall,
          );
        }
      } else if (manual) {
        final ctx = context ?? rootNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            SnackBar(
              content: Text(
                'You are using the latest version of ALIVE Nigeria (v$currentVersion).',
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Remote app update check failed: $e');
      if (manual) {
        final ctx = context ?? rootNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(
              content: Text(
                'Unable to check for updates right now. Please check your internet connection.',
              ),
            ),
          );
        }
      }
    }
  }

  /// Compares semantic versions (e.g. 2.0.9 > 2.0.7), stripping optional +build or -prerelease suffixes.
  static bool _isVersionNewer(String latest, String current) {
    try {
      String stripMeta(String v) => v.split('+').first.split('-').first.trim();
      final lParts = stripMeta(latest).split('.').map(int.parse).toList();
      final cParts = stripMeta(current).split('.').map(int.parse).toList();
      final length =
          lParts.length > cParts.length ? lParts.length : cParts.length;
      for (var i = 0; i < length; i++) {
        final l = i < lParts.length ? lParts[i] : 0;
        final c = i < cParts.length ? cParts[i] : 0;
        if (l > c) return true;
        if (l < c) return false;
      }
      return false;
    } catch (_) {
      return latest != current;
    }
  }

  static void _showOtaUpdateDialog(
    BuildContext context, {
    required String latestVersion,
    required String currentVersion,
    required String updateUrl,
    required bool forceUpdate,
    bool isPlayStoreInstall = false,
  }) {
    showDialog<void>(
      context: context,
      barrierDismissible: !forceUpdate,
      builder: (dialogCtx) {
        final cs = Theme.of(dialogCtx).colorScheme;
        final showDirectApk = shouldOfferDirectApk(
          isPlayStoreInstall: isPlayStoreInstall,
          distributionChannel: _distributionChannel,
          updateUrl: updateUrl,
        );
        return PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            title: Row(
              children: [
                Icon(Icons.system_update_rounded, color: cs.primary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Update Available',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                if (!forceUpdate)
                  TextButton(
                    onPressed: () {
                      _updateDialogShown = false;
                      Navigator.of(dialogCtx).pop();
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('Later'),
                  ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'A new version ($latestVersion) of ALIVE Nigeria is available. '
                  'You are currently using version $currentVersion.',
                  style: Theme.of(dialogCtx).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  forceUpdate
                      ? 'This update is required to continue using the application.'
                      : 'Update via direct download or Google Play to enjoy the latest features and fixes.',
                  style: Theme.of(dialogCtx).textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.7),
                      ),
                ),
              ],
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            actions: [
              SizedBox(
                width: double.maxFinite,
                child: Row(
                  children: [
                    if (showDirectApk) ...[
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.download_rounded, size: 16),
                          label: const Text(
                            'Download APK',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            if (!forceUpdate) {
                              _updateDialogShown = false;
                              Navigator.of(dialogCtx).pop();
                            }
                            await _launchExternalApkDownload(updateUrl);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.shop_two_rounded, size: 16),
                        label: const Text(
                          'Google Play',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: cs.onSurface,
                          side: BorderSide(color: cs.outlineVariant),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () async {
                          if (!forceUpdate) {
                            _updateDialogShown = false;
                            Navigator.of(dialogCtx).pop();
                          }
                          await openPlayStore();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ).whenComplete(() {
      _updateDialogShown = false;
    });
  }
}
