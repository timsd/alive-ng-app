import 'dart:async';
import 'package:appwrite/appwrite.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../config/appwrite_backend_config.dart';
import '../../config/meeting_links_config.dart';
import '../../constants/chapters.dart';
import '../../services/appwrite_client.dart';
import '../../models/chat_models.dart';
import '../../models/meeting_models.dart';
import '../../providers/appwrite_auth_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/meeting_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/alive_scribe_service.dart';
import '../../services/appwrite_meeting_file_service.dart';
import '../../services/auth_service.dart';
import '../../services/chat_service.dart';
import '../../services/email_service.dart';
import '../../services/platform/app_store_helper.dart';
import '../../services/platform/media_permission_adapter.dart';
import '../../services/ports/meeting_gateway.dart';
import '../../services/role_access_service.dart';
import '../../utils/display_name_utils.dart';
import '../../utils/docx_report_generator.dart';
import '../../widgets/custom_app_bar.dart';
import '../../utils/error_handler.dart';
import '../../utils/navigation_keys.dart';
import '../../utils/toast_utils.dart';
import '../admin/leader_meeting_transcription_screen.dart';
import 'components/meeting_breakout_banner.dart';
import 'components/meeting_breakout_sheet.dart';
import 'components/meeting_chat_sheet.dart';
import 'components/meeting_control_bar.dart';
import 'components/meeting_more_actions_sheet.dart';
import 'components/meeting_participant_actions_sheet.dart';
import 'components/meeting_participants_list.dart';
import 'components/meeting_prejoin_lobby.dart';
import 'components/meeting_projector_view.dart';
import 'components/meeting_stage_view.dart';
import '../../l10n/l10n_extensions.dart';

class LiveKitMeetingScreen extends ConsumerStatefulWidget {
  final MeetingType? meetingType;
  final String? customRoomName;
  final bool isModerator;
  final bool autoJoin;

  const LiveKitMeetingScreen({
    super.key,
    this.meetingType,
    this.customRoomName,
    this.isModerator = false,
    this.autoJoin = false,
  });

  /// Disposes any retained ALIVE Scribe session (safe to invoke from PiP overlay).
  static void disposeGlobalRetainedScribe() =>
      _LiveKitMeetingScreenState.disposeGlobalRetainedScribe();

  /// Auto-saves any unsaved retained Scribe transcript before disposing.
  static Future<void> saveAndDisposeGlobalRetainedScribe({
    String? roomTitle,
  }) =>
      _LiveKitMeetingScreenState.saveAndDisposeGlobalRetainedScribe(
        roomTitle: roomTitle,
      );

  @override
  ConsumerState<LiveKitMeetingScreen> createState() =>
      _LiveKitMeetingScreenState();
}

class _LiveKitMeetingScreenState extends ConsumerState<LiveKitMeetingScreen> {
  late final TextEditingController _roomController;
  final ChatService _chatService = ChatService();
  List<ChatChannel> _availableChannels = [];
  bool _isLoadingChannels = false;
  bool _isJoining = false;
  bool _isLeaving = false;
  bool _isBroadcasting = false;
  String _streamingPlatforms = 'youtube';
  bool _notifyMembers = false;
  String _targetAudience = 'general';
  String _selectedTargetChapter = ChapterConstants.availableChapters.first;
  bool _requireHostApproval = false;
  bool _isLocalHost = false;
  bool _isLocalCoHost = false;
  bool _isLocalScreenSharePermitted = false;
  bool _isGalleryView = false;
  String? _activeEgressId;
  StreamSubscription<String>? _moderationSub;
  StreamSubscription<Map<String, dynamic>>? _dataChannelSub;
  StreamSubscription<MeetingSession>? _sessionSub;
  Timer? _breakoutUiTicker;

  // In-Meeting Real-time Chat
  final List<InMeetingChatMessage> _inMeetingChatMessages = [];
  int _unreadChatCount = 0;
  bool _isChatSheetOpen = false;
  bool _isChatLockedByHost = false;
  final TextEditingController _inMeetingChatController = TextEditingController();
  final ScrollController _chatScrollController = ScrollController();

  // ALIVE Scribe background transcription & intelligence
  // Preserved across PiP minimize/restore so transcript is never wiped mid-meeting.
  static AliveScribeService? _retainedScribeService;
  static String? _retainedScribeRoom;
  MeetingGateway? _gateway;
  AliveScribeService? _scribeService;
  bool _isScribeRecording = false;
  bool _hasAutoStartedScribe = false;
  bool _hasSavedMinutesForSession = false;
  bool _isSavingMinutes = false;
  String? _savedMinutesFileName;

  /// Disposes any retained ALIVE Scribe session (safe to invoke from PiP overlay).
  static void disposeGlobalRetainedScribe() {
    final active = _retainedScribeService;
    _retainedScribeService = null;
    _retainedScribeRoom = null;
    active?.dispose();
  }

  /// Auto-saves any unsaved retained Scribe transcript before disposing (e.g. PiP leave).
  static Future<void> saveAndDisposeGlobalRetainedScribe({
    String? roomTitle,
  }) async {
    final active = _retainedScribeService;
    final room = (roomTitle?.trim().isNotEmpty == true)
        ? roomTitle!.trim()
        : (_retainedScribeRoom ?? 'ALIVE Meeting');
    _retainedScribeService = null;
    _retainedScribeRoom = null;
    if (active == null) return;
    try {
      if (active.isListening) {
        await active.stopListening();
      }
      if (active.transcript.isNotEmpty) {
        final existing = await AppwriteMeetingFileService.instance
            .findExistingMeetingMinutes(roomTitle: room);
        if (existing == null) {
          final officialJson = active.generateOfficialMinutesJson(
            meetingTitle: room,
            meetingType: 'Meeting',
          );
          final bytes = await DocxReportGenerator.generateMeetingMinutesDocx(
            meetingTitle: room,
            meetingType: 'Meeting',
            markdownContent: officialJson,
          );
          final dateClean = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
          final sanitized = room.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
          final user = AuthService.instance.currentUser;
          await AppwriteMeetingFileService.instance.uploadMeetingFileBytes(
            bytes,
            fileName: 'Minutes_${sanitized}_$dateClean.docx',
            description: 'Auto-saved minutes & transcript for "$room".',
            uploaderId: user?.uid ?? 'alive-scribe',
            uploadedBy: user?.displayName ?? 'ALIVE Scribe',
          );
        }
      }
    } catch (e) {
      debugPrint('[ALIVE Scribe] PiP auto-save note: $e');
    } finally {
      active.dispose();
    }
  }

  void _disposeRetainedScribe() {
    final active = _scribeService ?? _retainedScribeService;
    _scribeService = null;
    _retainedScribeService = null;
    _retainedScribeRoom = null;
    active?.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Resolve default notification target chapter from user's assigned chapter if present
    final profile = ref.read(currentUserProfileProvider).value;
    final userChapter = profile?.chapterId?.trim() ?? profile?.localChapter?.trim();
    if (userChapter != null &&
        userChapter.isNotEmpty &&
        ChapterConstants.availableChapters.contains(userChapter)) {
      _selectedTargetChapter = userChapter;
    }
    _roomController = TextEditingController(text: _initialRoomName());
    _loadAvailableChannels();
    _loadStreamingPlatformSetting();
    // Ensure meeting overlay is dismissed when opening full meeting screen
    if (widget.autoJoin) {
      // Joining an already-ongoing meeting: do not re-notify or show host setup.
      _notifyMembers = false;
      _requireHostApproval = false;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(isMeetingMinimizedProvider.notifier).state = false;
      if (widget.autoJoin &&
          !ref.read(meetingGatewayProvider).currentSession.isConnected) {
        _joinMeeting(ref.read(meetingGatewayProvider));
      }
    });

