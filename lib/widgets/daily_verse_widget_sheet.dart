import 'package:flutter/material.dart';

import '../services/bible_game_preferences_service.dart';
import '../services/daily_verse_widget_service.dart';

/// Modal bottom sheet showing a live preview of ALIVE Nigeria's resizable
/// Daily Verse Home Screen Widget, with one-tap "Add to Home Screen" (when
/// supported by the user's Android launcher) and a safe "How to add / remove"
/// guide fallback so it never crashes any phone.
class DailyVerseWidgetSheet extends StatefulWidget {
  final String verse;
  final String reference;
  final String translation;
  final int streak;
  final int points;

  const DailyVerseWidgetSheet({
    super.key,
    required this.verse,
    required this.reference,
    this.translation = 'KJV',
    this.streak = 0,
    this.points = 0,
  });

  /// Shows the Daily Verse Widget setup sheet right after the App Tour once per
  /// install on mobile devices (Android/iOS). Safe no-op on Web/Desktop.
  static Future<void> maybeShowAfterTour(BuildContext context) async {
    final service = DailyVerseWidgetService.instance;
    if (!service.isMobilePlatform) return;
    final seen = await service.hasSeenPostTourPrompt();
    if (seen || !context.mounted) return;
    await service.markPostTourPromptSeen();
    if (!context.mounted) return;
    await show(context);
  }

  static Future<void> show(
    BuildContext context, {
    String? verse,
    String? reference,
    String? translation,
  }) async {
    final service = DailyVerseWidgetService.instance;
    final cached = await service.getCachedPreview();
    await BibleGamePreferencesService.instance.ensureLoaded(
      triggerCloudSync: false,
    );
    final stats = BibleGamePreferencesService.instance.localStats;

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => DailyVerseWidgetSheet(
        verse: (verse != null && verse.trim().isNotEmpty)
            ? verse.trim()
            : cached.verse,
        reference: (reference != null && reference.trim().isNotEmpty)
            ? reference.trim()
            : cached.reference,
        translation: (translation != null && translation.trim().isNotEmpty)
            ? translation.trim()
            : cached.translation,
        streak: stats.versesCompleted > 0 ? stats.versesCompleted : 0,
        points: stats.highestScore,
      ),
    );
  }

  /// Displays step-by-step instructions on how to add, resize, and remove the
  /// Daily Verse Widget (follows ALIVE modal standard: top-right X, neutral button).
  static Future<void> showHowToAddDialog(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
        title: Row(
          children: [
            const Expanded(
              child: Text(
                'How to add or remove a widget',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(ctx).pop(),
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close',
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isIos
                    ? 'Home Screen: touch and hold an empty area on your Home Screen, tap "+", search for ALIVE Nigeria, and add the Daily Verse widget.'
                    : 'Home Screen: touch and hold an empty area on your Home Screen, tap Widgets, find ALIVE Nigeria, and drag ALIVE Daily Verse onto your screen. Drag its edges to resize it and show more of a long passage.',
                style: const TextStyle(height: 1.45),
              ),
              const SizedBox(height: 12),
              const Text(
                'Lock Screen: if your device supports Lock Screen widgets, you can add ALIVE Daily Verse from your lock screen widget picker. Availability depends on your phone brand and OS version.',
                style: TextStyle(height: 1.45),
              ),
              const SizedBox(height: 12),
              const Text(
                'Daily Refresh: your phone controls background refresh timing, so the daily verse updates automatically after midnight when your device wakes (or immediately whenever you open the app).',
                style: TextStyle(height: 1.45),
              ),
              const SizedBox(height: 12),
              const Text(
                'How to Remove: touch and hold the ALIVE Daily Verse widget on your Home Screen and tap Remove (or drag it to Remove at the top). Removing the widget never deletes your app or progress.',
                style: TextStyle(height: 1.45),
              ),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        actions: [
          SizedBox(
            width: double.maxFinite,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: cs.onSurface,
                      side: BorderSide(color: cs.outlineVariant),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Got It'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  State<DailyVerseWidgetSheet> createState() => _DailyVerseWidgetSheetState();
}

class _DailyVerseWidgetSheetState extends State<DailyVerseWidgetSheet> {
  bool _isPinning = false;
  bool _pinSupported = false;

  @override
  void initState() {
    super.initState();
    _checkSupport();
  }

  Future<void> _checkSupport() async {
    final supported = await DailyVerseWidgetService.instance.isPinSupported();
    if (mounted) {
      setState(() => _pinSupported = supported);
    }
  }

  Future<void> _handleAddToHomeScreen() async {
    if (_isPinning) return;
    setState(() => _isPinning = true);
    try {
      final pinned = await DailyVerseWidgetService.instance.requestPinWidget(
        verse: widget.verse,
        reference: widget.reference,
        translation: widget.translation,
        streak: widget.streak,
        points: widget.points,
      );
      if (!mounted) return;
      if (pinned) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Confirm the prompt to place ALIVE Daily Verse on your Home Screen.',
            ),
          ),
        );
        Navigator.of(context).pop();
      } else {
        // Launcher doesn't support automatic pinning (e.g. iOS, older Android,
        // or certain OEM launchers) — safely show manual steps instead!
        await DailyVerseWidgetSheet.showHowToAddDialog(context);
      }
    } finally {
      if (mounted) setState(() => _isPinning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          // Header with top-right Later / Close button
          Row(
            children: [
              Icon(Icons.widgets_rounded, color: cs.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Daily Verse Widget',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Later'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Keep God\'s Word in front of you every day. Add this resizable widget to your Home Screen and stretch it to read longer verses.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),

          // Live Widget Preview Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF0D1F1A), Color(0xFF111827)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: const Color(0xFFFACC15).withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${widget.reference} • ${widget.translation}',
                        style: const TextStyle(
                          color: Color(0xFFFACC15),
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (widget.streak > 0 || widget.points > 0) ...[
                      const Icon(
                        Icons.local_fire_department_rounded,
                        size: 14,
                        color: Color(0xFFF97316),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '${widget.streak}',
                        style: const TextStyle(
                          color: Color(0xFFCBD5E1),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.bolt_rounded,
                        size: 14,
                        color: Color(0xFFFACC15),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '${widget.points}',
                        style: const TextStyle(
                          color: Color(0xFFCBD5E1),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ] else
                      const Text(
                        'ALIVE',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '"${widget.verse}"',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFF8FAFC),
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'ALIVE Nigeria • Today\'s Verse (Resizable)',
                  style: TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Single horizontal row of neutral non-preselected action buttons
          Row(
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
                  onPressed: () =>
                      DailyVerseWidgetSheet.showHowToAddDialog(context),
                  icon: const Icon(Icons.help_outline_rounded, size: 18),
                  label: const Text('How to Add'),
                ),
              ),
              const SizedBox(width: 10),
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
                  onPressed: _isPinning ? null : _handleAddToHomeScreen,
                  icon: _isPinning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_to_home_screen_rounded, size: 18),
                  label: Text(
                    _pinSupported ? 'Add to Home' : 'Setup Guide',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
