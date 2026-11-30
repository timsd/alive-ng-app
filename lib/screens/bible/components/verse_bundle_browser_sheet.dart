import 'package:flutter/material.dart';

import '../../../constants/curated_verse_bundles.dart';
import '../../../l10n/localized_content_catalog.dart';
import '../../../models/bible_game_models.dart';
import '../../../services/bible_game_preferences_service.dart';
import 'add_passage_sheet.dart';

/// Maps bundle `iconKey` strings to Material icons.
IconData bundleIconForKey(String key) {
  switch (key) {
    case 'auto_awesome':
      return Icons.auto_awesome_rounded;
    case 'menu_book':
      return Icons.menu_book_rounded;
    case 'volunteer_activism':
      return Icons.volunteer_activism_rounded;
    case 'favorite':
      return Icons.favorite_rounded;
    case 'card_giftcard':
      return Icons.card_giftcard_rounded;
    case 'spa':
      return Icons.spa_rounded;
    case 'lightbulb':
      return Icons.lightbulb_rounded;
    case 'wb_sunny':
      return Icons.wb_sunny_rounded;
    case 'public':
      return Icons.public_rounded;
    case 'park':
      return Icons.park_rounded;
    case 'landscape':
      return Icons.landscape_rounded;
    case 'emoji_events':
      return Icons.emoji_events_rounded;
    case 'shield':
      return Icons.shield_rounded;
    case 'local_florist':
      return Icons.local_florist_rounded;
    case 'family_restroom':
      return Icons.family_restroom_rounded;
    case 'verified':
      return Icons.verified_rounded;
    default:
      return Icons.collections_bookmark_rounded;
  }
}

/// Detail preview sheet for a curated or custom [VerseBundle], showing
/// expandable passages resolved offline in the user's selected translation
/// and letting users add more passages directly into any bundle.
class VerseBundleDetailSheet extends StatefulWidget {
  final VerseBundle bundle;
  final String version;
  final bool isAdded;
  final VoidCallback onToggleAdded;
  final VoidCallback onPracticeBundle;
  final VoidCallback? onDeleteCustom;
  final VoidCallback? onBundleUpdated;

  const VerseBundleDetailSheet({
    super.key,
    required this.bundle,
    required this.version,
    required this.isAdded,
    required this.onToggleAdded,
    required this.onPracticeBundle,
    this.onDeleteCustom,
    this.onBundleUpdated,
  });

  @override
  State<VerseBundleDetailSheet> createState() => _VerseBundleDetailSheetState();
}

class _VerseBundleDetailSheetState extends State<VerseBundleDetailSheet> {
  final Map<String, String> _loadedTexts = {};
  final _prefs = BibleGamePreferencesService.instance;
  int? _expandedIndex = 0;

  VerseBundle get _liveBundle => _prefs.allBundles
      .where((b) => b.id == widget.bundle.id)
      .firstOrNull ??
      widget.bundle;

  Set<String> get _removableIds {
    if (_liveBundle.isCustom) {
      return _liveBundle.passages.map((p) => p.id).toSet();
    }
    return _prefs.extraPassagesForBundle(_liveBundle.id).map((p) => p.id).toSet();
  }

  @override
  void initState() {
    super.initState();
    if (_liveBundle.passages.isNotEmpty) {
      _loadPassageText(_liveBundle.passages.first);
    }
  }

