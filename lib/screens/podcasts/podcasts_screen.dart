import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../utils/error_handler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../widgets/custom_app_bar.dart';
import '../../utils/responsive_utils.dart';
import '../../providers/podcast_provider.dart';
import 'package:just_audio/just_audio.dart';
import '../../services/podcast_audio_service.dart';
import '../../widgets/podcast_search_bar.dart';
import '../../widgets/podcast_card.dart';
import '../../models/podcast_models.dart';
import '../../widgets/custom_image.dart';
import '../../widgets/modern_podcast_player_sheet.dart';
import '../../utils/podcast_share_helper.dart';
import '../../l10n/l10n_extensions.dart';

class PodcastsScreen extends ConsumerStatefulWidget {
  final String? initialEpisodeId;
  final String? initialPodcastId;

  const PodcastsScreen({
    super.key,
    this.initialEpisodeId,
    this.initialPodcastId,
  });

  @override
  ConsumerState<PodcastsScreen> createState() => _PodcastsScreenState();
}

class _PodcastsScreenState extends ConsumerState<PodcastsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = 'all';
  static const String _subscribedPrefsKey = 'podcast_subscribed_ids';
  static const String _unsubscribedPrefsKey = 'podcast_unsubscribed_ids';
  Set<String> _subscribedIds = {};
  Set<String> _unsubscribedIds = {};
  String? _handledDeepLinkKey;
  bool _isResolvingDeepLink = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _audioService.addListener(_onAudioUpdate);
    _loadSubscribedIds();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeHandleInitialDeepLink();
    });
  }

  bool _isPodcastSubscribed(Podcast podcast) {
    if (_unsubscribedIds.contains(podcast.id)) return false;
    if (_subscribedIds.contains(podcast.id)) return true;
    return podcast.isSubscribed;
  }

  Future<void> _loadSubscribedIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSub = prefs.getStringList(_subscribedPrefsKey) ?? const [];
      final savedUnsub = prefs.getStringList(_unsubscribedPrefsKey) ?? const [];
      if (mounted) {
        setState(() {
          _subscribedIds = savedSub.toSet();
          _unsubscribedIds = savedUnsub.toSet();
        });
      }
    } catch (_) {}
  }

  Future<void> _toggleSubscribe(Podcast podcast) async {
    final currentlySub = _isPodcastSubscribed(podcast);
    final nextSub = Set<String>.from(_subscribedIds);
    final nextUnsub = Set<String>.from(_unsubscribedIds);
    final isNowSub = !currentlySub;
    if (isNowSub) {
      nextSub.add(podcast.id);
      nextUnsub.remove(podcast.id);
    } else {
      nextSub.remove(podcast.id);
      nextUnsub.add(podcast.id);
    }
    setState(() {
      _subscribedIds = nextSub;
      _unsubscribedIds = nextUnsub;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_subscribedPrefsKey, nextSub.toList());
      await prefs.setStringList(_unsubscribedPrefsKey, nextUnsub.toList());
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNowSub
                ? 'Subscribed to ${podcast.title}'
                : 'Unsubscribed from ${podcast.title}',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  void didUpdateWidget(covariant PodcastsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialEpisodeId != widget.initialEpisodeId ||
        oldWidget.initialPodcastId != widget.initialPodcastId) {
      _handledDeepLinkKey = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeHandleInitialDeepLink();
      });
    }
  }

  Future<void> _maybeHandleInitialDeepLink([List<Podcast>? loadedPodcasts]) async {
    final epId = widget.initialEpisodeId?.trim() ?? '';
    final podId = widget.initialPodcastId?.trim() ?? '';
    if (epId.isEmpty && podId.isEmpty) return;

    final key = '$podId|$epId';
    if (_handledDeepLinkKey == key || _isResolvingDeepLink) return;

    final podcasts = loadedPodcasts ?? ref.read(podcastProvider) ?? const <Podcast>[];
    if (podcasts.isEmpty) return;

    _isResolvingDeepLink = true;
    try {
      final notifier = ref.read(podcastProvider.notifier);
      Podcast? targetPodcast;
      if (podId.isNotEmpty) {
        for (final p in podcasts) {
          if (p.id == podId) {
            targetPodcast = p;
            break;
          }
        }
      }

      if (epId.isNotEmpty) {
        PodcastEpisode? targetEpisode;
        if (targetPodcast != null) {
          final eps = await notifier.getEpisodesForPodcast(targetPodcast.id);
          for (final e in eps) {
            if (e.id == epId) {
              targetEpisode = e;
              break;
            }
          }
        }
        // Fallback: search across all podcasts if podcastId wasn't provided or matched
        if (targetEpisode == null) {
          for (final p in podcasts) {
            final eps = await notifier.getEpisodesForPodcast(p.id);
            for (final e in eps) {
              if (e.id == epId) {
                targetPodcast = p;
                targetEpisode = e;
                break;
              }
            }
            if (targetEpisode != null) break;
          }
        }

        if (targetEpisode != null && mounted) {
          _handledDeepLinkKey = key;
          final epMap = _episodeToMap(targetEpisode, podcast: targetPodcast);
          await _playEpisode(
            context,
            epMap,
            coverImage: targetPodcast?.coverImage,
          );
          return;
        }
      }

      if (targetPodcast != null && mounted) {
        _handledDeepLinkKey = key;
        _showPodcastDetails(context, targetPodcast);
      }
    } finally {
      _isResolvingDeepLink = false;
    }
  }

  void _onAudioUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _audioService.removeListener(_onAudioUpdate);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Translation provider will be used when implementing localization

    return Scaffold(
      appBar: CustomAppBar(
        title: 'Podcasts',
        showBackButton: true,
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.headset), text: 'All Shows'),
            Tab(icon: Icon(Icons.favorite), text: 'Subscribed'),
          ],
        ),
      ),
      body: Column(
        children: [
          // Search Bar
          PodcastSearchBar(
            controller: _searchController,
            onChanged: (value) {
              setState(() {
                _searchQuery = value.toLowerCase();
              });
            },
          ),

          // Category Filter (dynamically synced with admin podcast_categories)
          Consumer(
            builder: (context, ref, _) {
              final categoriesAsync = ref.watch(podcastCategoriesProvider);
              final categories = categoriesAsync.asData?.value ?? const <String>[];
              return Container(
                padding: ResponsiveUtils.getResponsivePaddingWithBase(context, 16),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildCategoryChip('all', 'All'),
                      for (final cat in categories)
                        _buildCategoryChip(cat.toLowerCase(), cat),
                    ],
                  ),
                ),
              );
            },
          ),

          // Tab Content
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildAllShowsTab(),
                _buildSubscribedTab(),
              ],
            ),
          ),
          if (_audioService.hasActiveEpisode) _buildMiniPlayer(),
        ],
      ),
    );
  }

  Widget _buildCategoryChip(String category, String label) {
    final isSelected = _selectedCategory == category;
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: FilterChip(
        label: Text(label),
        selected: isSelected,
        onSelected: (selected) {
          setState(() {
            _selectedCategory = category;
          });
        },
        backgroundColor: Theme.of(context).colorScheme.surface,
        selectedColor:
            Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
        checkmarkColor: Theme.of(context).colorScheme.primary,
      ),
    );
  }

  Widget _buildEmptyPodcastState(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.podcasts_outlined,
              size: 48,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              'No podcast episodes yet',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'New ALIVE messages will appear here when they are published.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAllShowsTab() {
    return Consumer(
      builder: (context, ref, child) {
        final backendPodcasts = ref.watch(podcastProvider);

        if (backendPodcasts.isEmpty) {
          return _buildEmptyPodcastState(context);
        }

        if ((widget.initialEpisodeId?.isNotEmpty == true ||
                widget.initialPodcastId?.isNotEmpty == true) &&
            _handledDeepLinkKey !=
                '${widget.initialPodcastId?.trim() ?? ''}|${widget.initialEpisodeId?.trim() ?? ''}') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _maybeHandleInitialDeepLink(backendPodcasts);
          });
        }

        return Builder(
          builder: (context) {
            final filteredPodcasts = backendPodcasts.where((podcast) {
              final matchesSearch = _searchQuery.isEmpty ||
                  podcast.title.toLowerCase().contains(_searchQuery) ||
                  podcast.description.toLowerCase().contains(_searchQuery) ||
                  podcast.host.toLowerCase().contains(_searchQuery) ||
                  podcast.tags
                      .any((tag) => tag.toLowerCase().contains(_searchQuery));

              final matchesCategory = _selectedCategory == 'all' ||
                  podcast.categoryDisplayName.toLowerCase() ==
                      _selectedCategory.toLowerCase() ||
                  podcast.category.name.toLowerCase() ==
                      _selectedCategory.toLowerCase();

              return matchesSearch && matchesCategory;
            }).toList();

            if (filteredPodcasts.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.search_off,
                      size: 64,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No podcasts found',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.7),
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Try adjusting your search or filters',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.5),
                          ),
                    ),
                  ],
                ),
              );
            }

            return RefreshIndicator(
              onRefresh: () => ref.read(podcastProvider.notifier).loadPodcasts(),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding:
                    ResponsiveUtils.getResponsivePaddingWithBase(context, 16),
                itemCount: filteredPodcasts.length,
                itemBuilder: (context, index) {
                  final podcast = filteredPodcasts[index];
                  final isSub = _isPodcastSubscribed(podcast);
                  return PodcastCard(
                    podcast: podcast,
                    isSubscribedOverride: isSub,
                    onToggleSubscribe: () => _toggleSubscribe(podcast),
                    onTap: () => _showPodcastDetails(context, podcast),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSubscribedTab() {
    return Consumer(
      builder: (context, ref, child) {
        final podcasts = ref.watch(podcastProvider);
        final filteredSubscribed = podcasts.where((podcast) {
          final matchesSearch = _searchQuery.isEmpty ||
              podcast.title.toLowerCase().contains(_searchQuery) ||
              podcast.description.toLowerCase().contains(_searchQuery) ||
              podcast.host.toLowerCase().contains(_searchQuery) ||
              podcast.tags
                  .any((tag) => tag.toLowerCase().contains(_searchQuery));
          final matchesCategory = _selectedCategory == 'all' ||
              podcast.categoryDisplayName.toLowerCase() ==
                  _selectedCategory.toLowerCase() ||
              podcast.category.name.toLowerCase() ==
                  _selectedCategory.toLowerCase();
          return matchesSearch &&
              matchesCategory &&
              _isPodcastSubscribed(podcast);
        }).toList();

        if (filteredSubscribed.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.favorite_border,
                  size: 64,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.5),
                ),
                const SizedBox(height: 16),
                Text(
                  'No subscribed podcasts found',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.7),
                      ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Tap Subscribe on any show to save it here',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.5),
                      ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: ResponsiveUtils.getResponsivePadding(context),
          itemCount: filteredSubscribed.length,
          itemBuilder: (context, index) {
            final podcast = filteredSubscribed[index];
            return PodcastCard(
              podcast: podcast,
              isSubscribedOverride: true,
              onToggleSubscribe: () => _toggleSubscribe(podcast),
              onTap: () => _showPodcastDetails(context, podcast),
            );
          },
        );
      },
    );
  }

  void _showPodcastDetails(BuildContext context, Podcast podcast) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        top: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Handle
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  decoration: BoxDecoration(
                    color: colorScheme.onSurface.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Podcast Header
                Padding(
                  padding:
                      ResponsiveUtils.getResponsivePaddingWithBase(context, 16),
                  child: Row(
                    children: [
                      CustomImage(
                        imageUrl: podcast.coverImage,
                        width: ResponsiveUtils.getResponsiveValue<double>(
                          context: context,
                          mobile: 100,
                          tablet: 100 * 1.2,
                          desktop: 100 * 1.4,
                        ),
                        height: ResponsiveUtils.getResponsiveValue<double>(
                          context: context,
                          mobile: 100,
                          tablet: 100 * 1.2,
                          desktop: 100 * 1.4,
                        ),
                        borderRadius: BorderRadius.circular(
                            ResponsiveUtils.getResponsiveSpacing(context, 12)),
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.1),
                        placeholder: Icon(
                          Icons.headset,
                          size: ResponsiveUtils.getResponsiveIconSize(
                              context, 50),
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      SizedBox(
                          width: ResponsiveUtils.getResponsiveSpacing(
                              context, 16)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              podcast.title,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    fontSize:
                                        ResponsiveUtils.getResponsiveFontSize(
                                            context, 18),
                                  ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(
                                height: ResponsiveUtils.getResponsiveSpacing(
                                    context, 4)),
                            Text(
                              'by ${podcast.host}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontSize:
                                        ResponsiveUtils.getResponsiveFontSize(
                                            context, 12),
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.7),
                                  ),
                            ),
                            SizedBox(
                                height: ResponsiveUtils.getResponsiveSpacing(
                                    context, 8)),
                            Text(
                              podcast.description,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    fontSize:
                                        ResponsiveUtils.getResponsiveFontSize(
                                            context, 14),
                                  ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Episodes List
                Expanded(
                  child: Consumer(
                    builder: (context, ref, child) {
                      final episodesAsync =
                          ref.watch(podcastEpisodesProvider(podcast.id));
                      return episodesAsync.when(
                        data: (episodes) => ListenableBuilder(
                          listenable: _audioService,
                          builder: (context, _) {
                            return ListView.builder(
                              padding: EdgeInsets.symmetric(
                                  horizontal: ResponsiveUtils.getResponsiveSpacing(
                                      context, 16)),
                              itemCount: episodes.length,
                              itemBuilder: (context, episodeIndex) {
                                final episodeModel = episodes[episodeIndex];
                                final episode = _episodeToMap(episodeModel, podcast: podcast);
                                final isCurrent = _audioService.isCurrentEpisode(episode);
                                final isPlaying = isCurrent && _audioService.isPlaying;

                                final speakerImg = (episodeModel.speakerImage ?? '').trim();
                                final speakerName = (episodeModel.speakerName ?? '').trim();
                                final speakerBio = (episodeModel.speakerBio ?? '').trim();
                                final effectiveCover = speakerImg.isNotEmpty
                                    ? speakerImg
                                    : podcast.coverImage;

                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 4),
                                  leading: InkWell(
                                    borderRadius: BorderRadius.circular(24),
                                    onTap: () {
                                      if (isPlaying) {
                                        _audioService.pause();
                                      } else if (isCurrent) {
                                        _audioService.resume();
                                      } else {
                                        _playEpisode(context, episode,
                                            coverImage: effectiveCover);
                                      }
                                    },
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        if (speakerImg.isNotEmpty)
                                          CircleAvatar(
                                            radius: 23,
                                            backgroundImage:
                                                NetworkImage(speakerImg),
                                          )
                                        else
                                          AnimatedContainer(
                                            duration:
                                                const Duration(milliseconds: 200),
                                            width: 44,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              color: isPlaying
                                                  ? Theme.of(context)
                                                      .colorScheme
                                                      .primary
                                                  : Theme.of(context)
                                                      .colorScheme
                                                      .primary
                                                      .withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                          ),
                                        Container(
                                          width: speakerImg.isNotEmpty ? 26 : 44,
                                          height: speakerImg.isNotEmpty ? 26 : 44,
                                          decoration: speakerImg.isNotEmpty
                                              ? BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.52),
                                                  shape: BoxShape.circle,
                                                )
                                              : null,
                                          child: Icon(
                                            isPlaying
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            size: speakerImg.isNotEmpty ? 18 : 24,
                                            color: speakerImg.isNotEmpty
                                                ? Colors.white
                                                : (isPlaying
                                                    ? Theme.of(context)
                                                        .colorScheme
                                                        .onPrimary
                                                    : Theme.of(context)
                                                        .colorScheme
                                                        .primary),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  title: Text(
                                    episodeModel.title,
                                    style: TextStyle(
                                      fontWeight: isPlaying
                                          ? FontWeight.bold
                                          : FontWeight.w600,
                                      color: isPlaying
                                          ? Theme.of(context).colorScheme.primary
                                          : null,
                                    ),
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (speakerName.isNotEmpty)
                                        Text(
                                          speakerBio.isNotEmpty
                                              ? '$speakerName • $speakerBio'
                                              : speakerName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                        ),
                                      Text(
                                        '${episodeModel.duration} • ${episodeModel.publishDate.toIso8601String().split('T').first}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                  trailing: Builder(
                                    builder: (buttonContext) => IconButton(
                                      icon: const Icon(Icons.more_vert),
                                      onPressed: () {
                                        // Anchor the menu to this button so it opens
                                        // beside it rather than mid-screen.
                                        final box = buttonContext.findRenderObject();
                                        final offset = box is RenderBox
                                            ? box.localToGlobal(Offset.zero) & box.size
                                            : Offset.zero & const Size(40, 40);
                                        _showEpisodeOptions(
                                          context,
                                          episode,
                                          anchor: offset.topLeft,
                                        );
                                      },
                                    ),
                                  ),
                                  onTap: () {
                                    if (isPlaying) {
                                      // Already playing: open the modal sheet so user can view live transcript
                                      ModernPodcastPlayerSheet.show(
                                        context,
                                        audioPlayer: _audioService.player,
                                        episodeData: episode,
                                        podcastTitle:
                                            episode['podcastTitle']?.toString() ?? podcast.title,
                                        coverImage: podcast.coverImage,
                                        onDownload: () => _downloadEpisode(context, episode),
                                      );
                                    } else if (isCurrent) {
                                      _audioService.resume();
                                      ModernPodcastPlayerSheet.show(
                                        context,
                                        audioPlayer: _audioService.player,
                                        episodeData: episode,
                                        podcastTitle:
                                            episode['podcastTitle']?.toString() ?? podcast.title,
                                        coverImage: podcast.coverImage,
                                        onDownload: () => _downloadEpisode(context, episode),
                                      );
                                    } else {
                                      _playEpisode(context, episode, coverImage: podcast.coverImage);
                                    }
                                  },
                                );
                              },
                            );
                          },
                        ),
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (error, stack) => Center(
                          child: Text('Unable to load episodes: ${ErrorHandler.getUserFriendlyMessage(error)}'),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }

  /// Episode actions, as a popup menu anchored to the "more" button.
  ///
  /// This used to be a second showModalBottomSheet opened from inside the
  /// podcast-details sheet. Nesting two modal bottom sheets stacks their
  /// barriers, so the details sheet stayed visible as a second, translucent
  /// layer behind the options -- the same double-modal that affected the kids
  /// mission screen.
  ///
  /// A menu keeps the details sheet open and open to the episode list, so
  /// nothing is lost by acting on an episode, and there is only one overlay.
  void _showEpisodeOptions(
    BuildContext context,
    Map<String, dynamic> episode, {
    Offset? anchor,
  }) {
    final play = _playEpisode;
    final download = _downloadEpisode;

    // Without an anchor the menu is centred, which reads as detached from the
    // button. Fall back to the middle of the screen when the caller has no
    // button position to offer.
    final size = MediaQuery.sizeOf(context);
    final rect = anchor == null
        ? Rect.fromLTWH(size.width / 4, size.height / 4, 40, 40)
        : Rect.fromPoints(anchor, anchor + const Offset(0, 40));

    final isCurrent = _audioService.isCurrentEpisode(episode);
    final isPlaying = isCurrent && _audioService.isPlaying;

    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        rect.left,
        rect.top,
        MediaQuery.sizeOf(context).width - rect.right,
        MediaQuery.sizeOf(context).height - rect.bottom,
      ),
      items: [
        PopupMenuItem(
          value: isPlaying ? 'pause' : 'play',
          child: Row(
            children: [
              Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: isPlaying ? Theme.of(context).colorScheme.primary : null,
              ),
              const SizedBox(width: 8),
              Text(
                isPlaying ? 'Pause Episode' : 'Play Episode',
                style: TextStyle(
                  fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                  color: isPlaying ? Theme.of(context).colorScheme.primary : null,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'download',
          child: Row(
            children: [
              const Icon(Icons.download_rounded),
              const SizedBox(width: 8),
              Text(context.l10n.download_episode),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'share',
          child: Row(
            children: [
              const Icon(Icons.share_rounded),
              const SizedBox(width: 8),
              Text(context.l10n.share_episode),
            ],
          ),
        ),
      ],
    ).then((choice) {
      if (choice == null || !context.mounted) return;
      switch (choice) {
        case 'pause':
          _audioService.pause();
        case 'play':
          if (isCurrent) {
            _audioService.resume();
          } else {
            play(context, episode);
          }
        case 'download':
          download(context, episode);
        case 'share':
          PodcastShareHelper.shareEpisode(context, episode: episode);
      }
    });
  }

  // Persistent audio service instance
  final PodcastAudioService _audioService = PodcastAudioService();

  Widget _buildMiniPlayer() {
    if (!_audioService.hasActiveEpisode) return const SizedBox.shrink();
    final activeEpisode = _audioService.currentEpisode!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final title = activeEpisode['title']?.toString() ?? 'Episode';
    final podcastTitle = _audioService.currentPodcastTitle ??
        activeEpisode['podcastTitle']?.toString() ??
        'Podcast';
    final coverImage = _audioService.currentCoverImage ??
        activeEpisode['coverImage']?.toString();

    return SafeArea(
      top: false,
      child: GestureDetector(
        onTap: () {
          ModernPodcastPlayerSheet.show(
            context,
            audioPlayer: _audioService.player,
            episodeData: activeEpisode,
            podcastTitle: podcastTitle,
            coverImage: coverImage,
            onDownload: () => _downloadEpisode(context, activeEpisode),
          );
        },
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark
                ? const Color(0xFF182433)
                : Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.15),
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 44,
                  height: 44,
                  color: colorScheme.primary.withValues(alpha: 0.15),
                  child: coverImage != null && coverImage.isNotEmpty
                      ? CustomImage(imageUrl: coverImage, fit: BoxFit.cover)
                      : Icon(Icons.podcasts_rounded,
                          color: colorScheme.primary, size: 24),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    Text(
                      podcastTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              StreamBuilder<PlayerState>(
                stream: _audioService.player.playerStateStream,
                builder: (context, snapshot) {
                  final isPlaying = snapshot.data?.playing ?? false;
                  return IconButton(
                    icon: Icon(isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_fill_rounded),
                    iconSize: 34,
                    color: colorScheme.primary,
                    onPressed: () {
                      if (isPlaying) {
                        _audioService.pause();
                      } else {
                        _audioService.resume();
                      }
                    },
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () {
                  _audioService.stop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Episode Methods
  Future<void> _playEpisode(
      BuildContext context, Map<String, dynamic> episode, {String? coverImage}) async {
    try {
      final audioUrl = _episodeAudioUrl(episode);
      if (audioUrl.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No audio available for this episode')),
        );
        return;
      }

      final resolvedCover = coverImage ??
          episode['coverImage']?.toString() ??
          episode['cover_image']?.toString();

      await _audioService.playOrResumeEpisode(
        episode: episode,
        audioUrl: audioUrl,
        podcastTitle:
            episode['podcastTitle']?.toString() ?? 'ALIVE Nigeria Podcast',
        coverImage: resolvedCover,
      );

      if (!context.mounted) return;

      // Automatically present lively modern player modal with live transcript & seekbar
      ModernPodcastPlayerSheet.show(
        context,
        audioPlayer: _audioService.player,
        episodeData: episode,
        podcastTitle:
            episode['podcastTitle']?.toString() ?? 'ALIVE Nigeria Podcast',
        coverImage: resolvedCover,
        onDownload: () => _downloadEpisode(context, episode),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error playing episode: ${ErrorHandler.getUserFriendlyMessage(e)}')),
      );
    }
  }

  Future<void> _downloadEpisode(
      BuildContext context, Map<String, dynamic> episode) async {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final cs = Theme.of(dialogCtx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              const Expanded(child: Text('Download Episode')),
              IconButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: Text('Download "${episode['title']}" for offline listening?'),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      onPressed: () async {
                        Navigator.of(dialogCtx).pop();
                        try {
                          final audioUrl = _episodeAudioUrl(episode);
                          if (audioUrl.isEmpty) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content:
                                    Text(context.l10n.no_audio_available),
                              ),
                            );
                            return;
                          }

                          final launched = await launchUrl(
                            Uri.parse(audioUrl),
                            mode: LaunchMode.externalApplication,
                          );
                          if (!launched) {
                            throw Exception('Unable to open episode audio');
                          }
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Error downloading episode: ${ErrorHandler.getUserFriendlyMessage(e)}',
                              ),
                            ),
                          );
                        }
                      },
                      label: const Text('Download'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Map<String, dynamic> _episodeToMap(PodcastEpisode episode, {Podcast? podcast}) {
    return {
      'id': episode.id,
      'podcastId': episode.podcastId.isNotEmpty
          ? episode.podcastId
          : (podcast?.id ?? ''),
      'podcast_id': episode.podcastId.isNotEmpty
          ? episode.podcastId
          : (podcast?.id ?? ''),
      'title': episode.title,
      'podcastTitle': episode.podcastTitle.isNotEmpty
          ? episode.podcastTitle
          : (podcast?.title ?? ''),
      'description': episode.description,
      'duration': episode.duration,
      'audioUrl': episode.playableAudioUrl,
      'compressedAudioUrl': episode.compressedAudioUrl,
      'audioFormat': episode.audioFormat,
      'transcript': episode.transcript,
      'notes': episode.notes,
      'downloadDate': '',
      'category': podcast?.categoryDisplayName ?? '',
      'coverImage': (episode.speakerImage?.trim().isNotEmpty == true)
          ? episode.speakerImage!.trim()
          : (podcast?.coverImage ?? ''),
      'cover_image': (episode.speakerImage?.trim().isNotEmpty == true)
          ? episode.speakerImage!.trim()
          : (podcast?.coverImage ?? ''),
      'speakerName': episode.speakerName ?? podcast?.host ?? '',
      'speakerImage': episode.speakerImage ?? '',
      'speakerBio': episode.speakerBio ?? '',
    };
  }

  String _episodeAudioUrl(Map<String, dynamic> episode) {
    return (episode['compressedAudioUrl'] ??
            episode['compressed_audio_url'] ??
            episode['audioUrl'] ??
            episode['audio_url'] ??
            '')
        .toString();
  }
}
