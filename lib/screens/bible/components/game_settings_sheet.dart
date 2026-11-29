import 'package:flutter/material.dart';

import '../../../constants/curated_verse_bundles.dart';
import '../../../models/achievement_model.dart';
import '../../../models/bible_game_models.dart';
import '../../../services/achievement_service.dart';
import '../../../services/bible_game_preferences_service.dart';
import 'add_passage_sheet.dart';
import 'verse_bundle_browser_sheet.dart';

/// Unified Game Settings Hub for the ALIVE Bible Game with 4 tabs:
/// 0: Practice Settings (Meditation Preview, Duration, Active Source)
/// 1: My Verse Pack (Custom passages + Add Passage picker)
/// 2: Verse Bundles (Curated topical bundles + Create Custom Bundle)
/// 3: Game Achievements (Bible Game badges & progress)
class GameSettingsSheet extends StatefulWidget {
  final int initialTabIndex;
  final String selectedVersion;
  final VoidCallback onSettingsChanged;
  final ValueChanged<VersePackEntry>? onPracticePassageNow;

  const GameSettingsSheet({
    super.key,
    this.initialTabIndex = 0,
    required this.selectedVersion,
    required this.onSettingsChanged,
    this.onPracticePassageNow,
  });

  static Future<void> show(
    BuildContext context, {
    int initialTabIndex = 0,
    required String selectedVersion,
    required VoidCallback onSettingsChanged,
    ValueChanged<VersePackEntry>? onPracticePassageNow,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => GameSettingsSheet(
        initialTabIndex: initialTabIndex,
        selectedVersion: selectedVersion,
        onSettingsChanged: onSettingsChanged,
        onPracticePassageNow: onPracticePassageNow,
      ),
    );
  }

  @override
  State<GameSettingsSheet> createState() => _GameSettingsSheetState();
}

