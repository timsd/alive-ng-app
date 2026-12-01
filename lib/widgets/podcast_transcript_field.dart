import 'package:flutter/material.dart';

/// Shared Admin form section for podcast/episode transcripts with one-click
/// WebVTT (`.vtt`) auto-generation and an auto-transcribe-on-save toggle.
class PodcastTranscriptField extends StatelessWidget {
  final TextEditingController controller;
  final bool hasAudioSource;
  final bool isBusy;
  final bool isTranscribing;
  final bool autoTranscribeOnSave;
  final ValueChanged<bool> onAutoTranscribeOnSaveChanged;
  final VoidCallback onAutoGeneratePressed;
  final String labelText;
  final String? statusMessage;
  final bool statusIsError;

  const PodcastTranscriptField({
    super.key,
    required this.controller,
    required this.hasAudioSource,
    required this.isBusy,
    required this.isTranscribing,
    required this.autoTranscribeOnSave,
    required this.onAutoTranscribeOnSaveChanged,
    required this.onAutoGeneratePressed,
    this.labelText = 'Synced Transcript (WebVTT .vtt)',
    this.statusMessage,
    this.statusIsError = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              labelText,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            OutlinedButton.icon(
              onPressed: (!hasAudioSource || isBusy || isTranscribing)
                  ? null
                  : onAutoGeneratePressed,
              icon: isTranscribing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome, size: 16),
              label: Text(
                isTranscribing ? 'Transcribing...' : 'Auto-Generate .vtt',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          enabled: !isBusy && !isTranscribing,
          decoration: const InputDecoration(
            hintText:
                'WEBVTT\n\n00:00:00.000 --> 00:00:04.500\nLeave empty to auto-generate synced .vtt on save, or paste WebVTT/SRT...',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.subtitles_outlined),
          ),
          maxLines: 5,
        ),
        if (hasAudioSource)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Auto-generate synced WebVTT on save'),
            subtitle: const Text(
              'Runs automatically when transcript is left blank',
            ),
            value: autoTranscribeOnSave,
            onChanged: (isBusy || isTranscribing)
                ? null
                : onAutoTranscribeOnSaveChanged,
          ),
        if (statusMessage != null && statusMessage!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: statusIsError
                  ? cs.errorContainer.withValues(alpha: 0.6)
                  : cs.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              statusMessage!,
              style: TextStyle(
                fontSize: 12,
                color: statusIsError ? cs.onErrorContainer : cs.onSurface,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
