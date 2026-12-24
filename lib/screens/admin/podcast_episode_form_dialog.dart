import 'dart:typed_data';
import '../../utils/error_handler.dart';

import 'package:flutter/material.dart';
import '../../services/file_picker_facade.dart';

import '../../models/podcast_models.dart';
import '../../services/appwrite_admin_content_service.dart';
import '../../services/appwrite_storage_compat_service.dart';
import '../../services/podcast_transcription_service.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/podcast_transcript_field.dart';

const int maxPodcastAudioBytes = 200000000;

String formatFileSize(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  const kb = 1024;
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(1)} KB';
  return '$bytes B';
}

String audioContentType(String fileName) {
  final extension = fileName.split('.').last.toLowerCase();
  return switch (extension) {
    'm4a' || 'mp4' => 'audio/mp4',
    'wav' => 'audio/wav',
    'aac' => 'audio/aac',
    'ogg' || 'oga' || 'opus' => 'audio/ogg',
    'webm' => 'audio/webm',
    'flac' => 'audio/flac',
    'amr' => 'audio/amr',
    '3gp' => 'audio/3gpp',
    'wma' => 'audio/x-ms-wma',
    'aiff' => 'audio/aiff',
    _ => 'audio/mpeg',
  };
}

Map<String, dynamic> podcastEpisodePayload(PodcastEpisode episode) {
  return {
    'title': episode.title,
    'podcast_id': episode.podcastId,
    'podcast_title': episode.podcastTitle,
    'description': episode.description,
    'duration': episode.duration,
    'audio_url': episode.audioUrl,
    'publish_date': episode.publishDate.toUtc().toIso8601String(),
    'is_downloaded': episode.isDownloaded,
    'local_path': episode.localPath,
    'transcript': episode.transcript,
    if (episode.notes != null && episode.notes!.isNotEmpty)
      'notes': episode.notes,
    if (episode.speakerName != null && episode.speakerName!.trim().isNotEmpty)
      'speaker_name': episode.speakerName!.trim(),
    if (episode.speakerImage != null && episode.speakerImage!.trim().isNotEmpty)
      'speaker_image': episode.speakerImage!.trim(),
    if (episode.speakerBio != null && episode.speakerBio!.trim().isNotEmpty)
      'speaker_bio': episode.speakerBio!.trim(),
  };
}

Map<String, dynamic> podcastPayload(Podcast podcast, {String? category}) {
  final now = DateTime.now().toUtc().toIso8601String();
  return {
    'title': podcast.title,
    'description': podcast.description,
    'category': category ?? podcast.categoryDisplayName,
    'host': podcast.host,
    'episodes': podcast.episodes,
    'rating': podcast.rating,
    'is_subscribed': podcast.isSubscribed,
    'tags': podcast.tags,
    'cover_image': podcast.coverImage,
    'audio_url': podcast.audioUrl,
    'created_at': now,
    'updated_at': now,
  };
}

class PodcastEpisodeFormDialog extends StatefulWidget {
  final Podcast podcast;
  final PodcastEpisode? episode;
  final VoidCallback? onEpisodeSaved;

  const PodcastEpisodeFormDialog({
    super.key,
    required this.podcast,
    this.episode,
    this.onEpisodeSaved,
  });

  @override
  State<PodcastEpisodeFormDialog> createState() =>
      _PodcastEpisodeFormDialogState();
}

