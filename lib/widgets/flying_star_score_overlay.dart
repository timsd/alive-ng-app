import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Animated flying-star burst that launches golden stars/sparks from the
/// center of the screen along staggered quadratic Bezier curves right into
/// the header score pill ([targetKey]), alongside a floating `+pts` delta.
class FlyingStarScoreOverlay extends StatefulWidget {
  final bool show;
  final int pointsEarned;
  final GlobalKey? targetKey;
  final VoidCallback? onComplete;

  const FlyingStarScoreOverlay({
    super.key,
    required this.show,
    required this.pointsEarned,
    this.targetKey,
    this.onComplete,
  });

  @override
  State<FlyingStarScoreOverlay> createState() => _FlyingStarScoreOverlayState();
}

class _FlyingStarScoreOverlayState extends State<FlyingStarScoreOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_StarFlightSpec> _stars;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    );

    final rng = math.Random(42);
    _stars = List.generate(11, (index) {
      final spreadAngle = (index / 11) * math.pi * 2;
      return _StarFlightSpec(
        delay: (index * 0.032).clamp(0.0, 0.32),
        burstOffset: Offset(
          math.cos(spreadAngle) * (42 + rng.nextDouble() * 44),
          math.sin(spreadAngle) * (36 + rng.nextDouble() * 34),
        ),
        curveBend: (index.isEven ? 1 : -1) * (28 + rng.nextDouble() * 52),
        size: 16.0 + (index % 3) * 5.0,
        isSparkle: index % 3 == 0,
        color: const [
          Color(0xFFFFD700),
          Color(0xFFFACC15),
          Color(0xFF69F0AE),
          Color(0xFFFFE082),
        ][index % 4],
      );
    });

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete?.call();
      }
    });

    if (widget.show) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void didUpdateWidget(covariant FlyingStarScoreOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.show && !oldWidget.show) {
      _controller.forward(from: 0.0);
    } else if (!widget.show && oldWidget.show) {
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Offset _resolveTargetPosition(Size size) {
    try {
      final ctx = widget.targetKey?.currentContext;
      if (ctx != null) {
        final box = ctx.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize) {
          final topLeft = box.localToGlobal(Offset.zero);
          return Offset(
            topLeft.dx + box.size.width * 0.5,
            topLeft.dy + box.size.height * 0.5,
          );
        }
      }
    } catch (_) {}
    // Fallback to upper-left score pill area
    return Offset(size.width * 0.22, 118);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.show) return const SizedBox.shrink();

    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            final origin = Offset(size.width * 0.5, size.height * 0.44);
            final target = _resolveTargetPosition(size);

            return AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;

                // Floating "+10 pts" pill near target
                final deltaOpacity = t < 0.25
                    ? (t / 0.25)
                    : (t > 0.78 ? ((1.0 - t) / 0.22).clamp(0.0, 1.0) : 1.0);
                final deltaDy = -26.0 * Curves.easeOut.transform(t);

                return Stack(
                  children: [
                    // Flying golden stars along Bezier paths
                    ..._stars.map((spec) {
                      final localT =
                          ((t - spec.delay) / (0.68)).clamp(0.0, 1.0);
                      if (localT <= 0.0 || localT >= 1.0) {
                        return const SizedBox.shrink();
                      }

                      // Phase 1 (0..0.28): pop outward from center
                      // Phase 2 (0.28..1.0): fly along curved arc to score pill
                      late Offset pos;
                      late double scale;
                      late double opacity;

                      if (localT < 0.28) {
                        final p = Curves.easeOutBack.transform(localT / 0.28);
                        pos = Offset.lerp(origin, origin + spec.burstOffset, p)!;
                        scale = 0.35 + 0.85 * p;
                        opacity = (localT / 0.14).clamp(0.0, 1.0);
                      } else {
                        final p = Curves.easeInCubic
                            .transform((localT - 0.28) / 0.72);
                        final start = origin + spec.burstOffset;
                        final control = Offset(
                          (start.dx + target.dx) * 0.5 + spec.curveBend,
                          math.min(start.dy, target.dy) - 40,
                        );
                        // Quadratic Bezier: (1-p)^2*P0 + 2(1-p)p*P1 + p^2*P2
                        final inv = 1.0 - p;
                        pos = Offset(
                          inv * inv * start.dx +
                              2 * inv * p * control.dx +
                              p * p * target.dx,
                          inv * inv * start.dy +
                              2 * inv * p * control.dy +
                              p * p * target.dy,
                        );
                        scale = 1.15 - 0.55 * p;
                        opacity = p > 0.82 ? ((1.0 - p) / 0.18) : 1.0;
                      }

                      return Positioned(
                        left: pos.dx - spec.size * 0.5,
                        top: pos.dy - spec.size * 0.5,
                        child: Opacity(
                          opacity: opacity.clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: scale.clamp(0.2, 1.4),
                            child: Transform.rotate(
                              angle: localT * math.pi * 1.5,
                              child: Icon(
                                spec.isSparkle
                                    ? Icons.auto_awesome
                                    : Icons.star_rounded,
                                size: spec.size,
                                color: spec.color,
                                shadows: const [
                                  Shadow(
                                    color: Color(0x99FFD700),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),

                    // Floating "+10 pts" badge near score counter
                    if (widget.pointsEarned > 0)
                      Positioned(
                        left: (target.dx - 34)
                            .clamp(12.0, math.max(12.0, size.width - 96.0)),
                        top: (target.dy - 12 + deltaDy)
                            .clamp(16.0, math.max(16.0, size.height - 48.0)),
                        child: Opacity(
                          opacity: deltaOpacity.clamp(0.0, 1.0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F2618),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFFFFD700),
                                width: 1.5,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x66FFD700),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: Text(
                              '+${widget.pointsEarned} pts',
                              style: const TextStyle(
                                color: Color(0xFFFFD700),
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _StarFlightSpec {
  final double delay;
  final Offset burstOffset;
  final double curveBend;
  final double size;
  final bool isSparkle;
  final Color color;

  const _StarFlightSpec({
    required this.delay,
    required this.burstOffset,
    required this.curveBend,
    required this.size,
    required this.isSparkle,
    required this.color,
  });
}

/// Rolling numeric score text that smoothly counts up/down when [score] changes
/// with a brief golden highlight pop on score increases.
class RollingScoreText extends StatelessWidget {
  final int score;
  final TextStyle? style;

  const RollingScoreText({
    super.key,
    required this.score,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: score.toDouble()),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        return Text(
          '${value.round()} pts',
          style: style,
        );
      },
    );
  }
}
