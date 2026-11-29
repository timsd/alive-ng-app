import 'dart:async';
import 'dart:typed_data';
import 'package:appwrite/appwrite.dart' as appwrite;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../config/appwrite_backend_config.dart';
import '../../constants/app_constants.dart';
import '../../services/appwrite_client.dart';
import '../../services/file_picker_facade.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../services/appwrite_meeting_file_service.dart';
import '../../services/auth_service.dart';
import '../../services/role_access_service.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/in_app_pdf_viewer.dart';
import '../../widgets/loading_widget.dart';
import '../../utils/app_exception.dart';
import '../../utils/toast_utils.dart';
import '../../widgets/custom_app_bar.dart';
import 'leader_meeting_transcription_screen.dart';

class MeetingFileSharingScreen extends StatefulWidget {
  const MeetingFileSharingScreen({super.key});

  @override
  State<MeetingFileSharingScreen> createState() =>
      _MeetingFileSharingScreenState();
}

class _MeetingFileSharingScreenState extends State<MeetingFileSharingScreen> {
  final AppwriteMeetingFileService _meetingFileService =
      AppwriteMeetingFileService.instance;
  final AuthService _authService = AuthService.instance;
  List<MeetingFile> _files = [];
  bool _isLoading = true;
  StreamSubscription? _filesSubscription;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadFiles();
    _setupRealtimeSubscription();
  }

  @override
  void dispose() {
    _filesSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _setupRealtimeSubscription() {
    // Set up real-time subscription for file changes with defensive error handling
    _filesSubscription = _meetingFileService.getMeetingFilesStream().listen(
      (files) {
        if (mounted) {
          setState(() {
            _files = files.map((json) => MeetingFile.fromJson(json)).toList();
          });
        }
      },
      onError: (err) {
        debugPrint('Meeting files stream warning: $err');
      },
    );
  }

  Future<void> _loadFiles() async {
    try {
      if (mounted) {
        setState(() => _isLoading = true);
      }

      final files = await _meetingFileService.getMeetingFiles();

      if (mounted) {
        setState(() {
          _files = files.map((json) => MeetingFile.fromJson(json)).toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ToastUtils.showError('Error loading files: $e');
      }
    }
  }

  List<MeetingFile> get _filteredFiles {
    if (_searchQuery.isEmpty) return _files;
    return _files
        .where((file) =>
            file.fileName.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            file.uploadedBy
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()) ||
            file.description.toLowerCase().contains(_searchQuery.toLowerCase()))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: CustomAppBar(
        title: 'Meeting File Sharing',
        showBackButton: true,
        showDonationButton: false,
        onBackPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(AppConstants.adminRoute);
          }
        },
        actions: [
          IconButton(
            icon: const Icon(Icons.mic_none_outlined),
            tooltip: 'Leader Scribe & Notes',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const LeaderMeetingTranscriptionScreen(),
                ),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Search Bar
          Container(
            padding: ResponsiveUtils.getResponsivePadding(context),
            color: colorScheme.surfaceContainerHighest,
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search files...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(25),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: colorScheme.surface,
              ),
              onChanged: (value) => setState(() => _searchQuery = value),
            ),
          ),

          // Files List
          Expanded(
            child: _isLoading
                ? const LoadingWidget()
                : _filteredFiles.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.folder_open,
                              size: 64,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            SizedBox(
                                height: ResponsiveUtils.getResponsiveSpacing(
                                    context, 16)),
                            Text(
                              _searchQuery.isEmpty
                                  ? 'No files shared yet'
                                  : 'No files match your search',
                              style: TextStyle(
                                fontSize: ResponsiveUtils.getResponsiveFontSize(
                                    context, 16),
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadFiles,
                        child: ListView.builder(
                          padding:
                              ResponsiveUtils.getResponsivePadding(context),
                          itemCount: _filteredFiles.length,
                          itemBuilder: (context, index) {
                            final file = _filteredFiles[index];
                            return _buildFileCard(file);
                          },
                        ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showUploadDialog,
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        icon: const Icon(Icons.upload_file),
        label: const Text('Share File'),
      ),
    );
  }

  Widget _buildFileCard(MeetingFile file) {
    final colorScheme = Theme.of(context).colorScheme;
    IconData fileIcon;
    Color fileIconColor;

    switch (file.fileType.toLowerCase()) {
      case 'pdf':
        fileIcon = Icons.picture_as_pdf;
        fileIconColor = Colors.red;
        break;
      case 'doc':
      case 'docx':
        fileIcon = Icons.description;
        fileIconColor = Colors.blue;
        break;
      case 'xls':
      case 'xlsx':
        fileIcon = Icons.table_chart;
        fileIconColor = Colors.green;
        break;
      case 'ppt':
      case 'pptx':
        fileIcon = Icons.slideshow;
        fileIconColor = Colors.orange;
        break;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
        fileIcon = Icons.image;
        fileIconColor = Colors.purple;
        break;
      default:
        fileIcon = Icons.insert_drive_file;
        fileIconColor = Colors.grey;
    }

    return Card(
      margin: EdgeInsets.only(
          bottom: ResponsiveUtils.getResponsiveSpacing(context, 12)),
      elevation: 2,
      child: InkWell(
        onTap: () => _downloadFile(file),
        borderRadius: BorderRadius.circular(
            ResponsiveUtils.getResponsiveBorderRadiusValue(context, 8)),
        child: Padding(
          padding: ResponsiveUtils.getResponsivePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    fileIcon,
                    color: fileIconColor,
                    size: ResponsiveUtils.getResponsiveIconSize(context, 32),
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.fileName,
                          style: TextStyle(
                            fontSize: ResponsiveUtils.getResponsiveFontSize(
                                context, 16),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (file.description.isNotEmpty) ...[
                          SizedBox(
                              height: ResponsiveUtils.getResponsiveSpacing(
                                  context, 4)),
                          Text(
                            file.description,
                            style: TextStyle(
                              fontSize: ResponsiveUtils.getResponsiveFontSize(
                                  context, 14),
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (value) {
                      switch (value) {
                        case 'download':
                          _downloadFile(file);
                          break;
                        case 'delete':
                          _confirmDeleteFile(file);
                          break;
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'download',
                        child: Row(
                          children: [
                            Icon(Icons.download),
                            SizedBox(width: 8),
                            Text('Download'),
                          ],
                        ),
                      ),
                      if (_canDeleteFile(file))
                        const PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete, color: Colors.red),
                              SizedBox(width: 8),
                              Text('Delete',
                                  style: TextStyle(color: Colors.red)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              SizedBox(
                  height: ResponsiveUtils.getResponsiveSpacing(context, 12)),
              Row(
                children: [
                  Icon(
                    Icons.person,
                    size: ResponsiveUtils.getResponsiveIconSize(context, 16),
                    color: colorScheme.onSurfaceVariant,
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 4)),
                  Text(
                    file.uploadedBy,
                    style: TextStyle(
                      fontSize:
                          ResponsiveUtils.getResponsiveFontSize(context, 12),
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 16)),
                  Icon(
                    Icons.access_time,
                    size: ResponsiveUtils.getResponsiveIconSize(context, 16),
                    color: colorScheme.onSurfaceVariant,
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 4)),
                  Text(
                    _formatTimeAgo(file.uploadedAt),
                    style: TextStyle(
                      fontSize:
                          ResponsiveUtils.getResponsiveFontSize(context, 12),
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 16)),
                  Icon(
                    Icons.storage,
                    size: ResponsiveUtils.getResponsiveIconSize(context, 16),
                    color: colorScheme.onSurfaceVariant,
                  ),
                  SizedBox(
                      width: ResponsiveUtils.getResponsiveSpacing(context, 4)),
                  Text(
                    _formatFileSize(file.fileSize),
                    style: TextStyle(
                      fontSize:
                          ResponsiveUtils.getResponsiveFontSize(context, 12),
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _canDeleteFile(MeetingFile file) {
    final currentUser = _authService.currentUser;
    return currentUser != null &&
        (file.uploaderId == currentUser.uid ||
            RoleAccessService.instance.canAccessAdmin());
  }

  String _formatTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inMinutes < 1) {
      return 'Just now';
    } else if (difference.inMinutes < 60) {
      return '${difference.inMinutes}m ago';
    } else if (difference.inHours < 24) {
      return '${difference.inHours}h ago';
    } else if (difference.inDays < 7) {
      return '${difference.inDays}d ago';
    } else {
      return DateFormat('MMM dd').format(dateTime);
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  void _showUploadDialog() {
    final descriptionController = TextEditingController();
    String? selectedFileName;
    Uint8List? selectedBytes;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final cs = Theme.of(ctx).colorScheme;
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
            title: Row(
              children: [
                const Expanded(child: Text('Share File')),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close',
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // File Selection
                  ListTile(
                    title: const Text('Select File'),
                    subtitle: Text(
                      selectedFileName ?? 'Tap to choose file',
                      style: TextStyle(
                        color: selectedFileName != null
                            ? Colors.green
                            : Colors.grey,
                      ),
                    ),
                    leading: const Icon(Icons.attach_file),
                    onTap: () async {
                      try {
                        FilePickerResult? result =
                            await FilePicker.platform.pickFiles(
                          allowMultiple: false,
                          withData: true,
                        );

                        if (result != null && result.files.isNotEmpty) {
                          final file = result.files.single;
                          setDialogState(() {
                            selectedFileName = file.name;
                            selectedBytes = file.bytes;
                          });
                        }
                      } catch (e) {
                        if (mounted) {
                          ToastUtils.showError('Error selecting file: $e');
                        }
                      }
                    },
                  ),
                  SizedBox(
                      height: ResponsiveUtils.getResponsiveSpacing(context, 16)),
                  TextField(
                    controller: descriptionController,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                      border: OutlineInputBorder(),
                      hintText: 'Brief description of the file...',
                    ),
                    maxLines: 2,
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
                        onPressed:
                            selectedBytes != null && selectedFileName != null
                                ? () async {
                                    Navigator.pop(ctx);
                                    await _uploadFileBytes(
                                      selectedBytes!,
                                      selectedFileName!,
                                      descriptionController.text,
                                    );
                                  }
                                : null,
                        child: const Text('Share'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _uploadFileBytes(
      Uint8List data, String fileName, String description) async {
    try {
      // Show loading indicator
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('Uploading file...'),
            ],
          ),
        ),
      );

      await _meetingFileService.uploadMeetingFileBytes(
        data,
        fileName: fileName,
        description: description,
        uploaderId: _authService.currentUser?.uid ?? '',
        uploadedBy: _authService.currentUser?.email ?? 'Unknown',
      );

      // Close loading dialog
      if (mounted) {
        Navigator.pop(context);
        ToastUtils.showSuccess('File shared successfully!');
      }
    } catch (e) {
      // Close loading dialog
      if (mounted) {
        Navigator.pop(context);
        ToastUtils.showError('Error uploading file: $e');
      }
    }
  }

  bool _isOpeningFile = false;

  Future<void> _downloadFile(MeetingFile file) async {
    if (_isOpeningFile) return;
    _isOpeningFile = true;

    // Show a clean in-app progress dialog instead of a premature green toast
    // or launching Chrome before verifying the file exists.
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          content: Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Opening ${file.fileName}...',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }

    void closeProgressDialog() {
      if (mounted && Navigator.of(context, rootNavigator: false).canPop()) {
        Navigator.of(context, rootNavigator: false).pop();
      }
    }

    try {
      final storage = appwrite.Storage(appwriteClient);
      String bucketId = AppwriteBackendConfig.meetingFilesBucketId;
      String fileId = file.filePath.trim();

      // Extract bucketId & fileId from fileUrl if present
      final uri = Uri.tryParse(file.fileUrl.isNotEmpty ? file.fileUrl : fileId);
      final isAppwriteStorageUrl =
          uri != null && uri.pathSegments.contains('buckets');
      if (isAppwriteStorageUrl) {
        final segs = uri.pathSegments;
        final bIdx = segs.indexOf('buckets');
        final fIdx = segs.indexOf('files');
        if (bIdx + 1 < segs.length) bucketId = segs[bIdx + 1];
        if (fIdx + 1 < segs.length) fileId = segs[fIdx + 1];
      }

      Uint8List? bytes;
      int? lastErrorCode;
      String? lastErrorType;

      if (fileId.isNotEmpty && !fileId.startsWith('http')) {
        final candidateBuckets = <String>[
          bucketId,
          if (bucketId != AppwriteBackendConfig.contentMediaBucketId)
            AppwriteBackendConfig.contentMediaBucketId,
        ];
        for (final candidateBucket in candidateBuckets) {
          try {
            bytes = await storage.getFileDownload(
              bucketId: candidateBucket,
              fileId: fileId,
            );
            if (bytes.isNotEmpty) break;
          } on appwrite.AppwriteException catch (e) {
            lastErrorCode = e.code;
            lastErrorType = e.type;
          } catch (_) {}
        }
      }

      closeProgressDialog();

      if (bytes != null && bytes.isNotEmpty) {
        final lowerName = file.fileName.toLowerCase();
        if (lowerName.endsWith('.pdf') && mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => InAppPdfViewerScreen(
                title: file.fileName,
                pdfBytes: bytes,
              ),
            ),
          );
          return;
        }
        if ((lowerName.endsWith('.png') ||
                lowerName.endsWith('.jpg') ||
                lowerName.endsWith('.jpeg') ||
                lowerName.endsWith('.webp') ||
                lowerName.endsWith('.gif')) &&
            mounted) {
          await _showImagePreviewDialog(file, bytes);
          return;
        }
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                bytes,
                name: file.fileName,
                mimeType: _mimeTypeForFileName(file.fileName),
              ),
            ],
            fileNameOverrides: [file.fileName],
            subject: file.fileName,
          ),
        );
        return;
      }

      // If this is an Appwrite storage file and the server returned 404 /
      // storage_file_not_found, NEVER open Chrome to a raw JSON 404 page or
      // display a misleading green "Downloading" toast.
      final isMissingFile = lastErrorCode == 404 ||
          lastErrorType == 'storage_file_not_found' ||
          isAppwriteStorageUrl ||
          (fileId.isNotEmpty && !fileId.startsWith('http'));

      if (isMissingFile) {
        if (mounted) {
          await _showMissingFileDialog(file);
        }
        return;
      }

      // External non-Appwrite link fallback
      final externalUri = Uri.tryParse(file.fileUrl.trim());
      if (externalUri != null && await canLaunchUrl(externalUri)) {
        await launchUrl(externalUri, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        ToastUtils.showError('Could not open "${file.fileName}".');
      }
    } catch (e) {
      closeProgressDialog();
      if (mounted) {
        ToastUtils.showError('Unable to open "${file.fileName}". Please try again.');
      }
    } finally {
      _isOpeningFile = false;
    }
  }

  Future<void> _showImagePreviewDialog(MeetingFile file, Uint8List bytes) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(18, 12, 8, 8),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  file.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          content: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(bytes, fit: BoxFit.contain),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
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
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await SharePlus.instance.share(
                          ShareParams(
                            files: [
                              XFile.fromData(
                                bytes,
                                name: file.fileName,
                                mimeType: _mimeTypeForFileName(file.fileName),
                              ),
                            ],
                            fileNameOverrides: [file.fileName],
                            subject: file.fileName,
                          ),
                        );
                      },
                      icon: const Icon(Icons.share_rounded, size: 17),
                      label: const Text('Save / Share'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showMissingFileDialog(MeetingFile file) async {
    final canDelete = _canDeleteFile(file);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              Icon(Icons.file_present_rounded, color: cs.error),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'File Unavailable',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: Text(
            '"${file.fileName}" is no longer available in cloud storage (it may have been removed or predated the server storage migration).',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: canDelete
              ? [
                  SizedBox(
                    width: double.maxFinite,
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: cs.error,
                              side: BorderSide(color: cs.error.withValues(alpha: 0.6)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () async {
                              Navigator.of(ctx).pop();
                              await _deleteFile(file);
                            },
                            icon: const Icon(Icons.delete_outline_rounded, size: 17),
                            label: const Text('Remove Broken Entry'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ]
              : const [],
        );
      },
    );
  }

  String _mimeTypeForFileName(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'pdf':
        return 'application/pdf';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'md':
        return 'text/markdown';
      case 'txt':
        return 'text/plain';
      default:
        return 'application/octet-stream';
    }
  }

  void _confirmDeleteFile(MeetingFile file) {
    showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              const Expanded(child: Text('Delete File')),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: Text('Are you sure you want to delete "${file.fileName}"?'),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.error,
                        side: BorderSide(color: cs.error.withValues(alpha: 0.6)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _deleteFile(file);
                      },
                      child: const Text('Delete'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteFile(MeetingFile file) async {
    try {
      // Delete from cloud storage, database and offline cache.
      await _meetingFileService.deleteMeetingFile(file.id, file.filePath);

      if (mounted) {
        ToastUtils.showSuccess('File deleted successfully');
        await _loadFiles();
      }
    } catch (e) {
      if (mounted) {
        ToastUtils.showError(e is AppException ? e.message : 'Could not delete this file. Please try again.');
      }
    }
  }
}

class MeetingFile {
  final String id;
  final String fileName;
  final String filePath;
  final String fileUrl;
  final String fileType;
  final int fileSize;
  final String description;
  final String uploadedBy;
  final String uploaderId;
  final DateTime uploadedAt;

  MeetingFile({
    required this.id,
    required this.fileName,
    required this.filePath,
    this.fileUrl = '',
    required this.fileType,
    required this.fileSize,
    required this.description,
    required this.uploadedBy,
    required this.uploaderId,
    required this.uploadedAt,
  });

  factory MeetingFile.fromJson(Map<String, dynamic> json) {
    DateTime uploadedAt;
    final rawUploadedAt = json['uploaded_at'] ?? json['created_at'];
    if (rawUploadedAt is String) {
      uploadedAt = DateTime.tryParse(rawUploadedAt) ?? DateTime.now();
    } else if (rawUploadedAt is DateTime) {
      uploadedAt = rawUploadedAt;
    } else {
      uploadedAt = DateTime.now();
    }

    return MeetingFile(
      id: (json['id'] ?? json['\$id'] ?? json['file_name'] ?? '').toString(),
      fileName: json['file_name'] ?? json['name'] ?? '',
      filePath: json['file_path'] ?? json['file_url'] ?? '',
      fileUrl: (json['file_url'] ?? '').toString(),
      fileType: json['file_type'] ?? '',
      fileSize: (json['file_size'] is num) ? (json['file_size'] as num).toInt() : 0,
      description: json['description'] ?? '',
      uploadedBy: json['uploaded_by'] ?? '',
      uploaderId: json['uploader_id'] ?? '',
      uploadedAt: uploadedAt,
    );
  }
}
