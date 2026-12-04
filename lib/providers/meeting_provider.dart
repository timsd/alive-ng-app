/// Riverpod providers for the video meeting service.
///
/// Encapsulates access to the [MeetingGateway] port so UI widgets
/// and screens can participate in meetings without depending on concrete SDKs.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../models/meeting_models.dart';
import '../services/adapters/livekit_meeting_gateway.dart';
import '../services/ports/meeting_gateway.dart';

/// Provider for the abstract [MeetingGateway].
///
/// Instantiates the concrete [LiveKitMeetingGateway] adapter and manages
/// its lifecycle.
final meetingGatewayProvider = Provider<MeetingGateway>((ref) {
  final gateway = LiveKitMeetingGateway();
  ref.onDispose(() => gateway.dispose());
  return gateway;
});

/// Stream provider for real-time [MeetingSession] updates.
final meetingSessionStreamProvider = StreamProvider<MeetingSession>((ref) {
  final gateway = ref.watch(meetingGatewayProvider);
  return gateway.sessionStream;
});

/// Stream provider for room connection [RoomStatus] changes.
final meetingRoomStatusProvider = StreamProvider<RoomStatus>((ref) {
  final gateway = ref.watch(meetingGatewayProvider);
  return gateway.roomStatus;
});

/// Tracks whether an active meeting is minimized to an in-app floating overlay.
final isMeetingMinimizedProvider = StateProvider<bool>((ref) => false);

/// Tracks whether the app is currently displayed in OS Picture-in-Picture mode.
final isMeetingPipModeProvider = StateProvider<bool>((ref) => false);

/// Lightweight gate indicating whether an ALIVE Meet session is currently active.
/// Prevents root overlays from eagerly instantiating [LiveKitMeetingGateway] on
/// cold boot before the user ever opens conferencing.
final hasActiveMeetingSessionProvider = StateProvider<bool>((ref) => false);
