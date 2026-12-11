import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/audio/end_of_speech.dart';

// One 60 ms frame at 16 kHz.
Int16List loud() => Int16List.fromList(List.generate(960, (i) => (4000 * sin(i * 0.3)).round()));
Int16List quiet() => Int16List(960);
// A tone of the given peak height; its loudness (RMS) is about 0.7 of that.
Int16List tone(int peak) =>
    Int16List.fromList(List.generate(960, (i) => (peak * sin(i * 0.3)).round()));

void main() {
  test('soft speech over a quiet room counts as speech (robot levels: room 25, voice 300)', () {
    final d = EndOfSpeechDetector();
    for (var i = 0; i < 10; i++) {
      expect(d.add(tone(35)), SpeechEvent.none); // the room
    }
    for (var i = 0; i < 10; i++) {
      expect(d.add(tone(420)), SpeechEvent.none); // a soft voice
    }
    final events = [for (var i = 0; i < 14; i++) d.add(tone(35))];
    expect(events.last, SpeechEvent.ended);
  });

  test('a steady hum is the room, not speech', () {
    final d = EndOfSpeechDetector();
    final events = [for (var i = 0; i < 260; i++) d.add(tone(350))];
    expect(events, isNot(contains(SpeechEvent.ended)));
    expect(events, contains(SpeechEvent.noSpeech));
  });

  test('a voice only a little above the hum is still heard after the pause', () {
    final d = EndOfSpeechDetector();
    for (var i = 0; i < 10; i++) {
      d.add(tone(140)); // room, loudness about 100
    }
    for (var i = 0; i < 10; i++) {
      d.add(tone(900)); // voice, loudness about 640
    }
    final events = [for (var i = 0; i < 14; i++) d.add(tone(140))];
    expect(events.last, SpeechEvent.ended);
  });

  test('speech followed by 800 ms of quiet ends on the 14th quiet frame', () {
    final d = EndOfSpeechDetector();
    for (var i = 0; i < 10; i++) {
      expect(d.add(loud()), SpeechEvent.none);
    }
    for (var i = 0; i < 13; i++) {
      expect(d.add(quiet()), SpeechEvent.none, reason: 'quiet frame ${i + 1}');
    }
    expect(d.add(quiet()), SpeechEvent.ended);
  });

  test('a blip shorter than 300 ms is not speech; quiet times out at 15 s', () {
    final d = EndOfSpeechDetector();
    final events = <SpeechEvent>[];
    for (var i = 0; i < 3; i++) {
      events.add(d.add(loud()));
    }
    for (var i = 3; i < 260; i++) {
      events.add(d.add(quiet()));
    }
    expect(events, isNot(contains(SpeechEvent.ended)));
    expect(events.where((e) => e == SpeechEvent.noSpeech), hasLength(1));
    expect(events.indexOf(SpeechEvent.noSpeech), 249); // frame 250 = 15.0 s
  });

  test('only quiet reports noSpeech exactly once at 15 s', () {
    final d = EndOfSpeechDetector();
    final events = [for (var i = 0; i < 300; i++) d.add(quiet())];
    expect(events.where((e) => e == SpeechEvent.noSpeech), hasLength(1));
    expect(events.indexOf(SpeechEvent.noSpeech), 249);
  });

  test('continuous speech is cut at 20 s', () {
    final d = EndOfSpeechDetector();
    final events = [for (var i = 0; i < 340; i++) d.add(loud())];
    expect(events.indexOf(SpeechEvent.ended), 333); // frame 334 = 20.04 s, first at or past 20 s
    expect(events.where((e) => e == SpeechEvent.ended), hasLength(1));
  });

  test('reset starts over', () {
    final d = EndOfSpeechDetector();
    for (var i = 0; i < 10; i++) {
      d.add(loud());
    }
    d.reset();
    for (var i = 0; i < 20; i++) {
      expect(d.add(quiet()), SpeechEvent.none);
    }
  });

  test('a pause shorter than 800 ms inside speech does not end it', () {
    final d = EndOfSpeechDetector();
    final events = <SpeechEvent>[];
    for (var i = 0; i < 10; i++) {
      events.add(d.add(loud()));
    }
    for (var i = 0; i < 8; i++) {
      events.add(d.add(quiet())); // 480 ms
    }
    for (var i = 0; i < 10; i++) {
      events.add(d.add(loud()));
    }
    expect(events, everyElement(SpeechEvent.none));
  });
}
