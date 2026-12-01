import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

/// Synthesizes crisp, zero-latency game sound effects (Duolingo/Kahoot-style
/// bright rising harmonic chimes) in pure Dart PCM WAV so celebration audio is
/// sharp and instant across Android, iOS, and Flutter Web without relying on
/// slow robotic TTS engines.
class GameSoundEffects {
  GameSoundEffects._();
  static final GameSoundEffects instance = GameSoundEffects._();

  AudioPlayer? _player;
  String? _cachedSuccessDataUri;

  /// Plays a crisp rising major triad bell/marimba arpeggio (C5 -> E5 -> G5 -> C6)
  /// paired with a light haptic tap.
  Future<void> playWordPerfectChime() async {
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}

    try {
      _player ??= AudioPlayer();
      _cachedSuccessDataUri ??= _buildSuccessChimeDataUri();
      await _player!.stop();
      await _player!.setVolume(0.9);
      await _player!.setUrl(_cachedSuccessDataUri!);
      await _player!.play();
    } catch (e) {
      debugPrint('GameSoundEffects chime error: $e');
    }
  }

  /// Generates a bright, punchy 4-note rising celebration chime (44.1kHz mono 16-bit WAV).
  static String _buildSuccessChimeDataUri() {
    const int sampleRate = 22050;
    const double totalSeconds = 0.56;
    final int totalSamples = (sampleRate * totalSeconds).round();
    final Float64List mix = Float64List(totalSamples);

    // Rising C-major fanfare: C5 (523.25), E5 (659.25), G5 (783.99), C6 (1046.50)
    const notes = <(double startSec, double freq, double durSec, double gain)>[
      (0.00, 523.25, 0.16, 0.42),
      (0.075, 659.25, 0.16, 0.44),
      (0.15, 783.99, 0.18, 0.46),
      (0.225, 1046.50, 0.32, 0.55),
    ];

    for (final (startSec, freq, durSec, gain) in notes) {
      final int startIdx = (startSec * sampleRate).round();
      final int len = (durSec * sampleRate).round();
      for (int i = 0; i < len && (startIdx + i) < totalSamples; i++) {
        final double t = i / sampleRate;
        // Crisp 4ms attack + smooth exponential bell decay
        final double attack = t < 0.004 ? (t / 0.004) : 1.0;
        final double decay = math.exp(-t * (durSec > 0.25 ? 8.5 : 14.0));
        final double env = attack * decay * gain;
        // Fundamental + bright 2nd & 3rd bell overtones
        final double wave = 0.72 * math.sin(2 * math.pi * freq * t) +
            0.20 * math.sin(2 * math.pi * (freq * 2.0) * t) +
            0.08 * math.sin(2 * math.pi * (freq * 3.0) * t);
        mix[startIdx + i] += wave * env;
      }
    }

    // Encode 16-bit PCM WAV header + samples
    final int dataBytes = totalSamples * 2;
    final ByteData wav = ByteData(44 + dataBytes);

    void writeAscii(int offset, String s) {
      for (int i = 0; i < s.length; i++) {
        wav.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    wav.setUint32(4, 36 + dataBytes, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    wav.setUint32(16, 16, Endian.little); // PCM chunk size
    wav.setUint16(20, 1, Endian.little); // PCM format
    wav.setUint16(22, 1, Endian.little); // Mono
    wav.setUint32(24, sampleRate, Endian.little);
    wav.setUint32(28, sampleRate * 2, Endian.little); // Byte rate
    wav.setUint16(32, 2, Endian.little); // Block align
    wav.setUint16(34, 16, Endian.little); // Bits per sample
    writeAscii(36, 'data');
    wav.setUint32(40, dataBytes, Endian.little);

    for (int i = 0; i < totalSamples; i++) {
      final double clamped = mix[i].clamp(-0.98, 0.98);
      wav.setInt16(44 + i * 2, (clamped * 32767).round(), Endian.little);
    }

    return 'data:audio/wav;base64,${base64Encode(wav.buffer.asUint8List())}';
  }
}
