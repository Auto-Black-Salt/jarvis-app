import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/chat_model.dart';
import 'package:jarvis/conversation/conversation.dart';

import '../support/fake_chat_model.dart';
import '../support/fake_robot_link.dart';
import '../support/fake_speech.dart';

const apology = "Sorry, I can't reach my brain right now.";

class Rig {
  Rig() {
    agent = Agent(model: model, systemPrompt: 's');
    conversation = Conversation(
      link: link,
      codec: FakeVoiceCodec(),
      stt: stt,
      tts: tts,
      agent: agent,
      now: () => clock.now(),
    );
    conversation.state.addListener(() => states.add(conversation.state.value));
    conversation.exchanges.listen(exchanges.add);
    conversation.transcript.listen((s) => transcript.add('${s.byJarvis ? 'jarvis' : 'you'}: ${s.text}'));
    conversation.start();
  }

  final link = FakeRobotLink();
  final stt = FakeSpeechToText();
  final tts = FakeTextToSpeech();
  final model = FakeChatModel();
  late final Agent agent;
  late final Conversation conversation;
  final states = <ConversationState>[];
  final exchanges = <Exchange>[];
  final transcript = <String>[];

  void wake() {
    link.robotConnects();
    link.robotSays({'type': 'hello', 'version': 1, 'transport': 'ble'});
    link.robotSays({'type': 'listen', 'state': 'detect', 'text': 'Jarvis'});
    link.robotSays({'type': 'listen', 'state': 'start', 'mode': 'auto'});
  }

  /// The person says something: speech, then the pause that ends it.
  void personSpeaks(FakeAsync async) {
    for (var i = 0; i < 10; i++) {
      link.robotAudio(loudFrame);
    }
    for (var i = 0; i < 14; i++) {
      link.robotAudio(quietFrame);
    }
    async.flushMicrotasks();
  }

  /// A short description of everything sent to the robot, in order, with
  /// runs of audio frames folded into one entry.
  List<String> get log {
    final out = <String>[];
    for (final item in link.sent) {
      if (item is Uint8List) {
        if (out.isEmpty || out.last != 'audio') out.add('audio');
      } else if (item is Map<String, dynamic>) {
        final parts = [
          item['type'],
          if (item['state'] != null) item['state'],
          if (item['emotion'] != null) item['emotion'],
          if (item['text'] != null) '"${item['text']}"',
        ];
        out.add(parts.join(' '));
      }
    }
    return out;
  }
}

