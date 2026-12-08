import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../config/chat_config.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/chat_models.dart';
import '../../services/appwrite_storage_service.dart';
import '../../services/auth_service.dart';
import '../../services/file_picker_facade.dart';
import '../../utils/app_exception.dart';
import '../../utils/error_handler.dart';
import '../../utils/image_compression_utils.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/voice_activity_bars.dart';

class ChatInputWidget extends StatefulWidget {
  final TextEditingController controller;
  final Function(String) onSendMessage;
  final Future<void> Function(String, MessageType, List<String>)?
      onSendMessageWithAttachments;
  final Future<List<TaggedEntity>> Function(String) onTagSearch;

  const ChatInputWidget({
    super.key,
    required this.controller,
    required this.onSendMessage,
    this.onSendMessageWithAttachments,
    required this.onTagSearch,
  });

  @override
  State<ChatInputWidget> createState() => _ChatInputWidgetState();
}

class _ChatInputWidgetState extends State<ChatInputWidget> {
  final AuthService _authService = AuthService.instance;
  final ImagePicker _imagePicker = ImagePicker();
  bool _isComposing = false;
  bool _isUploading = false;
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _speechReady = false;
  bool _isDictating = false;
  double _voiceLevel = 0.0;
  String _baseTextBeforeDictation = '';

