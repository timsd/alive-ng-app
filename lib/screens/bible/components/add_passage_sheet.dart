import 'package:flutter/material.dart';

import '../../../constants/bible_data.dart';
import '../../../models/bible_game_models.dart';
import '../../../services/offline_bible_service.dart';

/// Offline Bible passage picker allowing users to choose any single verse or
/// same-chapter verse range (e.g., Proverbs 3:5-6) with live text preview.
class AddPassageSheet extends StatefulWidget {
  final String initialVersion;
  final String submitLabel;

  const AddPassageSheet({
    super.key,
    this.initialVersion = 'KJV',
    this.submitLabel = 'Add to My Verse Pack',
  });

  static Future<VersePackEntry?> show(
    BuildContext context, {
    String initialVersion = 'KJV',
    String submitLabel = 'Add to My Verse Pack',
  }) {
    return showModalBottomSheet<VersePackEntry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => AddPassageSheet(
        initialVersion: initialVersion,
        submitLabel: submitLabel,
      ),
    );
  }

  @override
  State<AddPassageSheet> createState() => _AddPassageSheetState();
}

class _AddPassageSheetState extends State<AddPassageSheet> {
  static const List<String> _versions = ['KJV', 'NKJV', 'NIV'];

  String _selectedBook = 'John';
  int _selectedChapter = 3;
  int _startVerse = 16;
  int _endVerse = 16;
  late String _selectedVersion;

  int _maxVerseInChapter = 36;
  String _previewText = '';
  bool _loadingPreview = true;

  @override
  void initState() {
    super.initState();
    _selectedVersion =
        _versions.contains(widget.initialVersion) ? widget.initialVersion : 'KJV';
    _loadChapterAndPreview();
  }

  Future<void> _loadChapterAndPreview() async {
    setState(() => _loadingPreview = true);
    try {
      final chapter = await OfflineBibleService().getBibleChapter(
        book: _selectedBook,
        chapter: _selectedChapter,
        version: _selectedVersion,
        language: 'en',
        prefetch: false,
      );
      if (!mounted) return;
      if (chapter != null && chapter.verses.isNotEmpty) {
        final maxV = chapter.verses
            .map((v) => v.number)
            .reduce((a, b) => a > b ? a : b);
        _maxVerseInChapter = maxV;
        if (_startVerse > maxV) _startVerse = 1;
        if (_endVerse < _startVerse) _endVerse = _startVerse;
        if (_endVerse > maxV) _endVerse = maxV;

        final selected = chapter.verses
            .where((v) => v.number >= _startVerse && v.number <= _endVerse)
            .toList()
          ..sort((a, b) => a.number.compareTo(b.number));

        setState(() {
          _previewText = selected
              .map((v) => '${v.number} ${v.text.trim()}')
              .join(' ');
          _loadingPreview = false;
        });
      } else {
        setState(() {
          _previewText = 'Preview unavailable offline for this chapter.';
          _loadingPreview = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _previewText = 'Could not load verse preview.';
          _loadingPreview = false;
        });
      }
    }
  }