class _PodcastEpisodeFormDialogState extends State<PodcastEpisodeFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _speakerNameController = TextEditingController();
  final _speakerBioController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _durationController = TextEditingController();
  final _audioContentController = TextEditingController();
  final _notesController = TextEditingController();
  final _transcriptController = TextEditingController();

  DateTime _publishDate = DateTime.now();
  Uint8List? _audioBytes;
  String? _audioFileName;
  Uint8List? _speakerImageBytes;
  String? _speakerImageFileName;
  String? _speakerImageUrl;
  String? _pendingEpisodeId;
  String? _uploadedAudioUrl;
  bool _isUploading = false;
  bool _isTranscribing = false;
  bool _autoTranscribeOnSave = true;
  String _busyStatusText = 'Uploading audio... please keep this dialog open.';
  String? _transcribeStatus;
  bool _transcribeStatusIsError = false;

  @override
  void initState() {
    super.initState();
    _pendingEpisodeId = widget.episode?.id ??
        DateTime.now().millisecondsSinceEpoch.toString();
    if (widget.episode != null) {
      _titleController.text = widget.episode!.title;
      _speakerNameController.text =
          (widget.episode!.speakerName ?? '').trim().isNotEmpty
              ? widget.episode!.speakerName!.trim()
              : widget.podcast.host;
      _speakerBioController.text = widget.episode!.speakerBio ?? '';
      _speakerImageUrl = widget.episode!.speakerImage;
      _descriptionController.text = widget.episode!.description;
      _durationController.text = widget.episode!.duration;
      _publishDate = widget.episode!.publishDate;
      _audioContentController.text = widget.episode!.audioUrl;
      _uploadedAudioUrl = widget.episode!.audioUrl.trim().isNotEmpty
          ? widget.episode!.audioUrl.trim()
          : null;
      _notesController.text = widget.episode!.notes ?? '';
      _transcriptController.text = widget.episode!.transcript ?? '';
      _autoTranscribeOnSave = _transcriptController.text.trim().isEmpty;
    } else {
      _speakerNameController.text = widget.podcast.host;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _speakerNameController.dispose();
    _speakerBioController.dispose();
    _descriptionController.dispose();
    _durationController.dispose();
    _audioContentController.dispose();
    _notesController.dispose();
    _transcriptController.dispose();
    super.dispose();
  }

  Future<void> _pickSpeakerPhoto() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null || file.bytes!.isEmpty) return;
    setState(() {
      _speakerImageBytes = file.bytes;
      _speakerImageFileName = file.name;
    });
  }

  Future<void> _pickAudioFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null || file.bytes!.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Selected audio file is empty.')),
        );
      }
      return;
    }
    setState(() {
      _audioBytes = file.bytes;
      _audioFileName = file.name;
      _audioContentController.text = file.name;
      _uploadedAudioUrl = null;
      _transcribeStatus = null;
      _transcribeStatusIsError = false;
    });
  }

  Future<String> _ensureAudioUploaded({
    required String episodeId,
    required AppwriteStorageCompatService storageService,
  }) async {
    if (_uploadedAudioUrl != null && _uploadedAudioUrl!.trim().isNotEmpty) {
      return _uploadedAudioUrl!.trim();
    }
    if (_audioBytes != null && _audioFileName != null) {
      if (_audioBytes!.length > maxPodcastAudioBytes) {
        throw StateError(
          'Audio file is too large. Maximum allowed is ${formatFileSize(maxPodcastAudioBytes)}.',
        );
      }
      final safeFileName = _audioFileName!.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final storagePath =
          'podcast_media/${widget.podcast.id}/episodes/$episodeId/$safeFileName';
      final url = await storageService.uploadFile(
        storagePath,
        _audioBytes!,
        contentType: audioContentType(safeFileName),
      );
      _uploadedAudioUrl = url;
      return url;
    }
    if (widget.episode != null && widget.episode!.audioUrl.trim().isNotEmpty) {
      return widget.episode!.audioUrl.trim();
    }
    throw StateError('No audio file selected for episode.');
  }

  Future<void> _autoGenerateTranscript() async {
    final hasAudio = (_audioBytes != null && _audioFileName != null) ||
        (_uploadedAudioUrl != null && _uploadedAudioUrl!.isNotEmpty);
    if (!hasAudio) return;

    setState(() {
      _isTranscribing = true;
      _transcribeStatus = 'Generating millisecond-synced WebVTT transcript...';
      _transcribeStatusIsError = false;
    });

    try {
      final episodeId = _pendingEpisodeId ??
          DateTime.now().millisecondsSinceEpoch.toString();
      _pendingEpisodeId = episodeId;
      final audioUrl = await _ensureAudioUploaded(
        episodeId: episodeId,
        storageService: AppwriteStorageCompatService(),
      );
      final result = await PodcastTranscriptionService.instance
          .transcribeAudioToWebVtt(
        audioUrl: audioUrl,
        episodeId: widget.episode?.id,
        podcastId: widget.podcast.id,
        collection: 'podcast_episodes',
        title: _titleController.text.trim(),
        speaker: widget.podcast.host,
        saveToAppwrite: false,
      );
      if (!mounted) return;
      if (result.ok) {
        setState(() {
          _transcriptController.text = result.webvtt;
          _autoTranscribeOnSave = false;
          if ((result.optimizedAudioUrl ?? '').trim().isNotEmpty) {
            _uploadedAudioUrl = result.optimizedAudioUrl!.trim();
          }
          if (_durationController.text.trim().isEmpty &&
              result.durationFormatted.isNotEmpty) {
            _durationController.text = result.durationFormatted;
          }
          _transcribeStatus =
              'Generated ${result.segmentsCount} synced WebVTT cues'
              '${result.provider.isNotEmpty ? ' via ${result.provider}' : ''}'
              '${result.durationFormatted.isNotEmpty ? ' (${result.durationFormatted})' : ''}.';
          _transcribeStatusIsError = false;
        });
      } else {
        setState(() {
          _transcribeStatus = result.errorMessage ?? 'Unable to transcribe audio.';
          _transcribeStatusIsError = true;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _transcribeStatus = ErrorHandler.getUserFriendlyMessage(e);
        _transcribeStatusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isTranscribing = false);
      }
    }
  }

  Future<void> _saveEpisode() async {
    if (!_formKey.currentState!.validate()) return;
    final isExistingEdit = widget.episode != null;
    if ((_audioBytes == null || _audioFileName == null) &&
        (_uploadedAudioUrl == null || _uploadedAudioUrl!.isEmpty) &&
        (!isExistingEdit || widget.episode!.audioUrl.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select an audio file.')),
        );
      }
      return;
    }

    setState(() {
      _isUploading = true;
      _busyStatusText = 'Uploading audio... please keep this dialog open.';
    });

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final contentService = AppwriteAdminContentService.instance;
    final storageService = AppwriteStorageCompatService();

    try {
      final episodeId = _pendingEpisodeId ??
          widget.episode?.id ??
          DateTime.now().millisecondsSinceEpoch.toString();
      _pendingEpisodeId = episodeId;

      final audioUrl = await _ensureAudioUploaded(
        episodeId: episodeId,
        storageService: storageService,
      );

      String? finalSpeakerImage = _speakerImageUrl;
      if (_speakerImageBytes != null && _speakerImageFileName != null) {
        final safeImg = _speakerImageFileName!.replaceAll(
          RegExp(r'[^a-zA-Z0-9._-]'),
          '_',
        );
        final ext = safeImg.split('.').last.toLowerCase();
        final imgMime = ext == 'png'
            ? 'image/png'
            : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
        finalSpeakerImage = await storageService.uploadFile(
          'podcast_media/${widget.podcast.id}/speakers/${episodeId}_$safeImg',
          _speakerImageBytes!,
          contentType: imgMime,
        );
      }

      final manualTranscript = _transcriptController.text.trim();
      final speakerName = _speakerNameController.text.trim();
      final speakerBio = _speakerBioController.text.trim();
      final episode = PodcastEpisode(
        id: episodeId,
        title: _titleController.text.trim(),
        podcastId: widget.podcast.id,
        podcastTitle: widget.podcast.title,
        description: _descriptionController.text.trim(),
        duration: _durationController.text.trim(),
        audioUrl: audioUrl,
        publishDate: _publishDate,
        isDownloaded: false,
        localPath: null,
        transcript: manualTranscript.isEmpty ? null : manualTranscript,
        notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
        speakerName: speakerName.isEmpty ? null : speakerName,
        speakerImage: (finalSpeakerImage ?? '').trim().isEmpty ? null : finalSpeakerImage!.trim(),
        speakerBio: speakerBio.isEmpty ? null : speakerBio,
      );

      await contentService.upsertDocument(
        'podcast_episodes',
        episode.id,
        podcastEpisodePayload(episode),
      );

      // Increment the podcast episode count if this is a new episode.
      if (widget.episode == null) {
        final updatedPodcast = widget.podcast.copyWith(
          episodes: widget.podcast.episodes + 1,
        );
        await contentService.upsertDocument(
          'podcasts',
          updatedPodcast.id,
          podcastPayload(updatedPodcast),
        );
      }

      PodcastTranscriptionResult? autoResult;
      if (manualTranscript.isEmpty && _autoTranscribeOnSave) {
        if (mounted) {
          setState(() {
            _busyStatusText =
                'Episode saved! Generating synced WebVTT transcript...';
          });
        }
        autoResult = await PodcastTranscriptionService.instance
            .transcribeAudioToWebVtt(
          audioUrl: audioUrl,
          episodeId: episode.id,
          podcastId: widget.podcast.id,
          collection: 'podcast_episodes',
          title: episode.title,
          speaker: widget.podcast.host,
          saveToAppwrite: true,
        );
      }

      if (!mounted) return;
      widget.onEpisodeSaved?.call();
      navigator.pop();
      final baseMsg = widget.episode == null
          ? 'Episode uploaded successfully!'
          : 'Episode updated successfully!';
      if (autoResult != null) {
        if (autoResult.ok) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                '$baseMsg WebVTT synced (${autoResult.segmentsCount} cues).',
              ),
              backgroundColor: Colors.green,
            ),
          );
        } else {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                '$baseMsg Auto-WebVTT note: ${autoResult.errorMessage ?? "unavailable"}',
              ),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 6),
            ),
          );
        }
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(baseMsg),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Error uploading episode: ${ErrorHandler.getUserFriendlyMessage(e)}'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  Future<void> _selectPublishDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _publishDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => _publishDate = picked);
    }
  }


  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        width: ResponsiveUtils.getResponsiveValue(
          context: context,
          mobile: MediaQuery.of(context).size.width * 0.9,
          tablet: 600,
          desktop: 700,
        ),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF141F2D), Color(0xFF233E5F)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(
                  children: [
                    Icon(
                      widget.episode == null ? Icons.upload_file : Icons.edit,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.episode == null
                            ? 'Add Episode - ${widget.podcast.title}'
                            : 'Edit Episode - ${widget.episode!.title}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),

              // Form body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: _titleController,
                        decoration: const InputDecoration(
                          labelText: 'Episode Title *',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.title),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter an episode title';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _descriptionController,
                        decoration: const InputDecoration(
                          labelText: 'Session / Message Description',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.description),
                        ),
                        maxLines: 3,
                      ),
                      const SizedBox(height: 16),

                      // Speaker / Preacher Details (for Retreats & Conferences with multiple speakers)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 26,
                                  backgroundImage: _speakerImageBytes != null
                                      ? MemoryImage(_speakerImageBytes!)
                                      : (_speakerImageUrl != null &&
                                              _speakerImageUrl!.isNotEmpty
                                          ? NetworkImage(_speakerImageUrl!)
                                              as ImageProvider
                                          : null),
                                  child: (_speakerImageBytes == null &&
                                          (_speakerImageUrl == null ||
                                              _speakerImageUrl!.isEmpty))
                                      ? const Icon(Icons.person_rounded)
                                      : null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Speaker / Preacher',
                                        style: TextStyle(fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _speakerImageFileName ??
                                            (_speakerImageUrl != null &&
                                                    _speakerImageUrl!.isNotEmpty
                                                ? 'Speaker photo attached'
                                                : 'Optional speaker photo for retreats & conferences'),
                                        style: Theme.of(context).textTheme.bodySmall,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _isUploading ? null : _pickSpeakerPhoto,
                                  icon: const Icon(Icons.photo_camera_outlined, size: 16),
                                  label: const Text('Photo'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _speakerNameController,
                              decoration: const InputDecoration(
                                labelText: 'Speaker Name',
                                hintText: 'e.g. Pastor John Doe',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.record_voice_over_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _speakerBioController,
                              decoration: const InputDecoration(
                                labelText: 'Short Speaker Bio / Role (optional)',
                                hintText: 'e.g. Guest Speaker, ALIVE Nigeria Director',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.badge_outlined),
                              ),
                              maxLines: 2,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _durationController,
                        decoration: const InputDecoration(
                          labelText: 'Duration (e.g. 25:30)',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.timer),
                        ),
                      ),
                      const SizedBox(height: 16),

                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.calendar_today),
                        title: const Text('Publish Date'),
                        subtitle: Text(
                          '${_publishDate.day}/${_publishDate.month}/${_publishDate.year}',
                        ),
                        trailing: TextButton(
                          onPressed: _selectPublishDate,
                          child: const Text('Change'),
                        ),
                      ),
                      const SizedBox(height: 16),


                      TextFormField(
                        controller: _notesController,
                        decoration: const InputDecoration(
                          labelText: 'Episode Study Notes & Outline (Optional)',
                          hintText: 'Paste overview, key scriptural references, sermon outline, or study points...',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.sticky_note_2_outlined),
                        ),
                        maxLines: 4,
                      ),
                      const SizedBox(height: 16),

                      PodcastTranscriptField(
                        controller: _transcriptController,
                        hasAudioSource:
                            (_audioBytes != null && _audioFileName != null) ||
                                (_uploadedAudioUrl != null &&
                                    _uploadedAudioUrl!.isNotEmpty),
                        isBusy: _isUploading,
                        isTranscribing: _isTranscribing,
                        autoTranscribeOnSave: _autoTranscribeOnSave,
                        onAutoTranscribeOnSaveChanged: (val) =>
                            setState(() => _autoTranscribeOnSave = val),
                        onAutoGeneratePressed: _autoGenerateTranscript,
                        statusMessage: _transcribeStatus,
                        statusIsError: _transcribeStatusIsError,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _audioContentController,
                        decoration: InputDecoration(
                          labelText: 'Audio File *',
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.audio_file),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.folder_open),
                            onPressed:
                                (_isUploading || _isTranscribing) ? null : _pickAudioFile,
                          ),
                        ),
                        readOnly: true,
                        validator: (value) {
                          if ((value == null || value.trim().isEmpty) &&
                              (_audioBytes == null || _audioBytes!.isEmpty)) {
                            return 'Please select an audio file';
                          }
                          return null;
                        },
                      ),
                      if (_audioFileName != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Selected: $_audioFileName',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (_isUploading) ...[
                        const SizedBox(height: 16),
                        const LinearProgressIndicator(),
                        const SizedBox(height: 8),
                        Text(
                          _busyStatusText,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Footer actions
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: (_isUploading || _isTranscribing)
                          ? null
                          : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      onPressed: (_isUploading || _isTranscribing)
                          ? null
                          : _saveEpisode,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue,
                        foregroundColor: Colors.white,
                      ),
                      child: _isUploading
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        Colors.white),
                                  ),
                                ),
                                SizedBox(width: 8),
                                Text('Uploading...'),
                              ],
                            )
                          : Text(widget.episode == null
                              ? 'Add Episode'
                              : 'Save Changes'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

