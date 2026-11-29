import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/bible_game_models.dart';
import '../../../utils/reference_puzzle_helper.dart';

enum ReferenceInputStyle {
  arrangeTiles,
  typeReference,
}

/// Interactive Reference Challenge stage supporting both:
/// - **Arrange Reference** (tap Book + Chapter + Verse tiles into the answer slot)
/// - **Read & Type Reference** (read the verse and type its exact reference)
///
/// Follows ALIVE Nigeria's theme and integrates with the 3-attempt unlock &
/// `-2 pts` Reference Analysis reveal flow.
class ReferenceGameStage extends StatefulWidget {
  final String reference;
  final String version;
  final String verseText;
  final int attemptCount;
  final bool showRevealAnalysis;
  final VerseAnalysisResult? lastAnalysis;
  final VoidCallback? onSpeak;
  final void Function(bool isCorrect, VerseAnalysisResult analysis) onSubmit;
  final VoidCallback onRequestReveal;
  final VoidCallback onNextVerse;

  const ReferenceGameStage({
    super.key,
    required this.reference,
    required this.version,
    required this.verseText,
    required this.attemptCount,
    required this.showRevealAnalysis,
    this.lastAnalysis,
    this.onSpeak,
    required this.onSubmit,
    required this.onRequestReveal,
    required this.onNextVerse,
  });

  @override
  State<ReferenceGameStage> createState() => _ReferenceGameStageState();
}

class _ReferenceGameStageState extends State<ReferenceGameStage> {
  ReferenceInputStyle _style = ReferenceInputStyle.arrangeTiles;
  late ReferencePuzzleTiles _puzzle;

