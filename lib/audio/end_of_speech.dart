import 'dart:math';
import 'dart:typed_data';

enum SpeechEvent { none, ended, noSpeech }

/// Decides from loudness alone when the person has finished talking.
///
/// Feed it every decoded 16 kHz frame. It answers [SpeechEvent.ended] once,
/// when at least [minSpeechMs] of speech was followed by [silenceMs] of quiet
/// (or when [maxMs] is reached), and [SpeechEvent.noSpeech] once, when
/// [noSpeechMs] pass without any real speech.
class EndOfSpeechDetector {
  EndOfSpeechDetector({
    this.silenceMs = 800,
    this.minSpeechMs = 300,
    this.maxMs = 20000,
    this.noSpeechMs = 15000,
  });

  /// A frame at or above this loudness (RMS of 16-bit samples) counts as speech.
  static const int speechRms = 600;
  static const int _sampleRate = 16000;

  final int silenceMs;
  final int minSpeechMs;
  final int maxMs;
  final int noSpeechMs;

  double _elapsedMs = 0;
  double _speechMs = 0;
  double _quietMs = 0;
  bool _finished = false;

  SpeechEvent add(Int16List pcm16k) {
    if (_finished || pcm16k.isEmpty) return SpeechEvent.none;
    final frameMs = pcm16k.length * 1000 / _sampleRate;
    _elapsedMs += frameMs;

    var sum = 0.0;
    for (final s in pcm16k) {
      sum += s * s;
    }
    final isSpeech = sqrt(sum / pcm16k.length) >= speechRms;
    if (isSpeech) {
      _speechMs += frameMs;
      _quietMs = 0;
    } else {
      _quietMs += frameMs;
    }

    final heardSpeech = _speechMs >= minSpeechMs;
    if (heardSpeech && (_quietMs >= silenceMs || _elapsedMs >= maxMs)) {
      _finished = true;
      return SpeechEvent.ended;
    }
    if (!heardSpeech && _elapsedMs >= noSpeechMs) {
      _finished = true;
      return SpeechEvent.noSpeech;
    }
    return SpeechEvent.none;
  }

  void reset() {
    _elapsedMs = _speechMs = _quietMs = 0;
    _finished = false;
  }
}
