import test from 'node:test';
import assert from 'node:assert/strict';

import {
  formatVttTimestamp,
  isAllowedAudioUrl,
  mergeChunkSegments,
  sanitizeCueText,
  segmentsToWebVtt,
} from '../server/payment_api/podcast_transcription.mjs';

test('formatVttTimestamp formats ms and hours cleanly', () => {
  assert.equal(formatVttTimestamp(0), '00:00:00.000');
  assert.equal(formatVttTimestamp(4.52), '00:00:04.520');
  assert.equal(formatVttTimestamp(3723.456), '01:02:03.456');
});

test('mergeChunkSegments shifts timestamps across chunk boundaries accurately', () => {
  const merged = mergeChunkSegments([
    {
      durationSeconds: 600.25,
      segments: [
        { start: 0.5, end: 4.0, text: 'First chunk opening.' },
        { start: 595.0, end: 600.1, text: 'End of chunk one.' },
      ],
    },
    {
      durationSeconds: 120.0,
      segments: [
        { start: 0.4, end: 5.2, text: 'Second chunk continues cleanly.' },
      ],
    },
  ]);

  assert.equal(merged.length, 3);
  assert.equal(merged[2].start, 600.65);
  assert.equal(merged[2].end, 605.45);
});

test('segmentsToWebVtt outputs valid monotonic WEBVTT cues with optional speaker tag', () => {
  const vtt = segmentsToWebVtt(
    [
      { start: 0.0, end: 4.5, text: 'Welcome\nto ALIVE Nigeria.' },
      { start: 4.1, end: 8.0, text: 'Today we study Scripture.' },
      { start: 8.5, end: 9.2, text: 'Thank you.' },
    ],
    { speaker: 'Pastor Agana' },
  );

  assert.ok(vtt.startsWith('WEBVTT\n\n'));
  assert.ok(vtt.includes('00:00:00.000 --> 00:00:04.500\n<v Pastor Agana>Welcome to ALIVE Nigeria.</v>'));
  // Second cue start must not overlap previous cue end (clamped >= 4.500)
  assert.ok(vtt.includes('00:00:04.500 --> 00:00:08.000\n<v Pastor Agana>Today we study Scripture.</v>'));
  // Trailing short whisper hallucination filtered out
  assert.ok(!vtt.includes('Thank you.'));
});

test('sanitizeCueText collapses line breaks and repeated spaces', () => {
  assert.equal(sanitizeCueText('Hello\r\n   world\n  today'), 'Hello world today');
});

test('isAllowedAudioUrl allows HTTPS storage hosts and blocks SSRF private targets', () => {
  assert.equal(
    isAllowedAudioUrl('https://api.alivenigeria.org/v1/storage/buckets/podcast_media/files/ep1/view'),
    true,
  );
  assert.equal(isAllowedAudioUrl('https://cdn.example.org/sermon.mp3'), true);
  assert.equal(isAllowedAudioUrl('http://api.alivenigeria.org/sermon.mp3'), false);
  assert.equal(isAllowedAudioUrl('https://localhost:8080/audio.mp3'), false);
  assert.equal(isAllowedAudioUrl('https://127.0.0.1/audio.mp3'), false);
  assert.equal(isAllowedAudioUrl('https://10.0.12.3/audio.mp3'), false);
  assert.equal(isAllowedAudioUrl('https://169.254.169.254/latest/meta-data'), false);
  assert.equal(isAllowedAudioUrl('https://192.168.1.10/audio.mp3'), false);
});
