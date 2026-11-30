import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/offline_bible_service.dart';
import '../../l10n/generated/app_localizations.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/guest_provider.dart';
import '../../providers/achievement_provider.dart';
import '../../widgets/greeting_header.dart';
import '../../widgets/quick_actions_grid.dart';
import '../../widgets/daily_verse_card.dart';
import '../../utils/responsive_utils.dart';
import '../../screens/daily/daily_screen.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/error_widget.dart';
import '../../models/app_models.dart';
import '../../services/role_access_service.dart';
import '../../config/appwrite_backend_config.dart';
import '../../widgets/shimmer_loading.dart';
import '../../widgets/app_tour/app_tour_service.dart';
import '../../widgets/daily_verse_widget_sheet.dart';
import '../../services/always_on_api_client.dart';
import '../../services/appwrite_events_service.dart';
import '../../constants/app_constants.dart';
import '../../providers/news_feed_provider.dart';
import '../../services/in_app_update_service.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  static final ValueNotifier<int> scrollToQuickActionsTrigger =
      ValueNotifier<int>(0);

  static void requestScrollToQuickActions() {
    scrollToQuickActionsTrigger.value++;
  }

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _quickActionsKey = GlobalKey();
  int _lastHandledScrollTrigger = 0;

  @override
  void initState() {
    super.initState();
    _lastHandledScrollTrigger = HomeScreen.scrollToQuickActionsTrigger.value > 0
        ? _lastHandledScrollTrigger
        : 0;
    HomeScreen.scrollToQuickActionsTrigger
        .addListener(_onScrollToQuickActionsRequested);
    // Warm up offline Bible database, always-on core API TLS, and arm 3-stage
    // Event & Program Announcement reminders (1 week, 1 day, commencement)
    unawaited(OfflineBibleService().prewarmBundle());
    AlwaysOnApiClient.instance.warmUp();
    unawaited(AppwriteEventsService.instance.syncProgramRemindersInBackground());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (HomeScreen.scrollToQuickActionsTrigger.value >
          _lastHandledScrollTrigger) {
        _scrollToQuickActions();
      }
      // Check for updates when user opens and lands on the home feed
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          InAppUpdateService.checkForUpdates(context);
        }
      });
      // Allow the home feed widgets to render and settle before presenting tour;
      // once the onboarding App Tour completes, offer the Daily Verse Home Screen
      // widget once per install on mobile devices.
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) {
          AppTourService.maybeStartTour(
            context,
            onComplete: () {
              Future.delayed(const Duration(milliseconds: 450), () {
                if (mounted) {
                  DailyVerseWidgetSheet.maybeShowAfterTour(context);
                }
              });
            },
          );
        }
      });
    });
  }

  @override
  void dispose() {
    HomeScreen.scrollToQuickActionsTrigger
        .removeListener(_onScrollToQuickActionsRequested);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScrollToQuickActionsRequested() {
    if (!mounted) return;
    _scrollToQuickActions();
  }

  void _scrollToQuickActions() {
    _lastHandledScrollTrigger = HomeScreen.scrollToQuickActionsTrigger.value;
    Future.delayed(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      final ctx = _quickActionsKey.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          alignment: 0.04,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final isGuest = ref.watch(isGuestModeProvider);
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: CustomAppBar(
        title: l10n.home,
        showThemeToggle: true,
        showLanguageToggle: true,
        actions: [
          // My Study: Notes, Highlights & Bookmarks hub inside the Bible
          IconButton(
            icon: const Icon(Icons.collections_bookmark_outlined),
            tooltip: 'My Study (Notes, Highlights & Bookmarks)',
            onPressed: () => context.push('${AppConstants.bibleRoute}?tab=study'),
          ),
          // News Feed with unread badge
          Consumer(
            builder: (context, ref, _) {
              final unread = ref.watch(newsFeedUnreadProvider);
              return IconButton(
                tooltip: unread > 0
                    ? 'News Feed ($unread new)'
                    : 'News Feed',
                onPressed: () async {
                  await ref.read(newsFeedUnreadProvider.notifier).markAllSeen();
                  if (context.mounted) {
                    await context.push(AppConstants.eventsRoute);
                  }
                  if (context.mounted) {
                    ref.read(newsFeedUnreadProvider.notifier).refresh();
                  }
                },
                icon: Badge(
                  isLabelVisible: unread > 0,
                  label: Text(unread > 99 ? '99+' : '$unread'),
                  backgroundColor: const Color(0xFFE11D48),
                  textColor: Colors.white,
                  child: const Icon(Icons.newspaper_rounded),
                ),
              );
            },
          ),
        ],
      ),
      body: authState.when(
          data: (user) => _buildHomeContent(context, ref, user, isGuest),
          loading: () => const HomeScreenSkeleton(),
          error: (_, __) => AppErrorWidget(
            title: 'Home is unavailable',
            message:
                'We could not load your home screen. Check your connection and try again.',
            actionText: 'Retry',
            onAction: () => ref.invalidate(authStateProvider),
          ),
        ),
    );
  }

  Widget _buildHomeContent(
      BuildContext context, WidgetRef ref, user, bool isGuest) {
    final l10n = AppLocalizations.of(context)!;
    final dailyVerseAsync = ref.watch(dailyVerseProvider);
    final roleService = RoleAccessService.instance;

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(dailyVerseProvider);
        ref.invalidate(authStateProvider);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scrollController,
        padding: ResponsiveUtils.getResponsivePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GreetingHeader(),
          SizedBox(height: context.isMobile ? 12 : 16),
          // Pending Approval Banner — only renders when Appwrite profile
          // confirms approval_status == 'pending'. Hidden while loading
          // or when approved, so it never flashes for approved users.
          if (user != null && !isGuest)
            _buildPendingApprovalBanner(context, roleService),
          // Achievement Badge (opt-in)
          Consumer(
            builder: (context, ref, _) {
              final showBadge = ref.watch(showAchievementBadgeProvider);
              if (!showBadge) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _AchievementBadge(
                  onTap: () => context.push('/achievements'),
                ),
              );
            },
          ),
          Text(
            l10n.daily_verse,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          SizedBox(height: context.isMobile ? 12 : 16),
          dailyVerseAsync.when(
            data: (verse) => DailyVerseCard(
              verse: verse,
              isLoading: false,
            ),
            loading: () => const DailyVerseCard(
              verse: null,
              isLoading: true,
            ),
            error: (error, stack) => const DailyVerseCard(
              verse: null,
              isLoading: false,
            ),
          ),
          SizedBox(height: context.isMobile ? 20 : 28),
          // Quick Actions - show for all users (guests see limited set internally)
          KeyedSubtree(
            key: _quickActionsKey,
            child: const QuickActionsGrid(),
          ),
          if (user == null || isGuest)
            SizedBox(height: context.isMobile ? 16 : 24),
        ],
      ),
    ),
    );
  }

  /// Build a banner to show when user account is pending approval
  Widget _buildPendingApprovalBanner(
      BuildContext context, RoleAccessService roleService) {
    if (roleService.canAccessAdmin()) {
      return const SizedBox.shrink();
    }
    // Gated on the async Appwrite profile: render ONLY when the fresh
    // profile confirms approval_status == 'pending'. While loading or for
    // approved/rejected users, render nothing (no banner flash).
    return FutureBuilder<UserProfile?>(
      future: roleService.getCurrentUserProfile(),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data == null) {
          return const SizedBox.shrink();
        }
        final profile = snapshot.data!;
        if (profile.role == 'admin' ||
            profile.role == 'super_admin' ||
            profile.role == 'staff' ||
            profile.role == 'director' ||
            profile.role == 'bod' ||
            profile.role == 'coordinator' ||
            roleService.canAccessAdmin() ||
            roleService.isSuperAdmin() ||
            AppwriteBackendConfig.isSuperAdminEmail(profile.email) ||
            profile.approvalStatus != 'pending') {
          return const SizedBox.shrink();
        }
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.tertiaryContainer.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Theme.of(context).colorScheme.tertiary.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.pending_actions,
                color: Theme.of(context).colorScheme.tertiary,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Account Pending Approval',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.tertiary,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your account is being reviewed. Some features may be limited until approval.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact achievement badge widget for the home screen.
class _AchievementBadge extends StatelessWidget {
  const _AchievementBadge({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark
              ? const Color(0xFF141F2D)
              : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: const Color(0xFFE5B94D).withValues(alpha: 0.4),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? 0.3 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFE5B94D), Color(0xFFD49B28)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFE5B94D).withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Icon(
                Icons.military_tech_rounded,
                color: Color(0xFF1B365D),
                size: 26,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Achievement Badges',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE5B94D).withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'AWARDS',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB8860B),
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Track ministry milestones and earned badges',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
