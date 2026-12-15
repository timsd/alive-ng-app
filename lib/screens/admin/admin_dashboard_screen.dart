import 'dart:convert';
import '../../utils/error_handler.dart';
import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';
import '../../services/appwrite_facade.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../config/appwrite_backend_config.dart';
import '../../services/appwrite_client.dart';
import '../../services/auth_service.dart';
import '../../services/role_access_service.dart';
import '../../services/office_access_service.dart';
import '../../widgets/role_guard.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/overview_stat_card.dart';
import '../../constants/chapters.dart';
import '../../constants/app_constants.dart';
import 'admin_announcements_screen.dart';
import 'admin_chapters_screen.dart';
import 'admin_operations_hub_screen.dart';
import 'chapter_reports_screen.dart';
import 'discipleship_operations_modal.dart';
import 'app_settings_screen.dart';
import '../../models/podcast_models.dart';
import '../../models/app_models.dart';
import 'storage_admin_screen.dart';
import 'backup_restore_screen.dart';
import 'system_logs_screen.dart';
import '../../services/appwrite_admin_export_service.dart';
import '../../services/monthly_reminder_setting_service.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/modern_dropdown.dart';
import '../../widgets/shimmer_loading.dart';

import 'package:url_launcher/url_launcher.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  @override
  Widget build(BuildContext context) {
    return const RoleProtectedScreen(
      requiredRole: 'admin',
      screenName: 'Admin Dashboard',
      child: _AdminDashboardContent(),
    );
  }
}

class _AdminDashboardContent extends StatefulWidget {
  const _AdminDashboardContent();

  @override
  State<_AdminDashboardContent> createState() => _AdminDashboardContentState();
}

