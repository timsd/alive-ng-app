import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/bible_game_models.dart';

/// Displays a circular accuracy ring and color-coded word-by-word Verse
/// Analysis inside the Correction Flip (Voice) or Hint/Review (Fill Gaps).
class VerseAnalysisCard extends StatelessWidget {
  final VerseAnalysisResult analysis;
  final String reference;
  final bool compact;

  const VerseAnalysisCard({
    super.key,
    required this.analysis,
    required this.reference,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final accurateColor = isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    final missedColor = isDark ? const Color(0xFFFACC15) : const Color(0xFFB45309);
    final extraColor = cs.error;

    final ringColor = analysis.accuracyPercent >= 85
        ? accurateColor
        : (analysis.accuracyPercent >= 55 ? missedColor : extraColor);

    final ringSize = compact ? 74.0 : 96.0;

    return Container(
      padding: EdgeInsets.all(compact ? 12 : 14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: Ring + Summary
          Row(
            children: [
              SizedBox(
                width: ringSize,
                height: ringSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: Size(ringSize, ringSize),
                      painter: _AccuracyDonutPainter(
                        progress: analysis.accuracyPercent / 100.0,
                        trackColor: cs.outlineVariant.withValues(alpha: 0.3),
                        activeColor: ringColor,
                        strokeWidth: compact ? 7 : 9,
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${analysis.accuracyPercent}%',
                          style: TextStyle(
                            fontSize: compact ? 18 : 22,
                            fontWeight: FontWeight.w900,
                            color: ringColor,
                          ),
                        ),
                        Text(
                          'ACCURACY',
                          style: TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.manage_search_rounded,
                            size: 16, color: cs.primary),
                        const SizedBox(width: 5),
                        Text(
                          'Verse Analysis',
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: cs.onSurface,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      analysis.encouragementLabel,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: ringColor,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _LegendChip(
                          label: '${analysis.accurateCount} right',
                          color: accurateColor,
                        ),
                        _LegendChip(
                          label: '${analysis.missedCount} missed',
                          color: missedColor,
                        ),
                        if (analysis.extraCount > 0)
                          _LegendChip(
                            label: '${analysis.extraCount} extra',
                            color: extraColor,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(
            height: 1,
            color: cs.outlineVariant.withValues(alpha: 0.45),
          ),
          const SizedBox(height: 10),

          // Word-by-word annotated verse text
          RichText(
            text: TextSpan(
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    height: 1.65,
                  ),
              children: analysis.tokens.map((token) {
                switch (token.kind) {
                  case WordDiffKind.accurate:
                    return TextSpan(
                      text: '${token.word} ',
                      style: TextStyle(
                        color: accurateColor,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  case WordDiffKind.missed:
                    return TextSpan(
                      text: '${token.word} ',
                      style: TextStyle(
                        color: missedColor,
                        fontWeight: FontWeight.w800,
                        backgroundColor: missedColor.withValues(alpha: 0.14),
                      ),
                    );
                  case WordDiffKind.extra:
                    return TextSpan(
                      text: '${token.word} ',
                      style: TextStyle(
                        color: extraColor,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.lineThrough,
                        decorationColor: extraColor,
                        decorationThickness: 2,
                      ),
                    );
                }
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            reference,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: cs.tertiary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

class _LegendChip extends StatelessWidget {
  final String label;
  final Color color;

  const _LegendChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _AccuracyDonutPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color activeColor;
  final double strokeWidth;

  const _AccuracyDonutPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _AccuracyDonutPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor;
  }
}
