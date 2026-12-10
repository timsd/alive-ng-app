import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:appwrite/appwrite.dart' hide Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'providers/theme_provider.dart';
import 'screens/conference/components/meeting_pip_overlay.dart';
import 'widgets/biometric_lock_overlay.dart';
import 'utils/app_router.dart';
import 'utils/app_theme.dart';
import 'utils/responsive_utils.dart';
import 'package:go_router/go_router.dart';
import 'constants/app_constants.dart';
import 'providers/auth_provider.dart';
import 'providers/appwrite_auth_provider.dart';
import 'services/role_access_service.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'services/in_app_update_service.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'providers/language_provider.dart';
import 'l10n/generated/app_localizations.dart';
import 'l10n/widget_localizations.dart';
import 'config/appwrite_backend_config.dart';
import 'services/analytics_service.dart';
import 'services/crash_reporting_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'config/payment_config.dart';
import 'services/notification_service.dart';
import 'utils/navigation_keys.dart';
import 'widgets/app_tour/app_tour_service.dart';

export 'services/appwrite_client.dart';
import 'services/appwrite_client.dart';
import 'services/onboarding_service.dart';
import 'services/offline_bible_service.dart';
import 'utils/url_strategy.dart';
import 'screens/conference/components/meeting_floating_overlay.dart';
import 'screens/home/home_screen.dart';
import 'constants/chapters.dart';
import 'services/org_structure_service.dart';

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    configureUrlStrategy();

    // In production release builds, silence debugPrint to prevent leaking
    // internal database collection IDs, routes, and state to the browser console.
    if (kReleaseMode) {
      debugPrint = (String? message, {int? wrapWidth}) {};
    }

    if (!kIsWeb) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
      );
    }
    await CrashReportingService.instance.initialize();

    // Restore lightweight preferences before the first frame; ARB messages are compiled.
    // NOTE: Heavy native plugins (Firebase, JustAudioBackground) are intentionally
    // deferred past runApp() so cold boot never triggers an Android ANR (GlitchTip #246)
    // and AudioService is only spawned when a user actually plays a podcast (#242).
    try {
      await LocaleNotifier.loadSavedLocale();
      await ThemeModeNotifier.loadSavedThemeMode();
      await OnboardingService.initialize();
    } catch (e) {
      debugPrint('Startup preferences initialization failed: $e');
    }

    FlutterError.onError = (details) {
      debugPrint(details.exceptionAsString());
      CrashReportingService.instance.captureFlutterError(details);
    };

    if (kReleaseMode) {
      ErrorWidget.builder = (FlutterErrorDetails details) {
        return const Directionality(
          textDirection: TextDirection.ltr,
          child: Material(
            color: Colors.transparent,
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 36, color: Colors.orange),
                    SizedBox(height: 8),
                    Text(
                      'Something went wrong displaying this section.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      };
    }

    var backendReady = false;
    try {
      appwriteClient
          .setEndpoint(AppwriteBackendConfig.endpoint)
          .setPushEndpoint(AppwriteBackendConfig.pushEndpoint)
          .setProject(AppwriteBackendConfig.projectId)
          .setSelfSigned(status: !kReleaseMode);

      appwriteAccount = Account(appwriteClient);
      appwriteStorage = Storage(appwriteClient);
      appwriteRealtime = Realtime(appwriteClient);

      backendReady = true;
      debugPrint('Self-hosted Appwrite initialized successfully.');
    } catch (e) {
      debugPrint('Backend initialization failed: $e');
    }

    runApp(
      const ProviderScope(
        child: AliveApp(),
      ),
    );

    Future(() async {
      // Pre-warm offline Bible database on native mobile only; on Web, lazy-load
      // gzipped/cached bible.db when the user opens the Bible screen so cold web
      // visitors do not auto-download ~72 MB on first load.
      if (!kIsWeb) {
        unawaited(OfflineBibleService().prewarmBundle());
      }

      if (!kIsWeb) {
        try {
          await Firebase.initializeApp();
          debugPrint('Firebase initialized successfully for push transport.');
        } catch (e) {
          debugPrint('Firebase initialization failed: $e');
        }
      }

      if (backendReady) {
        // Initialize push notifications immediately without blocking on
        // Analytics network writes so cold-start notification taps resolve fast.
        unawaited(
          AnalyticsService.instance.initialize().catchError((e) {
            debugPrint('Appwrite analytics initialization failed: $e');
          }),
        );

        try {
          await NotificationService.instance.initialize();
        } catch (e) {
          debugPrint('Notification initialization failed: $e');
        }

        try {
          await PaymentConfig.loadCachedPublicKey();
          PaymentConfig.syncPublicKeyFromAppwrite().catchError((_) => '');
        } catch (e) {
          debugPrint('Payment config initialization failed: $e');
        }

        // Pre-load dynamic org structure + chapters from Appwrite
        // so dropdowns, leadership screens, and reports use live data.
        try {
          await ChapterConstants.loadDynamicChapters();
        } catch (e) {
          debugPrint('Dynamic chapters pre-load failed; seed data remains: $e');
        }
        try {
          await OrgStructureService.instance.getOffices();
        } catch (e) {
          debugPrint('Dynamic org structure pre-load failed; seed data remains: $e');
        }
      } else {
        debugPrint(
          'Skipping Kids Content initialization: self-hosted server unreachable',
        );
      }
    });

  }, (error, stack) {
    debugPrint('Unhandled: $error');
    CrashReportingService.instance.captureError(error, stack, fatal: true);
  });
}

