import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/language_provider.dart';
import '../services/translation_api_service.dart';

/// Subtle, zero-overflow on-demand translation toggle for dynamic community and
/// ministry posts (Events, Announcements, Prayer Wall, Testimonies, Chat).
///
/// Automatically hidden when the user's app language is English (`en`), and
/// appears cleanly as "Translate to Yorùbá / Igbo / Hausa" ↔ "Show original"
/// when a Nigerian language is selected.
class InlineTranslateWidget extends ConsumerStatefulWidget {
  final String text;
  final TextStyle? textStyle;
  final Widget Function(BuildContext context, String displayText)? builder;

  /// Optional test seam to override the network translation call.
  final Future<String?> Function(String text, String targetLang)?
      onTranslateOverride;

  const InlineTranslateWidget({
    super.key,
    required this.text,
    this.textStyle,
    this.builder,
    this.onTranslateOverride,
  });

  @override
  ConsumerState<InlineTranslateWidget> createState() =>
      _InlineTranslateWidgetState();
}

class _InlineTranslateWidgetState extends ConsumerState<InlineTranslateWidget> {
  String? _translatedText;
  String? _translatedForLang;
  bool _showTranslated = false;
  bool _isLoading = false;
  bool _hadError = false;

  String _languageDisplayName(String code) {
    switch (code) {
      case 'yo':
        return 'Yorùbá';
      case 'ig':
        return 'Igbo';
      case 'ha':
        return 'Hausa';
      default:
        return 'English';
    }
  }

  String _translateLabel(String code) {
    switch (code) {
      case 'yo':
        return 'Túmọ̀ sí Yorùbá';
      case 'ig':
        return 'Tụgharịa n\'Igbo';
      case 'ha':
        return 'Fassara zuwa Hausa';
      default:
        return 'Translate';
    }
  }

  String _showOriginalLabel(String code) {
    switch (code) {
      case 'yo':
        return 'Fi àkọ́kọ́ hàn';
      case 'ig':
        return 'Gosi nke mbụ';
      case 'ha':
        return 'Nuna ainihi';
      default:
        return 'Show original';
    }
  }

  Future<void> _toggleTranslate(String langCode) async {
    if (_isLoading) return;

    if (_showTranslated && _translatedForLang == langCode) {
      setState(() => _showTranslated = false);
      return;
    }

    if (_translatedText != null && _translatedForLang == langCode) {
      setState(() => _showTranslated = true);
      return;
    }

    setState(() {
      _isLoading = true;
      _hadError = false;
    });

    final result = widget.onTranslateOverride != null
        ? await widget.onTranslateOverride!(widget.text, langCode)
        : await TranslationApiService.instance.translate(
            text: widget.text,
            targetLang: langCode,
          );

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (result != null && result.trim().isNotEmpty) {
        _translatedText = result.trim();
        _translatedForLang = langCode;
        _showTranslated = true;
        _hadError = false;
      } else {
        _hadError = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final langCode = ref.watch(localeProvider).languageCode.toLowerCase();
    final isTranslatedActive =
        _showTranslated && _translatedForLang == langCode && _translatedText != null;
    final displayText = isTranslatedActive ? _translatedText! : widget.text;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.builder != null)
          widget.builder!(context, displayText)
        else
          Text(displayText, style: widget.textStyle),
        if (langCode != 'en' && widget.text.trim().length >= 4) ...[
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              InkWell(
                onTap: () => _toggleTranslate(langCode),
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isLoading)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: theme.colorScheme.primary,
                          ),
                        )
                      else
                        Icon(
                          Icons.translate_rounded,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          isTranslatedActive
                              ? _showOriginalLabel(langCode)
                              : _translateLabel(langCode),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_hadError)
                Text(
                  '(${_languageDisplayName(langCode)} unavailable offline)',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
