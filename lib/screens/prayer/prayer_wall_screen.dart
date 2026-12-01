import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../constants/app_constants.dart';
import '../../models/app_models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/language_provider.dart';
import '../../services/prayer_requests_service.dart';
import '../../services/role_access_service.dart';
import '../../utils/error_handler.dart';
import '../../widgets/add_prayer_request_dialog.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/reusable_prayer_card.dart';
import '../../widgets/shimmer_loading.dart';
import '../../l10n/l10n_extensions.dart';

final publicPrayerWallProvider =
    FutureProvider.autoDispose<List<PrayerRequest>>((ref) {
  return PrayerRequestsService.instance.fetchPrayerRequests();
});

final myPrayerWallProvider =
    FutureProvider.autoDispose<List<PrayerRequest>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return <PrayerRequest>[];
  return PrayerRequestsService.instance.fetchUserPrayerRequests(user.uid);
});

final supportedPrayerWallProvider =
    FutureProvider.autoDispose<List<PrayerRequest>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return <PrayerRequest>[];
  return PrayerRequestsService.instance.fetchSupportedPrayerRequests(user.uid);
});

final answeredPrayerWallProvider =
    FutureProvider.autoDispose<List<PrayerRequest>>((ref) async {
  final all = await PrayerRequestsService.instance.fetchPrayerRequests();
  return all.where((r) => r.isAnswered).toList();
});

class PrayerWallScreen extends ConsumerStatefulWidget {
  final String? initialPrayerId;

  const PrayerWallScreen({super.key, this.initialPrayerId});

  @override
  ConsumerState<PrayerWallScreen> createState() => _PrayerWallScreenState();
}