  String? _selectedBook;
  final List<int> _selectedNumbers = [];
  final TextEditingController _typeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initPuzzle();
  }

  @override
  void didUpdateWidget(covariant ReferenceGameStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reference != widget.reference) {
      _initPuzzle();
    }
  }

  void _initPuzzle() {
    _puzzle = ReferencePuzzleHelper.generateTiles(widget.reference);
    _selectedBook = null;
    _selectedNumbers.clear();
    _typeController.clear();
  }

  @override
  void dispose() {
    _typeController.dispose();
    super.dispose();
  }

  int get _requiredNumbers => _puzzle.target.isRange ? 3 : 2;

  bool get _canSubmit {
    if (_style == ReferenceInputStyle.arrangeTiles) {
      return _selectedBook != null &&
          _selectedNumbers.length == _requiredNumbers;
    }
    return _typeController.text.trim().isNotEmpty;
  }

  void _handleCheck() {
    if (!_canSubmit) return;
    final res = _style == ReferenceInputStyle.arrangeTiles
        ? ReferencePuzzleHelper.evaluate(
            targetReference: widget.reference,
            selectedBook: _selectedBook,
            selectedNumbers: List<int>.from(_selectedNumbers),
          )
        : ReferencePuzzleHelper.evaluate(
            targetReference: widget.reference,
            typedInput: _typeController.text,
          );

    widget.onSubmit(res.isCorrect, res.analysis);

    if (!res.isCorrect && mounted) {
      // Clear wrong arrangement/input for clean next attempt
      setState(() {
        _selectedBook = null;
        _selectedNumbers.clear();
        _typeController.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (widget.showRevealAnalysis) {
      return _buildReferenceAnalysisCard(cs, isDark);
    }

    final canReveal = widget.attemptCount >= 3;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.65),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? cs.shadow.withValues(alpha: 0.28)
                : cs.shadow.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header + Sub-mode toggle (Arrange Tiles | Type Reference)
          Row(
            children: [
              Icon(Icons.menu_book_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _style == ReferenceInputStyle.arrangeTiles
                      ? 'Arrange Reference'
                      : 'Read & Type Reference',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  widget.version,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.primary,
                  ),
                ),
              ),
              if (widget.onSpeak != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: widget.onSpeak,
                  icon: const Icon(Icons.volume_up_rounded, size: 19),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Listen to verse',
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),

          // Compact Sub-Mode Switcher
          Container(
            height: 34,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SubModePill(
                    label: 'Arrange Tiles',
                    icon: Icons.grid_view_rounded,
                    selected: _style == ReferenceInputStyle.arrangeTiles,
                    onTap: () => setState(
                      () => _style = ReferenceInputStyle.arrangeTiles,
                    ),
                  ),
                ),
                Expanded(
                  child: _SubModePill(
                    label: 'Type Reference',
                    icon: Icons.keyboard_rounded,
                    selected: _style == ReferenceInputStyle.typeReference,
                    onTap: () => setState(
                      () => _style = ReferenceInputStyle.typeReference,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Scripture Verse Card (reference hidden!)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Text(
              widget.verseText,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    height: 1.55,
                    color: cs.onSurface,
                  ),
            ),
          ),
          const SizedBox(height: 14),

          if (_style == ReferenceInputStyle.arrangeTiles)
            _buildArrangeTilesSection(cs)
          else
            _buildTypeReferenceSection(cs),

          const SizedBox(height: 12),

          // Check Reference CTA
          SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _canSubmit ? _handleCheck : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.check_rounded, size: 19),
              label: const Text(
                'Check Reference',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
          ),
          const SizedBox(height: 6),

          // 3-Attempt Reveal Unlock
          Center(
            child: TextButton.icon(
              onPressed: canReveal ? widget.onRequestReveal : null,
              icon: Icon(
                canReveal ? Icons.auto_awesome : Icons.lock_outline_rounded,
                size: 15,
                color: canReveal ? cs.tertiary : cs.onSurfaceVariant,
              ),
              label: Text(
                canReveal
                    ? 'Reveal Reference & Analysis (-2 pts)'
                    : 'Reveal unlocks after ${3 - widget.attemptCount} attempt(s)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: canReveal ? FontWeight.bold : FontWeight.normal,
                  color: canReveal ? cs.tertiary : cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArrangeTilesSection(ColorScheme cs) {
    final availableBooks =
        _puzzle.bookTiles.where((b) => b != _selectedBook).toList();
    final remainingNumbers = List<int>.from(_puzzle.numberTiles);
    for (final picked in _selectedNumbers) {
      remainingNumbers.remove(picked);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Your Answer',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _selectedBook != null
                  ? cs.primary.withValues(alpha: 0.7)
                  : cs.outlineVariant.withValues(alpha: 0.6),
              width: _selectedBook != null ? 1.5 : 1,
            ),
          ),
          child: (_selectedBook == null && _selectedNumbers.isEmpty)
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Tap a book tile, then chapter & verse...',
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_selectedBook != null)
                      _SelectedTileChip(
                        label: _selectedBook!,
                        onTap: () => setState(() => _selectedBook = null),
                      ),
                    for (int i = 0; i < _selectedNumbers.length; i++) ...[
                      if (i == 1)
                        Text(
                          ':',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                            color: cs.primary,
                          ),
                        ),
                      if (i == 2)
                        Text(
                          '-',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                            color: cs.primary,
                          ),
                        ),
                      _SelectedTileChip(
                        label: '${_selectedNumbers[i]}',
                        onTap: () => setState(() => _selectedNumbers.removeAt(i)),
                      ),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 12),

        Text(
          'Available Tiles',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left column: Book tiles
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: availableBooks.map((book) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: OutlinedButton(
                        onPressed: () => setState(() => _selectedBook = book),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          book,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              Container(
                width: 1,
                height: 130,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
              // Right column: Number tiles (2 per row)
              Expanded(
                flex: 5,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: remainingNumbers.map((numVal) {
                    final canAddNum = _selectedNumbers.length < _requiredNumbers;
                    return SizedBox(
                      width: 58,
                      height: 40,
                      child: OutlinedButton(
                        onPressed: canAddNum
                            ? () => setState(() => _selectedNumbers.add(numVal))
                            : null,
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          '$numVal',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTypeReferenceSection(ColorScheme cs) {
    return TextField(
      controller: _typeController,
      textInputAction: TextInputAction.done,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _handleCheck(),
      decoration: InputDecoration(
        hintText: 'Type Reference (e.g., John 3:16)',
        prefixIcon: Icon(Icons.edit_rounded, size: 19, color: cs.primary),
        filled: true,
        fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: cs.primary, width: 1.8),
        ),
      ),
    );
  }

  Widget _buildReferenceAnalysisCard(ColorScheme cs, bool isDark) {
    final analysis = widget.lastAnalysis ??
        ReferencePuzzleHelper.evaluate(
          targetReference: widget.reference,
          typedInput: '',
        ).analysis;
    final accurateColor =
        isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    final missedColor =
        isDark ? const Color(0xFFFACC15) : const Color(0xFFB45309);
    final extraColor = cs.error;
    final ringColor = analysis.accuracyPercent >= 85
        ? accurateColor
        : (analysis.accuracyPercent >= 50 ? missedColor : extraColor);
    final totalParts = _puzzle.target.isRange ? 4 : 3;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ringColor.withValues(alpha: 0.5), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: SizedBox(
              width: 108,
              height: 108,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(108, 108),
                    painter: _RefRingPainter(
                      progress: analysis.accuracyPercent / 100.0,
                      trackColor: cs.outlineVariant.withValues(alpha: 0.3),
                      activeColor: ringColor,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${analysis.accuracyPercent}%',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: ringColor,
                        ),
                      ),
                      Text(
                        'ACCURACY',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            analysis.encouragementLabel,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: ringColor,
                ),
          ),
          const SizedBox(height: 12),

          // Reference Analysis Box
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.manage_search_rounded,
                        size: 16, color: cs.primary),
                    const SizedBox(width: 6),
                    const Text(
                      'Reference Analysis',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                RichText(
                  text: TextSpan(
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                    children: analysis.tokens.map((t) {
                      switch (t.kind) {
                        case WordDiffKind.accurate:
                          return TextSpan(
                            text: '${t.word} ',
                            style: TextStyle(color: accurateColor),
                          );
                        case WordDiffKind.missed:
                          return TextSpan(
                            text: '${t.word} ',
                            style: TextStyle(color: missedColor),
                          );
                        case WordDiffKind.extra:
                          return TextSpan(
                            text: '${t.word} ',
                            style: TextStyle(
                              color: extraColor,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: extraColor,
                              decorationThickness: 2,
                            ),
                          );
                      }
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _DotLabel(color: accurateColor, label: 'Correct'),
                    const SizedBox(width: 14),
                    _DotLabel(color: missedColor, label: 'Missing'),
                    const SizedBox(width: 14),
                    _DotLabel(color: extraColor, label: 'Extra'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Performance Insights Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _InsightMetric(
                  value: '${analysis.accuracyPercent}%',
                  label: 'Accuracy',
                  color: ringColor,
                ),
                _InsightMetric(
                  value: '$totalParts',
                  label: 'Parts',
                  color: cs.primary,
                ),
                _InsightMetric(
                  value: '${analysis.accurateCount}',
                  label: 'Correct',
                  color: accurateColor,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          SizedBox(
            height: 46,
            child: ElevatedButton.icon(
              onPressed: widget.onNextVerse,
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text(
                'Continue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubModePill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _SubModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? cs.primary.withValues(alpha: 0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: selected ? Border.all(color: cs.primary, width: 1.2) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? cs.primary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedTileChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SelectedTileChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.primary, width: 1.5),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
            fontSize: 14,
          ),
        ),
      ),
    );
  }
}

class _DotLabel extends StatelessWidget {
  final Color color;
  final String label;
  const _DotLabel({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _InsightMetric extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  const _InsightMetric({
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w900,
            color: color,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _RefRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color activeColor;

  const _RefRingPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 9.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - stroke) / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RefRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.activeColor != activeColor;
}