class _AdminDashboardContentState extends State<_AdminDashboardContent>
    with TickerProviderStateMixin {
  final RoleAccessService _roleService = RoleAccessService.instance;
  final TablesDB _tables = TablesDB(appwriteClient);
  bool _isLoading = true;
  bool _hasAccess = false;
  AppUser? _currentUser;
  UserProfile? _adminProfile;

  String get _adminDisplayName {
    final profileName = _adminProfile?.fullName?.trim();
    if (profileName != null && profileName.isNotEmpty) {
      return profileName;
    }
    final display = _currentUser?.displayName?.trim();
    if (display != null && display.isNotEmpty) {
      return display;
    }
    final email = _currentUser?.email.trim();
    if (email != null && email.isNotEmpty) {
      return email.split('@').first;
    }
    return 'Administrator';
  }

  /// Whether the signed-in person may see Donations & Finance.
  ///
  /// This is gated on the OFFICE (Treasurer or Executive President) held in
  /// `org_office_holders`, not on the role ladder -- `treasurer` and
  /// `president` are offices, and the role hierarchy has no such entries.
  /// An admin always passes. Defaults to false so the section stays hidden
  /// until the office has actually been confirmed.
  bool _canAccessFinance = false;

  // Dashboard stats
  int _totalUsers = 0;
  int _totalChapters = 0;
  int _activeReports = 0;
  int _totalPodcasts = 0;
  int _dailyUsers = 0;
  int _totalPrayerRequests = 0;
  int _answeredPrayers = 0;
  int _totalDisciples = 0;
  bool _isStatsLoading = false;

  // ─── Premium animation & search ───
  late final AnimationController _staggerController;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _loadDashboardData();
  }

  @override
  void dispose() {
    _staggerController.dispose();
    super.dispose();
  }

  /// Resolves whether this person holds a financial office.
  ///
  /// Fails closed: any error, or a user the office table cannot be matched
  /// to, leaves the section hidden. An admin bypasses the lookup, because an
  /// administrator must still be able to reach finance to repair data.
  Future<void> _resolveFinanceAccess() async {
    final user = _currentUser;
    if (user == null) {
      _canAccessFinance = false;
      return;
    }
    if (_roleService.hasRole('admin')) {
      _canAccessFinance = true;
      return;
    }
    try {
      _canAccessFinance = await OfficeAccessService.instance.canAccessFinance(
        userId: user.uid,
        email: user.email,
      );
    } catch (_) {
      _canAccessFinance = false;
    }
  }

  Future<void> _loadDashboardData() async {
    try {
      _currentUser = AuthService.instance.currentUser;
      if (_currentUser != null) {
        _hasAccess = _roleService.hasRole('admin');
        try {
          _adminProfile = await AuthService.instance.getCurrentUserProfile();
        } catch (_) {}
      }
      await _resolveFinanceAccess();
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        _staggerController.forward();
      }
      await _loadDashboardStats();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading dashboard: ${ErrorHandler.getUserFriendlyMessage(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isStatsLoading = false;
        });
        if (!_staggerController.isAnimating && !_staggerController.isCompleted) {
          _staggerController.forward();
        }
      }
    }
  }

  Future<void> _loadDashboardStats() async {
    try {
      if (mounted) {
        setState(() => _isStatsLoading = true);
      }
      final now = DateTime.now();
      final todayStart =
          DateTime(now.year, now.month, now.day).toIso8601String();

      final results = await Future.wait([
        // Total users registered in system
        _safeCountDocuments(AppwriteBackendConfig.usersCollectionId),
        // Archived users
        _safeCountDocuments(
          AppwriteBackendConfig.usersCollectionId,
          queries: [Query.equal('is_archived', true)],
        ),
        // Chapter reports
        _safeCountDocuments(AppwriteBackendConfig.chapterReportsCollectionId),
        // Board reports
        _safeCountDocuments(AppwriteBackendConfig.boardReportsCollectionId),
        // Podcasts
        _listDocuments(
          AppwriteBackendConfig.podcastsCollectionId,
          queries: [Query.limit(500)],
        ),
        // Daily active users
        _calculateDailyUsers(todayStart),
        // Prayer requests (general)
        _safeCountDocuments(AppwriteBackendConfig.prayerRequestsCollectionId),
        // Answered prayers (general - is_answered: true)
        _safeCountDocuments(
          AppwriteBackendConfig.prayerRequestsCollectionId,
          queries: [Query.equal('is_answered', true)],
        ),
        // Real chapters in DB
        _safeCountDocuments(AppwriteBackendConfig.chaptersCollectionId),
        // Discipleship answered prayers
        _safeCountDocuments(
          AppwriteBackendConfig.discipleshipPrayerRequestsCollectionId,
          queries: [Query.equal('status', 'answered')],
        ),
        // Discipleship total prayers
        _safeCountDocuments(
          AppwriteBackendConfig.discipleshipPrayerRequestsCollectionId,
        ),
        // Discipleship total contacts (disciples in tracker)
        _safeCountDocuments(
          AppwriteBackendConfig.discipleshipContactsCollectionId,
        ),
      ]);

      final totalUsers = results[0] as int;
      final archivedUsers = results[1] as int;
      final activeUsers = (totalUsers - archivedUsers).clamp(0, 999999);
      final chapterReports = results[2] as int;
      final boardReports = results[3] as int;
      final totalReports = chapterReports + boardReports;
      final podcasts = results[4] as List<Podcast>;
      final dailyUsers = results[5] as int;
      int totalPrayers = results[6] as int;
      int answeredPrayers = results[7] as int;
      final dbChapters = results[8] as int;
      final discipleAnswered = results[9] as int;
      final discipleTotal = results[10] as int;
      final totalDisciples = results[11] as int;

      if (answeredPrayers == 0) {
        // Fallback: check status == 'answered' in general prayer requests
        final statusAnswered = await _safeCountDocuments(
          AppwriteBackendConfig.prayerRequestsCollectionId,
          queries: [Query.equal('status', 'answered')],
        );
        answeredPrayers += statusAnswered;
      }
      answeredPrayers += discipleAnswered;
      totalPrayers += discipleTotal;

      final totalChapters = dbChapters > 0
          ? dbChapters
          : ChapterConstants.availableChapters.length;

      final Map<String, int> categoryCounts = {};
      for (final data in podcasts) {
        final category = data.category.name;
        categoryCounts[category] = (categoryCounts[category] ?? 0) + 1;
      }

      if (!mounted) return;
      setState(() {
        _totalUsers = activeUsers;
        _activeReports = totalReports;
        _totalChapters = totalChapters;
        _totalPodcasts = podcasts.length;
        _dailyUsers = dailyUsers;
        _totalPrayerRequests = totalPrayers;
        _answeredPrayers = answeredPrayers;
        _totalDisciples = totalDisciples;
        _isStatsLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isStatsLoading = false);
      rethrow;
    }
  }

  Future<int> _calculateDailyUsers(String todayStart) async {
    try {
      final activities = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.userActivitiesCollectionId,
        queries: [
          Query.greaterThanEqual('created_at', todayStart),
          Query.limit(500),
        ],
      );

      final userIds = activities.rows
          .map((r) => (r.data['user_id'] ?? r.data['userId']) as String?)
          .whereType<String>()
          .toSet();

      return userIds.isNotEmpty
          ? userIds.length
          : (activities.total > 0 ? activities.total : 0);
    } catch (_) {
      try {
        final events = await _tables.listRows(
          databaseId: AppwriteBackendConfig.databaseId,
          tableId: AppwriteBackendConfig.analyticsEventsCollectionId,
          queries: [
            Query.greaterThanEqual('created_at', todayStart),
            Query.limit(500),
          ],
        );
        final userIds = events.rows
            .map((r) => (r.data['user_id'] ?? r.data['userId']) as String?)
            .whereType<String>()
            .toSet();
        return userIds.length;
      } catch (_) {
        return 0;
      }
    }
  }

  Future<int> _safeCountDocuments(
    String collectionId, {
    List<String> queries = const [],
  }) async {
    try {
      return await _countDocuments(collectionId, queries: queries);
    } catch (_) {
      return 0;
    }
  }

  Future<int> _countDocuments(
    String collectionId, {
    List<String> queries = const [],
  }) async {
    final response = await _tables.listRows(
      databaseId: AppwriteBackendConfig.databaseId,
      tableId: collectionId,
      queries: [...queries, Query.limit(1)],
    );
    return response.total;
  }

  Future<List<Podcast>> _listDocuments(
    String collectionId, {
    List<String> queries = const [],
  }) async {
    try {
      final response = await _tables.listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: collectionId,
        queries: queries,
      );
      return response.rows
          .map((row) => Podcast.fromJson({...row.data, 'id': row.$id}))
          .toList();
    } catch (_) {
      return <Podcast>[];
    }
  }


  BoxDecoration _panelDecoration(BuildContext context, {Color? tint}) {
    final theme = Theme.of(context);
    return BoxDecoration(
      color: tint ?? theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: theme.colorScheme.outlineVariant),
      boxShadow: [
        BoxShadow(
          color: theme.colorScheme.shadow.withValues(alpha: 0.08),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: CustomAppBar(
          showBackButton: true,
          showDonationButton: false,
        ),
        body: const AdminDashboardSkeleton(),
      );
    }

    if (!_hasAccess) {
      return Scaffold(
        appBar: CustomAppBar(
          showBackButton: true,
          backgroundColor: Theme.of(context).colorScheme.error,
          foregroundColor: Theme.of(context).colorScheme.onError,
        ),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.admin_panel_settings_outlined,
                size: ResponsiveUtils.getResponsiveIconSize(context, 80),
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                'Admin Access Required',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.error,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                'You need administrator privileges to access this dashboard.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final isWide = MediaQuery.of(context).size.width >= 920;

    return Scaffold(
      appBar: CustomAppBar(
        title: 'Admin Dashboard',
        showBackButton: true,
        showDonationButton: false,
      ),
      body: _isLoading
          ? const AdminDashboardSkeleton()
          : (isWide ? _buildDesktopLayout(context) : _buildMobileLayout(context)),
    );
  }

  // ─── Desktop: sidebar + content ───

  Widget _buildDesktopLayout(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        // Sidebar
        Container(
          width: 240,
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            border: Border(
              right: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    'NAVIGATION',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                _buildSidebarTile(Icons.people_outline, 'Manage Users', () => context.push(AppConstants.roleManagementRoute)),
                _buildSidebarTile(Icons.how_to_reg_outlined, 'Approvals', () => context.push(AppConstants.adminApprovalRoute)),
                _buildSidebarTile(Icons.library_books_outlined, 'Content', () => context.push(AppConstants.tractPodcastAdminRoute)),
                _buildSidebarTile(Icons.location_city_outlined, 'Chapters', () => _navigateToChapterManagement()),
                if (_canAccessFinance)
                  _buildSidebarTile(Icons.savings_outlined, 'Finance', () => context.push(AppConstants.adminDonationsReportRoute)),
                _buildSidebarTile(Icons.groups_rounded, 'Discipleship', () => _showOfficerRoutingDialog()),
                _buildSidebarTile(Icons.cloud_upload_outlined, 'Storage', () => _navigateToStorageAdmin()),
                _buildSidebarTile(Icons.settings_outlined, 'Settings', () => _navigateToAppSettings()),
                const Divider(height: 32),
                _buildSidebarTile(Icons.archive_outlined, 'Archived', () => context.push(AppConstants.userArchiveRoute)),
              ],
            ),
          ),
        ),
        // Main content area
        Expanded(
          child: _buildScrollableContent(context),
        ),
      ],
    );
  }

  Widget _buildSidebarTile(IconData icon, String label, VoidCallback onTap) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Mobile: single-column scroll ───

  Widget _buildMobileLayout(BuildContext context) {
    return _buildScrollableContent(context);
  }

  // ─── Shared scrollable content ───

  Widget _buildScrollableContent(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 920;

    return RefreshIndicator(
      onRefresh: () async {
        _staggerController.reset();
        await _loadDashboardStats();
        if (mounted) _staggerController.forward();
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.all(isWide ? 28 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ─── Hero welcome banner ───
          _buildStaggeredChild(
            index: 0,
            child: _buildHeroBanner(context),
          ),

          const SizedBox(height: 24),

          // ─── Unified stats grid (no duplicate) ───
          _buildStaggeredChild(
            index: 1,
            child: _buildStatsGrid(context),
          ),

          const SizedBox(height: 24),

          // ─── Management tools search ───
          _buildStaggeredChild(
            index: 2,
            child: _buildManagementHeader(context),
          ),

          const SizedBox(height: 16),

          // ─── Management sections ───
          _buildStaggeredChild(
            index: 3,
            child: _buildFilteredManagementSections(context),
          ),
        ],
      ),
    ),
    );
  }

  // ─── Staggered animation wrapper ───

  Widget _buildStaggeredChild({required int index, required Widget child}) {
    final delay = (index * 0.12).clamp(0.0, 0.6);
    final end = (delay + 0.4).clamp(0.0, 1.0);
    final animation = CurvedAnimation(
      parent: _staggerController,
      curve: Interval(delay, end, curve: Curves.easeOutCubic),
    );
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        return Opacity(
          opacity: animation.value,
          child: Transform.translate(
            offset: Offset(0, 24 * (1 - animation.value)),
            child: child,
          ),
        );
      },
    );
  }

  // ─── Greeting banner (solid, clean surface) ───

  Widget _buildHeroBanner(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark
        ? theme.colorScheme.surfaceContainerHigh
        : theme.colorScheme.primary;
    final titleColor = isDark
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onPrimary;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: isDark
            ? Border.all(color: theme.colorScheme.outlineVariant)
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: isDark
                    ? theme.colorScheme.primary.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.admin_panel_settings,
                color: isDark ? theme.colorScheme.primary : Colors.white,
                size: 26,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                'Welcome, $_adminDisplayName',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Unified stats grid (replaces duplicate Community Highlights + System Overview) ───

  Widget _buildStatsGrid(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 1100;
    final isTablet = width >= 640 && width < 1100;
    final crossCount = isDesktop ? 8 : 4;
    final childAspectRatio = isDesktop ? 1.25 : (isTablet ? 1.35 : 1.05);

    final stats = [
      _StatItem('Members', _totalUsers.toString(), Icons.groups_rounded, theme.colorScheme.primary),
      _StatItem('Daily Active', _dailyUsers.toString(), Icons.bolt_rounded, theme.colorScheme.tertiary),
      _StatItem('Prayers', _totalPrayerRequests.toString(), Icons.favorite_rounded, const Color(0xFFE5513E)),
      _StatItem('Answered', _answeredPrayers.toString(), Icons.verified_rounded, const Color(0xFF2FAD72)),
      _StatItem('Chapters', _totalChapters.toString(), Icons.location_city_rounded, theme.colorScheme.secondary),
      _StatItem('Disciples', _totalDisciples.toString(), Icons.person_add_alt_1_rounded, const Color(0xFF0D9488)),
      _StatItem('Podcasts', _totalPodcasts.toString(), Icons.podcasts_rounded, const Color(0xFF8B5CF6)),
      _StatItem('Reports', _activeReports.toString(), Icons.assessment_rounded, const Color(0xFF0EA5E9)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'System Overview',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                letterSpacing: 0.2,
              ),
            ),
            InkWell(
              onTap: () async {
                await _loadDashboardStats();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Dashboard metrics synced with database'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                }
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isStatsLoading)
                      SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.colorScheme.primary,
                        ),
                      )
                    else
                      Icon(
                        Icons.sync_rounded,
                        size: 15,
                        color: theme.colorScheme.primary,
                      ),
                    const SizedBox(width: 4),
                    Text(
                      _isStatsLoading ? 'Syncing...' : 'Live Sync',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossCount,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: childAspectRatio,
          ),
          itemCount: stats.length,
          itemBuilder: (context, index) => _buildStatCard(
            stats[index].title,
            stats[index].value,
            stats[index].icon,
            stats[index].color,
          ),
        ),
      ],
    );
  }


  // ─── Management header with search ───

  Widget _buildManagementHeader(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Management Tools',
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        TextField(
          onChanged: (v) => setState(() => _searchQuery = v.toLowerCase()),
          decoration: InputDecoration(
            hintText: 'Search tools...',
            prefixIcon: Icon(Icons.search, size: 20, color: theme.colorScheme.onSurfaceVariant),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
          ),
        ),
      ],
    );
  }

  // ─── Filtered management sections ───

  Widget _buildFilteredManagementSections(BuildContext context) {
    final q = _searchQuery;

    // Each tile carries a searchable label so we can filter the whole section
    final sections = <_MgmtSection>[
      _MgmtSection('User Management', Icons.people_outline, [
        _MgmtTile('Manage Users', 'View, edit, and manage all user accounts', Icons.person_outline, () => _navigateToUserManagement()),
        _MgmtTile('User Approval', 'Review and approve new user registrations', Icons.how_to_reg_outlined, () => context.push(AppConstants.adminApprovalRoute)),
        _MgmtTile('Archived Users', 'View and manage archived user accounts', Icons.archive_outlined, () => _navigateToArchivedUsers()),
      ]),
      _MgmtSection('Content Management', Icons.library_books_outlined, [
        _MgmtTile('Content Pages & Projects', 'Manage app content pages, core sections, and mission projects', Icons.post_add_outlined, () => context.push(AppConstants.contentManagementRoute)),
        _MgmtTile('Program & Project Billboard', 'Showcase flyers, videos, registration forms, or 3D previews', Icons.view_carousel_outlined, () => context.push('/admin-billboard')),
        _MgmtTile('Tract & Podcast Management', 'Manage tracts, podcasts, and categories', Icons.article_outlined, () => context.push(AppConstants.tractPodcastAdminRoute)),
        _MgmtTile('Video Content Management', 'Upload and manage videos, categories, and media playback', Icons.video_library_outlined, () => context.push(AppConstants.videoContentAdminRoute)),
        _MgmtTile('App Broadcast', 'Create and manage app broadcasts and announcements', Icons.campaign_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminAnnouncementsScreen()))),
        _MgmtTile('Kids Stories', 'Upload PDF or type content with media', Icons.auto_stories_rounded, () => context.push(AppConstants.adminKidsStoriesRoute)),
        _MgmtTile('Kids Missions', 'Upload PDF or type content with media', Icons.child_care_rounded, () => context.push(AppConstants.adminKidsMissionsRoute)),
        _MgmtTile('Study Guides', 'Upload PDF or type content with media', Icons.menu_book, () => context.push(AppConstants.adminStudyGuidesRoute)),
        _MgmtTile('Health+ Content', 'Manage plant-based recipes, remedies, and discussions', Icons.health_and_safety_rounded, () => context.push(AppConstants.adminHealthContentRoute)),
        _MgmtTile('Events Management', 'Create, edit, publish, and delete community events', Icons.event_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 0, standalone: true)))),
        _MgmtTile('Daily Verses', 'Create, edit, and manage daily devotionals & verses', Icons.wb_sunny_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 1, standalone: true)))),
        _MgmtTile('Testimonies Moderation', 'Approve, unapprove, or delete member testimonies', Icons.verified_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 2, standalone: true)))),
        _MgmtTile('Adult Missions', 'Create, edit, and manage adult outreach missions', Icons.flag_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 4, standalone: true)))),
        _MgmtTile('Library Books & Articles', 'Manage books and articles in the digital library', Icons.local_library_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 5, standalone: true)))),
      ]),
      _MgmtSection('Chapter Management', Icons.location_city_outlined, [
        _MgmtTile('Chapter Overview', 'View all chapters and their statistics', Icons.dashboard_outlined, () => _navigateToChapterManagement()),
        _MgmtTile('Leadership Directory', 'Directory of Trustees, Directors & Ministry Leadership', Icons.badge_outlined, () => context.push(AppConstants.leadershipDirectoryRoute)),
        _MgmtTile('Board of Directors', 'Manage Board meetings, records, resolutions, decisions', Icons.account_balance_outlined, () => context.push(AppConstants.bodRoute)),
        _MgmtTile('Organizational Reports', 'Review activity reports across chapters, workers, and leadership', Icons.assessment_outlined, () => _navigateToChapterReports()),
      ]),
      if (_canAccessFinance)
        _MgmtSection('Donations & Finance', Icons.savings_outlined, [
          _MgmtTile('Donation Reports', 'Search, filter and export every gift', Icons.receipt_long_outlined, () => context.push(AppConstants.adminDonationsReportRoute)),
          _MgmtTile('Gift Submissions Review', 'Review in-kind, material, and service gift submissions', Icons.card_giftcard_outlined, () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminOperationsHubScreen(initialTab: 3, standalone: true)))),
          _MgmtTile('Monthly Support Reminder', 'Configure reminder schedule date, status, and member opt-outs', Icons.notifications_active_outlined, () => _showMonthlyReminderControl()),
        ]),
      _MgmtSection('Discipleship Operations', Icons.groups_rounded, [
        _MgmtTile('Discipleship Flow', 'Officer routing, report assignments, and disciple deletion approvals', Icons.groups_rounded, () => _showOfficerRoutingDialog()),
      ]),
      _MgmtSection('Storage Management', Icons.cloud_upload_outlined, [
        _MgmtTile('File Storage', 'Manage buckets, audio, PDFs and profile pictures', Icons.folder_outlined, () => _navigateToStorageAdmin()),
        _MgmtTile('Meeting File Sharing', 'Manage and share leadership files and meeting documents', Icons.folder_shared_outlined, () => context.push(AppConstants.meetingFileSharingRoute)),
        _MgmtTile('Backup & Restore', 'Manage system backups and data restoration', Icons.backup_outlined, () => _navigateToBackupSettings()),
        _MgmtTile('System Logs', 'View system logs and error reports', Icons.bug_report_outlined, () => _navigateToSystemLogs()),
      ]),
      _MgmtSection('Communication & Data Export', Icons.import_export_rounded, [
        _MgmtTile('Chat & Tag Management', 'Manage role tags, @announcement scopes, and channel bridges', Icons.tag_rounded, () => context.push(AppConstants.adminChatTagManagementRoute)),
        _MgmtTile('Chat & Messages Export', 'Export chat channels, messages, and communication backups', Icons.chat_outlined, () => _showChatExportDialog()),
      ]),
      _MgmtSection('System Settings', Icons.settings_outlined, [
        _MgmtTile('App Configuration', 'Configure app settings and preferences', Icons.tune_outlined, () => _navigateToAppSettings()),
      ]),
    ];

    // Filter sections and tiles when search is active
    final List<_MgmtSection> filtered = q.isEmpty
        ? sections
        : sections
            .map<_MgmtSection?>((s) {
              final matchedTiles = s.tiles
                  .where((t) =>
                      t.title.toLowerCase().contains(q) ||
                      t.subtitle.toLowerCase().contains(q) ||
                      s.title.toLowerCase().contains(q))
                  .toList();
              return matchedTiles.isEmpty ? null : _MgmtSection(s.title, s.icon, matchedTiles);
            })
            .whereType<_MgmtSection>()
            .toList();

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Column(
            children: [
              Icon(Icons.search_off, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.4)),
              const SizedBox(height: 12),
              Text(
                'No tools match "$_searchQuery"',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: filtered.map<Widget>((section) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _buildManagementSection(
            section.title,
            section.icon,
            section.tiles
                .map<Widget>((t) => _buildActionTile(t.title, t.subtitle, t.icon, t.onTap))
                .toList(),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildStatCard(
      String title, String value, IconData icon, Color color) {
    return OverviewStatCard(
      title: title,
      value: value,
      icon: icon,
      color: color,
      compact: true,
    );
  }

  Widget _buildManagementSection(
      String title, IconData icon, List<Widget> children) {
    return Container(
      decoration: _panelDecoration(context),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  /// Admin control for the monthly ministry-support reminder.
  static String _formatOrdinal(int day) {
    if (day >= 11 && day <= 13) return '${day}th';
    switch (day % 10) {
      case 1:
        return '${day}st';
      case 2:
        return '${day}nd';
      case 3:
        return '${day}rd';
      default:
        return '${day}th';
    }
  }

  static String _formatHourWat(int hour) {
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:00 $period WAT';
  }

  /// Controls the monthly ministry-support reminder schedule and opt-out policy.
  Future<void> _showMonthlyReminderControl() async {
    final current = await MonthlyReminderSettingService.getConfig();
    if (!mounted) return;

    var reminderEnabled = current.enabled;
    var dayOfMonth = current.dayOfMonth;
    var secondDayOfMonth = current.secondDayOfMonth;
    var endOfMonthEnabled = current.endOfMonthEnabled;
    var endOfMonthDaysBefore = current.endOfMonthDaysBefore;
    var hourWat = current.hourWat;
    var userToggleEnabled = current.userToggleEnabled;
    var isSaving = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final dialogTheme = Theme.of(dialogContext);
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Text('Monthly Support Reminder'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    reminderEnabled
                        ? 'Sends at ${_formatHourWat(hourWat)}: '
                            '${endOfMonthEnabled ? "${endOfMonthDaysBefore == 0 ? "last day" : "$endOfMonthDaysBefore day(s) before month-end"}, " : ""}'
                            '${_formatOrdinal(dayOfMonth)}'
                            '${secondDayOfMonth > 0 ? " & ${_formatOrdinal(secondDayOfMonth)}" : ""} of the month. '
                            'Members who already donated this month receive a Thank-You instead.'
                        : 'Monthly support reminders are currently paused.',
                    style: dialogTheme.textTheme.bodyMedium?.copyWith(
                      color: dialogTheme.colorScheme.onSurfaceVariant,
                      height: 1.45,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Monthly reminder active',
                      style: dialogTheme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      reminderEnabled
                          ? 'Automated monthly push reminder is enabled'
                          : 'Paused — no monthly reminders will be sent',
                      style: dialogTheme.textTheme.bodySmall?.copyWith(
                        color: dialogTheme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                        fontSize: 12,
                      ),
                    ),
                    value: reminderEnabled,
                    onChanged: isSaving
                        ? null
                        : (value) => setDialogState(() => reminderEnabled = value),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Pre-month-end reminder',
                      style: dialogTheme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      endOfMonthEnabled
                          ? (endOfMonthDaysBefore == 0
                              ? 'Sends on the last day of each month'
                              : 'Sends $endOfMonthDaysBefore day(s) before month-end')
                          : 'Off',
                      style: dialogTheme.textTheme.bodySmall?.copyWith(
                        color: dialogTheme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                        fontSize: 12,
                      ),
                    ),
                    value: endOfMonthEnabled,
                    onChanged: !reminderEnabled || isSaving
                        ? null
                        : (value) =>
                            setDialogState(() => endOfMonthEnabled = value),
                  ),
                  if (endOfMonthEnabled) ...[
                    const SizedBox(height: 6),
                    ModernDropdownFormField<int>(
                      value: endOfMonthDaysBefore,
                      isExpanded: true,
                      enabled: reminderEnabled && !isSaving,
                      sheetTitle: 'End-of-Month Timing',
                      decoration: const InputDecoration(
                        labelText: 'Month-End Reminder Timing',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Last day of month')),
                        DropdownMenuItem(value: 1, child: Text('1 day before month-end')),
                        DropdownMenuItem(value: 2, child: Text('2 days before month-end')),
                        DropdownMenuItem(value: 3, child: Text('3 days before month-end')),
                        DropdownMenuItem(value: 5, child: Text('5 days before month-end')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => endOfMonthDaysBefore = value);
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  ModernDropdownFormField<int>(
                    value: dayOfMonth,
                    isExpanded: true,
                    enabled: reminderEnabled && !isSaving,
                    sheetTitle: '1st New-Month Reminder',
                    decoration: const InputDecoration(
                      labelText: '1st New-Month Day',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: List.generate(28, (i) {
                      final day = i + 1;
                      return DropdownMenuItem<int>(
                        value: day,
                        child: Text('${_formatOrdinal(day)} of every month'),
                      );
                    }),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => dayOfMonth = value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  ModernDropdownFormField<int>(
                    value: secondDayOfMonth,
                    isExpanded: true,
                    enabled: reminderEnabled && !isSaving,
                    sheetTitle: '2nd New-Month Reminder',
                    decoration: const InputDecoration(
                      labelText: '2nd New-Month Day (Interval)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('Disabled (once in new month)'),
                      ),
                      ...List.generate(28, (i) {
                        final day = i + 1;
                        return DropdownMenuItem<int>(
                          value: day,
                          child: Text('${_formatOrdinal(day)} of every month'),
                        );
                      }),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => secondDayOfMonth = value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  ModernDropdownFormField<int>(
                    value: hourWat,
                    isExpanded: true,
                    enabled: reminderEnabled && !isSaving,
                    sheetTitle: 'Send Time (WAT)',
                    decoration: const InputDecoration(
                      labelText: 'Send Time (WAT)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: List.generate(24, (hour) {
                      return DropdownMenuItem<int>(
                        value: hour,
                        child: Text(_formatHourWat(hour)),
                      );
                    }),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => hourWat = value);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Let members opt out',
                      style: dialogTheme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      userToggleEnabled
                          ? 'Members can turn this reminder off themselves'
                          : 'Everyone receives it (toggle is greyed out for members)',
                      style: dialogTheme.textTheme.bodySmall?.copyWith(
                        color: dialogTheme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                        fontSize: 12,
                      ),
                    ),
                    value: userToggleEnabled,
                    onChanged: isSaving
                        ? null
                        : (value) => setDialogState(() => userToggleEnabled = value),
                  ),
                  const SizedBox(height: 8),
                  // Oversight: who has actually declined. Without this an admin
                  // cannot tell a member who opted out from one who simply never
                  // gets the notification.
                  if (userToggleEnabled)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.people_outline, size: 18),
                        label: const Text('View members who opted out'),
                        onPressed: isSaving
                            ? null
                            : () => _showMonthlyReminderOptOuts(dialogContext),
                      ),
                    ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            actions: [
              SizedBox(
                width: double.maxFinite,
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: isSaving
                            ? null
                            : () => Navigator.of(dialogContext).pop(),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                setDialogState(() => isSaving = true);
                                final messenger = ScaffoldMessenger.of(context);
                                final saved =
                                    await MonthlyReminderSettingService.saveConfig(
                                  MonthlyReminderConfig(
                                    enabled: reminderEnabled,
                                    dayOfMonth: dayOfMonth,
                                    secondDayOfMonth: secondDayOfMonth,
                                    endOfMonthEnabled: endOfMonthEnabled,
                                    endOfMonthDaysBefore: endOfMonthDaysBefore,
                                    hourWat: hourWat,
                                    userToggleEnabled: userToggleEnabled,
                                  ),
                                );
                                if (!dialogContext.mounted) return;
                                Navigator.of(dialogContext).pop();
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      saved
                                          ? (reminderEnabled
                                              ? 'Monthly reminder scheduled for the ${_formatOrdinal(dayOfMonth)} at ${_formatHourWat(hourWat)}'
                                              : 'Monthly reminder paused')
                                          : 'Could not save the monthly reminder setting',
                                    ),
                                  ),
                                );
                              },
                        child: isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('Save'),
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

  /// Lists members who have opted out of the monthly giving reminder.
  ///
  /// Opened from the reminder control, and only offered while the member toggle
  /// is enabled: while it is disabled the reminder goes to everyone regardless,
  /// so an opt-out is not a meaningful state.
  Future<void> _showMonthlyReminderOptOuts(BuildContext dialogContext) async {
    final messenger = ScaffoldMessenger.of(context);
    final optOuts = await MonthlyReminderSettingService.listOptedOutMembers();
    if (!dialogContext.mounted) return;

    await showDialog<void>(
      context: dialogContext,
      builder: (listContext) => AlertDialog(
        title: const Text('Opted out of the monthly reminder'),
        content: SizedBox(
          width: 420,
          child: optOuts.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    'Nobody has opted out. Every member with a push target will '
                    'receive the reminder on the 1st of each month.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: optOuts.length,
                  itemBuilder: (context, index) {
                    final o = optOuts[index];
                    final subtitle =
                        (o.name != null && o.name!.trim().isNotEmpty)
                            ? o.email
                            : null;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(listContext).colorScheme.primary.withValues(alpha: 0.14),
                        child: Icon(
                          Icons.notifications_off_outlined,
                          size: 18,
                          color: Theme.of(listContext).colorScheme.primary,
                        ),
                      ),
                      title: Text(o.label),
                      subtitle: subtitle != null ? Text(subtitle) : null,
                      trailing: TextButton(
                        child: const Text('Re-enable'),
                        onPressed: () async {
                          final ok = await MonthlyReminderSettingService
                              .clearOptOut(o.userId);
                          if (!listContext.mounted) return;
                          Navigator.of(listContext).pop();
                          if (!mounted) return;
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? '${o.label} will receive the reminder again'
                                  : 'Could not update ${o.label}'),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(listContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile(
      String title, String subtitle, IconData icon, VoidCallback onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Icon(
          icon,
          color: Theme.of(context).colorScheme.primary,
          size: 22,
        ),
      ),
      title: Text(
        title,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w500,
            ),
      ),
      subtitle: Text(
        subtitle,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
            ),
      ),
      trailing: Icon(
        Icons.arrow_forward_ios,
        size: 16,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
      ),
      onTap: onTap,
    );
  }

  // Navigation methods
  void _navigateToUserManagement() {
    context.push(AppConstants.roleManagementRoute);
  }

  void _navigateToArchivedUsers() {
    context.push(AppConstants.userArchiveRoute);
  }

  void _navigateToStorageAdmin() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const StorageAdminScreen(),
      ),
    );
  }

  void _navigateToChapterManagement() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AdminChaptersScreen(),
      ),
    );
  }

  void _navigateToChapterReports() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ChapterReportsScreen(),
      ),
    );
  }

  void _navigateToAppSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AppSettingsScreen(),
      ),
    );
  }

  void _navigateToBackupSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const BackupRestoreScreen(),
      ),
    );
  }

  void _navigateToSystemLogs() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const SystemLogsScreen(),
      ),
    );
  }

  Future<void> _showChatExportDialog() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final data = await AppwriteAdminExportService.instance.exportChatBackup(
        type: 'messaging',
      );
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop(); // dismiss loading

      final file = data['file'] as Map?;
      final downloadUrl = file?['url']?.toString();
      final content = data['content']?.toString() ?? '';

      showDialog(
        context: context,
        builder: (ctx) {
          final dialogTheme = Theme.of(ctx);
          final colorScheme = dialogTheme.colorScheme;
          final isDark = dialogTheme.brightness == Brightness.dark;
          final hasBackupPayload = content.isNotEmpty || downloadUrl != null;

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            titlePadding: const EdgeInsets.fromLTRB(20, 18, 14, 8),
            contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.chat_outlined, color: Colors.blue, size: 18),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Chat Backup Exported',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(ctx),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Prefix: ${data['prefix'] ?? ''}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Channels exported: ${data['count'] ?? 0}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'You can save/share the JSON backup directly or export channel message logs.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            actions: [
              SizedBox(
                width: double.maxFinite,
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.forum_outlined, size: 15),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Export Messages',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                          side: BorderSide(color: colorScheme.outline),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () async {
                          try {
                            final msgData = await AppwriteAdminExportService.instance
                                .exportChatMessages(type: 'messaging', limitPerChannel: 500);
                            if (!mounted) return;
                            final files = (msgData['files'] as List?) ?? const [];
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Exported ${files.length} channel message file(s)')),
                            );
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Export failed: ${ErrorHandler.getUserFriendlyMessage(e)}')),
                            );
                          }
                        },
                      ),
                    ),
                    if (hasBackupPayload) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.share_rounded, size: 15),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Share / Save Backup',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            if (content.isNotEmpty) {
                              await SharePlus.instance.share(
                                ShareParams(
                                  files: [
                                    XFile.fromData(
                                      Uint8List.fromList(utf8.encode(content)),
                                      name: 'alive_chat_channels_backup.json',
                                      mimeType: 'application/json',
                                    ),
                                  ],
                                  subject: 'ALIVE Nigeria Chat Backup',
                                ),
                              );
                            } else if (downloadUrl != null) {
                              final url = Uri.parse(downloadUrl);
                              if (await canLaunchUrl(url)) {
                                await launchUrl(url, mode: LaunchMode.externalApplication);
                              }
                            }
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      );
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop(); // dismiss loading
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Chat export failed: ${ErrorHandler.getUserFriendlyMessage(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  // Discipleship Operations Hub (Modern Segmented Sheet / Dialog)
  void _showOfficerRoutingDialog() {
    showDiscipleshipOperationsModal(context, initialTab: 0);
  }
}

class _MgmtSection {
  final String title;
  final IconData icon;
  final List<_MgmtTile> tiles;

  const _MgmtSection(this.title, this.icon, this.tiles);
}

class _MgmtTile {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const _MgmtTile(this.title, this.subtitle, this.icon, this.onTap);
}

class _StatItem {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const _StatItem(this.title, this.value, this.icon, this.color);
}

