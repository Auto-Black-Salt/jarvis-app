import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/audio/voice_codec.dart';
import 'package:jarvis/conversation/speech_sender.dart';

import '../support/fake_robot_link.dart';
import '../support/fake_speech.dart';

/// A link that notes when each frame was sent.
class TimedLink extends FakeRobotLink {
  final List<DateTime> times = [];

  @override
  Future<void> sendAudio(Uint8List opusFrame) {
    times.add(clock.now());
    return super.sendAudio(opusFrame);
  }
}

Stream<Int16List> pcm(Duration length, {int piece = 1000}) {
  final samples = VoiceCodec.outRate * length.inMilliseconds ~/ 1000;
  return Stream.fromIterable([
    for (var i = 0; i < samples; i += piece) Int16List(i + piece > samples ? samples - i : piece),
  ]);
}

void main() {
  test('three seconds of speech are fifty frames, never more than 300 ms early', () {
    fakeAsync((async) {
      final link = TimedLink();
      final sender = SpeechSender(link: link, codec: FakeVoiceCodec(), now: () => clock.now());
      final start = clock.now();
      var done = false;
      sender.send(pcm(const Duration(seconds: 3))).then((_) => done = true);

      async.elapse(const Duration(milliseconds: 1));
      expect(link.times.length, inInclusiveRange(1, 7));
      async.elapse(const Duration(seconds: 4));
      expect(done, isTrue);
      expect(link.times.length, 50);
      for (var n = 0; n < link.times.length; n++) {
        final earliest = start.add(Duration(milliseconds: n * 60 - 300));
        expect(link.times[n].isBefore(earliest), isFalse, reason: 'frame $n was sent too early');
      }
      // And not late either: the last frame leaves before its playing time.
      expect(link.times.last.difference(start).inMilliseconds, lessThanOrEqualTo(49 * 60));
    });
  });

  test('a last piece shorter than a frame is still sent', () {
    fakeAsync((async) {
      final link = TimedLink();
      final sender = SpeechSender(link: link, codec: FakeVoiceCodec(), now: () => clock.now());
      sender.send(pcm(const Duration(milliseconds: 100)));
      async.elapse(const Duration(seconds: 1));
      expect(link.times.length, 2); // 60 ms + 40 ms padded with silence
    });
  });

  test('a second sentence continues the timing of the first', () {
    fakeAsync((async) {
      final link = TimedLink();
      final sender = SpeechSender(link: link, codec: FakeVoiceCodec(), now: () => clock.now());
      final start = clock.now();
      sender
          .send(pcm(const Duration(milliseconds: 1200)))
          .then((_) => sender.send(pcm(const Duration(milliseconds: 1200))));
      async.elapse(const Duration(seconds: 5));
      expect(link.times.length, 40);
      for (var n = 0; n < link.times.length; n++) {
        final earliest = start.add(Duration(milliseconds: n * 60 - 300));
        expect(link.times[n].isBefore(earliest), isFalse, reason: 'frame $n was sent too early');
      }
    });
  });

  test('after a pause the timing starts afresh', () {
    fakeAsync((async) {
      final link = TimedLink();
      final sender = SpeechSender(link: link, codec: FakeVoiceCodec(), now: () => clock.now());
      sender.send(pcm(const Duration(milliseconds: 600)));
      async.elapse(const Duration(seconds: 10));
      final before = link.times.length;
      sender.send(pcm(const Duration(milliseconds: 600)));
      async.elapse(const Duration(milliseconds: 1));
      expect(link.times.length - before, greaterThanOrEqualTo(5));
    });
  });

  test('stop halts within one frame and ends the send', () {
    fakeAsync((async) {
      final link = TimedLink();
      final sender = SpeechSender(link: link, codec: FakeVoiceCodec(), now: () => clock.now());
      var done = false;
      sender.send(pcm(const Duration(seconds: 3))).then((_) => done = true);
      async.elapse(const Duration(milliseconds: 500));
      final sentBefore = link.times.length;
      sender.stop();
      async.elapse(const Duration(seconds: 5));
      expect(done, isTrue);
      expect(link.times.length - sentBefore, lessThanOrEqualTo(1));
      expect(link.times.length, lessThan(20));
    });
  });
}
