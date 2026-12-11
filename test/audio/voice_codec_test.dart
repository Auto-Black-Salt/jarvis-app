import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/audio/voice_codec.dart';

/// Runs against the Mac's own Opus library; on the phone the app loads the
/// bundled one.
const hostOpus = '/opt/homebrew/lib/libopus.dylib';

Int16List tone(int samples, int rate, {double hz = 440, int amplitude = 12000}) {
  final out = Int16List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = (amplitude * sin(2 * pi * hz * i / rate)).round();
  }
  return out;
}

double rms(Int16List pcm) {
  var sum = 0.0;
  for (final s in pcm) {
    sum += s * s;
  }
  return sqrt(sum / pcm.length);
}

void main() {
  final available = File(hostOpus).existsSync();

  group('OpusVoiceCodec', skip: available ? false : 'no Opus library on this machine', () {
    late OpusVoiceCodec codec;

    setUpAll(() {
      codec = OpusVoiceCodec.open(DynamicLibrary.open(hostOpus));
    });

    test('a 60 ms frame for the robot fits one Bluetooth packet', () {
      final packet = codec.encode(tone(VoiceCodec.outSamples, VoiceCodec.outRate));
      expect(packet.length, greaterThan(10));
      expect(packet.length, lessThan(400));
    });

    test('what the robot would hear is still the tone', () {
      // Decode our own packets the way the robot does (24 kHz).
      final robot = OpusVoiceCodec.open(DynamicLibrary.open(hostOpus),
          inRate: VoiceCodec.outRate);
      Int16List last = Int16List(0);
      for (var i = 0; i < 5; i++) {
        last = robot.decode(codec.encode(tone(VoiceCodec.outSamples, VoiceCodec.outRate)));
      }
      expect(last.length, VoiceCodec.outSamples);
      expect(rms(last), greaterThan(4000));
    });

    test('a frame from the robot decodes to 60 ms at 16 kHz', () {
      // Make a robot-style packet: 16 kHz, 60 ms.
      final robot = OpusVoiceCodec.open(DynamicLibrary.open(hostOpus),
          outRate: VoiceCodec.inRate);
      Int16List pcm = Int16List(0);
      for (var i = 0; i < 5; i++) {
        pcm = codec.decode(robot.encode(tone(VoiceCodec.inSamples, VoiceCodec.inRate)));
      }
      expect(pcm.length, VoiceCodec.inSamples);
      expect(rms(pcm), greaterThan(4000));
    });

    test('a frame of the wrong length is refused', () {
      expect(() => codec.encode(Int16List(100)), throwsArgumentError);
    });

    test('a broken packet gives silence, not a crash', () {
      final pcm = codec.decode(Uint8List.fromList([0xff, 0xff, 0xff, 0x01, 0x02]));
      expect(pcm.length, VoiceCodec.inSamples);
      expect(pcm.every((s) => s == 0), isTrue);
    });
  });
}