class _SafeBackButtonDispatcher extends RootBackButtonDispatcher {
  final GoRouter router;
  _SafeBackButtonDispatcher(this.router);

  @override
  Future<bool> didPopRoute() async {
    if (router.routerDelegate.currentConfiguration.matches.isEmpty) {
      return true;
    }
    try {
      return await super.didPopRoute();
    } on StateError {
      return true;
    }
  }
}

class AliveApp extends ConsumerStatefulWidget {
  const AliveApp({super.key});

  @override
  ConsumerState<AliveApp> createState() => _AliveAppState();
}

class _AliveAppState extends ConsumerState<AliveApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      InAppUpdateService.checkForUpdates();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Whenever the user switches back into the app, check for Play Store updates,
      // verify the backend session is still valid (auto sign-out if deleted in
      // another ALIVE app), and ensure mobile push registration succeeded.
      InAppUpdateService.checkForUpdates();
      unawaited(ref.read(authGatewayProvider).getCurrentUser());
      if (!kIsWeb) {
        unawaited(NotificationService.instance.ensurePushRegistered());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final router = ref.watch(routerProvider);
    // Watching the locale provider makes the whole app rebuild whenever the
    // user picks a different language, so every screen switches at once.
    final currentLocale = ref.watch(localeProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint('Post frame: MaterialApp.router');
    });

    return MaterialApp.router(
      title: 'ALIVE Nigeria',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      scrollBehavior: const _AppScrollBehavior(),

      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,

      locale: currentLocale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        AppMaterialDelegate(),
        AppCupertinoDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      // Routing (guarded against empty match stack during async redirects — GlitchTip #232)
      routerDelegate: router.routerDelegate,
      routeInformationParser: router.routeInformationParser,
      routeInformationProvider: router.routeInformationProvider,
      backButtonDispatcher: _SafeBackButtonDispatcher(router),
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final overlayStyle = SystemUiOverlayStyle(
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: Stack(
            children: [
              child ?? const SizedBox.shrink(),
              const MeetingFloatingOverlay(),
              const MeetingPipOverlay(),
              const BiometricLockOverlay(),
            ],
          ),
        );
      },
    );
  }
}

class MainNavigationScreen extends ConsumerWidget {
  final Widget child;