  Future<void> _pickBook() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BookPickerSheet(currentBook: _selectedBook),
    );
    if (chosen != null && chosen != _selectedBook) {
      setState(() {
        _selectedBook = chosen;
        _selectedChapter = 1;
        _startVerse = 1;
        _endVerse = 1;
      });
      await _loadChapterAndPreview();
    }
  }

  Future<void> _pickNumber({
    required String title,
    required int maxVal,
    required int currentVal,
    int minVal = 1,
    required ValueChanged<int> onPicked,
  }) async {
    final cs = Theme.of(context).colorScheme;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: maxVal - minVal + 1,
                  itemBuilder: (ctx, idx) {
                    final numVal = minVal + idx;
                    final isSelected = numVal == currentVal;
                    return InkWell(
                      onTap: () => Navigator.of(ctx).pop(numVal),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? cs.primary
                              : cs.surfaceContainerHighest.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$numVal',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isSelected ? cs.onPrimary : cs.onSurface,
                          ),
                        ),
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
    if (picked != null) {
      onPicked(picked);
      await _loadChapterAndPreview();
    }
  }

  void _submit() {
    final entry = VersePackEntry(
      id: 'vp_${DateTime.now().millisecondsSinceEpoch}_${_selectedBook.toLowerCase().replaceAll(' ', '_')}_${_selectedChapter}_${_startVerse}_$_endVerse',
      book: _selectedBook,
      chapter: _selectedChapter,
      startVerse: _startVerse,
      endVerse: _endVerse,
      addedAt: DateTime.now().toUtc(),
    );
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final totalChapters = BibleData.bibleBooks[_selectedBook] ?? 1;
    final rangeCount = _endVerse - _startVerse + 1;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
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
                      'Add Passage',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedVersion,
                      isDense: true,
                      style: TextStyle(
                        color: cs.primary,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                      items: _versions
                          .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedVersion = v);
                          _loadChapterAndPreview();
                        }
                      },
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
                    Text(
                      'Selected Range',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 10),

                    // Book + Chapter Row
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _PickerPill(
                            label: 'Book',
                            value: _selectedBook,
                            onTap: _pickBook,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _PickerPill(
                            label: 'Chapter',
                            value: 'Ch. $_selectedChapter',
                            onTap: () => _pickNumber(
                              title: '$_selectedBook — Choose Chapter',
                              maxVal: totalChapters,
                              currentVal: _selectedChapter,
                              onPicked: (ch) {
                                setState(() {
                                  _selectedChapter = ch;
                                  _startVerse = 1;
                                  _endVerse = 1;
                                });
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // From Verse -> To Verse Row
                    Row(
                      children: [
                        Expanded(
                          child: _PickerPill(
                            label: 'From Verse',
                            value: '$_selectedBook $_selectedChapter:$_startVerse',
                            highlighted: true,
                            onTap: () => _pickNumber(
                              title: 'Start Verse',
                              maxVal: _maxVerseInChapter,
                              currentVal: _startVerse,
                              onPicked: (v) {
                                setState(() {
                                  _startVerse = v;
                                  if (_endVerse < v) _endVerse = v;
                                });
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _PickerPill(
                            label: 'To Verse',
                            value: '$_selectedBook $_selectedChapter:$_endVerse',
                            onTap: () => _pickNumber(
                              title: 'End Verse',
                              minVal: _startVerse,
                              maxVal: _maxVerseInChapter,
                              currentVal: _endVerse,
                              onPicked: (v) => setState(() => _endVerse = v),
                            ),
                          ),
                        ),
                      ],
                    ),

                    if (rangeCount > 4) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded,
                                size: 16, color: cs.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tip: 1–3 verses work best for Voice Recitation and Fill Gaps.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),
                    Text(
                      'Selected Verse Preview ($_selectedVersion)',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      child: _loadingPreview
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : Text(
                              _previewText,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyLarge
                                  ?.copyWith(height: 1.6),
                            ),
                    ),
                  ],
                ),
              ),
            ),

            // Bottom Submit Button
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: _loadingPreview ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(
                    widget.submitLabel,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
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

class _PickerPill extends StatelessWidget {
  final String label;
  final String value;
  final bool highlighted;
  final VoidCallback onTap;

  const _PickerPill({
    required this.label,
    required this.value,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: highlighted
                ? cs.primary
                : cs.outlineVariant.withValues(alpha: 0.65),
            width: highlighted ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: cs.primary),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BookPickerSheet extends StatefulWidget {
  final String currentBook;
  const _BookPickerSheet({required this.currentBook});

  @override
  State<_BookPickerSheet> createState() => _BookPickerSheetState();
}

class _BookPickerSheetState extends State<_BookPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = BibleData.allBooks
        .where((b) => b.toLowerCase().contains(_query.toLowerCase().trim()))
        .toList();

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: TextField(
              autofocus: false,
              decoration: InputDecoration(
                hintText: 'Search 66 Bible books...',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: ListView.separated(
              itemCount: filtered.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
              itemBuilder: (ctx, i) {
                final book = filtered[i];
                final chapters = BibleData.bibleBooks[book] ?? 1;
                final selected = book == widget.currentBook;
                return ListTile(
                  dense: true,
                  title: Text(
                    book,
                    style: TextStyle(
                      fontWeight:
                          selected ? FontWeight.bold : FontWeight.w500,
                      color: selected ? cs.primary : cs.onSurface,
                    ),
                  ),
                  trailing: Text(
                    '$chapters ch',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  onTap: () => Navigator.of(ctx).pop(book),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
