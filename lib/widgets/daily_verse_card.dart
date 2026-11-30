import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../utils/error_handler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/l10n_extensions.dart';
import '../providers/language_provider.dart';
import '../models/app_models.dart';
import '../services/bible_game_preferences_service.dart';
import '../services/bible_source.dart';
import '../services/daily_verse_widget_service.dart';
import '../services/tts_service.dart';
import 'bible_reference_widget.dart';
import 'daily_verse_widget_sheet.dart';
import 'shimmer_loading.dart';

/// Agency-grade Daily Verse Card ($50K+ Design)
/// Displays scripture with refined editorial typography, ambient depth,
/// interactive text-to-speech, and instant sharing.
class DailyVerseCard extends ConsumerStatefulWidget {
  final DailyVerse? verse;
  final bool isLoading;
  final bool enablePlatformServices;

  const DailyVerseCard({
    super.key,
    this.verse,
    this.isLoading = false,
    this.enablePlatformServices = true,
  });

  @override
  ConsumerState<DailyVerseCard> createState() => _DailyVerseCardState();
}

class _DailyVerseCardState extends ConsumerState<DailyVerseCard> {
  final TTSService _tts = TTSService();
  bool _isSpeaking = false;
  String? _lastSyncedRef;

  @override
  void initState() {
    super.initState();
    if (widget.enablePlatformServices) {
      _tts.initialize();
      _tts.addCompletionListener(_onTtsComplete);
      _syncWidgetIfNeeded();
    }
  }