  const MainNavigationScreen({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    debugPrint('MainNavigationScreen build');
    final currentLocation =
        GoRouter.of(context).routerDelegate.currentConfiguration.uri.path;
    debugPrint('Current location: $currentLocation');
    ref.watch(authStateProvider);
    final translator = ref.watch(languageProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        final shellNav = shellNavigatorKey.currentState;
        if (shellNav != null && shellNav.canPop()) {
          shellNav.pop();
          return;
        }
        final rootNav = rootNavigatorKey.currentState;
        if (rootNav != null && rootNav.canPop()) {
          rootNav.pop();
          return;
        }
        if (currentLocation != AppConstants.homeRoute) {
          context.go(AppConstants.homeRoute);
        } else if (!kIsWeb) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
      drawerEnableOpenDragGesture: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          child,
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _getCurrentIndex(currentLocation),
        onTap: (index) => _onItemTapped(context, ref, index),
        selectedItemColor: Theme.of(context).brightness == Brightness.dark
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.primary,
        unselectedItemColor: Theme.of(context)
            .colorScheme
            .onSurface
            .withValues(alpha: 153 / 255.0),
        selectedFontSize: context.responsiveFontSize(12),
        unselectedFontSize: context.responsiveFontSize(10),
        iconSize: context.responsiveIconSize(24),
        items: [
          BottomNavigationBarItem(
            icon: const Icon(Icons.home_outlined),
            activeIcon: const Icon(Icons.home),
            label: translator('home'),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.book_outlined),
            activeIcon: const Icon(Icons.book),
            label: translator('study'),
          ),
          BottomNavigationBarItem(
            icon: const FaIcon(FontAwesomeIcons.personPraying),
            activeIcon: const FaIcon(FontAwesomeIcons.personPraying),
            label: translator('prayer'),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.health_and_safety_outlined),
            activeIcon: const Icon(Icons.health_and_safety),
            label: translator('health'),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.grid_view_rounded),
            activeIcon: const Icon(Icons.grid_view_rounded),
            label: translator('more'),
          ),
        ],
      ),
      ),
    );
  }

  int _getCurrentIndex(String location) {
    switch (location) {
      case AppConstants.homeRoute:
        return 0;
      case AppConstants.studyRoute:
        return 1;
      case AppConstants.prayerRoute:
      case AppConstants.prayerWallRoute:
      case AppConstants.privatePrayerRoomRoute:
        return 2;
      case AppConstants.healthRoute:
      case AppConstants.enhancedHealthRoute:
        return 3;
      case AppConstants.profileRoute:
      case AppConstants.dailyRoute:
      case AppConstants.missionsRoute:
      case AppConstants.aboutAppRoute:
      case AppConstants.aboutAliveRoute:
      case AppConstants.adminRoute:
      case AppConstants.bodRoute:
      case AppConstants.userArchiveRoute:
      case AppConstants.roleManagementRoute:
      case AppConstants.conferenceRoute:
      case AppConstants.bibleRoute:
      case AppConstants.bibleGameRoute:
      case AppConstants.chatRoute:
      case AppConstants.chaptersRoute:
      case AppConstants.recipeSubmissionRoute:
      case AppConstants.eventsRoute:
      case AppConstants.announcementsRoute:
      case AppConstants.podcastsRoute:
      case AppConstants.libraryRoute:
      case AppConstants.booksTractsRoute:
      case AppConstants.tractsRoute:
      case AppConstants.interactiveLessonsRoute:
      case AppConstants.kidsStoriesRoute:
      case AppConstants.kidsMissionRoute:
      case AppConstants.testimoniesRoute:
      case AppConstants.discipleshipTrackerRoute:
      case AppConstants.helpSupportRoute:
      case AppConstants.donationRoute:
      case '/donate':
      case AppConstants.leadershipDirectoryRoute:
      case AppConstants.tractPodcastAdminRoute:
      case AppConstants.contentManagementRoute:
      case AppConstants.adminApprovalRoute:
      case AppConstants.adminDonationsReportRoute:
      case AppConstants.adminHealthContentRoute:
      case AppConstants.meetingFileSharingRoute:
        return 4;
      default:
        return 0;
    }
  }

  void _onItemTapped(BuildContext context, WidgetRef ref, int index) {
    HapticFeedback.selectionClick();
    switch (index) {
      case 0:
        HomeScreen.requestScrollToQuickActions();
        context.go(AppConstants.homeRoute);
        break;
      case 1:
        context.go(AppConstants.studyRoute);
        break;
      case 2:
        context.go(AppConstants.prayerRoute);
        break;
      case 3:
        context.go(AppConstants.healthRoute);
        break;
      case 4:
        _showMoreBottomSheet(context, ref);
        break;
    }
  }

  void _showSignOutDialog(BuildContext context, WidgetRef ref) {
    final translate = ref.read(languageProvider);
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(translate('sign_out')),
        content: Text(translate('sign_out_confirmation')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(translate('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () async {
              Navigator.of(dialogCtx).pop();
              try {
                await ref.read(authGatewayProvider).signOut();
                ref.invalidate(currentUserProfileProvider);
                if (context.mounted) {
                  context.go(AppConstants.authRoute);
                }
              } catch (_) {}
            },
            child: Text(translate('sign_out')),
          ),
        ],
      ),
    );
  }

  void _showMoreBottomSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      // The route is a transparent carrier only. The card is drawn once, in
      // `_buildMoreBottomSheet` below. Passing an empty shape + zero elevation
      // stops the global `bottomSheetTheme` shape from painting a second,
      // bordered container behind this one (the "ghost card"), and the theme
      // drag handle is disabled so there is only ever one grabber.
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      elevation: 0,
      builder: (sheetContext) => SafeArea(
        top: true,
        bottom: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 640,
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.88,
            ),
            // Use the sheet's own Consumer ref so rebuilding during route
            // teardown never reads the parent's disposed WidgetRef.
            child: Consumer(
              builder: (innerCtx, sheetRef, _) =>
                  _buildMoreBottomSheet(innerCtx, sheetRef),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMoreBottomSheet(BuildContext context, WidgetRef ref) {
    final translate = ref.watch(languageProvider);
    final roleService = RoleAccessService.instance;
    final canAccessRoleGated = roleService.canAccessRoleGatedFeatures();
    final authState = ref.watch(authStateProvider);
    final isAuthenticated = authState.maybeWhen(
      data: (user) => user != null,
      orElse: () => false,
    );
    final userRole = roleService.getCurrentUserRole();
    final isAdmin = roleService.canAccessAdmin() || roleService.isSuperAdmin();
    final isGuest = !isAuthenticated || userRole == 'guest';
    const crossAxisCount = 4;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.15),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 44,
              height: 5,
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
            child: Text(
              translate('more_features'),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                  ),
            ),
          ),
          if (!isGuest && !canAccessRoleGated && !isAdmin) ...[
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.pending_actions,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      translate('account_pending_approval'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w500,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Flexible(
            child: Builder(builder: (context) {
              final items = <Map<String, dynamic>>[
                if (canAccessRoleGated) ...[
                  {
                    'icon': Icons.newspaper_rounded,
                    'label': 'news_feed',
                    'route': AppConstants.eventsRoute
                  },
                  {
                    'icon': Icons.groups_rounded,
                    'label': 'chapters',
                    'route': AppConstants.chaptersRoute
                  },
                  {
                    'icon': Icons.video_call_rounded,
                    'label': 'alive_meet',
                    'route': AppConstants.conferenceRoute
                  },
                  {
                    'icon': Icons.shield_rounded,
                    'label': 'board_of_directors',
                    'customLabel': 'Board of Directors',
                    'route': AppConstants.bodRoute,
                    'allowedRoles': ['admin', 'super_admin', 'bod', 'trustee']
                  },
                  {
                    'icon': Icons.edit_note_rounded,
                    'label': 'scribe',
                    'customLabel': 'ALIVE Scribe',
                    'route': AppConstants.scribeRoute,
                    'allowedRoles': ['admin', 'super_admin', 'bod', 'trustee', 'director', 'coordinator']
                  },
                  {
                    'icon': Icons.account_tree_rounded,
                    'label': 'leadership_reports',
                    'customLabel': 'Leadership Reports',
                    'route': AppConstants.leadershipReportsRoute,
                    'allowedRoles': [
                      'admin',
                      'super_admin',
                      'bod',
                      'trustee',
                      'president',
                      'executive',
                      'director',
                      'coordinator',
                    ]
                  },
                ],
                {
                  'icon': Icons.account_circle_rounded,
                  'label': 'profile',
                  'route': AppConstants.profileRoute
                },
                {
                  'icon': Icons.admin_panel_settings_rounded,
                  'label': 'admin',
                  'route': AppConstants.adminRoute,
                  'adminOnly': true,
                },
                {
                  'icon': Icons.school_rounded,
                  'label': 'lessons',
                  'route': AppConstants.interactiveLessonsRoute
                },
                {
                  'icon': Icons.library_books_rounded,
                  'label': 'tracts',
                  'route': AppConstants.tractsRoute
                },
                {
                  'icon': Icons.help_outline_rounded,
                  'label': 'help_support',
                  'route': '/help-support',
                },
                {
                  'icon': Icons.explore_rounded,
                  'label': 'app_tour',
                  'onTap': () {
                    // `_buildMoreItem` already pops the More bottom sheet before calling onTap;
                    // use the root navigator context to navigate to Home and start the tour.
                    final navContext = rootNavigatorKey.currentContext;
                    if (navContext != null && navContext.mounted) {
                      GoRouter.maybeOf(navContext)?.go(AppConstants.homeRoute);
                    }
                    Future.delayed(const Duration(milliseconds: 220), () {
                      final activeCtx = rootNavigatorKey.currentContext;
                      if (activeCtx != null && activeCtx.mounted) {
                        AppTourService.maybeStartTour(activeCtx, force: true);
                      }
                    });
                  },
                },
                {
                  'icon': Icons.info_outline_rounded,
                  'label': 'about_app',
                  'route': '/about-app',
                },
                {
                  'icon': Icons.info_rounded,
                  'label': 'about_alive',
                  'route': '/about-alive',
                },
                {
                  'icon': Icons.login_rounded,
                  'label': 'sign_in',
                  'route': AppConstants.authRoute,
                  'guestOnly': true,
                },
                {
                  'icon': Icons.logout_rounded,
                  'label': 'sign_out',
                  'authOnly': true,
                  'onTap': () {
                    final rootCtx = rootNavigatorKey.currentContext;
                    if (rootCtx != null && rootCtx.mounted) {
                      _showSignOutDialog(rootCtx, ref);
                    }
                  },
                },
              ];

              final visibleItems = items.where((item) {
                if (item['guestOnly'] == true && isAuthenticated) {
                  return false;
                }
                if (item['authOnly'] == true && !isAuthenticated) {
                  return false;
                }
                if ((item['roleOnly'] == true || item['adminOnly'] == true) && !isAdmin) {
                  return false;
                }
                if (item['allowedRoles'] is List) {
                  // Super Admins and Admins automatically inherit full access across all leadership and admin routes
                  if (!isAdmin) {
                    final allowed = (item['allowedRoles'] as List)
                        .map((e) => e.toString().toLowerCase())
                        .toList();
                    final normalizedRole = userRole?.toLowerCase();
                    if (normalizedRole == null ||
                        !allowed.any((a) =>
                            normalizedRole == a ||
                            normalizedRole.contains(a))) {
                      return false;
                    }
                  }
                }
                return true;
              }).toList();

              return GridView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(
                    12,
                    8,
                    12,
                    16 + MediaQuery.of(context).padding.bottom,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 8,
                    childAspectRatio: 0.88,
                  ),
                  itemCount: visibleItems.length,
                  itemBuilder: (context, index) {
                    final item = visibleItems[index];
                    final String labelText = (item['customLabel'] as String?) ??
                        translate(item['label'] as String);
                    return _buildMoreItem(
                      context,
                      item['icon'] as IconData,
                      labelText,
                      item['route'] as String?,
                      roleOnly: item['roleOnly'] == true || item['adminOnly'] == true,
                      onTap: item['onTap'] as VoidCallback?,
                    );
                  });
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildMoreItem(
    BuildContext context,
    IconData icon,
    String label,
    String? route, {
    bool roleOnly = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: () {
        Navigator.pop(context);
        if (onTap != null) {
          onTap();
          return;
        }
        if (route != null) {
          context.go(route);
        }
      },
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.20)
                  : Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Stack(
              children: [
                Icon(
                  icon,
                  size: 24,
                  color: Theme.of(context).colorScheme.primary,
                ),
                if (roleOnly)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Icon(
                      Icons.lock,
                      size: 12,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Theme.of(context).colorScheme.onSurface
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };
}
