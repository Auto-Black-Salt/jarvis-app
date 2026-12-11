import 'dart:async';
import 'dart:typed_data';

import 'package:jarvis/audio/voice_codec.dart';
import 'package:jarvis/speech/speech.dart';

class FakeSpeechToText implements SpeechToText {
  /// What the next calls to [finish] return, in order; '' when it runs out.
  final List<String> transcripts = [];
  int starts = 0;
  int cancels = 0;
  int frames = 0;
  bool listening = false;

  @override
  Future<void> start() async {
    starts++;
    listening = true;
  }

  @override
  void addPcm(Int16List pcm16k) => frames++;

  @override
  Future<String> finish() async {
    listening = false;
    return transcripts.isEmpty ? '' : transcripts.removeAt(0);
  }

  @override
  Future<void> cancel() async {
    cancels++;
    listening = false;
  }
}

class FakeTextToSpeech implements TextToSpeech {
  VoiceQuality quality = VoiceQuality.premium;

  /// How long every sentence lasts when spoken.
  Duration length = const Duration(milliseconds: 300);
  final List<String> spoken = [];
  int stops = 0;

  @override
  Future<VoiceQuality> voiceQuality() async => quality;

  @override
  Stream<Int16List> speak(String text) {
    spoken.add(text);
    final samples = VoiceCodec.outRate * length.inMilliseconds ~/ 1000;
    // In uneven pieces, as a real synthesizer delivers them.
    const piece = 1000;
    return Stream.fromIterable([
      for (var i = 0; i < samples; i += piece)
        Int16List(i + piece > samples ? samples - i : piece),
    ]);
  }

  @override
  Future<void> stop() async => stops++;
}

/// One frame is one byte in, fixed samples out: enough for the conversation
/// to count frames. The first byte of a packet from the robot says how loud
/// it is.
class FakeVoiceCodec implements VoiceCodec {
  @override
  Int16List decode(Uint8List packet) {
    final pcm = Int16List(VoiceCodec.inSamples);
    if (packet.isNotEmpty && packet[0] != 0) pcm.fillRange(0, pcm.length, 5000);
    return pcm;
  }

  @override
  Uint8List encode(Int16List pcm) {
    if (pcm.length != VoiceCodec.outSamples) throw ArgumentError('bad frame');
    return Uint8List.fromList([7]);
  }
}

final loudFrame = Uint8List.fromList([1]);
final quietFrame = Uint8List.fromList([0]);