class _GameSettingsSheetState extends State<GameSettingsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _prefs = BibleGamePreferencesService.instance;

  String _packSearch = '';
  String _bundleSearch = '';
  String _selectedBundleCategory = 'All';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 3),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _updateSettings(BibleGameSettings updated) async {
    await _prefs.updateSettings(updated);
    if (mounted) setState(() {});
    widget.onSettingsChanged();
  }

  Future<void> _openAddPassage() async {
    final entry = await AddPassageSheet.show(
      context,
      initialVersion: widget.selectedVersion,
    );
    if (entry != null && mounted) {
      final added = await _prefs.addPassageToPack(entry);
      if (!mounted) return;
      setState(() {});
      widget.onSettingsChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added
                ? 'Added ${entry.reference} to My Verse Pack!'
                : '${entry.reference} is already in My Verse Pack.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openCreateBundle() async {
    final bundle = await CreateCustomBundleSheet.show(
      context,
      version: widget.selectedVersion,
    );
    if (bundle != null && mounted) {
      await _prefs.addCustomBundle(bundle);
      if (!mounted) return;
      setState(() {});
      widget.onSettingsChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Created "${bundle.title}" (${bundle.passages.length} passages)!'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _openBundleDetail(VerseBundle bundle) {
    final isAdded = _prefs.activeBundleIds.contains(bundle.id);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => VerseBundleDetailSheet(
        bundle: bundle,
        version: widget.selectedVersion,
        isAdded: isAdded,
        onToggleAdded: () async {
          await _prefs.toggleBundleActive(bundle.id);
          if (mounted) setState(() {});
          widget.onSettingsChanged();
        },
        onPracticeBundle: () async {
          if (!_prefs.activeBundleIds.contains(bundle.id)) {
            await _prefs.toggleBundleActive(bundle.id);
          }
          await _prefs.updateSettings(
            _prefs.settings.copyWith(
              activeSource: GameVerseSource.activeBundles,
              selectedBundleId: bundle.id,
            ),
          );
          if (mounted) {
            widget.onSettingsChanged();
            Navigator.of(context).pop();
          }
        },
        onBundleUpdated: () {
          if (mounted) setState(() {});
          widget.onSettingsChanged();
        },
        onDeleteCustom: bundle.isCustom
            ? () async {
                await _prefs.deleteCustomBundle(bundle.id);
                if (mounted) setState(() {});
                widget.onSettingsChanged();
              }
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.86,
      child: Column(
        children: [
          // Drag handle
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 4),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: cs.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, color: cs.primary, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Bible Game Hub',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),

          // 4-Tab Bar
          TabBar(
            controller: _tabController,
            isScrollable: false,
            labelColor: cs.primary,
            unselectedLabelColor: cs.onSurfaceVariant,
            indicatorColor: cs.primary,
            labelStyle:
                const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
            tabs: const [
              Tab(icon: Icon(Icons.settings_rounded, size: 18), text: 'Settings'),
              Tab(icon: Icon(Icons.bookmark_rounded, size: 18), text: 'My Pack'),
              Tab(icon: Icon(Icons.collections_bookmark_rounded, size: 18), text: 'Bundles'),
              Tab(icon: Icon(Icons.emoji_events_rounded, size: 18), text: 'Badges'),
            ],
          ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildPracticeSettingsTab(cs),
                _buildMyVersePackTab(cs),
                _buildBundlesTab(cs),
                _buildAchievementsTab(cs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Practice Settings
  // ---------------------------------------------------------------------------
  Widget _buildPracticeSettingsTab(ColorScheme cs) {
    final s = _prefs.settings;
    final packCount = _prefs.myVersePack.length;
    final bundleCount = _prefs.activeBundles.length;
    const durations = [10, 15, 20, 30];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Meditation Preview Section
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: s.meditationEnabled
                  ? cs.primary.withValues(alpha: 0.5)
                  : cs.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  Icons.self_improvement_rounded,
                  color: cs.primary,
                ),
                title: const Text(
                  'Meditation Preview',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'View and meditate on each verse with a countdown before Voice or Fill Gaps begins.',
                  style: TextStyle(fontSize: 12),
                ),
                value: s.meditationEnabled,
                onChanged: (val) =>
                    _updateSettings(s.copyWith(meditationEnabled: val)),
              ),
              if (s.meditationEnabled) ...[
                const SizedBox(height: 8),
                Text(
                  'Countdown Duration',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: durations.map((sec) {
                    final selected = s.meditationSeconds == sec;
                    return ChoiceChip(
                      label: Text('${sec}s'),
                      selected: selected,
                      selectedColor: cs.primary,
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: selected ? cs.onPrimary : cs.onSurface,
                      ),
                      onSelected: (_) =>
                          _updateSettings(s.copyWith(meditationSeconds: sec)),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Fill-in-the-Gap Difficulty Section (15% - 100% words hidden)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.edit_note_rounded, color: cs.primary, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Fill Gaps Difficulty',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      s.fillGapDifficultyLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Choose how many words are hidden (15% gentle practice up to 100% full-verse typing).',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              Slider(
                value: s.fillGapHiddenPercent.toDouble().clamp(15, 100),
                min: 15,
                max: 100,
                divisions: 17, // 5% steps from 15% to 100%
                label: '${s.fillGapHiddenPercent}%',
                activeColor: cs.primary,
                onChanged: (val) => _updateSettings(
                  s.copyWith(fillGapHiddenPercent: val.round()),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  (15, '15% Easy'),
                  (30, '30% Standard'),
                  (60, '60% Hard'),
                  (100, '100% Master'),
                ].map((preset) {
                  final selected = s.fillGapHiddenPercent == preset.$1;
                  return ChoiceChip(
                    label: Text(preset.$2),
                    selected: selected,
                    selectedColor: cs.primary,
                    visualDensity: VisualDensity.compact,
                    labelStyle: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: selected ? cs.onPrimary : cs.onSurface,
                    ),
                    onSelected: (_) => _updateSettings(
                      s.copyWith(fillGapHiddenPercent: preset.$1),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Active Verse Source Section
        Text(
          'ACTIVE VERSE SOURCE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: cs.primary,
          ),
        ),
        const SizedBox(height: 8),
        _SourceOptionTile(
          title: 'ALIVE Default Pool',
          subtitle: 'Curated Scripture verses across all difficulty levels',
          icon: Icons.auto_stories_rounded,
          selected: s.activeSource == GameVerseSource.defaultPool,
          onTap: () => _updateSettings(
            s.copyWith(
              activeSource: GameVerseSource.defaultPool,
              clearSelectedBundleId: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _SourceOptionTile(
          title: 'My Verse Pack ($packCount)',
          subtitle: packCount == 0
              ? 'Add church memory verses in the My Pack tab first'
              : 'Train exclusively on your personal selected passages',
          icon: Icons.bookmark_rounded,
          selected: s.activeSource == GameVerseSource.myVersePack,
          enabled: packCount > 0,
          onTap: () => _updateSettings(
            s.copyWith(
              activeSource: GameVerseSource.myVersePack,
              clearSelectedBundleId: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _SourceOptionTile(
          title: 'My Verse Bundles ($bundleCount)',
          subtitle: bundleCount == 0
              ? 'Add topical bundles (Faith, Prayer, Marriage...) in Bundles tab'
              : 'Practice passages from your active topical bundles',
          icon: Icons.collections_bookmark_rounded,
          selected: s.activeSource == GameVerseSource.activeBundles,
          enabled: bundleCount > 0,
          onTap: () => _updateSettings(
            s.copyWith(
              activeSource: GameVerseSource.activeBundles,
              clearSelectedBundleId: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _SourceOptionTile(
          title: 'Combined (My Pack + Bundles)',
          subtitle: 'Shuffle across both your custom verses and active bundles',
          icon: Icons.shuffle_rounded,
          selected: s.activeSource == GameVerseSource.combined,
          enabled: packCount > 0 || bundleCount > 0,
          onTap: () => _updateSettings(
            s.copyWith(
              activeSource: GameVerseSource.combined,
              clearSelectedBundleId: true,
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Offline + Cloud Sync info chip
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.tertiary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.tertiary.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.offline_pin_rounded, size: 18, color: cs.tertiary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '100% Offline-Ready — Your verse pack, bundles & badges work without internet and sync automatically to your ALIVE account when online.',
                  style: TextStyle(fontSize: 11.5, color: cs.onSurface),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: My Verse Pack
  // ---------------------------------------------------------------------------
  Widget _buildMyVersePackTab(ColorScheme cs) {
    final entries = _prefs.myVersePack.where((e) {
      if (_packSearch.trim().isEmpty) return true;
      return e.reference.toLowerCase().contains(_packSearch.toLowerCase());
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search my passages...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _packSearch = v),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _openAddPassage,
                style: ElevatedButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bookmark_add_outlined,
                            size: 48, color: cs.primary.withValues(alpha: 0.7)),
                        const SizedBox(height: 10),
                        Text(
                          'Build Your Personal Verse Pack',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Add church memory verses or favorite Scriptures from the offline Bible to meditate and practice.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5, color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: _openAddPassage,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                          ),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add First Passage'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  itemCount: entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (ctx, i) {
                    final entry = entries[i];
                    final statusColor =
                        entry.status == PassageMasteryStatus.mastered
                            ? cs.tertiary
                            : (entry.status == PassageMasteryStatus.practicing
                                ? cs.primary
                                : cs.secondary);

                    return Container(
                      decoration: BoxDecoration(
                        color:
                            cs.surfaceContainerHighest.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.5)),
                      ),
                      child: ListTile(
                        dense: true,
                        title: Text(
                          entry.reference,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          entry.practiceCount == 0
                              ? 'Not practiced yet'
                              : 'Practiced ${entry.practiceCount}x • Best ${entry.bestAccuracy}%',
                          style: TextStyle(
                              fontSize: 11.5, color: cs.onSurfaceVariant),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                entry.status.label,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            if (widget.onPracticePassageNow != null)
                              IconButton(
                                icon: Icon(Icons.play_circle_fill_rounded,
                                    color: cs.primary, size: 22),
                                tooltip: 'Practice now',
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.onPracticePassageNow!(entry);
                                },
                              ),
                            IconButton(
                              icon: Icon(Icons.delete_outline_rounded,
                                  color: cs.error, size: 19),
                              tooltip: 'Remove',
                              onPressed: () async {
                                await _prefs.removePassageFromPack(entry.id);
                                if (mounted) setState(() {});
                                widget.onSettingsChanged();
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Topical Verse Bundles
  // ---------------------------------------------------------------------------
  Widget _buildBundlesTab(ColorScheme cs) {
    final all = _prefs.allBundles.where((b) {
      final matchesCat = _selectedBundleCategory == 'All' ||
          b.category == _selectedBundleCategory;
      final q = _bundleSearch.trim().toLowerCase();
      final matchesQuery = q.isEmpty ||
          b.title.toLowerCase().contains(q) ||
          b.category.toLowerCase().contains(q) ||
          b.description.toLowerCase().contains(q);
      return matchesCat && matchesQuery;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search topical bundles...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _bundleSearch = v),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openCreateBundle,
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: CuratedVerseBundles.categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (ctx, i) {
              final cat = CuratedVerseBundles.categories[i];
              final selected = cat == _selectedBundleCategory;
              return ChoiceChip(
                label: Text(cat),
                selected: selected,
                selectedColor: cs.primary,
                labelStyle: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? cs.onPrimary : cs.onSurface,
                ),
                visualDensity: VisualDensity.compact,
                onSelected: (_) =>
                    setState(() => _selectedBundleCategory = cat),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: all.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final bundle = all[i];
              final isAdded = _prefs.activeBundleIds.contains(bundle.id);
              return InkWell(
                onTap: () => _openBundleDetail(bundle),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isAdded
                          ? cs.tertiary.withValues(alpha: 0.65)
                          : cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: (isAdded ? cs.tertiary : cs.primary)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          bundleIconForKey(bundle.iconKey),
                          color: isAdded ? cs.tertiary : cs.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    bundle.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                if (isAdded)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: cs.tertiary.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'Added',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: cs.tertiary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${bundle.category} • ${bundle.passages.length} passages${bundle.isCustom ? ' • Custom' : ''}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded,
                          color: cs.onSurfaceVariant),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 4: Game Achievements
  // ---------------------------------------------------------------------------
  Widget _buildAchievementsTab(ColorScheme cs) {
    final gameAchievements = AchievementService.instance
        .getAchievementsByCategory(AchievementCategory.game);
    final stats = _prefs.localStats;

    int countFor(Achievement a) =>
        AchievementService.instance.evaluateGameAchievementCount(a.id, stats);

    final unlockedCount =
        gameAchievements.where((a) => countFor(a) >= a.requiredCount).length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Summary Banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                cs.primary.withValues(alpha: 0.18),
                cs.tertiary.withValues(alpha: 0.12),
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Icon(Icons.emoji_events_rounded, color: cs.primary, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$unlockedCount / ${gameAchievements.length} Game Badges Unlocked',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${stats.versesCompleted} verses mastered • Best score: ${stats.highestScore} pts',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ...gameAchievements.map((a) {
          final current = countFor(a);
          final earned = current >= a.requiredCount;
          final pct = (current / a.requiredCount).clamp(0.0, 1.0);

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: earned
                    ? a.tier.color.withValues(alpha: 0.7)
                    : cs.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: earned
                        ? a.tier.color.withValues(alpha: 0.22)
                        : cs.surface,
                    border: Border.all(
                      color: earned ? a.tier.color : cs.outlineVariant,
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    earned ? Icons.workspace_premium_rounded : Icons.lock_outline_rounded,
                    color: earned ? a.tier.color : cs.onSurfaceVariant,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              a.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Text(
                            a.tier.displayName,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: a.tier.color,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        a.description,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: pct,
                          minHeight: 5,
                          backgroundColor:
                              cs.outlineVariant.withValues(alpha: 0.35),
                          valueColor: AlwaysStoppedAnimation(
                            earned ? cs.tertiary : cs.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${current > a.requiredCount ? a.requiredCount : current}/${a.requiredCount}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: earned ? cs.tertiary : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

class _SourceOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _SourceOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    this.enabled = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1.0 : 0.5,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? cs.primary.withValues(alpha: 0.14)
                : cs.surfaceContainerHighest.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: 0.5),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, color: selected ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: cs.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
