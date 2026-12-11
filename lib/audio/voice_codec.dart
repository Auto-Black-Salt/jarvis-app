import 'dart:ffi';
import 'dart:typed_data';

import 'package:opus_dart/opus_dart.dart';

/// Packs and unpacks the voice that travels over Bluetooth. Every packet is
/// one 60 ms Opus frame, mono.
abstract class VoiceCodec {
  /// The robot's microphone: 16 kHz.
  static const int inRate = 16000;
  static const int inSamples = inRate * 60 ~/ 1000; // 960

  /// The robot's speaker: 24 kHz.
  static const int outRate = 24000;
  static const int outSamples = outRate * 60 ~/ 1000; // 1440

  /// One packet from the robot becomes [inSamples] samples. A packet that
  /// cannot be read becomes silence.
  Int16List decode(Uint8List packet);

  /// Exactly [outSamples] samples become one packet for the robot.
  Uint8List encode(Int16List pcm);
}

class OpusVoiceCodec implements VoiceCodec {
  /// Leaves room for the packet header inside the smallest packet size the
  /// link is ever given (see FrameCodec).
  static const int maxPacketBytes = 380;

  static bool _libraryLoaded = false;

  final SimpleOpusDecoder _decoder;
  final SimpleOpusEncoder _encoder;
  final int _inSamples;
  final int _outSamples;

  OpusVoiceCodec._(this._decoder, this._encoder, this._inSamples, this._outSamples);

  /// [library] is libopus: on the phone `await opus_flutter.load()`. The
  /// rates are parameters only so that tests can play the robot's side.
  factory OpusVoiceCodec.open(
    DynamicLibrary library, {
    int inRate = VoiceCodec.inRate,
    int outRate = VoiceCodec.outRate,
  }) {
    if (!_libraryLoaded) {
      // The analyzer sees the package's web variant of this type; the cast is the
      // package's own way around that.
      initOpus(library as dynamic);
      _libraryLoaded = true;
    }
    return OpusVoiceCodec._(
      SimpleOpusDecoder(sampleRate: inRate, channels: 1),
      SimpleOpusEncoder(sampleRate: outRate, channels: 1, application: Application.voip),
      inRate * 60 ~/ 1000,
      outRate * 60 ~/ 1000,
    );
  }

  @override
  Int16List decode(Uint8List packet) {
    try {
      final pcm = _decoder.decode(input: packet);
      if (pcm.length == _inSamples) return Int16List.fromList(pcm);
    } on OpusException {
      // fall through to silence
    }
    return Int16List(_inSamples);
  }

  @override
  Uint8List encode(Int16List pcm) {
    if (pcm.length != _outSamples) {
      throw ArgumentError('a voice frame is $_outSamples samples, got ${pcm.length}');
    }
    return Uint8List.fromList(_encoder.encode(input: pcm, maxOutputSizeBytes: maxPacketBytes));
  }
}