  Future<void> _addPassageToThisBundle() async {
    final entry = await AddPassageSheet.show(
      context,
      initialVersion: widget.version,
      submitLabel: 'Add to "${_liveBundle.title}"',
    );
    if (entry != null && mounted) {
      final added = await _prefs.addPassageToBundle(_liveBundle.id, entry);
      if (!mounted) return;
      setState(() {});
      widget.onBundleUpdated?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added
                ? 'Added ${entry.reference} to ${_liveBundle.title}!'
                : '${entry.reference} is already in ${_liveBundle.title}.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _removePassage(VersePackEntry entry) async {
    await _prefs.removePassageFromBundle(_liveBundle.id, entry.id);
    if (!mounted) return;
    setState(() {});
    widget.onBundleUpdated?.call();
  }

  Future<void> _loadPassageText(VersePackEntry entry) async {
    if (_loadedTexts.containsKey(entry.id)) return;
    final text = await _prefs.resolvePassageText(
      book: entry.book,
      chapter: entry.chapter,
      startVerse: entry.startVerse,
      endVerse: entry.endVerse,
      version: widget.version,
    );
    if (mounted) {
      setState(() {
        _loadedTexts[entry.id] =
            text ?? 'Tap Practice to load this passage in ${widget.version}.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bundle = _liveBundle;
    final removable = _removableIds;
    final langCode = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final localizedBundle = LocalizedContentCatalog.bundleCopy(
      bundleId: bundle.id,
      fallbackTitle: bundle.title,
      fallbackDescription: bundle.description,
      languageCode: langCode,
    );
    final localizedCategory =
        LocalizedContentCatalog.bundleCategory(bundle.category, langCode);

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.84,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    bundleIconForKey(bundle.iconKey),
                    color: cs.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        localizedBundle.title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      Text(
                        '$localizedCategory • ${bundle.passages.length} passages',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _addPassageToThisBundle,
                  icon: Icon(Icons.add_circle_outline_rounded, color: cs.primary),
                  tooltip: 'Add passage to this bundle',
                ),
                if (bundle.isCustom && widget.onDeleteCustom != null)
                  IconButton(
                    onPressed: () {
                      widget.onDeleteCustom!();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                    tooltip: 'Delete custom bundle',
                  ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (localizedBundle.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      localizedBundle.description,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _addPassageToThisBundle,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text(
                      'Add Verse',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.45)),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              itemCount: bundle.passages.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.3),
              ),
              itemBuilder: (ctx, i) {
                final entry = bundle.passages[i];
                final isExpanded = _expandedIndex == i;
                final loaded = _loadedTexts[entry.id];
                final canRemove = removable.contains(entry.id);

                return InkWell(
                  onTap: () {
                    setState(() {
                      _expandedIndex = isExpanded ? null : i;
                    });
                    if (!isExpanded) {
                      _loadPassageText(entry);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: cs.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                entry.reference,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (canRemove && !bundle.isCustom)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: cs.tertiary.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Yours',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: cs.tertiary,
                                  ),
                                ),
                              ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                widget.version,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (canRemove)
                              IconButton(
                                onPressed: () => _removePassage(entry),
                                icon: Icon(Icons.close_rounded,
                                    size: 16, color: cs.error),
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Remove passage',
                              ),
                            const SizedBox(width: 2),
                            Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (isExpanded) ...[
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.only(left: 36),
                            child: loaded == null
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : Text(
                                    loaded,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          height: 1.5,
                                          color: cs.onSurface,
                                        ),
                                  ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      widget.onToggleAdded();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      widget.isAdded
                          ? Icons.check_circle_rounded
                          : Icons.add_rounded,
                    ),
                    label: Text(
                      widget.isAdded ? 'Added' : 'Add to My Bundles',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () {
                      widget.onPracticeBundle();
                      Navigator.of(context).pop();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text(
                      'Practice Now',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Modal sheet to create a custom user Verse Bundle (e.g., church memory verses).
class CreateCustomBundleSheet extends StatefulWidget {
  final String version;
  const CreateCustomBundleSheet({super.key, required this.version});

  static Future<VerseBundle?> show(BuildContext context,
      {required String version}) {
    return showModalBottomSheet<VerseBundle>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => CreateCustomBundleSheet(version: version),
    );
  }

  @override
  State<CreateCustomBundleSheet> createState() =>
      _CreateCustomBundleSheetState();
}

class _CreateCustomBundleSheetState extends State<CreateCustomBundleSheet> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  String _category = 'Faith';
  final List<VersePackEntry> _passages = [];

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _addPassage() async {
    final entry = await AddPassageSheet.show(
      context,
      initialVersion: widget.version,
      submitLabel: 'Add Passage to Bundle',
    );
    if (entry != null && mounted) {
      if (_passages.any((p) => p.canonicalKey == entry.canonicalKey)) return;
      setState(() => _passages.add(entry));
    }
  }

  void _save() {
    final title = _titleController.text.trim();
    if (title.isEmpty || _passages.isEmpty) return;
    final bundle = VerseBundle(
      id: 'custom_bundle_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      category: _category,
      description: _descController.text.trim().isEmpty
          ? 'Custom ALIVE memory verse bundle'
          : _descController.text.trim(),
      iconKey: 'bookmark',
      isCustom: true,
      passages: List.unmodifiable(_passages),
    );
    Navigator.of(context).pop(bundle);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canSave =
        _titleController.text.trim().isNotEmpty && _passages.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                  Expanded(
                    child: Text(
                      'Create Custom Bundle',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _titleController,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Bundle Name',
                        hintText: 'e.g., Church Memory Verses — Nov',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _descController,
                      decoration: const InputDecoration(
                        labelText: 'Short Note (Optional)',
                        hintText: 'e.g., Youth camp or cell group verses',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _category,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: CuratedVerseBundles.categories
                          .where((c) => c != 'All')
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _category = v);
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Passages (${_passages.length})',
                          style:
                              Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                        ),
                        TextButton.icon(
                          onPressed: _addPassage,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Add Passage'),
                        ),
                      ],
                    ),
                    if (_passages.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Tap "Add Passage" above to pick verses from the offline Bible.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      ..._passages.map(
                        (p) => Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            dense: true,
                            leading: Icon(Icons.menu_book_rounded,
                                size: 18, color: cs.tertiary),
                            title: Text(
                              p.reference,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            trailing: IconButton(
                              icon: Icon(Icons.close_rounded,
                                  size: 18, color: cs.error),
                              onPressed: () => setState(
                                () => _passages.removeWhere((e) => e.id == p.id),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: canSave ? _save : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                  ),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text(
                    'Save Custom Bundle',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
