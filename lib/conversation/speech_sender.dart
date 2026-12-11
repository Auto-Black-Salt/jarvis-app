import 'dart:async';
import 'dart:typed_data';

import '../audio/voice_codec.dart';
import '../link/robot_link.dart';

/// Sends speech to the robot at the speed it is played.
///
/// The robot holds only about a second of audio, and synthesized speech
/// arrives much faster than it is spoken. So frames are sent just ahead of
/// their playing time: never more than [lead] early.
class SpeechSender {
  SpeechSender({required this.link, required this.codec, this.now = DateTime.now});

  static const Duration lead = Duration(milliseconds: 300);
  static const Duration frameLength = Duration(milliseconds: 60);

  final RobotLink link;
  final VoiceCodec codec;
  final DateTime Function() now;

  /// When the robot will have played everything sent so far.
  DateTime? _playedUntil;
  int _generation = 0;
  Completer<void> _stopped = Completer<void>();

  /// Sends [pcm24k] (24 kHz mono) as paced frames. Completes when the last
  /// frame has been sent, or at once after [stop]. Sentences sent one after
  /// another continue the same timing.
  Future<void> send(Stream<Int16List> pcm24k) async {
    final generation = _generation;
    final stopped = _stopped.future;
    final frame = Int16List(VoiceCodec.outSamples);
    var filled = 0;
    final chunks = StreamIterator(pcm24k);
    try {
      while (true) {
        final more = await Future.any([chunks.moveNext(), stopped.then((_) => false)]);
        if (!more || generation != _generation) break;
        final chunk = chunks.current;
        var taken = 0;
        while (taken < chunk.length) {
          final n = (chunk.length - taken).clamp(0, frame.length - filled);
          frame.setRange(filled, filled + n, chunk, taken);
          filled += n;
          taken += n;
          if (filled == frame.length) {
            if (!await _sendFrame(frame, generation)) return;
            filled = 0;
          }
        }
      }
      if (filled > 0 && generation == _generation) {
        frame.fillRange(filled, frame.length, 0);
        await _sendFrame(frame, generation);
      }
    } finally {
      unawaited(chunks.cancel());
    }
  }

  /// Stops sending at once. Any [send] in progress completes.
  void stop() {
    _generation++;
    _playedUntil = null;
    _stopped.complete();
    _stopped = Completer<void>();
  }

  Future<bool> _sendFrame(Int16List frame, int generation) async {
    final stopped = _stopped.future;
    while (true) {
      final now = this.now();
      final until = _playedUntil;
      final ahead = until == null || until.isBefore(now) ? Duration.zero : until.difference(now);
      if (ahead <= lead) {
        _playedUntil = now.add(ahead + frameLength);
        break;
      }
      await Future.any([Future<void>.delayed(ahead - lead), stopped]);
      if (generation != _generation) return false;
    }
    await link.sendAudio(codec.encode(frame));
    return generation == _generation;
  }
}