void main() {
  test('a whole turn, in order', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('what time is it');
      rig.model.answers('[happy] It is noon now. Have a nice day.');
      rig.wake();
      async.flushMicrotasks();

      final hello = rig.link.sentJson.first;
      expect(hello['type'], 'hello');
      expect(hello['transport'], 'ble');
      expect(hello['session_id'], isNotEmpty);
      expect(hello['audio_params'],
          {'format': 'opus', 'sample_rate': 24000, 'channels': 1, 'frame_duration': 60});
      expect(rig.conversation.state.value, ConversationState.listening);

      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 3));

      expect(rig.log, [
        'hello',
        'stt "what time is it"',
        'jarvis thinking',
        'llm happy',
        'tts start',
        'tts sentence_start "It is noon now."',
        'audio',
        'tts sentence_start "Have a nice day."',
        'audio',
        'tts stop',
      ]);
      expect(rig.link.sentAudioCount, 10); // two sentences of 300 ms
      expect(rig.tts.spoken, ['It is noon now.', 'Have a nice day.']);
      expect(rig.transcript,
          ['you: what time is it', 'jarvis: It is noon now.', 'jarvis: Have a nice day.']);
      expect(rig.exchanges.single.heard, 'what time is it');
      expect(rig.exchanges.single.said, 'It is noon now. Have a nice day.');
      expect(rig.exchanges.single.emotion, 'happy');
      expect(rig.states, [
        ConversationState.idle,
        ConversationState.listening,
        ConversationState.thinking,
        ConversationState.speaking,
        ConversationState.listening,
      ]);
      expect(rig.stt.frames, 24);
    });
  });

  test('the robot is told its own name for an emotion', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('why is the sky blue');
      rig.model.answers('[curious] Because of the air around us.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.log, contains('llm thinking'));
      expect(rig.exchanges.single.emotion, 'curious');
    });
  });

  test('nothing understood: no message, still listening', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 1));
      expect(rig.log, ['hello']);
      expect(rig.conversation.state.value, ConversationState.listening);
      expect(rig.stt.starts, 2);
      expect(rig.model.requests, isEmpty);

      // And the next sentence is heard normally.
      rig.stt.transcripts.add('hello there');
      rig.model.answers('[happy] Hello to you.');
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.exchanges.single.heard, 'hello there');
    });
  });

  test('fifteen seconds of quiet end the conversation', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.wake();
      for (var i = 0; i < 250; i++) {
        rig.link.robotAudio(quietFrame);
      }
      async.elapse(const Duration(seconds: 1));
      expect(rig.log, ['hello', 'goodbye']);
      expect(rig.conversation.state.value, ConversationState.idle);
      expect(rig.stt.listening, isFalse);
    });
  });

  test('an unreachable model is apologised for, sadly', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('what time is it');
      rig.model.fails();
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 3));
      expect(rig.log, [
        'hello',
        'stt "what time is it"',
        'jarvis thinking',
        'llm sad',
        'tts start',
        'tts sentence_start "$apology"',
        'audio',
        'tts stop',
      ]);
      expect(rig.conversation.state.value, ConversationState.listening);
    });
  });

  test('the apology is said in the language that was set', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.conversation.apology = 'Bocsánat, most nem érem el az agyamat.';
      rig.stt.transcripts.add('mennyi az idő');
      rig.model.fails();
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 3));
      expect(rig.tts.spoken, ['Bocsánat, most nem érem el az agyamat.']);
    });
  });

  test('a model that never answers is apologised for after twenty seconds', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('what time is it');
      final never = StreamController<ModelEvent>();
      rig.model.script.add(() => never.stream);
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 19));
      expect(rig.tts.spoken, isEmpty);
      expect(rig.conversation.state.value, ConversationState.thinking);
      async.elapse(const Duration(seconds: 3));
      expect(rig.tts.spoken, [apology]);
      expect(rig.log, contains('llm sad'));
      expect(rig.log.last, 'tts stop');
    });
  });

  test('a model that says nothing at all is apologised for', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('what time is it');
      rig.model.script.add(() => Stream.fromIterable([const ModelDone()]));
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 3));
      expect(rig.tts.spoken, [apology]);
    });
  });

  test('the wake word during an answer stops it at once', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.tts.length = const Duration(seconds: 4);
      rig.stt.transcripts.add('tell me a story');
      rig.model.answers('[happy] Once upon a time there was a robot. It lived on a desk.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 1));
      expect(rig.conversation.state.value, ConversationState.speaking);
      final framesBefore = rig.link.sentAudioCount;
      expect(framesBefore, greaterThan(0));

      rig.link.robotSays({'type': 'abort', 'reason': 'wake_word_detected'});
      async.elapse(const Duration(seconds: 10));

      expect(rig.link.sentAudioCount, framesBefore);
      expect(rig.log.last, 'tts stop');
      expect(rig.log.where((l) => l == 'tts stop').length, 1);
      expect(rig.tts.stops, greaterThan(0));
      expect(rig.tts.spoken.length, 1); // the second sentence was never started

      // The robot then listens again and the next turn is clean.
      rig.tts.length = const Duration(milliseconds: 300);
      rig.stt.transcripts.add('never mind');
      rig.model.answers('[neutral] All right then.');
      rig.link.robotSays({'type': 'listen', 'state': 'start', 'mode': 'auto'});
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.exchanges.last.heard, 'never mind');
      expect(rig.log.last, 'tts stop');
    });
  });

  test('losing the robot mid-answer is quiet and the next turn is clean', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.tts.length = const Duration(seconds: 4);
      rig.stt.transcripts.add('tell me a story');
      rig.model.answers('[happy] Once upon a time there was a robot. It lived on a desk.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 1));

      rig.link.robotDisconnects();
      final sentAtLoss = rig.link.sent.length;
      async.elapse(const Duration(seconds: 30));
      expect(rig.conversation.state.value, ConversationState.disconnected);
      expect(rig.link.sent.length, sentAtLoss);

      rig.tts.length = const Duration(milliseconds: 300);
      rig.stt.transcripts.add('are you there');
      rig.model.answers('[happy] Yes, I am here.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.conversation.state.value, ConversationState.listening);
      expect(rig.exchanges.last.heard, 'are you there');
      expect(rig.exchanges.last.said, 'Yes, I am here.');
    });
  });

  test('losing the robot while thinking speaks nothing', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.add('what time is it');
      final never = StreamController<ModelEvent>();
      rig.model.script.add(() => never.stream);
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      rig.link.robotDisconnects();
      async.elapse(const Duration(seconds: 40));
      expect(rig.tts.spoken, isEmpty);
      expect(rig.conversation.state.value, ConversationState.disconnected);
    });
  });

  test('the robot closing the conversation makes the phone idle', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.wake();
      async.flushMicrotasks();
      rig.link.robotSays({'type': 'goodbye'});
      async.flushMicrotasks();
      expect(rig.conversation.state.value, ConversationState.idle);
      expect(rig.stt.listening, isFalse);
      expect(rig.log, ['hello']);
    });
  });

  test('a long quiet time does not make Jarvis forget', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.addAll(['my name is Sam', 'what is my name']);
      rig.model.answers('[happy] Nice to meet you, Sam.');
      rig.model.answers('[happy] Your name is Sam.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      rig.link.robotSays({'type': 'goodbye'});

      async.elapse(const Duration(hours: 9));
      rig.link.robotSays({'type': 'listen', 'state': 'start', 'mode': 'auto'});
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.model.requests.last.messages.map((m) => m.content.trim()),
          ['s', 'my name is Sam', '[happy] Nice to meet you, Sam.', 'what is my name']);
    });
  });

  test('a follow-up question is asked with what came before', () {
    fakeAsync((async) {
      final rig = Rig();
      rig.stt.transcripts.addAll(['my name is Sam', 'what is my name']);
      rig.model.answers('[happy] Nice to meet you, Sam.');
      rig.model.answers('[happy] Your name is Sam.');
      rig.wake();
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      async.elapse(const Duration(minutes: 5));
      rig.link.robotSays({'type': 'listen', 'state': 'start', 'mode': 'auto'});
      rig.personSpeaks(async);
      async.elapse(const Duration(seconds: 2));
      expect(rig.model.requests.last.messages.length, 4);
    });
  });
}