class _PrayerWallScreenState extends ConsumerState<PrayerWallScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(appLocalizationsProvider);
    final theme = Theme.of(context);
    final roleService = RoleAccessService.instance;
    final canAccessPrivate = roleService.canAccessPrivatePrayerRoom();

    return Scaffold(
      appBar: CustomAppBar(
        title: l10n.prayerWall,
        showBackButton: true,
        showThemeToggle: false,
        showLanguageToggle: false,
        showDonationButton: false,
        actions: [
          if (canAccessPrivate)
            IconButton(
              tooltip: l10n.private_prayer_rooms,
              icon: const Icon(Icons.lock_person_rounded),
              onPressed: () =>
                  context.push(AppConstants.privatePrayerRoomRoute),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          indicatorColor: theme.colorScheme.primary,
          labelColor: theme.colorScheme.primary,
          unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
          tabs: [
            Tab(
              icon: const Icon(Icons.public_rounded, size: 20),
              text: l10n.public_prayers,
            ),
            Tab(
              icon: const Icon(Icons.person_outline_rounded, size: 20),
              text: l10n.myPrayers,
            ),
            Tab(
              icon: const FaIcon(FontAwesomeIcons.personPraying, size: 18),
              text: l10n.praying_for,
            ),
            Tab(
              icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
              text: l10n.answered_prayers,
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildPrayerList(
            publicPrayerWallProvider,
            emptyTitle: l10n.no_public_prayers,
            emptySubtitle:
                'Be the first to share a prayer request with the brethren.',
            showAddButtonOnEmpty: true,
          ),
          _buildPrayerList(
            myPrayerWallProvider,
            emptyTitle: l10n.no_my_prayers,
            emptySubtitle:
                'Tap the + button below to share a personal or public prayer request.',
            showAddButtonOnEmpty: false,
          ),
          _buildPrayerList(
            supportedPrayerWallProvider,
            emptyTitle: l10n.no_supported_prayers,
            emptySubtitle:
                'Tap "Pray" on any request in the Public Prayers tab to track prayers you are interceding for.',
            showAddButtonOnEmpty: false,
          ),
          _buildPrayerList(
            answeredPrayerWallProvider,
            emptyTitle: 'No answered prayers yet',
            emptySubtitle:
                'When God answers your prayers, tap "Mark Answered" on your prayer to celebrate breakthroughs and testimonies with the community.',
            showAddButtonOnEmpty: false,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddPrayerDialog,
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        tooltip: 'Add Prayer Request',
        icon: const FaIcon(FontAwesomeIcons.plus, size: 16),
        label: Text(context.l10n.new_prayer),
      ),
    );
  }

  Widget _buildPrayerList(
    AutoDisposeFutureProvider<List<PrayerRequest>> provider, {
    required String emptyTitle,
    required String emptySubtitle,
    required bool showAddButtonOnEmpty,
  }) {
    final theme = Theme.of(context);
    final user = ref.watch(currentUserProvider);
    final asyncRequests = ref.watch(provider);

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(provider),
      child: asyncRequests.when(
        loading: () => const _PrayerWallSkeleton(),
        error: (error, _) => _buildLoadErrorState(
          context,
          'Unable to load prayers',
          error,
          onRetry: () => ref.invalidate(provider),
        ),
        data: (requests) {
          if (requests.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(24),
              children: [
                SizedBox(height: MediaQuery.sizeOf(context).height * 0.14),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: FaIcon(
                              FontAwesomeIcons.personPraying,
                              size: 30,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          emptyTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          emptySubtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if (showAddButtonOnEmpty) ...[
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _showAddPrayerDialog,
                            icon: const Icon(Icons.add),
                            label: Text(context.l10n.add_prayer_request),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          final targetId = widget.initialPrayerId?.trim() ?? '';
          final orderedRequests = targetId.isEmpty
              ? requests
              : [
                  ...requests.where((r) => r.id == targetId),
                  ...requests.where((r) => r.id != targetId),
                ];

          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
            itemCount: orderedRequests.length,
            itemBuilder: (context, index) {
              final request = orderedRequests[index];
              final userRole = RoleAccessService.instance.getCurrentUserRole()?.toLowerCase() ?? 'member';
              const adminRoles = {'admin', 'super_admin', 'president', 'bod', 'trustee', 'director'};
              final canModerate = adminRoles.contains(userRole);
              final isOwner = user?.uid == request.userId || (user != null && canModerate);
              final author = request.isAnonymous
                  ? 'Anonymous'
                  : (request.user?.fullName?.trim().isNotEmpty == true
                      ? request.user!.fullName!
                      : 'Community Member');
              final categoryLabel = request.category.trim().isNotEmpty
                  ? (request.category.trim().replaceAll('_', ' ')[0].toUpperCase() +
                      request.category.trim().replaceAll('_', ' ').substring(1).toLowerCase())
                  : null;

              return ReusablePrayerCard(
                model: PrayerCardViewModel(
                  id: request.id,
                  title: request.title,
                  description: request.description,
                  authorName: author,
                  createdAt: request.createdAt,
                  category: categoryLabel,
                  prayerCount: request.prayerCount,
                  isAnswered: request.isAnswered,
                  isOwner: isOwner,
                  isPublic: !request.isPrivate,
                  collectionSource: 'prayer_requests',
                ),
                onPray: () => _recordPrayer(request),
                onShare: () => _sharePrayerRequest(request),
                onEdit: isOwner ? () => _showEditPrayerDialog(request) : null,
                onMarkAnswered: isOwner && !request.isAnswered
                    ? () => _markPrayerAnswered(request)
                    : null,
                onDelete: isOwner ? () => _deletePrayer(request) : null,
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildLoadErrorState(
    BuildContext context,
    String title,
    Object? error, {
    required VoidCallback onRetry,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 48,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ErrorHandler.getUserFriendlyMessage(error),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: Text(context.l10n.retry),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _recordPrayer(PrayerRequest request) async {
    final user = ref.read(currentUserProvider);
    if (user == null) {
      _showSnack('Please sign in to pray for requests', isError: true);
      return;
    }

    try {
      await PrayerRequestsService.instance.prayForRequest(request.id, user.uid);
      ref.invalidate(publicPrayerWallProvider);
      ref.invalidate(myPrayerWallProvider);
      ref.invalidate(supportedPrayerWallProvider);
      _showSnack('Thank you for praying for "${request.title}"');
    } catch (e) {
      _showSnack('Failed to record prayer: $e', isError: true);
    }
  }

  Future<void> _markPrayerAnswered(PrayerRequest request) async {
    try {
      await PrayerRequestsService.instance
          .markPrayerAnswered(requestId: request.id);
      ref.invalidate(publicPrayerWallProvider);
      ref.invalidate(myPrayerWallProvider);
      ref.invalidate(supportedPrayerWallProvider);
      ref.invalidate(answeredPrayerWallProvider);
      _showSnack('Praise God! Marked "${request.title}" as answered.');
    } catch (e) {
      _showSnack('Failed to mark prayer as answered: $e', isError: true);
    }
  }

  Future<void> _showEditPrayerDialog(PrayerRequest request) async {
    final titleController = TextEditingController(text: request.title);
    final categoryController = TextEditingController(text: request.category);
    final descController = TextEditingController(text: request.description);
    bool isAnonymous = request.isAnonymous;
    bool isSaving = false;
    String? errorMsg;

    final updated = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final theme = Theme.of(ctx);
          final width = MediaQuery.of(ctx).size.width;
          final maxWidth = width < 600 ? width * 0.95 : 540.0;
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.edit_outlined, color: theme.colorScheme.primary, size: 22),
                const SizedBox(width: 8),
                const Expanded(child: Text('Edit Prayer Request')),
              ],
            ),
            content: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (errorMsg != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          errorMsg!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(
                        labelText: 'Title',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: categoryController,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        hintText: 'e.g. Health, Family, Evangelism',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descController,
                      maxLines: 4,
                      maxLength: 500,
                      decoration: const InputDecoration(
                        labelText: 'Description *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    CheckboxListTile(
                      value: isAnonymous,
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.l10n.post_anonymously),
                      onChanged: (val) {
                        setDialogState(() => isAnonymous = val ?? false);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.of(ctx).pop(false),
                child: Text(context.l10n.cancel),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final desc = descController.text.trim();
                        if (desc.isEmpty) {
                          setDialogState(() {
                            errorMsg = 'Please enter a description for your prayer request.';
                          });
                          return;
                        }
                        var title = titleController.text.trim();
                        final cat = categoryController.text.trim();
                        if (title.isEmpty) {
                          title = desc.length > 35 ? '${desc.substring(0, 35)}...' : desc;
                        }
                        setDialogState(() {
                          isSaving = true;
                          errorMsg = null;
                        });
                        try {
                          await PrayerRequestsService.instance.updatePrayerRequest(
                            id: request.id,
                            title: title,
                            description: desc,
                            category: cat.isEmpty ? 'General' : cat,
                            isAnonymous: isAnonymous,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (ctx.mounted) {
                            setDialogState(() {
                              isSaving = false;
                              errorMsg = ErrorHandler.getUserFriendlyMessage(e);
                            });
                          }
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(context.l10n.save_changes),
              ),
            ],
          );
        },
      ),
    );

    if (updated == true) {
      ref.invalidate(publicPrayerWallProvider);
      ref.invalidate(myPrayerWallProvider);
      ref.invalidate(supportedPrayerWallProvider);
      ref.invalidate(answeredPrayerWallProvider);
      _showSnack('Prayer request updated');
    }
  }

  Future<void> _deletePrayer(PrayerRequest request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.delete_prayer_request),
        content:
            Text('This will remove "${request.title}" from the prayer wall.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await PrayerRequestsService.instance.deletePrayerRequest(request.id);
      ref.invalidate(publicPrayerWallProvider);
      ref.invalidate(myPrayerWallProvider);
      ref.invalidate(supportedPrayerWallProvider);
      ref.invalidate(answeredPrayerWallProvider);
      _showSnack('Prayer request deleted');
    } catch (e) {
      _showSnack('Failed to delete prayer: $e', isError: true);
    }
  }

  void _showAddPrayerDialog() {
    final user = ref.read(currentUserProvider);
    if (user == null) {
      _showSnack('Please sign in to create prayer requests', isError: true);
      return;
    }

    final screenContext = context;
    showDialog(
      context: context,
      builder: (context) => AddPrayerRequestDialog(
        onSubmit: ({
          required String title,
          required String category,
          required String description,
          required bool isAnonymous,
          required bool isPublic,
          String? scriptureReference,
          required String urgencyLevel,
        }) async {
          final request = PrayerRequest(
            id: '',
            userId: user.uid,
            title: title,
            description: description,
            category: category,
            isAnonymous: isAnonymous,
            isPrivate: !isPublic,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );

          await PrayerRequestsService.instance.createPrayerRequest(request);
          ref.invalidate(publicPrayerWallProvider);
          ref.invalidate(myPrayerWallProvider);

          if (!screenContext.mounted) return;
          ScaffoldMessenger.of(screenContext).showSnackBar(
            SnackBar(
              content: Text(context.l10n.prayer_posted_success),
              backgroundColor: Theme.of(screenContext).colorScheme.tertiary,
            ),
          );
        },
      ),
    );
  }

  void _sharePrayerRequest(PrayerRequest request) {
    final link = request.id.isNotEmpty
        ? 'https://app.alivenigeria.org/prayer-wall?prayerId=${Uri.encodeComponent(request.id)}'
        : 'https://app.alivenigeria.org/prayer-wall';
    final text =
        '🙏 *${request.title}*\n\n${request.description}\n\n— Shared from ALIVE Nigeria Prayer\n$link';
    SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: 'Prayer: ${request.title}',
      ),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.tertiary,
      ),
    );
  }
}

class _PrayerWallSkeleton extends StatelessWidget {
  const _PrayerWallSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: 4,
      itemBuilder: (context, index) {
        return Card(
          margin: const EdgeInsets.only(bottom: 16),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: Theme.of(context)
                  .colorScheme
                  .outlineVariant
                  .withValues(alpha: 0.4),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const ShimmerLoading(
                      width: 40,
                      height: 40,
                      borderRadius: 20,
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        ShimmerLoading(width: 120, height: 16, borderRadius: 4),
                        SizedBox(height: 6),
                        ShimmerLoading(width: 80, height: 12, borderRadius: 4),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const ShimmerLoading(height: 16, borderRadius: 4),
                const SizedBox(height: 8),
                const ShimmerLoading(height: 16, borderRadius: 4),
                const SizedBox(height: 8),
                const ShimmerLoading(width: 200, height: 16, borderRadius: 4),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [
                    ShimmerLoading(width: 100, height: 32, borderRadius: 16),
                    ShimmerLoading(width: 32, height: 32, borderRadius: 16),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
