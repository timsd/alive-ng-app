import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Optional Meditation Preview phase shown before Voice Recitation or
/// Fill-in-the-Gap practice. Displays the full verse with a circular countdown
/// ring, TTS listen button, pause/+10s controls, and Skip Meditation.
class MeditationPreviewCard extends StatefulWidget {
  final String reference;
  final String version;
  final String verseText;
  final int durationSeconds;
  final String nextModeLabel; // e.g., "Voice Recitation" or "Fill Gaps"
  final bool isPaused;
  final VoidCallback onComplete;
  final VoidCallback? onSpeak;

  const MeditationPreviewCard({
    super.key,
    required this.reference,
    required this.version,
    required this.verseText,
    required this.durationSeconds,
    required this.nextModeLabel,
    this.isPaused = false,
    required this.onComplete,
    this.onSpeak,
  });

  @override
  State<MeditationPreviewCard> createState() => _MeditationPreviewCardState();
}

class _MeditationPreviewCardState extends State<MeditationPreviewCard> {
  static const int _tickMs = 100;
  Timer? _timer;
  late int _totalMs;
  late int _remainingMs;
  bool _userPaused = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _resetTimer();
  }

  @override
  void didUpdateWidget(covariant MeditationPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reference != widget.reference ||
        oldWidget.version != widget.version ||
        oldWidget.durationSeconds != widget.durationSeconds) {
      _resetTimer();
    }
  }

  void _resetTimer() {
    _timer?.cancel();
    _totalMs = math.max(3, widget.durationSeconds) * 1000;
    _remainingMs = _totalMs;
    _userPaused = false;
    _completed = false;
    _timer = Timer.periodic(const Duration(milliseconds: _tickMs), (_) {
      if (!mounted || _completed) return;
      if (widget.isPaused || _userPaused) return;
      setState(() {
        _remainingMs = math.max(0, _remainingMs - _tickMs);
      });
      if (_remainingMs <= 0) {
        _finish();
      }
    });
  }

  void _finish() {
    if (_completed) return;
    _completed = true;
    _timer?.cancel();
    widget.onComplete();
  }

  void _addTenSeconds() {
    setState(() {
      _remainingMs += 10000;
      if (_remainingMs > _totalMs) {
        _totalMs = _remainingMs;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final progress = _totalMs > 0 ? (_remainingMs / _totalMs).clamp(0.0, 1.0) : 0.0;
    final secondsLeft = (_remainingMs / 1000).ceil();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Meditation Header with Circular Countdown Ring
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: isDark ? 0.55 : 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: cs.primary.withValues(alpha: 0.35),
              width: 1.2,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.self_improvement_rounded,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'MEDITATE ON THE WORD',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: cs.primary,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _userPaused
                          ? 'Paused — resume when ready for ${widget.nextModeLabel}.'
                          : 'Read carefully before ${widget.nextModeLabel} begins.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            height: 1.35,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Circular countdown ring
              SizedBox(
                width: 54,
                height: 54,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(54, 54),
                      painter: _CountdownRingPainter(
                        progress: progress,
                        trackColor: cs.outlineVariant.withValues(alpha: 0.35),
                        activeColor: secondsLeft <= 3 ? cs.tertiary : cs.primary,
                        strokeWidth: 4.5,
                      ),
                    ),
                    Text(
                      '${secondsLeft}s',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Main Scripture Meditation Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.65),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? cs.shadow.withValues(alpha: 0.32)
                    : cs.shadow.withValues(alpha: 0.06),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.reference,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.tertiary,
                          ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: cs.primary.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      widget.version,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  if (widget.onSpeak != null) ...[
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      onPressed: widget.onSpeak,
                      icon: const Icon(Icons.volume_up_rounded, size: 19),
                      tooltip: 'Listen while meditating',
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Divider(
                      color: cs.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.primary.withValues(alpha: 0.14),
                      ),
                      child: Icon(
                        Icons.wb_sunny_rounded,
                        size: 16,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Divider(
                      color: cs.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                widget.verseText,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      height: 1.65,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
              ),
              const SizedBox(height: 16),
              // Pause / +10s micro-controls
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _userPaused = !_userPaused),
                    icon: Icon(
                      _userPaused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      size: 16,
                    ),
                    label: Text(_userPaused ? 'Resume' : 'Pause'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _addTenSeconds,
                    icon: const Icon(Icons.more_time_rounded, size: 16),
                    label: const Text('+10s'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Skip Meditation CTA
        Center(
          child: TextButton.icon(
            onPressed: _finish,
            icon: Icon(
              Icons.skip_next_rounded,
              size: 18,
              color: cs.primary,
            ),
            label: Text(
              'Skip Meditation → Start ${widget.nextModeLabel}',
              style: TextStyle(
                color: cs.primary,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.underline,
                decorationColor: cs.primary.withValues(alpha: 0.6),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color activeColor;
  final double strokeWidth;

  const _CountdownRingPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor;
  }
}
