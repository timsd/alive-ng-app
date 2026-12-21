import 'package:flutter/foundation.dart';

import '../utils/error_handler.dart';
import 'always_on_api_client.dart';

/// Result returned by automatic podcast audio -> WebVTT (.vtt) transcription.
class PodcastTranscriptionResult {
  final bool ok;
  final String webvtt;
  final String provider;
  final String model;
  final int segmentsCount;
  final int durationSeconds;
  final String durationFormatted;
  final bool savedToAppwrite;
  final bool notConfigured;
  final String? optimizedAudioUrl;
  final String? errorMessage;

  const PodcastTranscriptionResult({
    required this.ok,
    this.webvtt = '',
    this.provider = '',
    this.model = '',
    this.segmentsCount = 0,
    this.durationSeconds = 0,
    this.durationFormatted = '',
    this.savedToAppwrite = false,
    this.notConfigured = false,
    this.optimizedAudioUrl,
    this.errorMessage,
  });
}

/// Calls ALIVE Always-On Core API (`POST /api/podcasts/transcribe`) to generate
/// millisecond-synced WebVTT (`.vtt`) transcripts directly from podcast audio.
class PodcastTranscriptionService {
  PodcastTranscriptionService._();
  static final PodcastTranscriptionService instance =
      PodcastTranscriptionService._();

  Future<PodcastTranscriptionResult> transcribeAudioToWebVtt({
    required String audioUrl,
    String? episodeId,
    String? podcastId,
    String collection = 'podcast_episodes',
    String? title,
    String? speaker,
    String language = 'en',
    bool saveToAppwrite = true,
    Duration timeout = const Duration(minutes: 6),
  }) async {
    final cleanUrl = audioUrl.trim();
    if (cleanUrl.isEmpty) {
      return const PodcastTranscriptionResult(
        ok: false,
        errorMessage: 'Audio URL is required before generating a transcript.',
      );
    }

    try {
      final resp = await AlwaysOnApiClient.instance.post(
        path: '/api/podcasts/transcribe',
        fallbackFunctionId: '',
        useMediaWorker: true,
        body: <String, dynamic>{
          'audioUrl': cleanUrl,
          if (episodeId != null && episodeId.trim().isNotEmpty)
            'episodeId': episodeId.trim(),
          if (podcastId != null && podcastId.trim().isNotEmpty)
            'podcastId': podcastId.trim(),
          'collection': collection,
          if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
          if (speaker != null && speaker.trim().isNotEmpty)
            'speaker': speaker.trim(),
          'language': language,
          'saveToAppwrite': saveToAppwrite,
          'async': true,
        },
        timeout: const Duration(seconds: 25),
      );

      var finalResp = resp;
      final jobId = resp.data['jobId']?.toString().trim() ?? '';
      if ((resp.statusCode == 202 || resp.data['async'] == true) &&
          jobId.isNotEmpty) {
        final deadline = DateTime.now().add(timeout);
        while (DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(seconds: 3));
          final poll = await AlwaysOnApiClient.instance.get(
            path: '/api/podcasts/transcribe?jobId=${Uri.encodeQueryComponent(jobId)}',
            useMediaWorker: true,
            timeout: const Duration(seconds: 15),
          );
          final status = poll.data['status']?.toString() ?? '';
          if (status == 'done' || status == 'error' || poll.statusCode >= 400) {
            finalResp = poll;
            break;
          }
        }
        if (finalResp.data['status'] == 'processing') {
          return const PodcastTranscriptionResult(
            ok: false,
            errorMessage:
                'Transcription is taking longer than expected. Please try again shortly.',
          );
        }
      }

      final data = finalResp.data;
      if (finalResp.isOk && data['ok'] == true) {
        final vtt = data['webvtt']?.toString() ?? '';
        return PodcastTranscriptionResult(
          ok: vtt.trim().isNotEmpty,
          webvtt: vtt,
          provider: data['provider']?.toString() ?? '',
          model: data['model']?.toString() ?? '',
          segmentsCount: (data['segmentsCount'] as num?)?.toInt() ?? 0,
          durationSeconds: (data['durationSeconds'] as num?)?.toInt() ?? 0,
          durationFormatted: data['durationFormatted']?.toString() ?? '',
          savedToAppwrite: data['savedToAppwrite'] == true,
          optimizedAudioUrl: data['optimizedAudioUrl']?.toString(),
          errorMessage: vtt.trim().isEmpty
              ? 'Server returned an empty WebVTT transcript.'
              : null,
        );
      }

      final code = data['code']?.toString() ?? '';
      final err = data['error']?.toString().trim();
      return PodcastTranscriptionResult(
        ok: false,
        notConfigured: finalResp.statusCode == 503 ||
            code == 'transcription_not_configured',
        errorMessage: (err != null && err.isNotEmpty)
            ? err
            : 'Transcription failed (HTTP ${finalResp.statusCode}).',
      );
    } catch (e) {
      debugPrint('PodcastTranscriptionService error: $e');
      return PodcastTranscriptionResult(
        ok: false,
        errorMessage: ErrorHandler.getUserFriendlyMessage(e),
      );
    }
  }
}