    _breakoutUiTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final session = ref.read(meetingGatewayProvider).currentSession;
      if (session.isBreakoutActive && session.breakoutEndsAt != null) {
        setState(() {});
      }
    });

    final gateway = ref.read(meetingGatewayProvider);
    _gateway = gateway;

    _sessionSub = gateway.sessionStream.listen((session) {
      if (!mounted) return;
      final activeNotifier = ref.read(hasActiveMeetingSessionProvider.notifier);
      if (activeNotifier.state != session.isConnected) {
        activeNotifier.state = session.isConnected;
      }
      if (session.isConnected) {
        _ensureScribeInitialized(gateway);
        if (session.isInBreakoutRoom) {
          // Breakout Sub-room: Pause plenary recording to keep private group chats separate
          if (_isScribeRecording) {
            _stopScribeRecording(isRemoteTrigger: true);
          }
        } else {
          // Main Plenary Room: Automatically resume or start scribe when attendees are present
          if (!_hasAutoStartedScribe && !_isScribeRecording && session.participants.length >= 2) {
            _hasAutoStartedScribe = true;
            _startScribeRecording(showNotice: true);
          }
        }
      }
    });

    _dataChannelSub = gateway.dataChannelMessagesStream.listen((data) {
      if (!mounted) return;
      if (data['action'] == 'in_meeting_chat') {
        final msg = InMeetingChatMessage.fromJson(data, isLocal: false);
        final currentUid = ref.read(currentUserProvider)?.uid ?? '';
        final targetId = msg.targetUserId;
        final isPublic = targetId == null || targetId.isEmpty || targetId == 'everyone';
        final isForMe = targetId == currentUid || msg.senderId == currentUid;

        if (isPublic || isForMe) {
          if (!_inMeetingChatMessages.any((m) => m.id == msg.id)) {
            setState(() {
              _inMeetingChatMessages.add(msg);
              if (!_isChatSheetOpen) {
                _unreadChatCount++;
              }
            });
            _scrollChatToBottom();
          }
        }
      } else if (data['type'] == 'alive_scribe_control') {
        if (data['isHost'] == false) return;
        final action = data['action'];
        if (action == 'start_recording') {
          if (!_isScribeRecording) {
            _startScribeRecording(isRemoteTrigger: true);
          }
        } else if (action == 'stop_recording') {
          if (_isScribeRecording) {
            _stopScribeRecording(isRemoteTrigger: true);
          }
        }
      } else if (data['action'] == 'in_meeting_chat_lock') {
        final isLocked = data['isLocked'] == true;
        setState(() {
          _isChatLockedByHost = isLocked;
        });
        _showMessage(isLocked
            ? 'Meeting chat has been locked by the host.'
            : 'Meeting chat has been unlocked by the host.');
      } else if (data['action'] == 'in_meeting_chat_clear') {
        setState(() {
          _inMeetingChatMessages.clear();
          _unreadChatCount = 0;
        });
        _showMessage('Meeting chat transcript cleared by host.');
      }
    });
    _moderationSub = gateway.moderationPromptsStream.listen((event) {
      if (!mounted) return;
      if (event == 'ask_unmute') {
        _showUnmuteRequestDialog(gateway);
      } else if (event == 'ask_video') {
        _showVideoRequestDialog(gateway);
      } else if (event == 'muted_by_host') {
        _showMessage('The host has muted your microphone.');
      } else if (event == 'video_stopped_by_host') {
        _showMessage('The host has stopped your video.');
      } else if (event == 'granted_host') {
        setState(() {
          _isLocalHost = true;
          _isLocalCoHost = false;
        });
        _showMessage('You are now the Host of this meeting.');
      } else if (event == 'transferred_host') {
        setState(() {
          _isLocalHost = false;
          _isLocalCoHost = true;
        });
        _showMessage('Host role transferred. You are now a Co-Host.');
      } else if (event == 'granted_cohost') {
        setState(() => _isLocalCoHost = true);
        _showMessage('You are now a co-host of this meeting.');
      } else if (event == 'revoked_cohost') {
        setState(() => _isLocalCoHost = false);
        _showMessage('Your co-host permissions were revoked by the host.');
      } else if (event == 'granted_screenshare') {
        setState(() => _isLocalScreenSharePermitted = true);
        _showMessage('The host has granted you permission to share your screen.');
      } else if (event == 'revoked_screenshare') {
        setState(() => _isLocalScreenSharePermitted = false);
        _showMessage('The host has revoked your screen share permission.');
      } else if (event == 'removed_by_host') {
        setState(() {
          _isLocalCoHost = false;
          _isLocalScreenSharePermitted = false;
          _isGalleryView = false;
        });
        _showMessage('You have been removed from the meeting by the host.');
      } else if (event == 'ended_by_host') {
        setState(() {
          _isLocalCoHost = false;
          _isLocalScreenSharePermitted = false;
          _isGalleryView = false;
        });
        _showMessage('The meeting has been ended for all by the host.');
        _autoSaveAndPromptMinutes();
      } else if (event == 'admitted_by_host') {
        _showMessage('You have been admitted to the meeting room.');
      } else if (event == 'declined_by_host') {
        _showDeclinedDialog();
      } else if (event == 'breakout_started') {
        _showMessage('Breakout rooms are now open! Tap "Breakout Rooms" to join.');
      } else if (event.startsWith('breakout_assigned:')) {
        final raw = event.substring('breakout_assigned:'.length);
        final parts = raw.split('|');
        final roomId = parts.isNotEmpty ? parts[0] : '';
        final roomName = parts.length > 1 ? parts[1] : 'Breakout Room';
        _showBreakoutAssignmentDialog(gateway, roomId, roomName);
      } else if (event == 'breakout_closed') {
        _showMessage('Breakout rooms closed by host. Returning to Main Room...');
      } else if (event.startsWith('breakout_broadcast:')) {
        final msg = event.substring('breakout_broadcast:'.length);
        _showMessage('Host Announcement: $msg');
      } else if (event.startsWith('breakout_help:')) {
        final raw = event.substring('breakout_help:'.length);
        final parts = raw.split('|');
        final roomId = parts.isNotEmpty ? parts[0] : '';
        final roomName = parts.length > 1 ? parts[1] : 'Breakout Room';
        final requester = parts.length > 2 ? parts[2] : 'Participant';
        _showBreakoutHelpRequestDialog(gateway, roomId, roomName, requester);
      }
    });
  }

  String _initialRoomName() {
    if (widget.customRoomName != null) return widget.customRoomName!;
    if (widget.meetingType != null) {
      return widget.meetingType!.displayName;
    }
    return 'ALIVE Meeting';
  }

  String _getRoomSlug() {
    final custom = widget.customRoomName?.trim();
    if (custom != null && custom.isNotEmpty) {
      return custom.replaceAll(' ', '-').toLowerCase();
    }
    if (widget.meetingType != null) {
      return AliveMeetConfig.roomFor(widget.meetingType!);
    }
    final text = _roomController.text.trim();
    if (text.isEmpty) return 'alive-meet';
    return text.replaceAll(' ', '-').toLowerCase();
  }

  bool _isMinimizing = false;

  void _minimizeMeeting() {
    if (_isMinimizing || !mounted) return;
    _isMinimizing = true;
    ref.read(isMeetingMinimizedProvider.notifier).state = true;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/home');
    }
  }

  void _ensureScribeInitialized(MeetingGateway gateway) {
    final currentRoom = gateway.currentSession.roomName.trim().isNotEmpty
        ? gateway.currentSession.roomName.trim()
        : _roomController.text.trim();
    if (_scribeService != null) return;
    if (_retainedScribeService != null &&
        _retainedScribeRoom != null &&
        _retainedScribeRoom == currentRoom) {
      _scribeService = _retainedScribeService;
      _isScribeRecording = _scribeService!.isListening;
      _hasAutoStartedScribe = _isScribeRecording || _scribeService!.transcript.isNotEmpty;
      return;
    }
    if (_retainedScribeService != null && _retainedScribeRoom != currentRoom) {
      _retainedScribeService!.dispose();
      _retainedScribeService = null;
      _retainedScribeRoom = null;
    }
    final user = ref.read(currentUserProvider);
    final userId = user?.uid ?? 'user_${DateTime.now().millisecondsSinceEpoch}';
    final userName = user?.displayNameOrFallback ?? 'Attendee';
    final isLeader = RoleAccessService.instance.canStartConferencing() ||
        widget.isModerator ||
        _isLocalHost;
    final role = isLeader ? 'Host Leader' : 'Council Member';

    _scribeService = AliveScribeService(
      gateway: gateway,
      localUserId: userId,
      localUserName: userName,
      localUserRole: role,
    );
    _retainedScribeService = _scribeService;
    _retainedScribeRoom = currentRoom;
  }

  bool get _canControlScribeForRoom =>
      RoleAccessService.instance.canStartConferencing() ||
      widget.isModerator ||
      _isLocalHost ||
      _isLocalCoHost;

  Future<void> _startScribeRecording({bool isRemoteTrigger = false, bool showNotice = false}) async {
    final gateway = ref.read(meetingGatewayProvider);
    _gateway = gateway;
    _ensureScribeInitialized(gateway);
    if (_scribeService == null) return;

    bool started = true;
    if (!_scribeService!.isListening) {
      started = await _scribeService!.startListening();
    }
    if (!started) {
      if (mounted) {
        setState(() => _isScribeRecording = false);
        _showMessage(
          'Microphone speech recognition could not start. Check mic permission and try again.',
        );
      }
      return;
    }
    if (mounted) {
      setState(() => _isScribeRecording = true);
    }

    if (!isRemoteTrigger && _canControlScribeForRoom) {
      gateway.sendDataChannelMessage({
        'type': 'alive_scribe_control',
        'action': 'start_recording',
        'isHost': true,
      });
    }

    if (showNotice && mounted) {
      _showMessage('ALIVE Scribe recording active in background.');
    }
  }

  Future<void> _stopScribeRecording({bool isRemoteTrigger = false}) async {
    if (_scribeService != null && _scribeService!.isListening) {
      await _scribeService!.stopListening();
    }
    if (mounted) {
      setState(() => _isScribeRecording = false);
    }

    if (!isRemoteTrigger && mounted && _canControlScribeForRoom) {
      final gateway = ref.read(meetingGatewayProvider);
      _gateway = gateway;
      gateway.sendDataChannelMessage({
        'type': 'alive_scribe_control',
        'action': 'stop_recording',
        'isHost': true,
      });
    }

    if (!isRemoteTrigger &&
        _scribeService != null &&
        _scribeService!.transcript.isNotEmpty &&
        !_hasSavedMinutesForSession) {
      unawaited(_autoSaveAndPromptMinutes());
    }
  }

  Future<void> _toggleScribeRecording() async {
    if (_isScribeRecording) {
      await _stopScribeRecording();
      _showMessage('ALIVE Scribe recording paused.');
    } else {
      await _startScribeRecording(showNotice: true);
    }
  }

  void _openScribeScreen() {
    if (!mounted) return;
    final gateway = ref.read(meetingGatewayProvider);
    _gateway = gateway;
    _ensureScribeInitialized(gateway);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LeaderMeetingTranscriptionScreen(
          initialMeetingTitle:
              widget.meetingType?.displayName ?? _roomController.text,
          initialRoomName: _roomController.text.trim(),
          initialMeetingType: widget.meetingType?.displayName,
          scribeService: _scribeService,
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void _showAlreadySavedNotesNotice() {
    if (!mounted) return;
    final messenger =
        rootScaffoldMessengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final capturedScribe = _scribeService;
    final capturedTitle =
        widget.meetingType?.displayName ?? _roomController.text;
    final capturedRoom = _roomController.text.trim();
    final capturedType = widget.meetingType?.displayName;
    messenger.clearSnackBars();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Meeting notes already saved for this session ($_savedMinutesFileName)',
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'View Notes',
          textColor: const Color(0xFF38BDF8),
          onPressed: () {
            messenger.hideCurrentSnackBar();
            if (mounted) {
              _openScribeScreen();
            } else {
              rootNavigatorKey.currentState?.push(
                MaterialPageRoute(
                  builder: (_) => LeaderMeetingTranscriptionScreen(
                    initialMeetingTitle: capturedTitle,
                    initialRoomName: capturedRoom,
                    initialMeetingType: capturedType,
                    scribeService: capturedScribe,
                  ),
                ),
              );
            }
          },
        ),
        duration: const Duration(seconds: 4),
      ),
    );
    // Explicitly close after 4s even when Android accessibility services are
    // enabled (which otherwise pin SnackBars with an action forever).
    Timer(const Duration(seconds: 4), () {
      try {
        controller.close();
      } catch (_) {}
    });
  }

  Future<void> _autoSaveAndPromptMinutes() async {
    final scribe = _scribeService;
    if (scribe == null || scribe.transcript.isEmpty) return;

    if (_isSavingMinutes) return;

    final roomTitle = widget.meetingType?.displayName ?? _roomController.text.trim();

    // 1. In-memory session deduplication check
    if (_hasSavedMinutesForSession && _savedMinutesFileName != null) {
      if (!mounted) return;
      _showAlreadySavedNotesNotice();
      return;
    }

    _isSavingMinutes = true;

    // 2. Cloud storage deduplication check: check if any participant already saved minutes
    try {
      final existing = await AppwriteMeetingFileService.instance
          .findExistingMeetingMinutes(roomTitle: roomTitle);
      if (existing != null) {
        _hasSavedMinutesForSession = true;
        _savedMinutesFileName = existing['file_name']?.toString() ?? 'Meeting Notes';
        _isSavingMinutes = false;
        if (!mounted) return;
        _showAlreadySavedNotesNotice();
        return;
      }
    } catch (e) {
      debugPrint('[ALIVE Scribe] Check for existing meeting minutes: $e');
    }

    try {
      if (scribe.isListening) {
        await scribe.stopListening();
        if (mounted) setState(() => _isScribeRecording = false);
      }
    } catch (_) {}

    final meetingTypeStr = widget.meetingType?.displayName ?? 'Meeting';

    final markdown = scribe.generateMarkdownMinutes(
      meetingTitle: roomTitle,
      meetingType: meetingTypeStr,
    );

    if (markdown.trim().isEmpty) {
      _isSavingMinutes = false;
      return;
    }

    final officialMinutesJson = scribe.generateOfficialMinutesJson(
      meetingTitle: roomTitle,
      meetingType: meetingTypeStr,
    );

    final bytes = await DocxReportGenerator.generateMeetingMinutesDocx(
      meetingTitle: roomTitle,
      meetingType: meetingTypeStr,
      markdownContent: officialMinutesJson,
    );
    final dateClean = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final sanitizedTitle = roomTitle.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final fileName = 'Minutes_${sanitizedTitle}_$dateClean.docx';

    final user = AuthService.instance.currentUser;
    final uploaderId = user?.uid ?? 'alive-scribe';
    final uploaderName = user?.displayName ?? 'ALIVE Scribe';

    try {
      await AppwriteMeetingFileService.instance.uploadMeetingFileBytes(
        bytes,
        fileName: fileName,
        description: 'Auto-saved minutes & transcript for "$roomTitle".',
        uploaderId: uploaderId,
        uploadedBy: uploaderName,
      );
      _hasSavedMinutesForSession = true;
      _savedMinutesFileName = fileName;
      debugPrint('[ALIVE Scribe] Meeting minutes auto-saved to files: $fileName');

      // Auto-copy ALIVE Board of Directors if this session was on a Board Meeting channel
      final isBoard = widget.meetingType == MeetingType.board ||
          meetingTypeStr.toLowerCase().contains('board') ||
          roomTitle.toLowerCase().contains('board') ||
          _roomController.text.toLowerCase().contains('board');

      if (isBoard) {
        try {
          await EmailService.instance.sendBoardMeetingMinutesEmail(
            meetingTitle: roomTitle,
            markdownMinutes: markdown,
            docxFileName: fileName,
          );
          debugPrint(
              '[ALIVE Scribe] Board meeting minutes emailed to aliveng.bod@alivenigeria.org');
        } catch (emailErr) {
          debugPrint('[ALIVE Scribe] Note sending board email: $emailErr');
          if (mounted) {
            _showMessage(
              'Minutes saved to Meeting Files, but Board email delivery failed. You can share the document manually.',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[ALIVE Scribe] Note saving minutes to files: $e');
    } finally {
      _isSavingMinutes = false;
    }

    if (!mounted) {
      if (_hasSavedMinutesForSession && _savedMinutesFileName != null) {
        rootScaffoldMessengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(
              'Meeting minutes auto-saved ($_savedMinutesFileName)',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.verified_rounded, color: Color(0xFF10B981)),
            SizedBox(width: 8),
            Expanded(child: Text('Meeting Minutes Saved')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ALIVE Scribe captured ${scribe.transcript.length} transcript entries and automatically synthesized the meeting minutes.',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Theme.of(ctx).dividerColor),
              ),
              child: Row(
                children: [
                  const Icon(Icons.description_rounded, size: 20, color: Color(0xFFD49B28)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      fileName,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'File saved to Meeting Files. You can share or download a copy now:',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.close),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.share_rounded, size: 16),
            label: const Text('Share Minutes'),
            onPressed: () async {
              await SharePlus.instance.share(
                ShareParams(
                  text: markdown,
                  subject: '$roomTitle - Minutes',
                ),
              );
            },
          ),
          FilledButton.icon(
            icon: const Icon(Icons.draw_rounded, size: 16),
            label: const Text('View Minutes'),
            onPressed: () {
              Navigator.of(ctx).pop();
              _openScribeScreen();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _joinMeeting(MeetingGateway gateway) async {
    if (_isJoining) return;
    _hasSavedMinutesForSession = false;
    _savedMinutesFileName = null;

    final roomName = _roomController.text.trim();
    if (roomName.isEmpty) {
      _showMessage('Enter a room name before joining.');
      return;
    }

    final user = ref.read(currentUserProvider);
    if (user == null) {
      _showMessage('Please sign in before joining a meeting.');
      return;
    }

    setState(() => _isJoining = true);

    try {
      final canNotifyMembers = RoleAccessService.instance.canStartConferencing() ||
          RoleAccessService.instance.canAccessAdmin() ||
          widget.isModerator;
      final roomSlug = _getRoomSlug();
      final roomTitle = widget.meetingType?.displayName ?? roomName;
      final currentAvatar = ref.read(currentUserAvatarUrlProvider);

      // Run media permission check IN PARALLEL with token minting & LiveKit
      // WebSocket connect (we join muted & camera-off by default, so there is
      // zero reason to stall server connection while waiting on OS dialogs).
      final permissionFuture = MediaPermissionService.requestMediaPermissions()
          .timeout(const Duration(seconds: 6))
          .catchError((_) => false);

      await gateway.executionAndJoin(
        roomName: roomSlug,
        userId: user.uid,
        userName: user.displayNameOrFallback,
        meetingType: widget.meetingType?.name ?? 'general',
        notifyMembers: canNotifyMembers && _notifyMembers,
        meetingTitle: roomTitle,
        targetAudience: _targetAudience,
        targetChapter: _targetAudience == 'chapter' ? _selectedTargetChapter : null,
        isWaitingRoomEnabled: _requireHostApproval,
        avatarUrl: currentAvatar,
      );

      unawaited(permissionFuture);
      // User gesture: Unlock audio playback & speaker routing concurrently
      unawaited(gateway.unlockAudio().catchError((_) {}));
    } catch (e) {
      final errStr = e.toString();
      debugPrint('[LiveKitMeetingScreen] Join error: $e');

      // Extract user-friendly error message
      String errorMessage =
          'ALIVE Meet could not be joined. Please check your connection and try again.';
      if (errStr.contains('certificate') ||
          errStr.contains('SSL') ||
          errStr.contains('TLS')) {
        errorMessage =
            'SSL certificate error. The LiveKit server certificate may be self-signed or expired.';
      } else if (errStr.contains('timeout')) {
        errorMessage =
            'Connection timed out. Please check your internet connection.';
      } else if (errStr.contains('Token not found')) {
        errorMessage =
            'Failed to generate meeting token. Please try again later.';
      } else if (errStr.contains('No element') ||
          errStr.contains('Bad state')) {
        errorMessage =
            'ALIVE Meet connection interrupted. Please check your network and try again.';
      } else if (errStr.contains('permission') ||
          errStr.contains('NotAllowedError') ||
          errStr.contains('device') ||
          errStr.contains('NotFound') ||
          errStr.contains('not detected')) {
        errorMessage =
            'Microphone or camera not detected. Joining in listen-only mode.';
      } else if (e is Exception) {
        final cleanMsg = errStr.replaceAll('Exception: ', '').trim();
        if (cleanMsg.isNotEmpty && cleanMsg.length < 120) {
          errorMessage = cleanMsg;
        }
      }
      _showMessage(errorMessage);
    } finally {
      if (mounted) setState(() => _isJoining = false);
    }
  }

  void _showDeclinedDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.info_outline, color: Colors.orange),
            SizedBox(width: 8),
            Text('Admission Declined'),
          ],
        ),
        content: const Text(
          'The meeting host did not admit you to this meeting session. If you believe this is a mistake, please reach out to your leader or coordinator.',
        ),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              if (mounted) Navigator.of(context).maybePop();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    if (AppStoreHelper.isMobileOnlyNotice(message)) {
      ToastUtils.showMobilePrompt(
        message,
        meetingRoom: _getRoomSlug(),
        onOpenApp: () => AppStoreHelper.openAppOrStore(meetingRoom: _getRoomSlug()),
      );
    } else {
      ToastUtils.showInfo(message);
    }
  }

  Future<void> _loadAvailableChannels() async {
    try {
      if (mounted) setState(() => _isLoadingChannels = true);
      final channels = await _chatService.getActiveChannels();
      if (mounted) {
        setState(() {
          _availableChannels = channels;
          _isLoadingChannels = false;
        });
      }
    } catch (e) {
      debugPrint('Load channels for meeting notification note: $e');
      if (mounted) setState(() => _isLoadingChannels = false);
    }
  }

  void _shareMeetingLink() {
    final roomSlug = _getRoomSlug();
    final roomTitle = widget.meetingType?.displayName ?? _roomController.text.trim();
    final meetingUrl = 'https://app.alivenigeria.org/meet?room=${Uri.encodeComponent(roomSlug)}';
    final shareText =
        'You are invited to join the ALIVE meeting: "$roomTitle"\n\nJoin directly here:\n$meetingUrl';

    Clipboard.setData(ClipboardData(text: meetingUrl));
    SharePlus.instance.share(
      ShareParams(
        text: shareText,
        subject: 'ALIVE Meeting Invitation: $roomTitle',
      ),
    );
    _showMessage('Meeting invitation link copied to clipboard!');
  }

  void _sendInMeetingChatMessage(
    MeetingGateway gateway,
    String text,
    ParticipantInfo? recipient,
  ) {
    if (_isChatLockedByHost) {
      final isLeader = RoleAccessService.instance.canStartConferencing() ||
          widget.isModerator ||
          _isLocalHost ||
          _isLocalCoHost;
      if (!isLeader) {
        _showMessage('Meeting chat is locked by the host.');
        return;
      }
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final user = ref.read(currentUserProvider);
    final avatar = ref.read(currentUserAvatarUrlProvider);
    final senderId = user?.uid ?? 'anonymous';
    final senderName = user?.displayNameOrFallback ?? 'Attendee';
    final now = DateTime.now();
    final messageId = 'msg_${now.millisecondsSinceEpoch}_${UniqueKey().toString()}';

    final targetUserName = recipient != null
        ? sanitizeDisplayName(
            recipient.name,
            identity: recipient.identity,
            fallback: 'ALIVE Member',
          )
        : null;

    final packet = {
      'action': 'in_meeting_chat',
      'id': messageId,
      'senderId': senderId,
      'senderName': senderName,
      'senderAvatar': avatar,
      'text': trimmed,
      'timestamp': now.toIso8601String(),
      'targetUserId': recipient?.identity,
      'targetUserName': targetUserName,
    };

    gateway.sendDataChannelMessage(packet);

    setState(() {
      _inMeetingChatMessages.add(InMeetingChatMessage(
        id: messageId,
        senderId: senderId,
        senderName: senderName,
        senderAvatar: avatar,
        text: trimmed,
        timestamp: now,
        isLocal: true,
        targetUserId: recipient?.identity,
        targetUserName: targetUserName,
      ));
    });

    _inMeetingChatController.clear();
    _scrollChatToBottom();
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _showInMeetingChatSheet(
    BuildContext context,
    MeetingGateway gateway, {
    ParticipantInfo? initialRecipient,
  }) {
    setState(() {
      _isChatSheetOpen = true;
      _unreadChatCount = 0;
    });

    final user = ref.read(currentUserProvider);
    final isLeader = RoleAccessService.instance.canStartConferencing() ||
        widget.isModerator ||
        _isLocalHost ||
        _isLocalCoHost;
    final session = gateway.currentSession;

    MeetingChatSheet.show(
      context: context,
      gateway: gateway,
      messages: _inMeetingChatMessages,
      chatController: _inMeetingChatController,
      scrollController: _chatScrollController,
      isChatLockedByHost: _isChatLockedByHost,
      isLeader: isLeader,
      currentUserId: user?.uid ?? '',
      participants: session.participants,
      initialRecipient: initialRecipient,
      onToggleLock: (newLock) {
        gateway.sendDataChannelMessage({
          'action': 'in_meeting_chat_lock',
          'isLocked': newLock,
        });
        setState(() => _isChatLockedByHost = newLock);
        _showMessage(newLock ? 'Chat locked for participants' : 'Chat unlocked');
      },
      onClearChat: () {
        gateway.sendDataChannelMessage({
          'action': 'in_meeting_chat_clear',
        });
        setState(() {
          _inMeetingChatMessages.clear();
          _unreadChatCount = 0;
        });
        _showMessage('Chat transcript cleared');
      },
      onSendMessage: (text, recipient) =>
          _sendInMeetingChatMessage(gateway, text, recipient),
    ).whenComplete(() {
      if (mounted) {
        setState(() => _isChatSheetOpen = false);
      }
    });
  }

  List<DropdownMenuItem<String>> _buildTargetAudienceItems() {
    final items = <DropdownMenuItem<String>>[
      const DropdownMenuItem(
        value: 'general',
        child: Text('General (All Members)'),
      ),
      const DropdownMenuItem(
        value: 'chapter',
        child: Text('Selected Chapter Members Only'),
      ),
      const DropdownMenuItem(
        value: 'singles',
        child: Text('Singles Fellowship Platform Only'),
      ),
      const DropdownMenuItem(
        value: 'married',
        child: Text('Couples & Married Fellowship Only'),
      ),
      const DropdownMenuItem(
        value: 'bod_only',
        child: Text('Board of Directors (BOD) Only'),
      ),
      const DropdownMenuItem(
        value: 'board',
        child: Text('Board of Directors (BOD) & Trustees'),
      ),
      const DropdownMenuItem(
        value: 'directors',
        child: Text('Directors Only'),
      ),
      const DropdownMenuItem(
        value: 'leadership',
        child: Text('Coordinators & Leaders Only'),
      ),
    ];

    // Auto-add dynamic custom & newly created channels
    final customChannels = _availableChannels.where((c) {
      if (c.type == ChannelType.direct) return false;
      if (c.id == 'channel_general' ||
          c.id == 'channel_singles' ||
          c.id == 'channel_married' ||
          c.id == 'channel_bod') {
        return false;
      }
      return true;
    }).toList();

    for (final ch in customChannels) {
      if (!items.any((it) => it.value == ch.id)) {
        items.add(
          DropdownMenuItem<String>(
            value: ch.id,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.tag_rounded, size: 16, color: Colors.blueAccent),
                const SizedBox(width: 8),
                Text(
                  'Channel: ${ch.name}',
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        );
      }
    }

    return items;
  }

  String _formatBreakoutRemaining(DateTime? endsAt) {
    if (endsAt == null) return '';
    final diff = endsAt.difference(DateTime.now().toUtc());
    if (diff.isNegative || diff.inSeconds <= 0) return '00:00';
    final mins = diff.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = diff.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (diff.inHours > 0) {
      return '${diff.inHours}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final gateway = ref.watch(meetingGatewayProvider);
    final sessionAsync = ref.watch(meetingSessionStreamProvider);
    final MeetingSession session =
        sessionAsync.value ?? gateway.currentSession;
    final connected = session.isConnected;
    final isAudioMuted = session.isAudioMuted;
    final isVideoMuted = session.isVideoMuted;

    final isLeader = RoleAccessService.instance.canStartConferencing() ||
        widget.isModerator ||
        _isLocalHost ||
        _isLocalCoHost;
    final canShareScreen = isLeader ||
        _isLocalCoHost ||
        _isLocalScreenSharePermitted ||
        session.isScreenSharePermitted;

    if (connected && _isGalleryView) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop) return;
          _minimizeMeeting();
        },
        child: Scaffold(
          backgroundColor: Theme.of(context).brightness == Brightness.dark
              ? Colors.black
              : const Color(0xFFF1F5F9),
          body: MeetingGalleryView(
            session: session,
            gateway: gateway,
            isLeader: isLeader,
            canShareScreen: canShareScreen,
            roomTitle: _roomController.text.isNotEmpty
                ? _roomController.text
                : (widget.meetingType?.displayName ?? 'ALIVE Sanctuary Stage'),
            onExitProjector: () => setState(() => _isGalleryView = false),
            onOpenBreakoutRooms: () =>
                _showBreakoutRoomsSheet(context, session, gateway, isLeader),
            onOpenMore: () =>
                _showMeetingMoreSheet(context, session, gateway, isLeader),
            onOpenChat: () =>
                _showInMeetingChatSheet(context, gateway),
            isScribeRecording: _isScribeRecording,
            onToggleScribe: _toggleScribeRecording,
            onLeaveMeeting: () => _handleHostExit(gateway),
            onParticipantTap: (p) =>
                _showParticipantActions(context, p, gateway, isLeader),
            showMessage: _showMessage,
          ),
        ),
      );
    }

    return PopScope(
      canPop: !connected,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (connected) {
          _minimizeMeeting();
          return;
        }
        final shouldPop = await _handleHostExit(gateway);
        if (shouldPop && context.mounted) {
          Navigator.of(context).maybePop();
        }
      },
      child: Scaffold(
        appBar: CustomAppBar(
          title: session.isInBreakoutRoom
              ? (session.activeBreakoutRoomName ?? 'Breakout Room')
              : (widget.meetingType?.displayName ?? 'ALIVE Meet'),
          showBackButton: true,
          onBackPressed: connected ? _minimizeMeeting : null,
          showDonationButton: false,
          actions: [
            if (connected)
              IconButton(
                icon: const Icon(Icons.picture_in_picture_alt_rounded),
                tooltip: 'Minimize to Floating Overlay',
                onPressed: _minimizeMeeting,
              ),
            IconButton(
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
              ),
              tooltip: Theme.of(context).brightness == Brightness.dark
                  ? 'Switch to Light Mode'
                  : 'Switch to Dark Mode',
              onPressed: () {
                final isCurrentlyDark =
                    Theme.of(context).brightness == Brightness.dark;
                ref
                    .read(themeModeProvider.notifier)
                    .setThemeMode(isCurrentlyDark ? ThemeMode.light : ThemeMode.dark);
              },
            ),
            IconButton(
              icon: const Icon(Icons.share_rounded),
              tooltip: 'Share Meeting Link',
              onPressed: _shareMeetingLink,
            ),
            IconButton(
              icon: Stack(
                alignment: Alignment.center,
                children: [
                  const Icon(Icons.draw_rounded),
                  if (_isScribeRecording)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Colors.redAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              tooltip: _isScribeRecording
                  ? 'ALIVE Scribe (Recording...)'
                  : 'Scribe & Notes',
              onPressed: _openScribeScreen,
            ),
          ],
        ),
        bottomNavigationBar: null,
        body: !connected
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.autoJoin && _isJoining)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 16),
                            Text('Joining ongoing meeting...'),
                          ],
                        ),
                      )
                    else
                      MeetingPrejoinLobby(
                      roomController: _roomController,
                      isLeader: isLeader,
                      isJoining: _isJoining,
                      requireHostApproval: _requireHostApproval,
                      onToggleRequireHostApproval: (val) {
                        setState(() => _requireHostApproval = val);
                        gateway.setWaitingRoom(val);
                      },
                      notifyMembers: _notifyMembers,
                      onToggleNotifyMembers: (val) =>
                          setState(() => _notifyMembers = val),
                      targetAudience: _targetAudience,
                      onAudienceChanged: (val) =>
                          setState(() => _targetAudience = val),
                      audienceItems: _buildTargetAudienceItems(),
                      selectedTargetChapter: _selectedTargetChapter,
                      onChapterChanged: (val) =>
                          setState(() => _selectedTargetChapter = val),
                      isLoadingChannels: _isLoadingChannels,
                      onRefreshChannels: _loadAvailableChannels,
                      onJoin: () => _joinMeeting(gateway),
                    ),
                    if (session.status == RoomStatus.connecting ||
                        session.status == RoomStatus.reconnecting) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primaryContainer
                              .withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                session.status == RoomStatus.reconnecting
                                    ? 'Reconnecting to meeting...'
                                    : 'Connecting to meeting...',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (session.error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: session.error!.toLowerCase().contains('listen-only') ||
                                  session.error!.toLowerCase().contains('device not detected')
                              ? Colors.amber.withValues(alpha: 0.15)
                              : Theme.of(context)
                                  .colorScheme
                                  .errorContainer
                                  .withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: session.error!.toLowerCase().contains('listen-only') ||
                                    session.error!.toLowerCase().contains('device not detected')
                                ? Colors.amber.shade700.withValues(alpha: 0.4)
                                : Theme.of(context).colorScheme.error.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              session.error!.toLowerCase().contains('listen-only') ||
                                      session.error!.toLowerCase().contains('device not detected')
                                  ? Icons.info_outline_rounded
                                  : Icons.error_outline,
                              color: session.error!.toLowerCase().contains('listen-only') ||
                                      session.error!.toLowerCase().contains('device not detected')
                                  ? Colors.amber.shade800
                                  : Theme.of(context).colorScheme.error,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                session.error!,
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                      color: session.error!.toLowerCase().contains('listen-only') ||
                                              session.error!.toLowerCase().contains('device not detected')
                                          ? (Theme.of(context).brightness == Brightness.dark
                                              ? Colors.amber.shade200
                                              : Colors.amber.shade900)
                                          : Theme.of(context).colorScheme.error,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              )
            : (!session.isAdmitted && session.isWaitingRoomEnabled && !isLeader)
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 480),
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFFD49B28).withValues(alpha: 0.5),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFFD49B28).withValues(alpha: 0.15),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.hourglass_top_rounded,
                                size: 48,
                                color: Color(0xFFD49B28),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Waiting for Host Approval',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'The meeting leader has been notified that you are in the lobby. You will be admitted automatically once approved.',
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 20),
                            const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(height: 24),
                            OutlinedButton.icon(
                              onPressed: gateway.leaveMeeting,
                              icon: const Icon(Icons.call_end),
                              label: const Text('Leave Waiting Room'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (session.status == RoomStatus.reconnecting) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primaryContainer
                                    .withValues(alpha: 0.3),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Row(
                                children: [
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                  SizedBox(width: 10),
                                  Text('Reconnecting to meeting...'),
                                ],
                              ),
                            ),
                          ],
                          // Active Breakout Room Status Banner
                          if (session.isBreakoutActive || session.isInBreakoutRoom)
                            MeetingBreakoutBanner(
                              session: session,
                              gateway: gateway,
                              isLeader: isLeader,
                              onOpenBreakoutRooms: () =>
                                  _showBreakoutRoomsSheet(context, session, gateway, isLeader),
                              onAskHostHelp: () async {
                                await gateway.requestHostHelpInBreakout();
                                _showMessage('Host has been invited to assist your room.');
                              },
                              onReturnToMainRoom: () async {
                                await gateway.returnToMainRoom();
                                _showMessage('Returned to Main Room');
                              },
                              formatRemaining: _formatBreakoutRemaining,
                            ),

                          // Host Waiting Room Admission Requests Banner
                          if (isLeader && session.waitingKnocks.isNotEmpty) ...[
                            Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade900.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.6)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.door_sliding_outlined, size: 20, color: Color(0xFFD49B28)),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Waiting Room (${session.waitingKnocks.length})',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const Spacer(),
                                      TextButton(
                                        onPressed: () {
                                          for (final knock in List<Map<String, String>>.from(session.waitingKnocks)) {
                                            final id = knock['id'];
                                            if (id != null) gateway.admitParticipant(id);
                                          }
                                        },
                                        child: Text(context.l10n.admit_all),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 12),
                                  ...session.waitingKnocks.map((knock) {
                                    final kId = knock['id'] ?? '';
                                    final kName = knock['name'] ?? 'Participant';
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 4),
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 14,
                                            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                                            child: Text(
                                              kName.isNotEmpty ? kName.substring(0, 1).toUpperCase() : 'U',
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              kName,
                                              style: const TextStyle(fontWeight: FontWeight.w600),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          FilledButton(
                                            onPressed: () => gateway.admitParticipant(kId),
                                            style: FilledButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                              backgroundColor: Colors.green.shade700,
                                            ),
                                            child: Text(context.l10n.admit_participant),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton(
                                            onPressed: () => gateway.declineParticipant(kId),
                                            style: OutlinedButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                            ),
                                            child: const Text('Decline'),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                          ],

                          // Audio Lock notice banner
                          if (session.isRoomAudioLocked) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.5)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.lock_rounded, size: 16, color: Colors.amber.shade800),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isLeader
                                          ? 'Room Audio Locked: Standard participants cannot unmute themselves.'
                                          : 'Microphones are locked by the host. Raise your hand to request to speak.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Theme.of(context).brightness == Brightness.dark
                                            ? Colors.amber.shade200
                                            : Colors.amber.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Presentation Stage & Participant Layout (Responsive landscape & portrait)
                          Expanded(
                            child: OrientationBuilder(
                              builder: (context, orientation) {
                                final isLandscape = orientation == Orientation.landscape;
                                final isScreenSharing = session.isScreenShareEnabled || session.activeScreenShareName != null;

                                if (isScreenSharing && isLandscape) {
                                  // Landscape mode: Screen share takes main area, participants strip on right
                                  return Row(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 72,
                                        child: MeetingScreenShareStage(
                                          session: session,
                                          gateway: gateway,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 28,
                                        child: Column(
                                          children: [
                                            _buildStageHeaderCard(session, isLeader),
                                            Expanded(
                                              child: MeetingParticipantsList(
                                                session: session,
                                                gateway: gateway,
                                                isLeader: isLeader,
                                                onParticipantTap: (p) =>
                                                    _showParticipantActions(context, p, gateway, isLeader),
                                                onDirectChat: (p) =>
                                                    _showInMeetingChatSheet(context, gateway, initialRecipient: p),
                                                formatParticipantName: _formatParticipantName,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                }

                                if (isScreenSharing && !isLandscape) {
                                  // Portrait mode: Screen share takes dominant top half (flex 56), participants on bottom
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 65,
                                        child: MeetingScreenShareStage(
                                          session: session,
                                          gateway: gateway,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      _buildStageHeaderCard(session, isLeader),
                                      Expanded(
                                        flex: 35,
                                        child: MeetingParticipantsList(
                                          session: session,
                                          gateway: gateway,
                                          isLeader: isLeader,
                                          onParticipantTap: (p) =>
                                              _showParticipantActions(context, p, gateway, isLeader),
                                          onDirectChat: (p) =>
                                              _showInMeetingChatSheet(context, gateway, initialRecipient: p),
                                          formatParticipantName: _formatParticipantName,
                                        ),
                                      ),
                                    ],
                                  );
                                }

                                // Standard view without screen share:
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildStageHeaderCard(session, isLeader),
                                    Expanded(
                                      child: MeetingParticipantsList(
                                        session: session,
                                        gateway: gateway,
                                        isLeader: isLeader,
                                        onParticipantTap: (p) =>
                                            _showParticipantActions(context, p, gateway, isLeader),
                                        onDirectChat: (p) =>
                                            _showInMeetingChatSheet(context, gateway, initialRecipient: p),
                                        formatParticipantName: _formatParticipantName,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),

                          const SizedBox(height: 8),

                          // Pinned Control Bar at the bottom
                          _buildMeetingControlBar(
                            session: session,
                            gateway: gateway,
                            isLeader: isLeader,
                            canShareScreen: canShareScreen,
                            isAudioMuted: isAudioMuted,
                            isVideoMuted: isVideoMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }

  Widget _buildStageHeaderCard(MeetingSession session, bool isLeader) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF1B2432)
            : const Color(0xFFF3EBE0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFD49B28).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: const BoxDecoration(
              color: Colors.green,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              session.isInBreakoutRoom
                  ? '${session.activeBreakoutRoomName}'
                  : (widget.meetingType?.displayName ?? _roomController.text.trim()),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.green.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.people_alt_rounded, size: 12, color: Colors.green),
                const SizedBox(width: 4),
                Text(
                  '${session.participants.isEmpty ? 1 : session.participants.length} connected',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.green),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMeetingControlBar({
    required MeetingSession session,
    required MeetingGateway gateway,
    required bool isLeader,
    required bool canShareScreen,
    required bool isAudioMuted,
    required bool isVideoMuted,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: MeetingControlBar(
        session: session,
        gateway: gateway,
        isLeader: isLeader,
        canShareScreen: canShareScreen,
        isAudioMuted: isAudioMuted,
        isVideoMuted: isVideoMuted,
        unreadChatCount: _unreadChatCount,
        isGalleryView: _isGalleryView,
        onToggleViewMode: () => setState(() => _isGalleryView = !_isGalleryView),
        onToggleAudio: () async {
          if (!isLeader && session.isRoomAudioLocked && isAudioMuted) {
            _showMessage('The host has locked microphones. Raise your hand to request to speak.');
            return;
          }
          try {
            await gateway.toggleAudio();
          } catch (e) {
            _showMessage(e.toString().replaceAll('Exception: ', ''));
          }
        },
        onToggleVideo: () async {
          try {
            await gateway.toggleVideo();
          } catch (e) {
            _showMessage(e.toString().replaceAll('Exception: ', ''));
          }
        },
        onToggleScreenShare: () async {
          try {
            await gateway.toggleScreenShare();
            _showMessage(session.isScreenShareEnabled
                ? 'Screen sharing stopped.'
                : 'Screen sharing started.');
          } catch (e) {
            final errStr = ErrorHandler.getUserFriendlyMessage(e);
            if (AppStoreHelper.isMobileOnlyNotice(errStr) ||
                AppStoreHelper.isMobileOnlyNotice(e)) {
              if (mounted) {
                _showMobileScreenShareDialog(context, _getRoomSlug());
              }
            } else {
              ToastUtils.showError(e);
            }
          }
        },
        onOpenChat: () => _showInMeetingChatSheet(context, gateway),
        onOpenBreakoutRooms: () => _showBreakoutRoomsSheet(context, session, gateway, isLeader),
        onToggleHand: () async {
          final newRaised = !session.isHandRaised;
          await gateway.raiseHand(raised: newRaised);
          _showMessage(newRaised ? 'Hand raised' : 'Hand lowered');
        },
        isScribeRecording: _isScribeRecording,
        onToggleScribe: _toggleScribeRecording,
        onOpenMore: () => _showMeetingMoreSheet(context, session, gateway, isLeader),
        onLeaveOrEnd: () => _handleHostExit(gateway),
      ),
    );
  }

  void _showMobileScreenShareDialog(BuildContext context, String? roomSlug) {
    final theme = Theme.of(context);

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFD49B28).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.screen_share_rounded,
                color: Color(0xFFD49B28),
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Mobile Screen Sharing',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Screen sharing on mobile web browsers is restricted by iOS Safari and Android Chrome.\n\n'
              'If you have the ALIVE mobile app installed, you can open it to share your screen directly, or join from a desktop web browser.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
                fontSize: 13,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Stay in Web Meeting'),
          ),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              AppStoreHelper.openPlayStore();
            },
            icon: const Icon(Icons.shop_two_rounded, size: 16),
            label: const Text('Get App'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              AppStoreHelper.openAppOrStore(meetingRoom: roomSlug);
            },
            icon: const Icon(Icons.launch_rounded, size: 16),
            label: const Text('Open App'),
          ),
        ],
      ),
    );
  }

  Future<void> _showMeetingMoreSheet(
    BuildContext context,
    MeetingSession session,
    MeetingGateway gateway,
    bool isLeader,
  ) async {
    // Refresh streaming setting in the background — NEVER block opening the
    // More sheet on a network DB query!
    unawaited(_loadStreamingPlatformSetting());
    if (!context.mounted) return;
    MeetingMoreActionsSheet.show(
      context: context,
      session: session,
      gateway: gateway,
      isLeader: isLeader,
      isBroadcasting: _isBroadcasting,
      streamingPlatforms: _streamingPlatforms,
      isGalleryView: _isGalleryView,
      isScribeRecording: _isScribeRecording,
      onToggleScribe: _toggleScribeRecording,
      onOpenBreakoutRooms: () =>
          _showBreakoutRoomsSheet(context, session, gateway, isLeader),
      onToggleViewMode: () => setState(() => _isGalleryView = !_isGalleryView),
      onOpenScribe: _openScribeScreen,
      onShareLink: _shareMeetingLink,
      onReturnToMainRoom: () async {
        await gateway.returnToMainRoom();
        _showMessage('Returned to Main Plenary Room');
      },
      onMuteAll: () async {
        await gateway.muteAll();
        _showMessage('Broadcast command sent: All participants muted.');
      },
      onToggleMicLock: (newLock) async {
        await gateway.setRoomAudioLock(newLock);
        _showMessage(newLock
            ? 'Host Hard Lockout activated: Participants cannot unmute.'
            : 'Host Hard Lockout released: Participants can now unmute.');
      },
      onToggleWaitingRoom: (newWaiting) async {
        setState(() => _requireHostApproval = newWaiting);
        await gateway.setWaitingRoom(newWaiting);
        _showMessage(newWaiting
            ? 'Waiting Room activated: New participants must be admitted.'
            : 'Waiting Room disabled: Participants can now join directly.');
      },
      onToggleBroadcast: () {
        if (_isBroadcasting) {
          _stopBroadcast(gateway);
        } else {
          _startBroadcast(gateway);
        }
      },
      onEndMeetingForAll: () => _confirmEndMeetingForAll(gateway),
    );
  }

  void _showBreakoutAssignmentDialog(
    MeetingGateway gateway,
    String roomId,
    String roomName,
  ) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
          title: Row(
            children: [
              Icon(Icons.workspaces_rounded, color: Colors.teal.shade700),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Breakout Room Assigned',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('Later'),
              ),
            ],
          ),
          content: Text(
            'The host has assigned you to "$roomName". Would you like to join your breakout group now?',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        final room =
                            gateway.currentSession.breakoutRooms.firstWhere(
                          (r) => r.id == roomId,
                          orElse: () =>
                              BreakoutRoom(id: roomId, name: roomName),
                        );
                        await gateway.joinBreakoutRoom(room);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('Join Room'),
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

  void _showBreakoutHelpRequestDialog(
    MeetingGateway gateway,
    String roomId,
    String roomName,
    String requester,
  ) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.support_agent_rounded, color: Color(0xFFD49B28)),
            SizedBox(width: 8),
            Expanded(child: Text('Breakout Help Requested')),
          ],
        ),
        content: Text(
          '$requester in "$roomName" is requesting the host to join their breakout room.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.dismiss),
          ),
          if (roomId.isNotEmpty)
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final room = gateway.currentSession.breakoutRooms.firstWhere(
                  (r) => r.id == roomId,
                  orElse: () => BreakoutRoom(id: roomId, name: roomName),
                );
                await gateway.joinBreakoutRoom(room);
              },
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text('Join $roomName'),
            ),
        ],
      ),
    );
  }

  void _showBreakoutRoomsSheet(
    BuildContext context,
    MeetingSession initialSession,
    MeetingGateway gateway,
    bool isLeader,
  ) {
    final localId = initialSession.localParticipant?.identity ??
        ref.read(currentUserProvider)?.uid ??
        '';

    MeetingBreakoutSheet.show(
      context: context,
      gateway: gateway,
      isLeader: isLeader,
      currentUserId: localId,
      showMessage: _showMessage,
    );
  }

  void _showParticipantActions(
    BuildContext context,
    ParticipantInfo participant,
    MeetingGateway gateway,
    bool isLeaderOrHost,
  ) {
    MeetingParticipantActionsSheet.show(
      context: context,
      participant: participant,
      gateway: gateway,
      isLeaderOrHost: isLeaderOrHost,
      showMessage: _showMessage,
      onStartDirectChat: (target) {
        _showInMeetingChatSheet(context, gateway, initialRecipient: target);
      },
    );
  }

  void _showUnmuteRequestDialog(MeetingGateway gateway) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.mic, color: Colors.green),
            SizedBox(width: 8),
            Text('The Host Asked You to Speak'),
          ],
        ),
        content: const Text('The host has invited you to unmute your microphone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Stay Muted'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await gateway.toggleAudio();
              } catch (e) {
                _showMessage(e.toString().replaceAll('Exception: ', ''));
              }
            },
            child: const Text('Unmute Microphone'),
          ),
        ],
      ),
    );
  }

  void _showVideoRequestDialog(MeetingGateway gateway) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.videocam, color: Colors.green),
            SizedBox(width: 8),
            Text('The Host Asked You to Start Video'),
          ],
        ),
        content: const Text('The host has requested that you turn on your camera.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Keep Camera Off'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await gateway.toggleVideo();
              } catch (e) {
                _showMessage(e.toString().replaceAll('Exception: ', ''));
              }
            },
            child: const Text('Start Video'),
          ),
        ],
      ),
    );
  }

  String _formatParticipantName(ParticipantInfo p) {
    final raw = p.name.trim();
    if (raw.isEmpty || raw == p.identity || (raw.length > 20 && !raw.contains(' '))) {
      return p.isLocal ? 'You' : 'ALIVE Member';
    }
    return raw;
  }



  Future<bool> _handleHostExit(MeetingGateway gateway) async {
    if (_isLeaving) return false;
    final session = ref.read(meetingSessionStreamProvider).value;
    final isConnected = session?.isConnected ?? false;
    final isLeader = RoleAccessService.instance.canStartConferencing() ||
        widget.isModerator;

    if (!isConnected) {
      return true;
    }

    if (!isLeader) {
      _isLeaving = true;
      try {
        final shouldSaveMinutes = (session?.participants.length ?? 0) <= 1;
        // Disconnect IMMEDIATELY (< 50ms) so the Leave button never hangs
        await gateway.leaveMeeting();
        if (shouldSaveMinutes) {
          unawaited(_autoSaveAndPromptMinutes().whenComplete(_disposeRetainedScribe));
        } else {
          _disposeRetainedScribe();
        }
        return true;
      } finally {
        _isLeaving = false;
      }
    }

    // If host is the only person remaining in the room, end & exit IMMEDIATELY
    if ((session?.participants.length ?? 0) <= 1) {
      _isLeaving = true;
      try {
        if (_isGalleryView && mounted) {
          setState(() => _isGalleryView = false);
        }
        await gateway.endMeetingForAll();
        _showMessage('Meeting ended.');
        unawaited(_autoSaveAndPromptMinutes().whenComplete(_disposeRetainedScribe));
        return true;
      } finally {
        _isLeaving = false;
      }
    }

    // Host / Leader choice modal (top-right X, single horizontal row of
    // equal-weight non-preselected OutlinedButtons)
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        final borderColor =
            isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);

        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.call_end_rounded,
                          color: Colors.red,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Leave or End Meeting?',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 22),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Cancel',
                        onPressed: () => Navigator.of(ctx).pop('cancel'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'As the meeting host, would you like to end the meeting for all attendees, or leave and keep the session active for others?',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(ctx).pop('leave'),
                          icon: const Icon(Icons.logout_rounded, size: 18),
                          label: const Text(
                            'Leave Only',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            side: BorderSide(color: borderColor, width: 1.2),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(ctx).pop('end_all'),
                          icon: const Icon(Icons.stop_circle_outlined,
                              size: 18, color: Colors.red),
                          label: const Text(
                            'End for All',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: Colors.red,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            side: BorderSide(
                              color: Colors.red.withValues(alpha: 0.55),
                              width: 1.2,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (action == 'end_all') {
      _isLeaving = true;
      try {
        if (_isGalleryView && mounted) {
          setState(() => _isGalleryView = false);
        }
        await gateway.endMeetingForAll();
        _showMessage('Meeting ended for all participants.');
        unawaited(_autoSaveAndPromptMinutes().whenComplete(_disposeRetainedScribe));
        return true;
      } finally {
        _isLeaving = false;
      }
    } else if (action == 'leave') {
      _isLeaving = true;
      try {
        if (_isGalleryView && mounted) {
          setState(() => _isGalleryView = false);
        }
        await gateway.leaveMeeting();
        unawaited(_autoSaveAndPromptMinutes().whenComplete(_disposeRetainedScribe));
        return true;
      } finally {
        _isLeaving = false;
      }
    }

    return false; // User cancelled
  }

  void _confirmEndMeetingForAll(MeetingGateway gateway) {
    if (_isLeaving) return;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;

        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.stop_circle_outlined,
                          color: Colors.red,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'End Meeting for All?',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 22),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Cancel',
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'This will disconnect all attendees and close the meeting room immediately.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            if (_isLeaving) return;
                            _isLeaving = true;
                            try {
                              await gateway.endMeetingForAll();
                              _showMessage('Meeting ended for all participants.');
                              unawaited(_autoSaveAndPromptMinutes()
                                  .whenComplete(_disposeRetainedScribe));
                            } finally {
                              _isLeaving = false;
                            }
                          },
                          icon: const Icon(Icons.stop_circle_outlined,
                              size: 18, color: Colors.red),
                          label: const Text(
                            'End Meeting for All',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: Colors.red,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            side: BorderSide(
                              color: Colors.red.withValues(alpha: 0.55),
                              width: 1.2,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }



  Future<void> _loadStreamingPlatformSetting() async {
    try {
      final res = await TablesDB(appwriteClient).listRows(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.appSettingsCollectionId,
        queries: [
          Query.equal('setting_key', 'streaming_platforms'),
          Query.limit(1),
        ],
      );
      if (res.rows.isNotEmpty) {
        final raw = res.rows.first.data['setting_value']
                ?.toString()
                .trim()
                .toLowerCase() ??
            'youtube';
        if (raw == 'youtube' || raw == 'facebook' || raw == 'both') {
          if (mounted && _streamingPlatforms != raw) {
            setState(() => _streamingPlatforms = raw);
          } else {
            _streamingPlatforms = raw;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _startBroadcast(MeetingGateway gateway) async {
    final meetingType = widget.meetingType?.name ?? 'general';
    await _loadStreamingPlatformSetting();
    try {
      final egressId = await gateway.startBroadcast(
        meetingType: meetingType,
        platforms: _streamingPlatforms,
      );
      if (!mounted) return;
      setState(() {
        _isBroadcasting = true;
        _activeEgressId = egressId;
      });
      final platformLabel = switch (_streamingPlatforms) {
        'facebook' => 'Facebook',
        'both' => 'YouTube & Facebook',
        _ => 'YouTube',
      };
      _showMessage('Live stream started on $platformLabel');
    } catch (e) {
      final friendly = ErrorHandler.getUserFriendlyMessage(
        e,
        'Live broadcast could not be started. Please check streaming settings or contact support.',
      );
      _showMessage(friendly);
    }
  }

  Future<void> _stopBroadcast(MeetingGateway gateway) async {
    if (_activeEgressId == null) return;
    try {
      await gateway.stopBroadcast(egressId: _activeEgressId!);
      if (!mounted) return;
      setState(() {
        _isBroadcasting = false;
        _activeEgressId = null;
      });
      _showMessage('Live stream stopped');
    } catch (e) {
      final friendly = ErrorHandler.getUserFriendlyMessage(
        e,
        'Live stream could not be stopped. Please try again.',
      );
      _showMessage(friendly);
    }
  }

  @override
  void dispose() {
    _breakoutUiTicker?.cancel();
    _moderationSub?.cancel();
    _dataChannelSub?.cancel();
    _sessionSub?.cancel();
    // Preserve active ALIVE Scribe instance when minimizing into PiP overlay;
    // use cached `_gateway` (NEVER `ref.read` in dispose, which throws in Riverpod!).
    if (!_isMinimizing) {
      if (_scribeService != null && _scribeService != _retainedScribeService) {
        _scribeService?.dispose();
      } else if (_retainedScribeService != null &&
          !(_gateway?.currentSession.isConnected ?? false)) {
        _disposeRetainedScribe();
      }
    }
    _inMeetingChatController.dispose();
    _chatScrollController.dispose();
    _roomController.dispose();
    super.dispose();
  }
}