  @override
  void didUpdateWidget(covariant DailyVerseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enablePlatformServices &&
        (oldWidget.verse?.reference != widget.verse?.reference ||
            oldWidget.verse?.verse != widget.verse?.verse)) {
      _syncWidgetIfNeeded();
    }
  }

  void _syncWidgetIfNeeded() {
    final v = widget.verse;
    if (v == null || v.verse.trim().isEmpty || v.reference.trim().isEmpty) {
      return;
    }
    final key = '${v.reference}|${v.verse}';
    if (_lastSyncedRef == key) return;
    _lastSyncedRef = key;
    final stats = BibleGamePreferencesService.instance.localStats;
    unawaited(
      DailyVerseWidgetService.instance.syncDailyVerse(
        verse: v.verse,
        reference: v.reference,
        translation: v.translation.isNotEmpty ? v.translation : 'KJV',
        streak: stats.versesCompleted,
        points: stats.highestScore,
      ),
    );
  }

  @override
  void dispose() {
    _tts.removeCompletionListener(_onTtsComplete);
    super.dispose();
  }

  void _onTtsComplete() {
    if (mounted && _isSpeaking) {
      setState(() {
        _isSpeaking = false;
      });
    }
  }

  /// Resolves the daily verse text into Yoruba (BM), Igbo (IGBOB), or Hausa
  /// (HAU) from the offline [BibleSource] corpus when a Nigerian locale is
  /// active, falling back gracefully to the remote English verse.
  String _resolveLocalizedVerseText(DailyVerse verse, Locale locale) {
    final code = locale.languageCode.toLowerCase();
    if (code == 'en') return verse.verse;

    final targetVersion = defaultBibleVersionForLocale(code);
    final normalizedRef = verse.reference.trim().toLowerCase();
    for (final entry in BibleSource.instance.dailyCorpus) {
      if (entry.reference.trim().toLowerCase() == normalizedRef) {
        final localized = entry.text[targetVersion] ?? entry.text[code];
        if (localized != null && localized.trim().isNotEmpty) {
          return localized.trim();
        }
      }
    }
    return verse.verse;
  }

  Future<void> _speakVerse(String displayText) async {
    if (widget.verse == null) return;

    setState(() {
      _isSpeaking = true;
    });

    try {
      final fullText = '$displayText. ${widget.verse!.reference}';
      final lang = ref.read(localeProvider).languageCode;
      await _tts.speak(
        fullText,
        languageCode: lang,
        onComplete: _onTtsComplete,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unable to play verse: ${ErrorHandler.getUserFriendlyMessage(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _stopSpeaking() async {
    await _tts.stop();
    if (mounted) {
      setState(() {
        _isSpeaking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final translate = ref.watch(translationProvider);
    final locale = ref.watch(localeProvider);
    final activeVersion = locale.languageCode == 'en'
        ? (widget.verse?.translation ?? 'KJV')
        : defaultBibleVersionForLocale(locale.languageCode);
    final displayVerseText = widget.verse != null
        ? _resolveLocalizedVerseText(widget.verse!, locale)
        : '';

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: isDark ? 0.3 : 0.6),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                  // Header badge row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary
                                .withValues(alpha: isDark ? 0.2 : 0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.auto_stories_rounded,
                                size: 14,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  translate('daily_verse').toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: theme.colorScheme.primary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatLocalizedDate(
                          DateTime.now(),
                          locale,
                          shortMonth: true,
                          includeYear: true,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  if (widget.isLoading) ...[
                    const ShimmerLoading(height: 18, borderRadius: 6),
                    const SizedBox(height: 10),
                    const ShimmerLoading(height: 18, borderRadius: 6),
                    const SizedBox(height: 10),
                    const ShimmerLoading(height: 18, width: 200, borderRadius: 6),
                    const SizedBox(height: 20),
                    const ShimmerLoading(height: 16, width: 140, borderRadius: 6),
                  ] else if (widget.verse != null) ...[
                    // Scripture quote
                    Text(
                      '"$displayVerseText"',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontStyle: FontStyle.italic,
                        height: 1.6,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.1,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Actions toolbar + Reference
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: BibleReferenceWidget(
                            text: widget.verse!.reference,
                            preferredVersion: activeVersion,
                            textStyle: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // TTS Audio Button
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _isSpeaking
                                    ? _stopSpeaking
                                    : () => _speakVerse(displayVerseText),
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: _isSpeaking
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.primary
                                            .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _isSpeaking
                                            ? Icons.stop_rounded
                                            : Icons.volume_up_rounded,
                                        size: 16,
                                        color: _isSpeaking
                                            ? theme.colorScheme.onPrimary
                                            : theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _isSpeaking
                                            ? translate('stop')
                                            : translate('listen'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: _isSpeaking
                                            ? theme.colorScheme.onPrimary
                                            : theme.colorScheme.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),

                            // Share Button
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _shareVerse(
                                  context,
                                  widget.verse!,
                                  displayVerseText,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary
                                        .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.share_rounded,
                                        size: 16,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        translate('share'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (!kIsWeb) ...[
                              const SizedBox(width: 6),
                              Tooltip(
                                message: translate('add_daily_verse_widget'),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => DailyVerseWidgetSheet.show(
                                      context,
                                      verse: displayVerseText,
                                      reference: widget.verse!.reference,
                                      translation: activeVersion,
                                    ),
                                    borderRadius: BorderRadius.circular(20),
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Icon(
                                        Icons.widgets_outlined,
                                        size: 16,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),

                    if (widget.verse!.reflection != null &&
                        widget.verse!.reflection!.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.secondary
                              .withValues(alpha: isDark ? 0.1 : 0.06),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              translate('reflection'),
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.secondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.verse!.reflection!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              translate('failed_to_load_verse'),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  void _shareVerse(BuildContext context, DailyVerse verse, String displayText) {
    final encodedRef = Uri.encodeComponent(verse.reference);
    final webAppUrl = 'https://app.alivenigeria.org/bible?ref=$encodedRef';
    final shareText =
        '"$displayText"\n— ${verse.reference}\n\nRead more on the ALIVE Nigeria app:\n$webAppUrl';
    SharePlus.instance.share(
      ShareParams(
        text: shareText,
        subject: 'Daily Bible Verse - ${verse.reference}',
      ),
    );
  }
}