  @override
  void initState() {
    super.initState();
    _isComposing = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant ChatInputWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
      _isComposing = widget.controller.text.trim().isNotEmpty;
    }
  }

  // --- Discord-style tag autocomplete state (@user, #role/group, !special) ---
  List<TaggedEntity> _tagSuggestions = [];
  bool _showTagSuggestions = false;
  int _activeTagStart = -1;
  String _activeTagPrefix = '';
  int _selectedTagIndex = 0;
  Timer? _tagDebounce;

  @override
  void dispose() {
    _tagDebounce?.cancel();
    if (_isDictating) {
      _speech.cancel().catchError((_) {});
    }
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {
      _isComposing = widget.controller.text.trim().isNotEmpty;
    });
    _updateTagSuggestions();
  }

  /// Detects a trailing tag token (`@`, `#`, `!`) at the caret and loads
  /// matching suggestions. `@` searches users via [onTagSearch]; `#` and `!`
  /// resolve locally from ChatConfig roles/special tags.
  void _updateTagSuggestions() {
    final text = widget.controller.text;
    final cursor = widget.controller.selection.baseOffset;
    if (cursor < 0 || cursor > text.length) {
      _hideTagSuggestions();
      return;
    }

    final beforeCaret = text.substring(0, cursor);
    final match = RegExp(r'([@#!])([a-zA-Z0-9_]*)$').firstMatch(beforeCaret);
    if (match == null) {
      _hideTagSuggestions();
      return;
    }

    final prefix = match.group(1)!;
    final query = match.group(2)!.toLowerCase();
    _activeTagStart = cursor - query.length - 1;
    _activeTagPrefix = prefix;

    _tagDebounce?.cancel();
    _tagDebounce = Timer(const Duration(milliseconds: 120), () async {
      final results = await _resolveTagSuggestions(prefix, query);
      if (!mounted) return;
      setState(() {
        _tagSuggestions = results;
        _showTagSuggestions = results.isNotEmpty;
        _selectedTagIndex = 0;
      });
    });
  }

  Future<List<TaggedEntity>> _resolveTagSuggestions(
    String prefix,
    String query,
  ) async {
    try {
      if (prefix == '#') {
        return ChatConfig.getTaggableRoles()
            .where((role) => role.toLowerCase().contains(query))
            .map((role) => TaggedEntity(
                  id: role,
                  name: _prettyTagName(role),
                  type: TagType.role,
                ))
            .take(8)
            .toList();
      }
      if (prefix == '!') {
        return ChatConfig.getSpecialTags()
            .map((tag) => tag.replaceAll('#', ''))
            .where((tag) => tag.toLowerCase().contains(query))
            .map((tag) => TaggedEntity(
                  id: tag,
                  name: tag.toUpperCase(),
                  type: TagType.special,
                ))
            .take(8)
            .toList();
      }
      // Users: delegate to the chat screen's search implementation.
      final users = await widget.onTagSearch(query);
      return users.take(8).toList();
    } catch (_) {
      return [];
    }
  }

  /// Replaces the active tag token with the chosen suggestion.
  void _insertTagSuggestion(TaggedEntity entity) {
    final text = widget.controller.text;
    final cursor = widget.controller.selection.baseOffset;
    if (_activeTagStart < 0 || cursor < 0) return;

    final tagToken = entity.type == TagType.user
        ? entity.name.trim().replaceAll(RegExp(r'\s+'), '_')
        : entity.id;
    final replacement = '$_activeTagPrefix$tagToken ';
    final newText =
        text.substring(0, _activeTagStart) + replacement + text.substring(cursor);

    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: _activeTagStart + replacement.length,
      ),
    );
    _hideTagSuggestions();
  }

  void _hideTagSuggestions() {
    if (!_showTagSuggestions && _tagSuggestions.isEmpty) return;
    if (!mounted) return;
    setState(() {
      _showTagSuggestions = false;
      _tagSuggestions = [];
      _selectedTagIndex = 0;
    });
  }

  Widget _buildTagSuggestions() {
    if (!_showTagSuggestions || _tagSuggestions.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _tagSuggestions.length,
        itemBuilder: (context, index) {
          final entity = _tagSuggestions[index];
          final isSelected = index == _selectedTagIndex;
          return ListTile(
            dense: true,
            selected: isSelected,
            leading: Icon(_tagIcon(entity.type), size: 18),
            title: Text(
              entity.name,
              style: theme.textTheme.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: (entity.subtitle != null && entity.subtitle!.isNotEmpty)
                ? Text(
                    entity.subtitle!,
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  )
                : null,
            onTap: () => _insertTagSuggestion(entity),
          );
        },
      ),
    );
  }

  /// Converts a raw tag value (`campus_coor`) into a readable label.
  String _prettyTagName(String value) {
    return value
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) => part[0].toUpperCase() + part.substring(1))
        .join(' ');
  }

  IconData _tagIcon(TagType type) {
    switch (type) {
      case TagType.user:
        return Icons.alternate_email;
      case TagType.role:
        return Icons.groups;
      case TagType.special:
        return Icons.bolt;
      case TagType.group:
        return Icons.forum;
    }
  }

  Future<void> _toggleVoiceDictation() async {
    if (_isDictating) {
      await _stopVoiceDictation();
      return;
    }
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onError: (_) {
            if (mounted) {
              setState(() {
                _isDictating = false;
                _voiceLevel = 0.0;
              });
            }
          },
          onStatus: (status) {
            if ((status == 'done' || status == 'notListening') && mounted) {
              setState(() {
                _isDictating = false;
                _voiceLevel = 0.0;
              });
            }
          },
          options: [
            stt.SpeechToText.webDoNotAggregate,
          ],
        );
      } catch (e) {
        debugPrint('Chat dictation init error: $e');
        _speechReady = false;
      }
    }
    if (!_speechReady) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Microphone dictation is unavailable. Please allow microphone permission and try again.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    _baseTextBeforeDictation = widget.controller.text.trim();
    setState(() {
      _isDictating = true;
      _voiceLevel = 0.0;
    });
    try {
      await _speech.listen(
        onSoundLevelChange: (level) {
          if (!mounted) return;
          final normalized = ((level - 1.0) / 8.0).clamp(0.0, 1.0);
          setState(() => _voiceLevel = normalized);
        },
        onResult: (result) {
          if (!mounted || !_isDictating) return;
          final spoken = result.recognizedWords.trim();
          final combined = _baseTextBeforeDictation.isEmpty
              ? spoken
              : (spoken.isEmpty
                  ? _baseTextBeforeDictation
                  : '$_baseTextBeforeDictation $spoken');
          widget.controller.value = TextEditingValue(
            text: combined,
            selection: TextSelection.collapsed(offset: combined.length),
          );
          if (result.finalResult) {
            setState(() {
              _isDictating = false;
              _voiceLevel = 0.0;
            });
          }
        },
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
          listenMode: stt.ListenMode.dictation,
        ),
      );
    } catch (e) {
      debugPrint('Chat dictation listen error: $e');
      if (mounted) {
        setState(() {
          _isDictating = false;
          _voiceLevel = 0.0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not start voice dictation. Please check microphone access and try again.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _stopVoiceDictation({bool cancel = false}) async {
    if (mounted) {
      setState(() {
        _isDictating = false;
        _voiceLevel = 0.0;
      });
    } else {
      _isDictating = false;
      _voiceLevel = 0.0;
    }
    if (cancel && mounted) {
      widget.controller.value = TextEditingValue(
        text: _baseTextBeforeDictation,
        selection: TextSelection.collapsed(
          offset: _baseTextBeforeDictation.length,
        ),
      );
    }
    try {
      await _speech.stop();
    } catch (_) {}
  }

  void _handleSubmitted() {
    if (_isDictating) {
      _stopVoiceDictation();
    }
    final text = widget.controller.text.trim();
    if (text.isNotEmpty) {
      widget.onSendMessage(text);
      widget.controller.clear();
      setState(() {
        _isComposing = false;
      });
    }
  }

  Future<void> _handleAttachment() async {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext context) {
        return SafeArea(
          child: Wrap(
            children: [
              if (!kIsWeb) // Hide camera on web where ImageSource.camera is not supported
                ListTile(
                  leading: const Icon(Icons.photo_camera),
                  title: Text(context.l10n.camera_label),
                  onTap: () async {
                    Navigator.pop(context);
                    try {
                      final XFile? image = await _imagePicker.pickImage(
                        source: ImageSource.camera,
                      );
                      if (image != null) {
                        _handleImageAttachment(image);
                      }
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ErrorHandler.getUserFriendlyMessage(
                              e,
                              'Unable to capture photo. Please check camera permissions and try again.',
                            ),
                          ),
                          backgroundColor:
                              Theme.of(this.context).colorScheme.error,
                        ),
                      );
                    }
                  },
                ),
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: Text(context.l10n.photo_library_label),
                onTap: () async {
                  Navigator.pop(context);
                  try {
                    final XFile? image = await _imagePicker.pickImage(
                      source: ImageSource.gallery,
                    );
                    if (image != null) {
                      _handleImageAttachment(image);
                    }
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ErrorHandler.getUserFriendlyMessage(
                            e,
                            'Unable to open photo library. Please try again.',
                          ),
                        ),
                        backgroundColor:
                            Theme.of(this.context).colorScheme.error,
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.attach_file),
                title: Text(context.l10n.file_label),
                onTap: () async {
                  Navigator.pop(context);
                  try {
                    final FilePickerResult? result =
                        await FilePicker.platform.pickFiles(withData: true);
                    if (result != null && result.files.isNotEmpty) {
                      _handleFileAttachment(result.files.first);
                    }
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ErrorHandler.getUserFriendlyMessage(
                            e,
                            'Unable to open file picker. Please try again.',
                          ),
                        ),
                        backgroundColor:
                            Theme.of(this.context).colorScheme.error,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _handleImageAttachment(XFile image) async {
    if (!mounted) return;
    setState(() {
      _isUploading = true;
    });

    try {
      final rawBytes = await image.readAsBytes();
      // Compress and resize image to max 1280px dimension at 80% quality
      final compressedBytes = ImageCompressionUtils.compressChatImage(
        rawBytes,
        maxDimension: 1280,
        quality: 80,
      );

      // compressChatImage outputs JPEG (even when source was iOS .heic/.webp)
      const contentType = 'image/jpeg';
      const uploadExt = 'jpg';
      final baseName = image.name.contains('.')
          ? image.name.substring(0, image.name.lastIndexOf('.'))
          : image.name;
      final cleanBase = baseName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final uploadFileName = '$cleanBase.$uploadExt';
      _validateAttachment(
        fileName: uploadFileName,
        size: compressedBytes.lengthInBytes,
        contentType: contentType,
        extension: uploadExt,
      );

      final String fileName =
          'chat_img_${DateTime.now().millisecondsSinceEpoch}_$uploadFileName';
      final String downloadUrl =
          await AppwriteStorageService.instance.uploadChatFile(
        bytes: compressedBytes,
        fileName: fileName,
        contentType: contentType,
      );

      // Send message with image attachment
      if (widget.onSendMessageWithAttachments != null) {
        await widget.onSendMessageWithAttachments!(
            'Image shared', MessageType.image, [downloadUrl]);
      } else {
        widget.onSendMessage('Image shared: ${image.name}');
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image uploaded successfully!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ErrorHandler.getUserFriendlyMessage(
                e,
                'Could not upload that image. Please check its size and try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  void _handleFileAttachment(PlatformFile file) async {
    if (!mounted) return;
    setState(() {
      _isUploading = true;
    });

    try {
      final extension = (file.extension ?? '').toLowerCase();
      final contentType = _getContentType(extension);

      Uint8List? fileBytes = file.bytes;
      if (fileBytes == null && file.path != null && !kIsWeb) {
        try {
          fileBytes = await io.File(file.path!).readAsBytes();
        } catch (_) {}
      }

      if (fileBytes == null || fileBytes.isEmpty) {
        throw ValidationException('Could not read the selected file. Please choose another file.');
      }

      _validateAttachment(
        fileName: file.name,
        size: fileBytes.lengthInBytes,
        contentType: contentType,
        extension: extension,
      );

      final cleanName = file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final String fileName =
          'chat_doc_${DateTime.now().millisecondsSinceEpoch}_$cleanName';

      final String downloadUrl =
          await AppwriteStorageService.instance.uploadChatFile(
        bytes: fileBytes,
        fileName: fileName,
        contentType: contentType,
      );

      // Send message with file attachment
      if (widget.onSendMessageWithAttachments != null) {
        await widget.onSendMessageWithAttachments!(
            'File shared: ${file.name}', MessageType.file, [downloadUrl]);
      } else {
        widget.onSendMessage('File shared: ${file.name}');
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File uploaded successfully!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ErrorHandler.getUserFriendlyMessage(
                e,
                'Could not upload that file. Please check its size and format and try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  String _getContentType(String extension) {
    switch (extension.toLowerCase()) {
      case 'pdf':
        return 'application/pdf';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'txt':
        return 'text/plain';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'mp4':
        return 'video/mp4';
      case 'mp3':
        return 'audio/mpeg';
      default:
        return 'application/octet-stream';
    }
  }

  void _validateAttachment({
    required String fileName,
    required int size,
    required String contentType,
    required String extension,
  }) {
    const uploadConfig = ChatConfig.fileUpload;
    final sizeLimit = uploadConfig.sizeLimit;
    final allowedExtensions = uploadConfig.allowedFileExtensions;
    final allowedMimeTypes = uploadConfig.allowedMimeTypes;

    if (size > sizeLimit) {
      final sizeLimitMb = sizeLimit ~/ (1024 * 1024);
      throw ValidationException('Please choose a file smaller than ${sizeLimitMb}MB.');
    }
    if (!allowedExtensions.contains(extension) ||
        !allowedMimeTypes.contains(contentType)) {
      throw ValidationException(
        'That file type is not supported. Please upload a supported image, PDF, Office document, text, or audio/video file.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // Check if user is authenticated
    if (!_authService.isAuthenticated) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: theme.cardColor,
          border: Border(
            top: BorderSide(color: theme.dividerColor, width: 0.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 18, color: theme.disabledColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Please sign in to send messages',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => context.go('/auth'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                ),
                child: Text(context.l10n.signIn),
              ),
            ],
          ),
        ),
      );
    }

    final canSend = _isComposing && !_isUploading;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveUtils.getResponsiveValue(
          context: context,
          mobile: 8.0,
          tablet: 10.0,
          desktop: 12.0,
        ),
        vertical: 6.0,
      ),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(
          top: BorderSide(
            color: theme.dividerColor,
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Upload progress indicator
            if (_isUploading)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 4, right: 4),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Uploading attachment...',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            // Discord-style tag suggestions appear above the composer
            _buildTagSuggestions(),
            if (_isDictating)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      color: cs.error,
                      tooltip: 'Cancel voice input',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _stopVoiceDictation(cancel: true),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Center(
                        child: VoiceActivityBars(
                          isActive: true,
                          level: _voiceLevel > 0.08 ? _voiceLevel : null,
                          barCount: 3,
                          activeColor: cs.primary,
                          inactiveColor: cs.onSurfaceVariant.withValues(alpha: 0.45),
                          maxHeight: 20,
                          barWidth: 4,
                          spacing: 4,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.stop_circle_rounded, size: 22),
                      color: cs.error,
                      tooltip: 'Done',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _stopVoiceDictation(),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Attachment button
                IconButton(
                  icon: Icon(
                    Icons.attach_file,
                    size: context.responsiveIconSize(22),
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Attach image or file',
                  onPressed: _isUploading ? null : _handleAttachment,
                ),
                // Text input field (bounded height so composer stays compact)
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    minLines: 1,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _handleSubmitted(),
                    enabled: !_isUploading,
                    decoration: InputDecoration(
                      hintText:
                          'Message... (@ person, # role, ! tag)',
                      hintMaxLines: 1,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.4),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.4),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(
                          color: cs.primary,
                          width: 1.5,
                        ),
                      ),
                      filled: true,
                      fillColor: cs.surfaceContainerLow,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
                // Voice dictation mic button
                IconButton(
                  icon: Icon(
                    _isDictating ? Icons.mic : Icons.mic_none_rounded,
                    size: context.responsiveIconSize(22),
                    color: _isDictating ? cs.error : cs.onSurfaceVariant,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: _isDictating ? 'Stop voice input' : 'Voice input',
                  onPressed: _isUploading ? null : _toggleVoiceDictation,
                ),
                const SizedBox(width: 2),
                // High-contrast Send button (never blends into dark cardColor)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: canSend
                        ? cs.primary
                        : cs.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: 'Send message',
                    icon: Icon(
                      Icons.send_rounded,
                      size: 19,
                      color: canSend
                          ? cs.onPrimary
                          : cs.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                    onPressed: canSend ? _handleSubmitted : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
